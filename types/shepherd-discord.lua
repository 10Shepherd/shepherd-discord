---@meta
-- Editor type definitions for exports['shepherd-discord']. Not loaded by FiveM.
-- In your resource:  local discord = exports['shepherd-discord'] ---@type ShepherdDiscord
-- Every export yields, so call it from a thread (event handler, command or CreateThread).

---@alias ShepherdDiscordReason
---| 'no_discord' # the player has no discord: identifier
---| 'not_member' # not in the guild
---| 'unknown_guild'
---| 'unavailable' # Discord could not be reached
---| 'rate_limited'
---| 'unauthorized' # wrong bot token
---| 'forbidden'
---| 'not_configured'

---@class ShepherdDiscordRolesResult
---@field ok boolean
---@field roles? string[] role IDs, when ok
---@field discordId? string
---@field reason? ShepherdDiscordReason when not ok

---@class ShepherdDiscordMember
---@field id string Discord user ID
---@field guildId string
---@field username string
---@field globalName? string
---@field nickname? string
---@field roles string[] role IDs
---@field joinedAt? string ISO 8601
---@field boostingSince? string ISO 8601, nil for non-boosters
---@field avatar? string CDN URL

---@class ShepherdDiscordStatus
---@field ok boolean
---@field reason? 'unavailable'|'unauthorized'|'not_configured'
---@field downSeconds? integer seconds since Discord stopped answering

---@class ShepherdDiscordRolesChange
---@field discordId string
---@field guildId string
---@field added string[] role IDs
---@field removed string[] role IDs
---@field roles string[] all current role IDs

---A role is a role ID, a RoleAliases name or an exact Discord role name.
---A guild is a name from Config.Guilds or a configured guild ID; nil means the primary guild.
---@class ShepherdDiscord
local ShepherdDiscord = {}

---@param src integer server ID
---@param guild? string
---@return string[]|nil roles nil when there is no Discord, the player isn't a member, or Discord is down
function ShepherdDiscord:GetDiscordRoles(src, guild) end

---@param src integer
---@param guild? string
---@return ShepherdDiscordRolesResult
function ShepherdDiscord:GetDiscordRolesResult(src, guild) end

---@param src integer
---@param role string|string[] true if the player has any of them
---@param guild? string
---@return boolean
function ShepherdDiscord:HasRole(src, role, guild) end

---@param src integer
---@param guild? string
---@return ShepherdDiscordMember|nil
function ShepherdDiscord:GetDiscordMember(src, guild) end

---@param name string
---@param guild? string
---@return string|nil roleId
function ShepherdDiscord:GetRoleIdFromRoleName(name, guild) end

---@param role string
---@param guild? string
---@return string|nil roleId
function ShepherdDiscord:FetchRoleID(role, guild) end

---@param role1 string
---@param role2 string
---@param guild? string
---@return boolean
function ShepherdDiscord:CheckEqual(role1, role2, guild) end

---@param src integer
---@return string|nil name username, or username#1234 for legacy accounts
function ShepherdDiscord:GetDiscordName(src) end

---@param src integer
---@param guild? string
---@return string|nil
function ShepherdDiscord:GetDiscordNickname(src, guild) end

---@param src integer
---@return string|nil url
function ShepherdDiscord:GetDiscordAvatar(src) end

---@param guild? string
---@return string|nil
function ShepherdDiscord:GetGuildName(guild) end

---@param guild? string
---@return string|nil
function ShepherdDiscord:GetGuildDescription(guild) end

---@param guild? string
---@return string|nil url
function ShepherdDiscord:GetGuildIcon(guild) end

---@param guild? string
---@return string|nil url
function ShepherdDiscord:GetGuildSplash(guild) end

---@param guild? string
---@return integer|nil
function ShepherdDiscord:GetGuildMemberCount(guild) end

---@param guild? string
---@return integer|nil
function ShepherdDiscord:GetGuildOnlineMemberCount(guild) end

---@param guild? string
---@return table<string, string>|nil roles role name -> role ID
function ShepherdDiscord:GetGuildRoleList(guild) end

---@param src integer
---@param nickname? string nil or '' resets it; at most 32 characters
---@param reason? string audit-log reason
---@param guild? string
---@return boolean
function ShepherdDiscord:SetNickname(src, nickname, reason, guild) end

---@param src integer
---@param role string
---@param reason? string
---@param guild? string
---@return boolean
function ShepherdDiscord:AddRole(src, role, reason, guild) end

---@param src integer
---@param role string
---@param reason? string
---@param guild? string
---@return boolean
function ShepherdDiscord:RemoveRole(src, role, reason, guild) end

---Replaces all roles. An unknown role aborts the whole call.
---@param src integer
---@param roles string[]
---@param reason? string
---@param guild? string
---@return boolean
function ShepherdDiscord:SetRoles(src, roles, reason, guild) end

---@param src integer
---@param channelId? string nil disconnects from voice
---@param reason? string
---@param guild? string
---@return boolean
function ShepherdDiscord:ChangeDiscordVoice(src, channelId, reason, guild) end

---Gives a role that is removed by itself. Calling it again changes the end time.
---@param target integer|string server ID or Discord ID
---@param role string
---@param hours number
---@param reason? string
---@param guild? string
---@return boolean ok
---@return integer|string endsAtOrReason
function ShepherdDiscord:AddTempRole(target, role, hours, reason, guild) end

---@param target integer|string server ID or Discord ID
---@param role string
---@param guild? string
---@return boolean ok
---@return string|nil reason
function ShepherdDiscord:RemoveTempRole(target, role, guild) end

---@param target? integer|string server ID or Discord ID; nil lists everyone's
---@return { discordId: string, guildId: string, roleId: string, role: string, expires: integer, by: string, reason: string }[]
function ShepherdDiscord:GetTempRoles(target) end

---For ban scripts other than txAdmin. Needs BanRole.Enabled.
---Gives BanRole.TemporaryRole if that is set and expires is given, otherwise BanRole.Role.
---@param target integer|string server ID or Discord ID
---@param banId string|integer
---@param expires? integer unix time, nil for permanent
---@param reason? string
---@return boolean
function ShepherdDiscord:SetBanRole(target, banId, expires, reason) end

---@param target integer|string server ID or Discord ID
---@param banId string|integer
---@return boolean known
function ShepherdDiscord:ClearBanRole(target, banId) end

---Re-syncs one online player's ACE groups now.
---@param src integer
---@return boolean
function ShepherdDiscord:RefreshPermissions(src) end

---@return ShepherdDiscordStatus
function ShepherdDiscord:GetDiscordStatus() end

---@param discordId string
function ShepherdDiscord:ClearCache(discordId) end

function ShepherdDiscord:ResetCaches() end

return ShepherdDiscord
