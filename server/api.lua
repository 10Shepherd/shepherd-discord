Shepherd = Shepherd or {}

local Util = Shepherd.Util
local Cache = Shepherd.Cache

local Api = {}
Api.__index = Api

local CDN = 'https://cdn.discordapp.com/'

-- Outages are never cached.
local CACHEABLE_ERRORS = { not_member = true, not_found = true }
local UNKNOWN_MEMBER = 10007

function Api.new(opts)
    local clock = opts.runtime.clock
    return setmetatable({
        settings = opts.settings,
        http = opts.http,
        logger = opts.logger,
        rt = opts.runtime,
        caches = {
            member = Cache.new(clock),
            user = Cache.new(clock),
            guild = Cache.new(clock),
            roleList = Cache.new(clock),
        },
        inflight = {},
        knownRoles = {}, -- guildId:discordId -> { roles = set, seenAt }
    }, Api)
end

function Api:singleFlight(key, fetch)
    local waiters = self.inflight[key]
    if waiters then
        local pending = self.rt.newPromise()
        waiters[#waiters + 1] = pending
        local shared = self.rt.await(pending)
        return shared[1], shared[2]
    end

    waiters = {}
    self.inflight[key] = waiters
    local ok, value, err = pcall(fetch)
    self.inflight[key] = nil
    if not ok then
        self.logger.error(('internal error while fetching %s: %s'):format(key, tostring(value)))
        value, err = nil, 'internal_error'
    end
    for i = 1, #waiters do
        waiters[i]:resolve({ value, err })
    end
    return value, err
end

function Api:cached(cacheName, ttlSeconds, key, fetch)
    local cache = self.caches[cacheName]
    local entry, hit = cache:get(key)
    if hit then
        return entry.value, entry.err
    end
    return self:singleFlight(cacheName .. ':' .. key, function()
        local value, err = fetch()
        if err == nil or CACHEABLE_ERRORS[err] then
            cache:set(key, { value = value, err = err }, ttlSeconds)
        end
        return value, err
    end)
end

function Api:resolveGuild(guild)
    local settings = self.settings
    if guild == nil then
        return settings.guildId
    end
    if type(guild) == 'string' and settings.guilds[guild] then
        return settings.guilds[guild]
    end
    local id = Util.snowflake(guild)
    if id then
        for i = 1, #settings.guildIds do
            if settings.guildIds[i] == id then
                return id
            end
        end
    end
    self.logger.warn(('unknown guild %q: add it to Config.Guilds'):format(tostring(guild)))
    return nil, 'unknown_guild'
end

function Api:fetchMember(discordId, guildId)
    return self:cached('member', self.settings.cache.member, guildId .. ':' .. discordId, function()
        local res = self.http:request('GET', ('guilds/%s/members/%s'):format(guildId, discordId))
        if res.ok and type(res.data) == 'table' then
            self:noticeRoles(guildId, discordId, res.data.roles)
            return res.data, nil
        end
        if res.reason == 'not_found' then
            if type(res.data) == 'table' and tonumber(res.data.code) == UNKNOWN_MEMBER then
                if self.knownRoles[guildId .. ':' .. discordId] then
                    self:noticeRoles(guildId, discordId, {})
                end
                return nil, 'not_member'
            end
            self.logger.warn(
                ('guild %s returned 404 for a member lookup: check GuildId and that the bot is still in that server'):format(
                    guildId
                )
            )
            return nil, 'unavailable'
        end
        return nil, res.reason or 'unavailable'
    end)
end

function Api:noticeRoles(guildId, discordId, roleIds)
    local key = guildId .. ':' .. discordId
    local current = {}
    for _, id in ipairs(type(roleIds) == 'table' and roleIds or {}) do
        local roleId = Util.snowflake(id)
        if roleId then
            current[roleId] = true
        end
    end
    local previous = self.knownRoles[key]
    self.knownRoles[key] = { roles = current, seenAt = self.rt.clock() }
    if not previous or not self.rt.onRolesChanged then
        return
    end
    local added, removed = {}, {}
    for id in pairs(current) do
        if not previous.roles[id] then
            added[#added + 1] = id
        end
    end
    for id in pairs(previous.roles) do
        if not current[id] then
            removed[#removed + 1] = id
        end
    end
    if #added > 0 or #removed > 0 then
        table.sort(added)
        table.sort(removed)
        local ok, err = pcall(self.rt.onRolesChanged, {
            discordId = discordId,
            guildId = guildId,
            added = added,
            removed = removed,
            roles = Util.sortedKeys(current),
        })
        if not ok then
            self.logger.error('a shepherd-discord:rolesChanged handler failed: ' .. tostring(err))
        end
    end
end

function Api:fetchUser(discordId)
    return self:cached('user', self.settings.cache.user, discordId, function()
        local res = self.http:request('GET', ('users/%s'):format(discordId))
        if res.ok and type(res.data) == 'table' then
            return res.data, nil
        end
        return nil, res.reason or 'unavailable'
    end)
end

function Api:fetchGuild(guildId)
    return self:cached('guild', self.settings.cache.guild, guildId, function()
        local res = self.http:request('GET', ('guilds/%s?with_counts=true'):format(guildId))
        if res.ok and type(res.data) == 'table' then
            return res.data, nil
        end
        return nil, res.reason or 'unavailable'
    end)
end

function Api.buildRoleMap(roles)
    local map, chosen = {}, {}
    for _, role in ipairs(roles) do
        local name, id = role.name, Util.snowflake(role.id)
        if type(name) == 'string' and id then
            local current = chosen[name]
            local position = tonumber(role.position) or 0
            if
                not current
                or position > current.position
                or (position == current.position and (#id < #current.id or (#id == #current.id and id < current.id)))
            then
                chosen[name] = { id = id, position = position }
                map[name] = id
            end
        end
    end
    return map
end

function Api:fetchRoleMap(guildId)
    return self:cached('roleList', self.settings.cache.roleList, guildId, function()
        local res = self.http:request('GET', ('guilds/%s/roles'):format(guildId))
        if res.ok and type(res.data) == 'table' then
            return Api.buildRoleMap(res.data), nil
        end
        return nil, res.reason or 'unavailable'
    end)
end

local function imageUrl(kind, ownerId, hash, allowAnimated)
    if type(hash) ~= 'string' or hash == '' then
        return nil
    end
    local ext = (allowAnimated and hash:sub(1, 2) == 'a_') and 'gif' or 'png'
    return ('%s%s/%s/%s.%s'):format(CDN, kind, ownerId, hash, ext)
end

function Api:memberRoles(discordId, guildId)
    local member, err = self:fetchMember(discordId, guildId)
    if not member then
        return nil, err
    end
    local roles = {}
    if type(member.roles) == 'table' then
        for _, id in ipairs(member.roles) do
            local roleId = Util.snowflake(id)
            if roleId then
                roles[#roles + 1] = roleId
            end
        end
    end
    return roles, nil
end

function Api:rolesResult(src, guild)
    local discordId = Util.discordIdOf(src)
    if not discordId then
        return { ok = false, reason = 'no_discord' }
    end

    if guild ~= nil or not self.settings.multiguild then
        local guildId, guildErr = self:resolveGuild(guild)
        if not guildId then
            return { ok = false, reason = guildErr }
        end
        local roles, err = self:memberRoles(discordId, guildId)
        if not roles then
            return { ok = false, reason = err, discordId = discordId }
        end
        return { ok = true, roles = roles, discordId = discordId }
    end

    local merged, seen, firstError, anyMember = {}, {}, nil, false
    for _, guildId in ipairs(self.settings.guildIds) do
        local roles, err = self:memberRoles(discordId, guildId)
        if roles then
            anyMember = true
            for _, id in ipairs(roles) do
                if not seen[id] then
                    seen[id] = true
                    merged[#merged + 1] = id
                end
            end
        elseif err ~= 'not_member' and firstError == nil then
            firstError = err
        end
    end
    if anyMember then
        -- partial: a guild could not be read, so roles may be missing.
        return { ok = true, roles = merged, discordId = discordId, partial = firstError ~= nil or nil }
    end
    return { ok = false, reason = firstError or 'not_member', discordId = discordId }
end

function Api:GetDiscordRoles(src, guild)
    local result = self:rolesResult(src, guild)
    return result.ok and result.roles or nil
end

function Api:GetDiscordNickname(src, guild)
    local discordId = Util.discordIdOf(src)
    local guildId = discordId and self:resolveGuild(guild)
    if not guildId then
        return nil
    end
    local member = self:fetchMember(discordId, guildId)
    return member and member.nick or nil
end

function Api:GetDiscordName(src)
    local discordId = Util.discordIdOf(src)
    local user = discordId and self:fetchUser(discordId)
    if not user or type(user.username) ~= 'string' then
        return nil
    end
    local discriminator = tostring(user.discriminator or '0')
    if discriminator == '0' then
        return user.username
    end
    return user.username .. '#' .. discriminator
end

function Api:HasRole(src, roles, guild)
    local owned = self:GetDiscordRoles(src, guild)
    if not owned then
        return false
    end
    local has = {}
    for _, id in ipairs(owned) do
        has[id] = true
    end
    for _, ref in ipairs(type(roles) == 'table' and roles or { roles }) do
        local id = self:FetchRoleID(ref, guild)
        if id and has[id] then
            return true
        end
    end
    return false
end

function Api:GetDiscordMember(src, guild)
    local discordId = Util.discordIdOf(src)
    local guildId = discordId and self:resolveGuild(guild)
    if not guildId then
        return nil
    end
    local member = self:fetchMember(discordId, guildId)
    if type(member) ~= 'table' then
        return nil
    end
    local user = type(member.user) == 'table' and member.user or {}
    local roles = {}
    for _, id in ipairs(type(member.roles) == 'table' and member.roles or {}) do
        local roleId = Util.snowflake(id)
        if roleId then
            roles[#roles + 1] = roleId
        end
    end
    local function text(value)
        return type(value) == 'string' and value or nil
    end
    return {
        id = discordId,
        guildId = guildId,
        username = text(user.username),
        globalName = text(user.global_name),
        nickname = text(member.nick),
        roles = roles,
        joinedAt = text(member.joined_at),
        boostingSince = text(member.premium_since),
        avatar = imageUrl(('guilds/%s/users'):format(guildId), discordId, member.avatar, true)
            or imageUrl('avatars', discordId, user.avatar, true),
    }
end

function Api:GetDiscordAvatar(src)
    local discordId = Util.discordIdOf(src)
    local user = discordId and self:fetchUser(discordId)
    return user and imageUrl('avatars', discordId, user.avatar, true) or nil
end

function Api:guildField(guild, read)
    local guildId = self:resolveGuild(guild)
    local data = guildId and self:fetchGuild(guildId)
    if not data then
        return nil
    end
    return read(data, guildId)
end

function Api:GetGuildName(guild)
    return self:guildField(guild, function(data)
        return data.name
    end)
end

function Api:GetGuildDescription(guild)
    return self:guildField(guild, function(data)
        return data.description
    end)
end

function Api:GetGuildIcon(guild)
    return self:guildField(guild, function(data, id)
        return imageUrl('icons', id, data.icon, true)
    end)
end

function Api:GetGuildSplash(guild)
    -- Splash images are not available as GIF.
    return self:guildField(guild, function(data, id)
        return imageUrl('splashes', id, data.splash, false)
    end)
end

function Api:GetGuildMemberCount(guild)
    return self:guildField(guild, function(data)
        return data.approximate_member_count
    end)
end

function Api:GetGuildOnlineMemberCount(guild)
    return self:guildField(guild, function(data)
        return data.approximate_presence_count
    end)
end

function Api:GetGuildRoleList(guild)
    local guildId = self:resolveGuild(guild)
    local map = guildId and self:fetchRoleMap(guildId)
    return map and Util.copyMap(map) or nil
end

function Api:GetRoleIdFromRoleName(name, guild)
    if type(name) ~= 'string' then
        return nil
    end
    local guildId = self:resolveGuild(guild)
    local map = guildId and self:fetchRoleMap(guildId)
    return map and map[name] or nil
end

function Api:FetchRoleID(ref, guild)
    local id = Util.snowflake(ref)
    if id then
        return id
    end
    if type(ref) ~= 'string' or ref == '' then
        return nil
    end
    local alias = self.settings.roleAliases[ref]
    if alias then
        return alias
    end
    if guild ~= nil then
        local found = self:GetRoleIdFromRoleName(ref, guild)
        if found then
            return found
        end
    end
    return self:GetRoleIdFromRoleName(ref, nil)
end

function Api:CheckEqual(role1, role2, guild)
    local id1 = self:FetchRoleID(role1, guild)
    if not id1 then
        return false
    end
    return id1 == self:FetchRoleID(role2, guild)
end

function Api:memberTarget(src, guild)
    local discordId = Util.discordIdOf(src)
    if not discordId then
        self.logger.debug(('player %s has no Discord identifier'):format(tostring(src)))
        return nil
    end
    local guildId = self:resolveGuild(guild)
    if not guildId then
        return nil
    end
    return discordId, guildId
end

function Api:afterWrite(res, discordId, guildId)
    if res.ok then
        self.caches.member:delete(guildId .. ':' .. discordId)
    end
    return res.ok == true
end

function Api:SetNickname(src, nickname, reason, guild)
    local discordId, guildId = self:memberTarget(src, guild)
    if not discordId then
        return false
    end
    nickname = nickname == nil and '' or tostring(nickname)
    if (utf8.len(nickname) or 33) > 32 then
        self.logger.warn('SetNickname: nicknames are limited to 32 characters')
        return false
    end
    local body = self.rt.json.encode({ nick = nickname })
    local res = self.http:request('PATCH', ('guilds/%s/members/%s'):format(guildId, discordId), body, reason)
    return self:afterWrite(res, discordId, guildId)
end

function Api:writeRole(method, discordId, guildId, roleId, reason)
    local path = ('guilds/%s/members/%s/roles/%s'):format(guildId, discordId, roleId)
    local res = self.http:request(method, path, nil, reason)
    self:afterWrite(res, discordId, guildId)
    return res
end

function Api:changeRole(method, src, role, reason, guild)
    local discordId, guildId = self:memberTarget(src, guild)
    if not discordId then
        return false
    end
    local roleId = self:FetchRoleID(role, guild)
    if not roleId then
        self.logger.warn(('unknown role %q'):format(tostring(role)))
        return false
    end
    return self:writeRole(method, discordId, guildId, roleId, reason).ok == true
end

function Api:AddRole(src, role, reason, guild)
    return self:changeRole('PUT', src, role, reason, guild)
end

function Api:RemoveRole(src, role, reason, guild)
    return self:changeRole('DELETE', src, role, reason, guild)
end

function Api:SetRoles(src, roleList, reason, guild)
    local discordId, guildId = self:memberTarget(src, guild)
    if not discordId or type(roleList) ~= 'table' then
        return false
    end
    local ids, seen = {}, {}
    for _, role in ipairs(roleList) do
        local roleId = self:FetchRoleID(role, guild)
        if not roleId then
            self.logger.warn(('SetRoles: unknown role %q, nothing changed'):format(tostring(role)))
            return false
        end
        if not seen[roleId] then
            seen[roleId] = true
            ids[#ids + 1] = '"' .. roleId .. '"'
        end
    end
    -- Built by hand so an empty list encodes as [] rather than {}.
    local body = '{"roles":[' .. table.concat(ids, ',') .. ']}'
    local res = self.http:request('PATCH', ('guilds/%s/members/%s'):format(guildId, discordId), body, reason)
    return self:afterWrite(res, discordId, guildId)
end

function Api:ChangeDiscordVoice(src, channel, reason, guild)
    local discordId, guildId = self:memberTarget(src, guild)
    if not discordId then
        return false
    end
    local body
    if channel == nil or channel == false then
        body = '{"channel_id":null}'
    else
        local channelId = Util.snowflake(channel)
        if not channelId then
            self.logger.warn('ChangeDiscordVoice: channel must be a channel ID string')
            return false
        end
        body = '{"channel_id":"' .. channelId .. '"}'
    end
    local res = self.http:request('PATCH', ('guilds/%s/members/%s'):format(guildId, discordId), body, reason)
    return self:afterWrite(res, discordId, guildId)
end

function Api:ResetCaches()
    for _, cache in pairs(self.caches) do
        cache:clear()
    end
end

function Api:ClearCache(discordId)
    local id = Util.snowflake(discordId)
    if not id then
        return
    end
    local suffix = ':' .. id
    self.caches.member:deleteWhere(function(key)
        return key:sub(-#suffix) == suffix
    end)
    self.caches.user:delete(id)
end

function Api:sweepCaches()
    for _, cache in pairs(self.caches) do
        cache:sweep()
    end
    local cutoff = self.rt.clock() - 24 * 3600 * 1000
    for key, entry in pairs(self.knownRoles) do
        if entry.seenAt < cutoff then
            self.knownRoles[key] = nil
        end
    end
end

Shepherd.Api = Api
