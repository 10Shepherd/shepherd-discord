Shepherd = Shepherd or {}

local Util = Shepherd.Util
local ConfigCheck = {}

-- These end up in console commands, so keep the charset strict.
local GROUP_PATTERN = '^[A-Za-z0-9_.%-]+$'

local function number(value, default, min, max)
    local n = tonumber(value)
    if n == nil then
        return default
    end
    if min and n < min then
        n = min
    end
    if max and n > max then
        n = max
    end
    return n
end

local function bool(value, default)
    if value == nil then
        return default
    end
    return value == true
end

local function str(value, default)
    if type(value) == 'string' then
        return value
    end
    return default
end

local function stringList(value)
    local out = {}
    if type(value) == 'table' then
        for _, item in ipairs(value) do
            if type(item) == 'string' and item ~= '' then
                out[#out + 1] = item
            end
        end
    end
    return out
end

local function normalizeMappings(raw, errors)
    local mappings = {}
    if raw == nil then
        return mappings
    end
    if type(raw) ~= 'table' then
        errors[#errors + 1] = 'AcePerms.Mappings must be a list'
        return mappings
    end
    for index, entry in ipairs(raw) do
        local role, group
        if type(entry) == 'table' then
            role = entry.role or entry[1]
            group = entry.group or entry[2]
        end
        local roleRef = Util.snowflake(role) or (type(role) == 'string' and role ~= '' and role) or nil
        if not roleRef then
            errors[#errors + 1] = ('AcePerms.Mappings[%d]: role must be a role ID string, alias or role name'):format(
                index
            )
        elseif type(group) ~= 'string' or not group:match(GROUP_PATTERN) then
            errors[#errors + 1] = ('AcePerms.Mappings[%d]: group %q contains characters outside [A-Za-z0-9_.-]'):format(
                index,
                tostring(group)
            )
        else
            mappings[#mappings + 1] = { role = roleRef, group = group }
        end
    end
    return mappings
end

ConfigCheck.RENAMED = {
    Guild_ID = 'use GuildId',
    RoleList = 'use RoleAliases',
    DebugScript = 'use Debug',
    CacheDiscordRoles = 'use Cache.MemberSeconds (0 disables caching)',
    CacheDiscordRolesTime = 'use Cache.MemberSeconds',
    roleList = 'use AcePerms.Mappings',
    Allow_Refresh_Command = 'use AcePerms.RefreshCommand.Enabled',
    Refresh_Throttle = 'use AcePerms.RefreshCommand.CooldownSeconds',
    Print_Perm_Grants_And_Removals = 'use AcePerms.LogChanges',
}

function ConfigCheck.normalize(raw)
    local errors, warnings = {}, {}
    raw = type(raw) == 'table' and raw or {}

    local settings = {
        debug = bool(raw.Debug, false),
        updateCheck = bool(raw.UpdateCheck, true),
        locale = type(raw.Locale) == 'string' and raw.Locale ~= '' and raw.Locale or 'en',
        multiguild = bool(raw.Multiguild, false),
        guilds = {},
        guildIds = {}, -- primary first
        roleAliases = {},
    }

    settings.guildId = Util.snowflake(raw.GuildId)
    if not settings.guildId then
        errors[#errors + 1] = 'GuildId must be set to your Discord server ID (a numeric string)'
    else
        settings.guildIds[1] = settings.guildId
    end

    local seen = { [settings.guildId or ''] = true }
    if type(raw.Guilds) == 'table' then
        for _, name in ipairs(Util.sortedKeys(raw.Guilds)) do
            local id = Util.snowflake(raw.Guilds[name])
            if type(name) ~= 'string' then
                warnings[#warnings + 1] = 'Guilds keys must be names; ignoring a non-string key'
            elseif not id then
                warnings[#warnings + 1] = ('Guilds.%s is not a valid guild ID; ignoring it'):format(name)
            else
                settings.guilds[name] = id
                if not seen[id] then
                    seen[id] = true
                    settings.guildIds[#settings.guildIds + 1] = id
                end
            end
        end
    end

    if type(raw.RoleAliases) == 'table' then
        for name, id in pairs(raw.RoleAliases) do
            local roleId = Util.snowflake(id)
            if type(name) == 'string' and roleId then
                settings.roleAliases[name] = roleId
            else
                warnings[#warnings + 1] = ('RoleAliases.%s must map a name to a role ID string; ignoring it'):format(
                    tostring(name)
                )
            end
        end
    end

    local cache = type(raw.Cache) == 'table' and raw.Cache or {}
    settings.cache = {
        member = number(cache.MemberSeconds, 60, 0, 86400),
        user = number(cache.UserSeconds, 300, 0, 86400),
        guild = number(cache.GuildSeconds, 60, 0, 86400),
        roleList = number(cache.RoleListSeconds, 300, 0, 86400),
    }

    local http = type(raw.Http) == 'table' and raw.Http or {}
    settings.http = {
        timeoutMs = number(http.TimeoutSeconds, 10, 1, 60) * 1000,
        maxRetries = math.floor(number(http.MaxRetries, 2, 0, 5)),
        maxRateLimitWaitMs = number(http.MaxRateLimitWaitSeconds, 10, 0, 120) * 1000,
    }

    local splash = type(raw.Splash) == 'table' and raw.Splash or {}
    settings.splash = {
        enabled = bool(splash.Enabled, false),
        seconds = number(splash.Seconds, 10, 1, 12),
        headerImage = str(splash.HeaderImage, ''),
        title = str(splash.Title, 'Welcome'),
        heading = str(splash.Heading, ''),
        subheading = str(splash.Subheading, ''),
        discordLink = str(splash.DiscordLink, ''),
        websiteLink = str(splash.WebsiteLink, ''),
    }

    local ace = type(raw.AcePerms) == 'table' and raw.AcePerms or {}
    local refresh = type(ace.RefreshCommand) == 'table' and ace.RefreshCommand or {}
    local autoRefresh = type(ace.AutoRefresh) == 'table' and ace.AutoRefresh or {}
    local notInGuild = type(ace.NotInGuild) == 'table' and ace.NotInGuild or {}
    local logWebhook = type(ace.LogWebhook) == 'table' and ace.LogWebhook or {}
    local info = type(raw.InfoCommand) == 'table' and raw.InfoCommand or {}
    settings.ace = {
        enabled = bool(ace.Enabled, false),
        mappings = normalizeMappings(ace.Mappings, errors),
        logChanges = bool(ace.LogChanges, true),
        syncOnConnect = bool(ace.SyncOnConnect, true),
        refresh = {
            enabled = bool(refresh.Enabled, true),
            name = str(refresh.Name, 'refreshPerms'),
            cooldownMs = number(refresh.CooldownSeconds, 600, 0, 86400) * 1000,
        },
        autoRefresh = {
            enabled = bool(autoRefresh.Enabled, true),
            intervalMs = number(autoRefresh.IntervalSeconds, 300, 60, 86400) * 1000,
            notifyPlayer = bool(autoRefresh.NotifyPlayer, true),
        },
        afterSyncEvents = stringList(ace.AfterSyncEvents),
        logWebhook = {
            enabled = bool(logWebhook.Enabled, false),
            username = str(logWebhook.Username, 'Permissions'),
            includeJoinLeave = bool(logWebhook.IncludeJoinLeave, false),
        },
        notInGuild = {
            action = notInGuild.Action == 'allow' and 'allow' or 'card',
            remindOnce = bool(notInGuild.RemindOncePerSession, true),
            cardTimeoutMs = number(notInGuild.CardTimeoutSeconds, 300, 10, 3600) * 1000,
            serverName = str(notInGuild.ServerName, 'our server'),
            discordLink = str(notInGuild.DiscordLink, ''),
            websiteLink = str(notInGuild.WebsiteLink, ''),
        },
    }
    local adminCommand = type(raw.AdminCommand) == 'table' and raw.AdminCommand or {}
    local roleWatch = type(raw.RoleWatch) == 'table' and raw.RoleWatch or {}
    settings.command = {
        enabled = bool(adminCommand.Enabled, true),
        name = str(adminCommand.Name, 'shepherd'),
    }
    if not settings.command.name:match('^[A-Za-z0-9_%-]+$') then
        errors[#errors + 1] = 'AdminCommand.Name may only contain letters, digits, _ and -'
    end
    settings.roleWatch = {
        enabled = bool(roleWatch.Enabled, false),
        intervalMs = number(roleWatch.IntervalSeconds, 300, 60, 86400) * 1000,
    }
    local tempRoles = type(raw.TempRoles) == 'table' and raw.TempRoles or {}
    local banRole = type(raw.BanRole) == 'table' and raw.BanRole or {}
    settings.tempRoles = {
        enabled = bool(tempRoles.Enabled, true),
        command = str(tempRoles.Command, 'temprole'),
        maxDays = number(tempRoles.MaxDays, 365, 1, 3650),
        roles = stringList(tempRoles.Roles),
    }
    if not settings.tempRoles.command:match('^[A-Za-z0-9_%-]+$') then
        errors[#errors + 1] = 'TempRoles.Command may only contain letters, digits, _ and -'
    end
    settings.banRole = {
        enabled = bool(banRole.Enabled, false),
        role = str(banRole.Role, ''),
        temporaryRole = str(banRole.TemporaryRole, ''),
    }
    if settings.banRole.temporaryRole == settings.banRole.role then
        settings.banRole.temporaryRole = ''
    end
    if settings.banRole.enabled and settings.banRole.role == '' then
        settings.banRole.enabled = false
        warnings[#warnings + 1] = 'BanRole is enabled but BanRole.Role is not set, so it stays off'
    end
    settings.info = {
        enabled = bool(info.Enabled, true),
        name = str(info.Name, 'discordinfo'),
    }
    if not settings.info.name:match('^[A-Za-z0-9_%-]+$') then
        errors[#errors + 1] = 'InfoCommand.Name may only contain letters, digits, _ and -'
    end
    if not settings.ace.refresh.name:match('^[A-Za-z0-9_%-]+$') then
        errors[#errors + 1] = 'AcePerms.RefreshCommand.Name may only contain letters, digits, _ and -'
    end
    if notInGuild.Action ~= nil and notInGuild.Action ~= 'card' and notInGuild.Action ~= 'allow' then
        warnings[#warnings + 1] = "AcePerms.NotInGuild.Action must be 'card' or 'allow'; using 'card'"
    end
    if settings.ace.enabled and #settings.ace.mappings == 0 then
        warnings[#warnings + 1] = 'AcePerms is enabled but has no valid Mappings'
    end

    if raw.Bot_Token ~= nil or raw.BotToken ~= nil then
        warnings[#warnings + 1] = 'A bot token in config.lua is ignored. Set it with '
            .. '`set shepherd_discord_token "..."` in server.cfg and remove it from config.lua'
    end
    for oldKey, advice in pairs(ConfigCheck.RENAMED) do
        if raw[oldKey] ~= nil then
            warnings[#warnings + 1] = ('%s is no longer read: %s'):format(oldKey, advice)
        end
    end

    return settings, errors, warnings
end

ConfigCheck.GROUP_PATTERN = GROUP_PATTERN
Shepherd.ConfigCheck = ConfigCheck
