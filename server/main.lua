local RESOURCE = GetCurrentResourceName()
local VERSION = GetResourceMetadata(RESOURCE, 'version', 0) or '0.0.0'
local REPOSITORY = GetResourceMetadata(RESOURCE, 'repository', 0) or ''

local Util, Http, Api, AcePerms, Cards = Shepherd.Util, Shepherd.Http, Shepherd.Api, Shepherd.AcePerms, Shepherd.Cards
local Version = Shepherd.Version

local settings, errors, warnings = Shepherd.ConfigCheck.normalize(Config)
local logger = Util.newLogger(RESOURCE, settings.debug)

for _, message in ipairs(warnings) do
    logger.warn('config: ' .. message)
end
for _, message in ipairs(errors) do
    logger.error('config: ' .. message)
end

local token = GetConvar('shepherd_discord_token', '')
logger.addSecret(token)
if token == '' then
    errors[#errors + 1] = 'missing token'
    logger.error(
        'no bot token: add `set shepherd_discord_token "<token>"` to server.cfg (use `set`, not `setr`/`sets`)'
    )
end

local configured = #errors == 0
if not configured then
    logger.error('Discord features are disabled until the configuration errors above are fixed')
end

local userAgent = ('DiscordBot (%s, %s)'):format(REPOSITORY ~= '' and REPOSITORY or RESOURCE, VERSION)

if settings.updateCheck then
    Version.check({
        repository = REPOSITORY,
        current = VERSION,
        userAgent = userAgent,
        send = PerformHttpRequest,
        json = json,
        logger = logger,
    })
end

local http = Http.new({
    token = configured and token or nil,
    userAgent = userAgent,
    timeoutMs = settings.http.timeoutMs,
    maxRetries = settings.http.maxRetries,
    maxRateLimitWaitMs = settings.http.maxRateLimitWaitMs,
    logger = logger,
    runtime = Http.fivemRuntime(),
})

local api = Api.new({
    settings = settings,
    http = http,
    logger = logger,
    runtime = {
        newPromise = function()
            return promise.new()
        end,
        await = Citizen.Await,
        clock = GetGameTimer,
        json = json,
    },
})

local function export(name, fn)
    exports(name, function(...)
        if not configured then
            return nil
        end
        return fn(...)
    end)
end

export('GetDiscordRoles', function(src, guild)
    return api:GetDiscordRoles(src, guild)
end)
exports('GetDiscordRolesResult', function(src, guild)
    if not configured then
        return { ok = false, reason = 'not_configured' }
    end
    return api:rolesResult(src, guild)
end)
export('GetRoleIdFromRoleName', function(name, guild)
    return api:GetRoleIdFromRoleName(name, guild)
end)
export('FetchRoleID', function(role, guild)
    return api:FetchRoleID(role, guild)
end)
export('CheckEqual', function(role1, role2, guild)
    return api:CheckEqual(role1, role2, guild)
end)
exports('HasRole', function(src, roles, guild)
    return configured and api:HasRole(src, roles, guild) or false
end)
export('GetDiscordMember', function(src, guild)
    return api:GetDiscordMember(src, guild)
end)
export('GetDiscordAvatar', function(src)
    return api:GetDiscordAvatar(src)
end)
export('GetDiscordName', function(src)
    return api:GetDiscordName(src)
end)
export('GetDiscordNickname', function(src, guild)
    return api:GetDiscordNickname(src, guild)
end)
export('GetGuildIcon', function(guild)
    return api:GetGuildIcon(guild)
end)
export('GetGuildSplash', function(guild)
    return api:GetGuildSplash(guild)
end)
export('GetGuildName', function(guild)
    return api:GetGuildName(guild)
end)
export('GetGuildDescription', function(guild)
    return api:GetGuildDescription(guild)
end)
export('GetGuildMemberCount', function(guild)
    return api:GetGuildMemberCount(guild)
end)
export('GetGuildOnlineMemberCount', function(guild)
    return api:GetGuildOnlineMemberCount(guild)
end)
export('GetGuildRoleList', function(guild)
    return api:GetGuildRoleList(guild)
end)
export('SetNickname', function(src, nickname, reason, guild)
    return api:SetNickname(src, nickname, reason, guild)
end)
export('SetRoles', function(src, roles, reason, guild)
    return api:SetRoles(src, roles, reason, guild)
end)
export('AddRole', function(src, role, reason, guild)
    return api:AddRole(src, role, reason, guild)
end)
export('RemoveRole', function(src, role, reason, guild)
    return api:RemoveRole(src, role, reason, guild)
end)
export('ChangeDiscordVoice', function(src, channel, reason, guild)
    return api:ChangeDiscordVoice(src, channel, reason, guild)
end)
export('ClearCache', function(discordId)
    return api:ClearCache(discordId)
end)
export('ResetCaches', function()
    return api:ResetCaches()
end)

if configured then
    CreateThread(function()
        for _, guildId in ipairs(settings.guildIds) do
            local name = api:GetGuildName(guildId)
            if name then
                logger.info(('connected to guild %s (%s)'):format(name, guildId))
            else
                logger.error(
                    ('could not read guild %s: check GuildId/Guilds and that the bot was invited to that server'):format(
                        guildId
                    )
                )
            end
        end
    end)

    CreateThread(function()
        while true do
            Wait(60000)
            api:sweepCaches()
        end
    end)
end

if settings.splash.enabled then
    local cardJson = json.encode(Cards.splash(settings.splash))
    AddEventHandler('playerConnecting', function(_, _, deferrals)
        local src = source
        deferrals.defer()
        Wait(0)
        deferrals.presentCard(cardJson, function() end)
        local deadline = GetGameTimer() + settings.splash.seconds * 1000
        while GetGameTimer() < deadline and GetPlayerName(src) do
            Wait(500)
        end
        deferrals.done()
    end)
end

if configured and settings.ace.enabled then
    local CONNECT_GRACE_MS = 10 * 60 * 1000 -- covers time spent in the queue

    local ace = AcePerms.new({
        settings = settings.ace,
        api = api,
        logger = logger,
        runtime = {
            executeCommand = ExecuteCommand,
            triggerEvent = TriggerEvent,
            sendChat = function(src, message)
                TriggerClientEvent('chat:addMessage', src, { args = { 'Permissions', message } })
            end,
            clock = GetGameTimer,
            sleep = Wait,
            getPlayers = GetPlayers,
            getPlayerName = GetPlayerName,
            json = json,
        },
    })

    if settings.ace.syncOnConnect then
        AddEventHandler('playerConnecting', function(_, _, deferrals)
            local src = source
            deferrals.defer()
            Wait(0)
            ace:onConnecting(src, deferrals)
        end)
    end

    AddEventHandler('playerJoining', function()
        ace:onPlayerJoining(source)
    end)

    AddEventHandler('playerDropped', function()
        ace:onPlayerDropped(source)
    end)

    if settings.ace.refresh.enabled then
        RegisterCommand(settings.ace.refresh.name, function(src, args)
            ace:onRefreshCommand(src, args)
        end, false)
    end

    -- Grants are revoked on stop, so resync anyone already online.
    CreateThread(function()
        for _, player in ipairs(GetPlayers()) do
            ace:sync(player, 'resourceStart')
            Wait(250)
        end
    end)

    CreateThread(function()
        while true do
            Wait(60000)
            ace:sweep(CONNECT_GRACE_MS)
        end
    end)

    if settings.ace.autoRefresh.enabled then
        CreateThread(function()
            local interval = settings.ace.autoRefresh.intervalMs
            while true do
                Wait(interval)
                local started = GetGameTimer()
                local changed = ace:refreshOnline(1000)
                logger.debug(
                    ('auto refresh checked online players in %d ms; %d changed'):format(
                        GetGameTimer() - started,
                        changed
                    )
                )
            end
        end)
    end

    exports('RefreshPermissions', function(src)
        local id = Util.playerSource(src)
        if not id or not GetPlayerName(id) then
            return false
        end
        return (ace:sync(id, 'export'))
    end)

    AddEventHandler('onResourceStop', function(resource)
        if resource == RESOURCE then
            ace:revokeAll('resourceStop')
        end
    end)
end

if not (configured and settings.ace.enabled) then
    exports('RefreshPermissions', function()
        return false
    end)
end
