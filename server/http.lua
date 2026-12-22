Shepherd = Shepherd or {}

local Util = Shepherd.Util

local Http = {}
Http.__index = Http

local API_BASE = 'https://discord.com/api/v10/'

local STATUS_HINTS = {
    [0] = 'network error or timeout reaching Discord',
    [400] = 'bad request (check the IDs and values you passed)',
    [401] = 'unauthorized: the bot token is missing or wrong',
    [403] = 'forbidden: the bot lacks a permission, or the target member/role is above the bot in the role hierarchy',
    [404] = 'not found (unknown guild, member, role or channel)',
    [429] = 'rate limited by Discord',
}

function Http.fivemRuntime()
    return {
        send = PerformHttpRequest,
        newPromise = function()
            return promise.new()
        end,
        await = Citizen.Await,
        setTimeout = Citizen.SetTimeout,
        sleep = Citizen.Wait,
        clock = GetGameTimer,
        json = json,
    }
end

function Http.new(opts)
    return setmetatable({
        token = opts.token,
        userAgent = opts.userAgent,
        timeoutMs = opts.timeoutMs or 10000,
        maxRetries = opts.maxRetries or 2,
        maxRateLimitWaitMs = opts.maxRateLimitWaitMs or 10000,
        logger = opts.logger,
        rt = opts.runtime,
        routeResetAt = {},
        globalResetAt = 0,
        downSince = nil, -- clock time Discord stopped answering, or nil while it works
        downReason = nil,
        lastActivity = 0,
    }, Http)
end

-- Whether Discord is reachable, judged from the last request that got an answer or failed for good.
-- 'unauthorized' (bad token) and 'unavailable' (network errors, timeouts, 5xx) count as down; any other answer means up.
function Http:noteOutcome(status)
    self.lastActivity = self.rt.clock()
    local reason
    if status == 401 then
        reason = 'unauthorized'
    elseif status == 0 or status >= 500 then
        reason = 'unavailable'
    elseif status == 429 then
        return
    end
    if reason then
        self.downSince = self.downSince or self.rt.clock()
        self.downReason = reason
    else
        self.downSince, self.downReason = nil, nil
    end
end

function Http:status()
    if not self.token or self.token == '' then
        return { ok = false, reason = 'not_configured', downSeconds = 0 }
    end
    if not self.downSince then
        return { ok = true }
    end
    return { ok = false, reason = self.downReason, downSeconds = (self.rt.clock() - self.downSince) // 1000 }
end

function Http.routeKey(method, path)
    local route = path:gsub('%?.*$', '')
    route = route:gsub('(%a+)/(%d+)', function(segment, id)
        if segment == 'guilds' or segment == 'channels' or segment == 'webhooks' then
            return segment .. '/' .. id
        end
        return segment .. '/:id'
    end)
    return method .. ' ' .. route
end

local function lowerKeys(headers)
    local out = {}
    if type(headers) == 'table' then
        for k, v in pairs(headers) do
            out[tostring(k):lower()] = v
        end
    end
    return out
end

function Http:decode(body)
    if type(body) ~= 'string' or body == '' then
        return nil
    end
    local ok, value = pcall(self.rt.json.decode, body)
    if ok then
        return value
    end
    return nil
end

function Http.retryAfterMs(response)
    local data = response.data
    local seconds = type(data) == 'table' and tonumber(data.retry_after) or nil
    seconds = seconds
        or tonumber(response.headers['retry-after'])
        or tonumber(response.headers['x-ratelimit-reset-after'])
        or 1
    return math.max(0, math.ceil(seconds * 1000))
end

function Http:waitForBuckets(routeKey)
    local resumeAt = math.max(self.globalResetAt, self.routeResetAt[routeKey] or 0)
    local delay = resumeAt - self.rt.clock()
    if delay <= 0 then
        return true
    end
    if delay > self.maxRateLimitWaitMs then
        return false
    end
    self.rt.sleep(delay)
    return true
end

function Http:rememberBucket(routeKey, headers)
    local remaining = tonumber(headers['x-ratelimit-remaining'])
    local resetAfter = tonumber(headers['x-ratelimit-reset-after'])
    if remaining ~= nil and remaining <= 0 and resetAfter then
        self.routeResetAt[routeKey] = self.rt.clock() + math.ceil(resetAfter * 1000)
    end
end

function Http:sendOnce(method, path, body, reason)
    local headers = {
        ['Authorization'] = 'Bot ' .. self.token,
        ['User-Agent'] = self.userAgent,
    }
    if body ~= nil then
        headers['Content-Type'] = 'application/json'
    end
    if type(reason) == 'string' and reason ~= '' then
        headers['X-Audit-Log-Reason'] = Util.urlEncode(Util.truncate(reason, 512))
    end

    local rt = self.rt
    local pending = rt.newPromise()
    local settled = false
    local function settle(result)
        if not settled then
            settled = true
            pending:resolve(result)
        end
    end

    rt.send(API_BASE .. path, function(status, responseBody, responseHeaders)
        settle({ status = tonumber(status) or 0, body = responseBody, headers = responseHeaders })
    end, method, body or '', headers)
    rt.setTimeout(self.timeoutMs, function()
        settle({ status = 0, timedOut = true, headers = {} })
    end)

    local result = rt.await(pending)
    result.headers = lowerKeys(result.headers)
    result.data = self:decode(result.body)
    result.body = nil
    return result
end

-- opts.quiet: don't log failures (used by the background reachability check).
function Http:request(method, path, body, auditReason, opts)
    if not self.token or self.token == '' then
        return { ok = false, status = 0, reason = 'not_configured' }
    end

    local routeKey = Http.routeKey(method, path)
    local response
    for attempt = 0, self.maxRetries do
        if not self:waitForBuckets(routeKey) then
            return { ok = false, status = 429, reason = 'rate_limited' }
        end

        response = self:sendOnce(method, path, body, auditReason)
        local status = response.status

        if status >= 200 and status < 300 then
            self:rememberBucket(routeKey, response.headers)
            self:noteOutcome(status)
            response.ok = true
            return response
        end

        local retryDelay
        if status == 429 then
            local waitMs = Http.retryAfterMs(response)
            local isGlobal = (type(response.data) == 'table' and response.data.global == true)
                or tostring(response.headers['x-ratelimit-global']):lower() == 'true'
            if isGlobal then
                self.globalResetAt = self.rt.clock() + waitMs
            else
                self.routeResetAt[routeKey] = self.rt.clock() + waitMs
            end
            self.logger.warn(
                ('Discord rate limit on %s (retry in %d ms%s)'):format(routeKey, waitMs, isGlobal and ', global' or '')
            )
        elseif status == 0 or status >= 500 then
            retryDelay = 250 * (1 << attempt)
        else
            break -- other 4xx: retrying won't help
        end

        if attempt < self.maxRetries and retryDelay then
            self.rt.sleep(retryDelay)
        end
    end

    local status = response.status
    self:noteOutcome(status)
    response.ok = false
    if status == 404 then
        response.reason = 'not_found'
    elseif status == 401 then
        response.reason = 'unauthorized'
    elseif status == 403 then
        response.reason = 'forbidden'
    elseif status == 400 then
        response.reason = 'bad_request'
    elseif status == 429 then
        response.reason = 'rate_limited'
    else
        response.reason = 'unavailable'
    end

    if status ~= 404 and not (opts and opts.quiet) then
        local detail = ''
        if type(response.data) == 'table' and response.data.message then
            detail = (' Discord says: %s (code %s)'):format(
                tostring(response.data.message),
                tostring(response.data.code)
            )
        end
        self.logger.warn(
            ('%s failed with HTTP %d: %s.%s'):format(
                routeKey,
                status,
                STATUS_HINTS[status] or (status >= 500 and 'Discord is having problems' or 'unexpected response'),
                detail
            )
        )
    end
    return response
end

Shepherd.Http = Http
