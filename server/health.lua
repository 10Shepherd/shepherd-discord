Shepherd = Shepherd or {}

local Util = Shepherd.Util

local Health = {}

local PERMISSION = {
    ADMINISTRATOR = 1 << 3,
    MOVE_MEMBERS = 1 << 24,
    MANAGE_NICKNAMES = 1 << 27,
    MANAGE_ROLES = 1 << 28,
}

function Health.newReport()
    local report = { lines = {} }
    function report.add(level, text)
        report.lines[#report.lines + 1] = { level = level, text = text }
    end
    return report
end

function Health.memberStanding(roles, memberRoleIds, guildId)
    local byId = {}
    for _, role in ipairs(roles) do
        byId[tostring(role.id)] = role
    end
    local bits = math.tointeger(tonumber(byId[guildId] and byId[guildId].permissions or 0)) or 0
    local top = { position = -1, name = '@everyone' }
    for _, id in ipairs(memberRoleIds) do
        local role = byId[tostring(id)]
        if role then
            bits = bits | (math.tointeger(tonumber(role.permissions or 0)) or 0)
            local position = tonumber(role.position) or 0
            if position > top.position then
                top = { position = position, name = tostring(role.name) }
            end
        end
    end
    return bits, top
end

function Health.has(bits, name)
    return bits & PERMISSION.ADMINISTRATOR ~= 0 or bits & PERMISSION[name] ~= 0
end

local function checkGuild(ctx, report, guildId, label, botId)
    local guild = ctx.http:request('GET', ('guilds/%s'):format(guildId))
    if not guild.ok then
        report.add(
            'fail',
            ('%s %s: the bot cannot read this server (%s). Invite the bot, or fix the ID.'):format(
                label,
                guildId,
                guild.reason
            )
        )
        return
    end
    report.add('ok', ('%s: %s (%s)'):format(label, tostring(guild.data.name), guildId))

    local roles = ctx.http:request('GET', ('guilds/%s/roles'):format(guildId))
    local member = botId and ctx.http:request('GET', ('guilds/%s/members/%s'):format(guildId, botId))
    if not roles.ok or not member or not member.ok then
        report.add('warn', ("%s: could not read the bot's roles to check permissions"):format(label))
        return
    end
    local bits, top = Health.memberStanding(roles.data, member.data.roles or {}, guildId)
    report.add('ok', ("%s: bot's highest role is %s (position %d)"):format(label, top.name, top.position))
    for _, need in ipairs({
        { 'MANAGE_ROLES', 'AddRole, RemoveRole and SetRoles' },
        { 'MANAGE_NICKNAMES', 'SetNickname' },
        { 'MOVE_MEMBERS', 'ChangeDiscordVoice' },
    }) do
        if not Health.has(bits, need[1]) then
            report.add('warn', ('%s: bot lacks %s, so %s will fail'):format(label, need[1], need[2]))
        end
    end
    local above = {}
    for _, role in ipairs(roles.data) do
        if (tonumber(role.position) or 0) >= top.position and tostring(role.id) ~= guildId and not role.managed then
            above[#above + 1] = tostring(role.name)
        end
    end
    table.sort(above)
    if #above > 0 then
        report.add(
            'warn',
            ("%s: roles at or above the bot can't be given or removed by it: %s"):format(
                label,
                table.concat(above, ', ', 1, math.min(#above, 10)) .. (#above > 10 and ', ...' or '')
            )
        )
    end
end

function Health.checkWebhook(ctx, report, label, convar)
    local url = ctx.rt.getConvar(convar, '')
    if url == '' then
        report.add('fail', ('%s: enabled, but `set %s "..."` is missing from server.cfg'):format(label, convar))
        return
    end
    if
        not (
            url:match('^https://discord%.com/api/webhooks/%d+/[%w_%-]+$')
            or url:match('^https://discordapp%.com/api/webhooks/%d+/[%w_%-]+$')
        )
    then
        report.add('fail', ('%s: %s is not a Discord webhook URL'):format(label, convar))
        return
    end
    local status = ctx.rt.httpGet(url)
    if status == 200 then
        report.add('ok', ('%s: webhook works'):format(label))
    elseif status == 401 or status == 404 then
        report.add(
            'fail',
            ('%s: Discord rejected the webhook (HTTP %d); it was deleted or the URL is wrong'):format(label, status)
        )
    else
        report.add('warn', ('%s: could not verify the webhook (HTTP %s)'):format(label, tostring(status)))
    end
end

function Health.run(ctx)
    local report = Health.newReport()
    local settings, rt = ctx.settings, ctx.rt

    if not ctx.hasToken then
        report.add('fail', 'bot token: missing. Add `set shepherd_discord_token "..."` to server.cfg')
    end
    local botId
    if ctx.hasToken then
        local me = ctx.http:request('GET', 'users/@me')
        if me.ok then
            botId = Util.snowflake(me.data.id)
            report.add('ok', ('bot token: valid, logged in as %s'):format(tostring(me.data.username)))
        elseif me.reason == 'unauthorized' then
            report.add(
                'fail',
                'bot token: Discord rejected it. Reset the token on the Developer Portal and update server.cfg'
            )
        else
            report.add('fail', ('bot token: could not reach Discord (%s)'):format(tostring(me.reason)))
        end
    end

    if #settings.guildIds == 0 then
        report.add('fail', 'guild: GuildId is not set in config.lua')
    end
    if botId then
        for _, guildId in ipairs(settings.guildIds) do
            checkGuild(ctx, report, guildId, guildId == settings.guildId and 'guild' or 'extra guild', botId)
        end
    end

    if settings.ace.enabled then
        local principal = 'resource.' .. ctx.resource
        for _, command in ipairs({ 'add_principal', 'remove_principal' }) do
            if rt.isAceAllowed(principal, 'command.' .. command) then
                report.add('ok', ('ACE: %s may run %s'):format(principal, command))
            else
                report.add('fail', ('ACE: add `add_ace %s command.%s allow` to server.cfg'):format(principal, command))
            end
        end
        if botId then
            for _, mapping in ipairs(settings.ace.mappings) do
                if not ctx.api:FetchRoleID(mapping.role) then
                    report.add('warn', ('ACE mapping: role %q was not found in the guild'):format(mapping.role))
                end
            end
        end
        if #settings.ace.mappings == 0 then
            report.add('warn', 'ACE: enabled, but AcePerms.Mappings is empty')
        end
        if settings.ace.logWebhook.enabled then
            Health.checkWebhook(ctx, report, 'permission log', 'shepherd_discord_log_webhook')
        end
    end

    if botId then
        local roles = settings.tempRoles.enabled and Util.copyArray(settings.tempRoles.roles) or {}
        if settings.banRole.enabled then
            roles[#roles + 1] = settings.banRole.role
            if settings.banRole.temporaryRole ~= '' then
                roles[#roles + 1] = settings.banRole.temporaryRole
            end
        end
        for _, role in ipairs(roles) do
            if not ctx.api:FetchRoleID(role) then
                report.add('warn', ('TempRoles/BanRole: role %q was not found in the guild'):format(role))
            end
        end
    end

    for _, command in ipairs(ctx.staffCommands) do
        if not rt.isAceAllowed('group.admin', 'command.' .. command) then
            report.add(
                'warn',
                ('ACE: group.admin cannot use `%s` (add_ace group.admin command.%s allow)'):format(command, command)
            )
        end
    end

    if not ctx.localeKnown then
        report.add('warn', ('locale %q not found; using English'):format(settings.locale))
    end

    for _, line in ipairs(ctx.extraChecks()) do
        report.add(line.level, line.text)
    end
    return report.lines
end

Shepherd.Health = Health
