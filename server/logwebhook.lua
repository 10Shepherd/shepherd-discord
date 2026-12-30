Shepherd = Shepherd or {}

local Util = Shepherd.Util

local LogWebhook = {}
LogWebhook.__index = LogWebhook

local MAX_BACKLOG = 200
local SEND_INTERVAL_MS = 2000
local MAX_EMBEDS = 10 -- Discord's limit per message
local MAX_MESSAGE = 5500 -- Discord allows 6000 over all embeds
local MAX_TRIES = 3
local ANSWER_TIMEOUT_MS = 15000
local GREEN, RED, BLUE = 5763719, 15548997, 3447003

function LogWebhook.isValidUrl(url)
    return type(url) == 'string'
        and (
            url:match('^https://discord%.com/api/webhooks/%d+/[%w_%-]+$') ~= nil
            or url:match('^https://discordapp%.com/api/webhooks/%d+/[%w_%-]+$') ~= nil
        )
end

function LogWebhook.new(opts)
    return setmetatable({
        url = opts.url,
        username = opts.username,
        logger = opts.logger,
        rt = opts.runtime,
        backlog = {},
        running = false,
    }, LogWebhook)
end

function LogWebhook.embed(change)
    local fields = {}
    if #change.added > 0 then
        fields[#fields + 1] = { name = 'Granted', value = '`' .. table.concat(change.added, '`, `') .. '`' }
    end
    if #change.removed > 0 then
        fields[#fields + 1] = { name = 'Revoked', value = '`' .. table.concat(change.removed, '`, `') .. '`' }
    end
    local color = #change.removed == 0 and GREEN or (#change.added == 0 and RED or BLUE)
    return {
        title = 'Permissions updated',
        description = ('<@%s> **%s**'):format(change.discordId, Util.escapeMarkdown(change.playerName)),
        color = color,
        fields = fields,
        footer = { text = 'reason: ' .. change.context },
    }
end

function LogWebhook:post(change)
    if #self.backlog >= MAX_BACKLOG then
        table.remove(self.backlog, 1)
    end
    self.backlog[#self.backlog + 1] = self.rt.json.encode(LogWebhook.embed(change))
    if not self.running then
        self.running = true
        self.rt.createThread(function()
            self:drain()
        end)
    end
end

-- Returns the HTTP status (0: none) and the seconds Discord asks to wait.
function LogWebhook:send(embeds)
    local status, wait
    local body = ('{"username":%s,"allowed_mentions":{"parse":[]},"embeds":[%s]}'):format(
        self.rt.json.encode(self.username),
        table.concat(embeds, ',')
    )
    self.rt.send(self.url, function(code, _, headers)
        for name, value in pairs(type(headers) == 'table' and headers or {}) do
            if tostring(name):lower() == 'retry-after' then
                wait = tonumber(value)
            end
        end
        status = tonumber(code) or 0
    end, 'POST', body, { ['Content-Type'] = 'application/json' })

    local waited = 0
    while not status and waited < ANSWER_TIMEOUT_MS do
        self.rt.sleep(100)
        waited = waited + 100
    end
    return status or 0, math.min(wait or 0, 60)
end

function LogWebhook:drain()
    while #self.backlog > 0 do
        local embeds, size = {}, 0
        while self.backlog[1] and #embeds < MAX_EMBEDS and (#embeds == 0 or size + #self.backlog[1] <= MAX_MESSAGE) do
            size = size + #self.backlog[1]
            embeds[#embeds + 1] = table.remove(self.backlog, 1)
        end

        for try = 1, MAX_TRIES do
            local status, wait = self:send(embeds)
            if status >= 200 and status < 300 then
                break
            end
            local retry = status == 429 or status == 0 or status >= 500
            if not retry or try == MAX_TRIES then
                self.logger.warn(('the permission log could not be posted to Discord (HTTP %d)'):format(status))
                break
            end
            self.rt.sleep(math.ceil(math.max(wait, 2 * try) * 1000))
        end
        self.rt.sleep(SEND_INTERVAL_MS)
    end
    self.running = false
end

Shepherd.LogWebhook = LogWebhook
