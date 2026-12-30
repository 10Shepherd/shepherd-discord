Shepherd = Shepherd or {}

local Util = Shepherd.Util

-- Entries in resource KVP:
--   temp: { kind, guildId, discordId, roleId, label, expires, by, reason }
--   ban:  { kind, timed, guildId, discordId, role, roleId, bans = { [ban ID] = unix time or false for permanent }, reason }
-- given: the role is on the member. attempted: Discord was asked, but the answer may be missing.
-- Only roles this resource gave are removed.
local TimedRoles = {}
TimedRoles.__index = TimedRoles

local KEY = 'timedroles'
local RETRY_SECONDS = 60
local SETUP_RETRY_SECONDS = 600 -- needs someone to fix the bot or the config
local GONE = { [10007] = 'not_member', [10011] = 'unknown_role', [10013] = 'not_member' } -- Discord error codes

function TimedRoles.new(opts)
    local self = setmetatable({
        api = opts.api,
        logger = opts.logger,
        rt = opts.runtime,
        entries = {},
        busy = {},
    }, TimedRoles)
    local ok, stored = pcall(self.rt.json.decode, self.rt.kvpGet(KEY) or '')
    for _, entry in ipairs(ok and type(stored) == 'table' and stored or {}) do
        if type(entry) == 'table' and entry.guildId and entry.discordId then
            if entry.kind == 'ban' and type(entry.bans) == 'table' or entry.kind == 'temp' and tonumber(entry.expires) then
                entry.retryAt = nil
                self.entries[TimedRoles.keyOf(entry)] = entry
            end
        end
    end
    return self
end

local function banKey(discordId, guildId, timed)
    return table.concat({ guildId, discordId, timed and 'timedban' or 'ban' }, ':')
end

function TimedRoles.keyOf(entry)
    if entry.kind == 'ban' then
        return banKey(entry.discordId, entry.guildId, entry.timed)
    end
    return table.concat({ entry.guildId, entry.discordId, entry.roleId }, ':')
end

function TimedRoles:save()
    local list = {}
    for _, key in ipairs(Util.sortedKeys(self.entries)) do
        list[#list + 1] = self.entries[key]
    end
    self.rt.kvpSet(KEY, self.rt.json.encode(list))
end

function TimedRoles:forget(key)
    self.entries[key] = nil
    self:save()
end

-- nil: never ends.
local function endsAt(entry)
    if entry.kind ~= 'ban' then
        return entry.expires
    end
    local latest = 0
    for _, expires in pairs(entry.bans) do
        if not expires then
            return nil
        end
        latest = math.max(latest, expires)
    end
    return latest
end

local function isOver(entry, now)
    local ends = endsAt(entry)
    return ends ~= nil and ends <= now
end

local function describe(entry)
    local what = entry.kind == 'ban' and (entry.timed and 'temporary ban role' or 'ban role') or ('temporary role ' .. entry.label)
    return ('%s of discord:%s'):format(what, entry.discordId)
end

local function errorCode(response)
    return type(response.data) == 'table' and tonumber(response.data.code) or nil
end

-- Returns true, or false and a reason.
function TimedRoles:give(key, entry)
    if not entry.roleId then
        entry.roleId = self.api:FetchRoleID(entry.role, entry.guildId)
        if not entry.roleId then
            return false, self.api:GetGuildRoleList(entry.guildId) and 'unknown_role' or 'unavailable'
        end
    end
    local tempKey = table.concat({ entry.guildId, entry.discordId, entry.roleId }, ':')
    local replaces = entry.kind == 'ban' and self.entries[tempKey] or nil

    self.api:ClearCache(entry.discordId)
    local roles, err = self.api:memberRoles(entry.discordId, entry.guildId)
    if not roles then
        return false, err
    end
    local has = false
    for _, id in ipairs(roles) do
        has = has or id == entry.roleId
    end
    if has and not entry.attempted and not replaces then
        return false, 'has_role'
    end
    if not has then
        local before = entry.attempted
        entry.attempted = true
        self:save() -- saved first, so a crash can't leave the role behind
        local response = self.api:writeRole('PUT', entry.discordId, entry.guildId, entry.roleId, entry.reason)
        if not response.ok then
            local failure = GONE[errorCode(response)] or response.reason
            if failure == 'not_member' or failure == 'unknown_role' or failure == 'forbidden' then
                entry.attempted = before
                self:save()
            end
            return false, failure
        end
    end
    if replaces then
        self.entries[tempKey] = nil -- the ban now decides when the role goes
    end
    entry.given, entry.attempted = true, true
    self:save()
    if self.entries[key] == entry then
        self.rt.onChanged(entry.discordId)
    end
    return true
end

function TimedRoles:take(key, entry, reason)
    if not entry.attempted then
        self:forget(key)
        return true
    end
    local response = self.api:writeRole('DELETE', entry.discordId, entry.guildId, entry.roleId, reason)
    if response.ok or GONE[errorCode(response)] then
        if entry.kind == 'ban' and not isOver(entry, self.rt.now()) then
            entry.given, entry.attempted = false, nil -- banned again while Discord was removing it
            self:save()
        else
            self:forget(key)
        end
        self.logger.info(('removed the %s (%s)'):format(describe(entry), reason))
        self.rt.onChanged(entry.discordId)
        return true
    end
    return false, response.reason
end

-- Returns false, 'busy' if a change is already running.
function TimedRoles:exclusive(key, fn)
    if self.busy[key] then
        return false, 'busy'
    end
    self.busy[key] = true
    local result = table.pack(pcall(fn))
    self.busy[key] = nil
    if not result[1] then
        self.logger.error('timed roles: ' .. tostring(result[2]))
        return false, 'internal_error'
    end
    return table.unpack(result, 2, result.n)
end

local function postpone(entry, reason, now)
    entry.retryAt = now + ((reason == 'forbidden' or reason == 'unknown_role') and SETUP_RETRY_SECONDS or RETRY_SECONDS)
end

function TimedRoles:addTemp(discordId, guildId, roleId, label, seconds, by, reason)
    local entry = {
        kind = 'temp',
        guildId = guildId,
        discordId = discordId,
        roleId = roleId,
        label = label,
        expires = self.rt.now() + math.floor(seconds),
        by = by,
        reason = reason,
    }
    local key = TimedRoles.keyOf(entry)
    for _, timed in ipairs({ false, true }) do
        local ban = self.entries[banKey(discordId, guildId, timed)]
        if ban and ban.roleId == roleId then
            return false, 'has_role'
        end
    end
    return self:exclusive(key, function()
        local current = self.entries[key]
        entry.attempted = current and current.attempted or nil
        self.entries[key] = entry
        local ok, err = self:give(key, entry)
        if ok then
            return true, entry.expires
        end
        if current then
            self.entries[key] = current
        elseif not entry.attempted then
            self.entries[key] = nil
        else
            entry.expires = 0 -- no clear answer: the next pass removes it
        end
        self:save()
        return false, err
    end)
end

function TimedRoles:removeTemp(discordId, guildId, roleId, by)
    local key = table.concat({ guildId, discordId, roleId }, ':')
    return self:exclusive(key, function()
        local entry = self.entries[key]
        if not entry then
            return false, 'not_found'
        end
        return self:take(key, entry, 'removed early by ' .. by)
    end)
end

function TimedRoles:listTemp(discordId)
    local out = {}
    for _, entry in pairs(self.entries) do
        if entry.kind == 'temp' and (not discordId or entry.discordId == discordId) and entry.expires > 0 then
            out[#out + 1] = {
                discordId = entry.discordId,
                guildId = entry.guildId,
                roleId = entry.roleId,
                role = entry.label,
                expires = entry.expires,
                by = entry.by,
                reason = entry.reason,
            }
        end
    end
    table.sort(out, function(a, b)
        if a.expires ~= b.expires then
            return a.expires < b.expires
        end
        return a.discordId .. a.roleId < b.discordId .. b.roleId
    end)
    return out
end

-- Carried out by tick(), so a ban made while Discord is down isn't lost.
function TimedRoles:addBan(discordId, guildId, role, banId, expires, reason, timed)
    local key = banKey(discordId, guildId, timed)
    local entry = self.entries[key]
    if not entry then
        entry = { kind = 'ban', timed = timed or nil, guildId = guildId, discordId = discordId, role = role, bans = {} }
        self.entries[key] = entry
    end
    entry.bans[tostring(banId)] = expires or false
    entry.reason = reason
    entry.retryAt = nil
    local other = self.entries[banKey(discordId, guildId, not timed)]
    if other and other.bans[tostring(banId)] ~= nil then
        other.bans[tostring(banId)] = nil -- changed between permanent and timed
        other.retryAt = nil
    end
    self:save()
end

function TimedRoles:endBan(discordId, guildId, banId)
    banId = tostring(banId)
    for _, timed in ipairs({ false, true }) do
        local entry = self.entries[banKey(discordId, guildId, timed)]
        if entry and entry.bans[banId] ~= nil then
            entry.bans[banId] = nil
            entry.retryAt = nil
            self:save()
            return true
        end
    end
    return false
end

local FINAL = { not_member = true, has_role = true }

function TimedRoles:process(key, entry)
    local now = self.rt.now()
    if isOver(entry, now) then
        local ok, err = self:take(key, entry, entry.kind == 'ban' and 'ban ended' or 'expired')
        if not ok then
            postpone(entry, err, now)
            self.logger.warn(('could not remove the %s (%s); trying again'):format(describe(entry), tostring(err)))
        end
        return
    end
    local ok, err = self:give(key, entry)
    if ok then
        self.logger.info(('gave the %s'):format(describe(entry)))
    elseif FINAL[err] then
        self:forget(key)
        self.logger.info(
            ('did not give the %s: %s'):format(
                describe(entry),
                err == 'has_role' and 'they already have it, so it will not be removed either' or 'not in the Discord server'
            )
        )
    else
        postpone(entry, err, now)
        self.logger.warn(('could not give the %s (%s); trying again'):format(describe(entry), tostring(err)))
    end
end

function TimedRoles:tick()
    for _, key in ipairs(Util.sortedKeys(self.entries)) do
        local entry = self.entries[key]
        local now = self.rt.now()
        if entry and (entry.retryAt or 0) <= now and (isOver(entry, now) or not entry.given) then
            self:exclusive(key, function()
                self:process(key, entry)
            end)
        end
    end
end

Shepherd.TimedRoles = TimedRoles
