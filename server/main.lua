local RESOURCE = GetCurrentResourceName()
local VERSION = GetResourceMetadata(RESOURCE, 'version', 0) or '0.0.0'
local REPOSITORY = GetResourceMetadata(RESOURCE, 'repository', 0) or ''

local Util, Http, Api, AcePerms, Cards = Shepherd.Util, Shepherd.Http, Shepherd.Api, Shepherd.AcePerms, Shepherd.Cards
local Version, LogWebhook, Locale, Health = Shepherd.Version, Shepherd.LogWebhook, Shepherd.Locale, Shepherd.Health

local settings, errors, warnings = Shepherd.ConfigCheck.normalize(Config)
local logger = Util.newLogger(RESOURCE, settings.debug)

for _, message in ipairs(warnings) do
    logger.warn('config: ' .. message)
end
for _, message in ipairs(errors) do
    logger.error('config: ' .. message)
end

local locale = Locale.new(settings.locale)
if not locale.known then
    logger.warn(
        ('Locale %q not found (available: %s); using English'):format(
            settings.locale,
            table.concat(Locale.available(), ', ')
        )
    )
end
local function t(key, vars)
    return locale:t(key, vars)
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
        onRolesChanged = function(change)
            local src
            for _, player in ipairs(GetPlayers()) do
                if Util.discordIdOf(player) == change.discordId then
                    src = Util.playerSource(player)
                    break
                end
            end
            logger.debug(('roles changed for %s: +%d -%d'):format(change.discordId, #change.added, #change.removed))
            TriggerEvent('shepherd-discord:rolesChanged', src, change)
        end,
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
exports('GetDiscordStatus', function()
    return http:status()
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
    local cardJson = json.encode(Cards.splash(settings.splash, t))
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

    local JOIN_LEAVE =
        { playerConnecting = true, playerJoining = true, playerDropped = true, sweep = true, resourceStop = true }
    local logChange
    local logUrl = GetConvar('shepherd_discord_log_webhook', '')
    if settings.ace.logWebhook.enabled then
        if LogWebhook.isValidUrl(logUrl) then
            logger.addSecret(logUrl)
            local hook = LogWebhook.new({
                url = logUrl,
                username = settings.ace.logWebhook.username,
                logger = logger,
                runtime = { send = PerformHttpRequest, json = json, sleep = Wait, createThread = CreateThread },
            })
            logChange = function(change)
                if settings.ace.logWebhook.includeJoinLeave or not JOIN_LEAVE[change.context] then
                    hook:post(change)
                end
            end
        else
            logger.warn(
                'AcePerms.LogWebhook.Enabled is true but the shepherd_discord_log_webhook convar is missing or not a Discord webhook URL'
            )
        end
    end

    local ace = AcePerms.new({
        settings = settings.ace,
        api = api,
        logger = logger,
        t = t,
        runtime = {
            executeCommand = ExecuteCommand,
            triggerEvent = TriggerEvent,
            sendChat = function(src, message)
                Util.notify(src, t('CHAT_AUTHOR'), message)
            end,
            clock = GetGameTimer,
            sleep = Wait,
            getPlayers = GetPlayers,
            getPlayerName = GetPlayerName,
            json = json,
            logChange = logChange,
        },
    })
    Shepherd.ace = ace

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

if configured then
    local timed = Shepherd.TimedRoles.new({
        api = api,
        logger = logger,
        runtime = {
            json = json,
            now = os.time,
            kvpGet = GetResourceKvpString,
            kvpSet = SetResourceKvp,
            onChanged = function(discordId)
                CreateThread(function()
                    for _, player in ipairs(GetPlayers()) do
                        if Util.discordIdOf(player) == discordId then
                            if Shepherd.ace then
                                Shepherd.ace:sync(Util.playerSource(player), 'timedRole')
                            else
                                api:rolesResult(player)
                            end
                        end
                    end
                end)
            end,
        },
    })
    Shepherd.RoleCommands.install({ settings = settings, api = api, timed = timed, logger = logger })
else
    for _, name in ipairs({ 'AddTempRole', 'RemoveTempRole', 'SetBanRole', 'ClearBanRole' }) do
        exports(name, function()
            return false, 'not_configured'
        end)
    end
    exports('GetTempRoles', function()
        return {}
    end)
end

local function onInfoCommand(args, reply)
    local target = Util.playerSource(args[1])
    if not target or not GetPlayerName(target) then
        reply(('usage: %s <server id>'):format(settings.info.name))
        return
    end
    local discordId = Util.discordIdOf(target)
    reply(('#%d %s | discord: %s'):format(target, Util.safeName(GetPlayerName(target)), discordId or 'not linked'))
    if not discordId then
        return
    end

    api:ClearCache(discordId)
    local result = api:rolesResult(target)
    if not result.ok then
        reply(
            ('roles: %s'):format(
                result.reason == 'not_member' and 'not in the Discord server'
                    or ('unavailable (' .. tostring(result.reason) .. ')')
            )
        )
    else
        local member = api:GetDiscordMember(target) or {}
        local names = {}
        for name, id in pairs(api:GetGuildRoleList() or {}) do
            names[id] = name
        end
        local roles = {}
        for _, id in ipairs(result.roles) do
            roles[#roles + 1] = names[id] or id
        end
        table.sort(roles)
        reply(
            ('user: %s | nickname: %s | joined: %s | boosting: %s'):format(
                Util.safeName(member.username or '?'),
                Util.safeName(member.nickname or '-'),
                tostring(member.joinedAt or '?'):sub(1, 10),
                member.boostingSince and tostring(member.boostingSince):sub(1, 10) or 'no'
            )
        )
        reply('roles: ' .. (#roles > 0 and table.concat(roles, ', ') or 'none'))
    end
    if Shepherd.ace then
        local groups = Shepherd.ace:groupsOf(discordId)
        reply('ACE groups: ' .. (#groups > 0 and table.concat(groups, ', ') or 'none'))
    else
        reply('ACE groups: sync is off')
    end
end

if configured and settings.info.enabled then
    RegisterCommand(settings.info.name, function(src, args)
        local reply, send = Util.replier(src, 'Discord')
        onInfoCommand(args, reply)
        send()
    end, true)
end

if configured then
    CreateThread(function()
        while true do
            Wait(30000)
            if not http:status().ok or GetGameTimer() - http.lastActivity >= 60000 then
                local wasUp = http:status().ok
                http:request('GET', 'users/@me', nil, nil, { quiet = true })
                local now = http:status()
                if wasUp and not now.ok then
                    logger.warn(('Discord is not answering (%s); checking again every 30 seconds'):format(now.reason))
                elseif not wasUp and now.ok then
                    logger.info('Discord is reachable again')
                end
            end
        end
    end)
end

if configured and settings.roleWatch.enabled and not (settings.ace.enabled and settings.ace.autoRefresh.enabled) then
    CreateThread(function()
        while true do
            Wait(settings.roleWatch.intervalMs)
            for _, player in ipairs(GetPlayers()) do
                local id = Util.playerSource(player)
                local discordId = id and Util.discordIdOf(id)
                if discordId then
                    api:ClearCache(discordId)
                    api:rolesResult(id)
                    Wait(1000)
                end
            end
        end
    end)
end

-- Read once at start; changing them needs a resource restart.
local RESTART_ONLY = {
    'splash',
    'ace.enabled',
    'ace.syncOnConnect',
    'ace.refresh.enabled',
    'ace.refresh.name',
    'ace.autoRefresh.enabled',
    'ace.autoRefresh.intervalMs',
    'ace.logWebhook.enabled',
    'info.enabled',
    'info.name',
    'command.enabled',
    'command.name',
    'roleWatch',
    'tempRoles.enabled',
    'tempRoles.command',
    'banRole.enabled',
}

local function settingAt(root, path)
    local value = root
    for part in path:gmatch('[^.]+') do
        if type(value) ~= 'table' then
            return nil
        end
        value = value[part]
    end
    return value
end

local function readConfig()
    local text = LoadResourceFile(RESOURCE, 'config.lua')
    if not text then
        return nil, 'config.lua could not be read'
    end
    local env = setmetatable({}, { __index = _G })
    local chunk, err = load(text, '@config.lua', 't', env)
    if not chunk then
        return nil, err
    end
    local ok, runErr = pcall(chunk)
    if not ok then
        return nil, runErr
    end
    return env.Config
end

local function reloadConfig()
    local raw, readErr = readConfig()
    if not raw then
        return false, { 'config.lua has an error, nothing changed: ' .. tostring(readErr) }
    end
    local fresh, freshErrors, freshWarnings = Shepherd.ConfigCheck.normalize(raw)
    if #freshErrors > 0 then
        local lines = { 'config.lua has errors, nothing changed:' }
        for _, message in ipairs(freshErrors) do
            lines[#lines + 1] = '  ' .. message
        end
        return false, lines
    end
    local restart = {}
    for _, path in ipairs(RESTART_ONLY) do
        if not Util.deepEqual(settingAt(settings, path), settingAt(fresh, path)) then
            restart[#restart + 1] = path
        end
    end
    Util.replaceInto(settings, fresh)
    logger.debugEnabled = settings.debug
    http.timeoutMs = settings.http.timeoutMs
    http.maxRetries = settings.http.maxRetries
    http.maxRateLimitWaitMs = settings.http.maxRateLimitWaitMs
    locale = Locale.new(settings.locale)

    local lines = { 'config.lua reloaded' }
    for _, message in ipairs(freshWarnings) do
        lines[#lines + 1] = 'warning: ' .. message
    end
    if not configured then
        lines[#lines + 1] = 'Discord features started disabled; restart the resource to turn them on'
    end
    if #restart > 0 then
        lines[#lines + 1] = 'these changes apply after a restart: ' .. table.concat(restart, ', ')
    end
    return true, lines
end

local function httpGet(url)
    local pending = promise.new()
    PerformHttpRequest(url, function(status)
        pending:resolve(tonumber(status) or 0)
    end, 'GET', '', {})
    SetTimeout(10000, function()
        pending:resolve(0)
    end)
    return Citizen.Await(pending)
end

local function runHealthCheck()
    local staffCommands = { settings.command.name }
    if settings.info.enabled then
        staffCommands[#staffCommands + 1] = settings.info.name
    end
    if settings.tempRoles.enabled then
        staffCommands[#staffCommands + 1] = settings.tempRoles.command
    end
    return Health.run({
        settings = settings,
        http = Http.new({
            token = token ~= '' and token or nil,
            userAgent = userAgent,
            timeoutMs = settings.http.timeoutMs,
            maxRetries = 0,
            maxRateLimitWaitMs = settings.http.maxRateLimitWaitMs,
            logger = logger,
            runtime = Http.fivemRuntime(),
        }),
        api = api,
        resource = RESOURCE,
        hasToken = token ~= '',
        localeKnown = locale.known,
        staffCommands = staffCommands,
        rt = {
            isAceAllowed = IsPrincipalAceAllowed,
            getConvar = GetConvar,
            httpGet = httpGet,
        },
        extraChecks = function()
            if GetResourceState('shepherd-queue') ~= 'started' then
                return { { level = 'ok', text = 'shepherd-queue: not running, skipped' } }
            end
            local ok, lines = pcall(function()
                return exports['shepherd-queue']:HealthCheck()
            end)
            if not ok or type(lines) ~= 'table' then
                return { { level = 'warn', text = 'shepherd-queue: health check failed: ' .. tostring(lines) } }
            end
            return lines
        end,
    })
end

local LEVEL_STYLE = { ok = '^2[ OK ]^7 ', warn = '^3[WARN]^7 ', fail = '^1[FAIL]^7 ' }

local function onAdminCommand(src, args, reply, send)
    local action = tostring(args[1] or ''):lower()
    if action == 'check' then
        reply('running health check...')
        send()
        local counts = { ok = 0, warn = 0, fail = 0 }
        for _, line in ipairs(runHealthCheck()) do
            counts[line.level] = (counts[line.level] or 0) + 1
            if src == 0 or line.level ~= 'ok' then
                reply((LEVEL_STYLE[line.level] or '') .. line.text)
            end
        end
        reply(('done: %d ok, %d warnings, %d failures'):format(counts.ok, counts.warn, counts.fail))
    elseif action == 'reload' then
        local _, lines = reloadConfig()
        for _, line in ipairs(lines) do
            reply('[shepherd-discord] ' .. line)
        end
        if GetResourceState('shepherd-queue') == 'started' then
            local ok, queueLines = pcall(function()
                return exports['shepherd-queue']:ReloadConfig()
            end)
            for _, line in ipairs(ok and type(queueLines) == 'table' and queueLines or { tostring(queueLines) }) do
                reply('[shepherd-queue] ' .. line)
            end
        end
    else
        reply(('usage: %s check | %s reload'):format(settings.command.name, settings.command.name))
    end
end

if settings.command.enabled then
    RegisterCommand(settings.command.name, function(src, args)
        local reply, send = Util.replier(src, 'Shepherd')
        onAdminCommand(src, args, reply, send)
        send()
    end, true)
end
