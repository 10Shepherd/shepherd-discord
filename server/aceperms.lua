Shepherd = Shepherd or {}

local Util = Shepherd.Util
local Cache = Shepherd.Cache
local Cards = Shepherd.Cards
local GROUP_PATTERN = Shepherd.ConfigCheck.GROUP_PATTERN

local AcePerms = {}
AcePerms.__index = AcePerms

function AcePerms.desiredGroups(roleIds, mappings)
    local has = {}
    for _, id in ipairs(roleIds) do
        has[id] = true
    end
    local groups = {}
    for _, mapping in ipairs(mappings) do
        if has[mapping.roleId] then
            groups[mapping.group] = true
        end
    end
    return groups
end

function AcePerms.diff(current, desired)
    local toAdd, toRemove = {}, {}
    for group in pairs(desired) do
        if not current[group] then
            toAdd[#toAdd + 1] = group
        end
    end
    for group in pairs(current) do
        if not desired[group] then
            toRemove[#toRemove + 1] = group
        end
    end
    table.sort(toAdd)
    table.sort(toRemove)
    return toAdd, toRemove
end

function AcePerms.new(opts)
    return setmetatable({
        settings = opts.settings,
        api = opts.api,
        logger = opts.logger,
        rt = opts.runtime,
        t = opts.t,
        tracked = {}, -- discordId -> { groups, touchedAt }
        busy = {},
        cooldowns = {},
        reminded = Cache.new(opts.runtime.clock),
        warnedRoles = {},
    }, AcePerms)
end

function AcePerms.principal(discordId)
    return 'identifier.discord:' .. discordId
end

function AcePerms:resolveMappings()
    local resolved, complete = {}, true
    for _, mapping in ipairs(self.settings.mappings) do
        local roleId = self.api:FetchRoleID(mapping.role)
        if roleId then
            resolved[#resolved + 1] = { roleId = roleId, group = mapping.group }
        else
            complete = complete and Util.snowflake(mapping.role) == nil and self.api:GetGuildRoleList() ~= nil
            if not self.warnedRoles[mapping.role] then
                self.warnedRoles[mapping.role] = true
                self.logger.warn(
                    ('AcePerms: role %q could not be resolved; mapping to %s skipped'):format(
                        mapping.role,
                        mapping.group
                    )
                )
            end
        end
    end
    return resolved, complete
end

function AcePerms:apply(discordId, desired, allowRemoval, context, playerName)
    local entry = self.tracked[discordId] or { groups = {} }
    local toAdd, toRemove = AcePerms.diff(entry.groups, desired)
    local principal = AcePerms.principal(discordId)
    local added, removed = {}, {}

    for _, group in ipairs(toAdd) do
        if group:match(GROUP_PATTERN) then
            self.rt.executeCommand(('add_principal %s %s'):format(principal, group))
            entry.groups[group] = true
            added[#added + 1] = group
            if self.settings.logChanges then
                self.logger.info(('(%s) granted %s to %s'):format(context, group, playerName))
            end
        end
    end
    if allowRemoval then
        for _, group in ipairs(toRemove) do
            self.rt.executeCommand(('remove_principal %s %s'):format(principal, group))
            entry.groups[group] = nil
            removed[#removed + 1] = group
            if self.settings.logChanges then
                self.logger.info(('(%s) revoked %s from %s'):format(context, group, playerName))
            end
        end
    end

    entry.touchedAt = self.rt.clock()
    self.tracked[discordId] = next(entry.groups) and entry or nil
    if (#added > 0 or #removed > 0) and self.rt.logChange then
        self.rt.logChange({
            discordId = discordId,
            playerName = playerName,
            context = context,
            added = added,
            removed = removed,
        })
    end
    return #toAdd > 0 or (allowRemoval and #toRemove > 0)
end

function AcePerms:groupsOf(discordId)
    local entry = self.tracked[discordId]
    return Util.sortedKeys(entry and entry.groups or {})
end

function AcePerms:revoke(discordId, context)
    local entry = self.tracked[discordId]
    if not entry then
        return
    end
    self:apply(discordId, {}, true, context, 'discord:' .. discordId)
    self.tracked[discordId] = nil
end

function AcePerms:withLock(discordId, fn)
    local deadline = self.rt.clock() + 30000
    while self.busy[discordId] do
        if self.rt.clock() >= deadline then
            return false, 'busy'
        end
        self.rt.sleep(50)
    end
    self.busy[discordId] = true
    local ok, a, b = pcall(fn)
    self.busy[discordId] = nil
    if not ok then
        self.logger.error('AcePerms sync failed: ' .. tostring(a))
        return false, 'internal_error'
    end
    return a, b
end

function AcePerms:sync(src, context)
    local discordId = Util.discordIdOf(src)
    if not discordId then
        return false, 'no_discord'
    end
    local playerName = Util.safeName(self.rt.getPlayerName(src) or ('#' .. tostring(src)))

    local changed = false
    local ok, reason = self:withLock(discordId, function()
        self.api:ClearCache(discordId) -- always read fresh roles when syncing
        local result = self.api:rolesResult(src)
        if result.ok then
            local mappings, complete = self:resolveMappings()
            local desired = AcePerms.desiredGroups(result.roles, mappings)
            changed = self:apply(discordId, desired, complete and not result.partial, context, playerName)
            return true
        end
        if result.reason == 'not_member' then
            changed = self:apply(discordId, {}, true, context, playerName)
            return false, 'not_member'
        end
        self.logger.warn(
            ('(%s) could not read Discord roles for %s (%s); keeping their current groups'):format(
                context,
                playerName,
                tostring(result.reason)
            )
        )
        return false, result.reason
    end)

    -- The source is temporary while connecting; playerJoining syncs again.
    local background = context == 'autoRefresh'
    if context ~= 'playerConnecting' and (changed or (ok and not background)) then
        for _, eventName in ipairs(self.settings.afterSyncEvents) do
            self.rt.triggerEvent(eventName, src)
        end
    end
    if changed and background and self.settings.autoRefresh.notifyPlayer then
        self.rt.sendChat(src, self.t('PERMISSIONS_UPDATED'))
    end
    return ok, reason, changed
end

function AcePerms:refreshOnline(spacingMs)
    local changedCount = 0
    for _, player in ipairs(self.rt.getPlayers()) do
        local src = Util.playerSource(player)
        if src and self.rt.getPlayerName(src) then
            local _, _, changed = self:sync(src, 'autoRefresh')
            if changed then
                changedCount = changedCount + 1
            end
            self.rt.sleep(spacingMs)
        end
    end
    return changedCount
end

function AcePerms:isOnline(discordId, excludeSrc)
    for _, player in ipairs(self.rt.getPlayers()) do
        local id = Util.playerSource(player)
        if id and id ~= excludeSrc and Util.discordIdOf(id) == discordId then
            return true
        end
    end
    return false
end

-- Grants made while connecting can be swept during a long queue wait.
function AcePerms:onPlayerJoining(src)
    local discordId = Util.discordIdOf(src)
    if not discordId then
        return
    end
    local entry = self.tracked[discordId]
    if entry then
        entry.touchedAt = self.rt.clock()
    else
        self:sync(src, 'playerJoining')
    end
end

function AcePerms:onPlayerDropped(src)
    local discordId = Util.discordIdOf(src)
    if discordId and self.tracked[discordId] and not self:isOnline(discordId, Util.playerSource(src)) then
        self:revoke(discordId, 'playerDropped')
    end
end

function AcePerms:onlineDiscordIds()
    local online = {}
    for _, player in ipairs(self.rt.getPlayers()) do
        local discordId = Util.discordIdOf(player)
        if discordId then
            online[discordId] = true
        end
    end
    return online
end

function AcePerms:sweep(graceMs)
    local now = self.rt.clock()
    local online
    for discordId, entry in pairs(self.tracked) do
        if not self.busy[discordId] and now - entry.touchedAt >= graceMs then
            online = online or self:onlineDiscordIds()
            if not online[discordId] then
                self:revoke(discordId, 'sweep')
            end
        end
    end
    self.reminded:sweep()
    for discordId, untilMs in pairs(self.cooldowns) do
        if untilMs <= now then
            self.cooldowns[discordId] = nil
        end
    end
end

function AcePerms:revokeAll(context)
    for discordId in pairs(self.tracked) do
        self:revoke(discordId, context)
    end
end

function AcePerms:onRefreshCommand(src, args)
    local reply = function(message)
        if src == 0 then
            self.logger.info(message)
        else
            self.rt.sendChat(src, message)
        end
    end

    if src == 0 then
        local target = Util.playerSource(args[1])
        if not target or not self.rt.getPlayerName(target) then
            reply(('usage: %s <server id>'):format(self.settings.refresh.name))
            return
        end
        local ok, reason = self:sync(target, 'console')
        reply(
            ok and ('refreshed permissions for #%d'):format(target)
                or ('could not refresh #%d: %s'):format(target, tostring(reason))
        )
        return
    end

    local discordId = Util.discordIdOf(src)
    if not discordId then
        reply(self.t('REFRESH_NO_DISCORD'))
        return
    end
    local now = self.rt.clock()
    local untilMs = self.cooldowns[discordId]
    if untilMs and untilMs > now then
        reply(self.t('REFRESH_COOLDOWN', { SECONDS = math.ceil((untilMs - now) / 1000) }))
        return
    end
    self.cooldowns[discordId] = now + self.settings.refresh.cooldownMs

    local ok, reason = self:sync(src, 'refresh')
    if ok then
        reply(self.t('REFRESH_DONE'))
    elseif reason == 'not_member' then
        reply(self.t('REFRESH_NOT_MEMBER'))
    else
        self.cooldowns[discordId] = nil
        reply(self.t('REFRESH_UNAVAILABLE'))
    end
end

function AcePerms:onConnecting(src, deferrals)
    deferrals.update(self.t('CHECKING_ROLES'))
    local ok, reason = self:sync(src, 'playerConnecting')
    if ok or self.settings.notInGuild.action == 'allow' then
        deferrals.done()
        return
    end
    if reason ~= 'no_discord' and reason ~= 'not_member' then
        deferrals.done() -- Discord unavailable: let them in without groups
        return
    end

    local license = Util.findIdentifier(GetPlayerIdentifiers(src), 'license') or ('src:' .. tostring(src))
    if self.settings.notInGuild.remindOnce then
        local _, seen = self.reminded:get(license)
        if seen then
            deferrals.done()
            return
        end
        self.reminded:set(license, true, 12 * 3600)
    end

    local clicked = false
    local card = self.rt.json.encode(Cards.notInGuild(self.settings.notInGuild, reason, self.t))
    deferrals.presentCard(card, function(data)
        if type(data) == 'table' and data.submitId == Cards.PLAY_SUBMIT_ID then
            clicked = true
        end
    end)
    local deadline = self.rt.clock() + self.settings.notInGuild.cardTimeoutMs
    while not clicked and self.rt.clock() < deadline and self.rt.getPlayerName(src) do
        self.rt.sleep(250)
    end
    deferrals.done()
end

Shepherd.AcePerms = AcePerms
