Shepherd = Shepherd or {}

local Util = Shepherd.Util

local RoleCommands = {}

local UNITS = { m = 60, h = 3600, d = 86400, w = 604800 }

-- '30m', '12h', '7d', '2w' -> seconds, or nil
function RoleCommands.parseDuration(text)
    local amount, unit = tostring(text or ''):lower():match('^(%d+)([mhdw])$')
    amount = tonumber(amount)
    return amount and amount > 0 and amount * UNITS[unit] or nil
end

local REASONS = {
    has_role = 'they already have that role, so it would not be safe to remove it later',
    not_member = 'they are not in the Discord server',
    forbidden = 'the bot may not manage that role: check Manage Roles and that its own role is higher',
    busy = 'another change for this role is still running, try again',
    not_found = 'they have no temporary role like that',
    unknown_role = 'Discord has no role with that name or ID',
}

local function left(seconds)
    if seconds >= 172800 then
        return ('%d days'):format(seconds // 86400)
    elseif seconds >= 7200 then
        return ('%d hours'):format(seconds // 3600)
    end
    return ('%d minutes'):format(math.max(1, seconds // 60))
end

local function targetId(target)
    return Util.snowflake(target) or Util.discordIdOf(target)
end

function RoleCommands.install(ctx)
    local settings, api, timed, logger = ctx.settings, ctx.api, ctx.timed, ctx.logger

    local function add(target, role, seconds, by, reason, guild)
        local discordId = targetId(target)
        if not discordId then
            return false, 'no_discord'
        end
        seconds = tonumber(seconds)
        if not seconds or seconds < 60 or seconds > settings.tempRoles.maxDays * 86400 then
            return false, 'bad_duration'
        end
        local guildId, guildErr = api:resolveGuild(guild)
        if not guildId then
            return false, guildErr
        end
        local roleId = api:FetchRoleID(role, guild)
        if not roleId then
            return false, 'unknown_role'
        end
        reason = Util.truncate((tostring(reason or ''):gsub('%c', ' ')), 200)
        local ok, result = timed:addTemp(
            discordId,
            guildId,
            roleId,
            Util.safeName(role),
            seconds,
            by,
            ('Temporary role by %s%s'):format(by, reason ~= '' and ': ' .. reason or '')
        )
        if ok then
            logger.info(('%s gave discord:%s the role %s for %s'):format(by, discordId, Util.safeName(role), left(seconds)))
        end
        return ok, result
    end

    local function remove(target, role, by, guild)
        local discordId = targetId(target)
        local guildId = discordId and api:resolveGuild(guild)
        local roleId = guildId and api:FetchRoleID(role, guild)
        if not roleId then
            return false, discordId and 'unknown_role' or 'no_discord'
        end
        return timed:removeTemp(discordId, guildId, roleId, by)
    end

    -- Only the listed roles, so the command can't hand out admin.
    local function mayUse(src, role)
        if src == 0 then
            return true
        end
        local roleId = api:FetchRoleID(role)
        for _, ref in ipairs(settings.tempRoles.roles) do
            if roleId and api:FetchRoleID(ref) == roleId then
                return true
            end
        end
        return false
    end

    local function onCommand(src, args, reply)
        local name = settings.tempRoles.command
        local by = src == 0 and 'console' or Util.safeName(GetPlayerName(src) or src)
        local action = tostring(args[1] or ''):lower()

        if action == 'list' then
            local list = timed:listTemp()
            reply(('%d temporary roles'):format(#list))
            for _, entry in ipairs(list) do
                reply(
                    ('discord:%s  %s  %s left  by %s'):format(
                        entry.discordId,
                        entry.role,
                        left(entry.expires - os.time()),
                        tostring(entry.by)
                    )
                )
            end
            return
        end

        local role = args[3]
        if (action ~= 'add' and action ~= 'remove') or not role then
            reply(('usage: %s add <server id | discord id> <role> <30m | 12h | 7d | 2w> [reason]'):format(name))
            reply(('       %s remove <server id | discord id> <role> | list'):format(name))
            return
        end
        if not targetId(args[2]) then
            reply('no Discord account found; use the server ID of an online player or a Discord ID')
            return
        end
        if not mayUse(src, role) then
            reply('that role is not in TempRoles.Roles in config.lua')
            return
        end

        local ok, result
        if action == 'add' then
            local seconds = RoleCommands.parseDuration(args[4])
            if not seconds or seconds > settings.tempRoles.maxDays * 86400 then
                reply(('the time must be like 30m, 12h, 7d or 2w, at most %d days'):format(settings.tempRoles.maxDays))
                return
            end
            ok, result = add(args[2], role, seconds, by, table.concat(args, ' ', 5))
        else
            ok, result = remove(args[2], role, by)
        end
        if ok then
            reply(
                action == 'add' and ('%s given; it is removed in %s'):format(role, left(result - os.time()))
                    or ('%s removed'):format(role)
            )
        else
            reply('nothing changed: ' .. (REASONS[result] or ('Discord could not do it (%s)'):format(tostring(result))))
        end
    end

    if settings.tempRoles.enabled then
        RegisterCommand(settings.tempRoles.command, function(src, args)
            local reply, send = Util.replier(src, 'Discord')
            onCommand(src, args, reply)
            send()
        end, true)
    end

    local function caller()
        return GetInvokingResource() or 'export'
    end

    exports('AddTempRole', function(target, role, hours, reason, guild)
        if not settings.tempRoles.enabled then
            return false, 'disabled'
        end
        return add(target, role, (tonumber(hours) or 0) * 3600, caller(), reason, guild)
    end)
    exports('RemoveTempRole', function(target, role, guild)
        return remove(target, role, caller(), guild)
    end)
    exports('GetTempRoles', function(target)
        if target == nil then
            return timed:listTemp()
        end
        local discordId = targetId(target)
        return discordId and timed:listTemp(discordId) or {}
    end)

    local function ban(discordId, banId, expires, reason)
        expires = tonumber(expires)
        local ownRole = expires ~= nil and settings.banRole.temporaryRole ~= ''
        timed:addBan(
            discordId,
            settings.guildId,
            ownRole and settings.banRole.temporaryRole or settings.banRole.role,
            banId,
            expires and math.floor(expires) or nil,
            Util.truncate(('Banned in game: %s'):format((tostring(reason or ''):gsub('%c', ' '))), 300),
            ownRole
        )
        CreateThread(function()
            timed:tick()
        end)
    end

    local function unban(discordId, banId)
        local known = timed:endBan(discordId, settings.guildId, banId)
        if known then
            CreateThread(function()
                timed:tick()
            end)
        end
        return known
    end

    local function discordIds(identifiers)
        local out = {}
        for _, identifier in ipairs(type(identifiers) == 'table' and identifiers or {}) do
            out[#out + 1] = Util.snowflake(tostring(identifier):match('^discord:(%d+)$'))
        end
        return out
    end

    if settings.banRole.enabled then
        -- Local txAdmin events. Clients can't send them.
        AddEventHandler('txAdmin:events:playerBanned', function(data)
            if type(data) ~= 'table' or not data.actionId then
                return
            end
            local ids = discordIds(data.targetIds)
            if #ids == 0 then
                logger.info(('ban %s has no Discord account, so no ban role was given'):format(tostring(data.actionId)))
            end
            for _, discordId in ipairs(ids) do
                ban(discordId, data.actionId, data.expiration, data.reason)
            end
        end)
    end

    -- Also while the ban role is off, so earlier bans are still undone.
    AddEventHandler('txAdmin:events:actionRevoked', function(data)
        if type(data) ~= 'table' or data.actionType ~= 'ban' then
            return
        end
        for _, discordId in ipairs(discordIds(data.playerIds)) do
            if not unban(discordId, data.actionId) and settings.banRole.enabled then
                logger.info(
                    ('ban %s was revoked, but its role was not given by this resource; remove it by hand if needed'):format(
                        tostring(data.actionId)
                    )
                )
            end
        end
    end)

    -- expires: unix time, or nil for permanent.
    exports('SetBanRole', function(target, banId, expires, reason)
        local discordId = targetId(target)
        if not settings.banRole.enabled or not discordId or banId == nil then
            return false
        end
        ban(discordId, banId, expires, reason)
        return true
    end)
    exports('ClearBanRole', function(target, banId)
        local discordId = targetId(target)
        return discordId ~= nil and banId ~= nil and unban(discordId, banId)
    end)

    CreateThread(function()
        Wait(5000)
        while true do
            timed:tick()
            Wait(15000)
        end
    end)
end

Shepherd.RoleCommands = RoleCommands
