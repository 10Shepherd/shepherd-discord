# shepherd-discord

[![Lint](https://github.com/10Shepherd/shepherd-discord/actions/workflows/lint.yml/badge.svg)](https://github.com/10Shepherd/shepherd-discord/actions/workflows/lint.yml)

Server-side Discord integration for FiveM: a cached, rate-limit-aware Discord REST API for other resources, plus optional Discord role to ACE group sync.

This is a remake of [Badger_Discord_API](https://github.com/JaredScar/Badger_Discord_API) and [DiscordAcePerms](https://github.com/JaredScar/DiscordAcePerms) by JaredScar, merged into one resource. It is an independent rewrite. It is **not** official, and it is not endorsed by or affiliated with the original author. See [Credits and license](#credits-and-license).

## Features

- **Discord lookups**: roles, nickname, username and avatar of a player; name, icon, member counts and roles of a guild.
- **Role checks** by ID, alias or exact name, across one or several guilds.
- **Member changes**: nickname, roles and voice channel, with an audit-log reason.
- **Role to ACE group sync** (optional), live while players are online. Lost roles are revoked, and a Discord outage never revokes anything.
- **[Temporary roles](#temporary-roles)** that expire, also across restarts.
- **[Ban role](#ban-role)** (optional) for players banned with txAdmin or another ban script.
- **Cards** (optional): "Join our Discord" for players who aren't in the guild, and a welcome splash.
- **Permission log** (optional) to a Discord channel.
- **Staff commands**: `shepherd check`, `shepherd reload`, `temprole` and `discordinfo`.
- **For other scripts**: the `shepherd-discord:rolesChanged` event and the `GetDiscordStatus()` export.
- **HTTP client** with caching, rate-limit handling, timeouts and bounded retries.
- **Translations**: English, German, French and Spanish.
- **Server only**: no client script and no net events.

## Requirements and supported versions

- **FXServer**: a current FiveM server artifact. These resources use `fx_version 'cerulean'` (the current FXv2 version per the FiveM manifest docs) and the Lua 5.4 runtime. Lua 5.4 is the only Lua runtime on current FXServer, so `lua54 'yes'` is not needed. They rely on `exports(name, fn)`, deferrals and the server events `playerConnecting`, `playerJoining`, `playerDropped` and `onResourceStop`. They have been tested on a live FXServer. See [Testing](#testing) to check your own setup. No exact minimum artifact number has been verified.
- **Discord**: REST API **v10**.
- **[ox_lib](https://github.com/overextended/ox_lib)**: shows the in-game messages. Without it everything else works, but players see no notifications.
- **Players** need the Discord desktop app running when they start FiveM, so that FiveM provides a `discord:` identifier.

## Installation

1. Clone or download this repository into your server's `resources` directory:

   ```sh
   git clone https://github.com/10Shepherd/shepherd-discord.git
   ```

   The folder name must stay `shepherd-discord`, because other resources call `exports['shepherd-discord']`.
2. Create the bot (see [Discord setup](#discord-setup)).
3. Add the following to `server.cfg`. You can also put it in a separate `secrets.cfg` that you `exec` from `server.cfg` and never commit.

   ```cfg
   set shepherd_discord_token "YOUR_BOT_TOKEN"
   ensure ox_lib             # shows this resource's in-game messages
   ensure shepherd-discord
   ```

   Use `set`. **Do not use `setr`**, which replicates the value to clients, **or `sets`**, which publishes it in server info.
4. If you enable ACE sync, let the resource run the principal commands:

   ```cfg
   add_ace resource.shepherd-discord command.add_principal allow
   add_ace resource.shepherd-discord command.remove_principal allow
   ```

   To post permission changes to a Discord channel, create a webhook for that channel (Channel settings > Integrations > Webhooks), set `AcePerms.LogWebhook.Enabled = true`, and add its URL. Keep it secret, like the token:

   ```cfg
   set shepherd_discord_log_webhook "https://discord.com/api/webhooks/<id>/<token>"
   ```
5. Let staff use `discordinfo` and `shepherd` in game (the server console can always use them):

   ```cfg
   add_ace group.admin command.discordinfo allow
   add_ace group.admin command.shepherd allow
   add_ace group.admin command.temprole allow
   ```
6. Edit `config.lua`. At minimum, set `GuildId`.
7. Start the server and run `shepherd check` in the console. It tells you what is still missing.

## Discord setup

1. Create an application at <https://discord.com/developers/applications>, add a **Bot** and copy its token into the convar above. If the token leaks, reset it there.
2. Invite the bot to your guild with the permissions you need:
   - Reading roles, names and guild info needs no extra permission beyond being in the guild.
   - `AddRole`, `RemoveRole` and `SetRoles` need **Manage Roles**. The bot's highest role must be above every role it assigns, and above the member it edits.
   - `SetNickname` needs **Manage Nicknames**, and the bot's role must be above the member's. Nobody can change the server owner's nickname.
   - `ChangeDiscordVoice` needs **Move Members**, and the bot must be able to connect to the target channel.
3. Turn on Developer Mode in Discord (User Settings > Advanced) so you can **Copy ID** on servers, roles and channels.
4. Privileged gateway intents should not be needed: this resource makes only single-member REST lookups and never connects to the gateway. This has not been verified against a live bot, though. If member lookups fail with HTTP 403 while the guild lookup at startup succeeds, enable **Server Members Intent** on the bot page.

On startup the console prints `connected to guild <name> (<id>)` for every configured guild.

## Configuration

Everything is in `config.lua`. The resource validates it when it starts:

- Invalid values are logged and clamped or ignored.
- Fatal problems (no `GuildId`, no token) disable the Discord features, and the console says why.
- A key from the original resources produces a warning that names its replacement.

| Key | Default | Meaning |
| --- | --- | --- |
| `GuildId` | `''` | Primary guild ID (**required**). |
| `Locale` | `'en'` | Language for player-facing text: `en`, `de`, `fr`, `es`, or one you add. See [Languages](#languages). |
| `Multiguild` | `false` | Merge roles from all guilds when `GetDiscordRoles` is called without a guild. |
| `Guilds` | `{}` | `name = 'guildId'` for extra guilds. |
| `RoleAliases` | `{}` | `Alias = 'roleId'`, usable anywhere a role is accepted. |
| `Debug` | `false` | Extra logging. |
| `UpdateCheck` | `true` | At start, ask GitHub once for the latest release and log if it is newer. |
| `AdminCommand.Enabled` / `.Name` | `true`, `'shepherd'` | Staff command for `check` and `reload`. Restricted: grant `command.<Name>` with `add_ace`. |
| `RoleWatch.Enabled` / `.IntervalSeconds` | `false`, `300` | Re-read online players' roles on a timer so `rolesChanged` fires without ACE sync. Not needed when `AcePerms.AutoRefresh` runs, which already does this. Minimum 60. |
| `InfoCommand.Enabled` / `.Name` | `true`, `'discordinfo'` | Staff lookup command. Restricted: grant `command.<Name>` with `add_ace`. |
| `TempRoles.Enabled` / `.Command` / `.MaxDays` / `.Roles` | `true`, `'temprole'`, `365`, `{}` | Roles that expire. Staff in game can only give the roles listed in `Roles`. See [Temporary roles](#temporary-roles). |
| `BanRole.Enabled` / `.Role` / `.TemporaryRole` | `false`, `'Banned'`, `''` | Give players banned with txAdmin a Discord role, and optionally another one for bans with an end date. See [Ban role](#ban-role). |
| `Cache.MemberSeconds` / `UserSeconds` / `GuildSeconds` / `RoleListSeconds` | 60 / 300 / 60 / 300 | Cache lifetimes. `0` disables that cache. |
| `Http.TimeoutSeconds` | `10` | Per-request timeout. |
| `Http.MaxRetries` | `2` | Retries for 429, 5xx and network errors. |
| `Http.MaxRateLimitWaitSeconds` | `10` | If Discord asks for a longer wait, fail fast instead of blocking the caller. |
| `Splash.*` | disabled | Welcome card: `Enabled`, `Seconds` (1 to 12), `HeaderImage`, `Title`, `Heading`, `Subheading`, `DiscordLink`, `WebsiteLink`. |
| `AcePerms.Enabled` | `false` | Turn on role to group sync. |
| `AcePerms.Mappings` | `{}` | `{ role = 'roleId' or 'Alias' or 'Role Name', group = 'group.x' }`. The original tuple form `{ roleId, 'group.x' }` is also accepted. |
| `AcePerms.LogChanges` | `true` | Print every grant and revoke. |
| `AcePerms.SyncOnConnect` | `true` | Sync during `playerConnecting`. |
| `AcePerms.RefreshCommand` | enabled, `refreshPerms`, 600 s | Player self-refresh command and its cooldown. |
| `AcePerms.AutoRefresh` | enabled, 300 s, notify | Live updates. `Enabled`, `IntervalSeconds` (minimum 60), `NotifyPlayer` (notification when their groups change). |
| `AcePerms.LogWebhook` | disabled | `Enabled`, `Username` (`'Permissions'`), `IncludeJoinLeave` (`false`). Posts changes to the `shepherd_discord_log_webhook` URL. By default only in-game changes are posted; `IncludeJoinLeave = true` also posts the grant when a player joins and the revoke when they leave, which is one message per session. |
| `AcePerms.AfterSyncEvents` | `{ 'vMenu:RequestPermissions' }` | Local server events triggered with the player's server ID after each successful sync. |
| `AcePerms.NotInGuild` | `card` | `Action = 'card'` or `'allow'`. `RemindOncePerSession`, `CardTimeoutSeconds`, `ServerName`, `DiscordLink`, `WebsiteLink`. |

Group names may only contain `A-Z a-z 0-9 _ . -`. They are placed in console commands, and anything else is rejected.

Example:

```lua
Config.GuildId = '111111111111111111'
Config.RoleAliases = { Staff = '222222222222222222' }
Config.AcePerms.Enabled = true
Config.AcePerms.Mappings = {
    { role = '333333333333333333', group = 'group.member' },
    { role = 'Staff', group = 'group.moderator' },
    { role = 'Server Owner', group = 'group.owner' }, -- exact Discord role name
}
```

## Public interface

All exports are **server-side**. They **yield**, so call them from a thread: event handlers, commands and `CreateThread` all qualify. `src` is a player's server ID, and that includes the temporary ID during `playerConnecting`. The Discord ID always comes from FiveM's verified identifiers for that player. Role, guild and channel IDs are **strings**.

The optional `guild` argument is a name from `Config.Guilds` or a configured guild ID. It defaults to the primary guild. Unknown guilds return `nil`/`false`; they never fall back silently.

| Export | Returns |
| --- | --- |
| `GetDiscordRoles(src, guild?)` | Array of role ID strings, or `nil` (no Discord, not a member, or Discord unavailable). |
| `GetDiscordRolesResult(src, guild?)` | `{ ok = true, roles = {...}, discordId }` or `{ ok = false, reason }`. `reason` is `no_discord`, `not_member`, `unknown_guild`, `unavailable`, `rate_limited`, `unauthorized`, `forbidden` or `not_configured`. |
| `HasRole(src, role, guild?)` | `true` if the player has the role. `role` is an ID, alias or name, or a list of them (`true` if they have **any**). `false` when Discord can't be read. |
| `GetDiscordMember(src, guild?)` | `{ id, guildId, username, globalName, nickname, roles, joinedAt, boostingSince, avatar }`, or `nil`. `joinedAt` and `boostingSince` are ISO 8601 strings; `boostingSince` is `nil` for non-boosters. `avatar` is the guild avatar if set, otherwise the account avatar. |
| `GetRoleIdFromRoleName(name, guild?)` | Role ID string, or `nil`. |
| `FetchRoleID(role, guild?)` | Resolves an ID, alias or role name: given guild first, then the primary guild. |
| `CheckEqual(role1, role2, guild?)` | `true` if both resolve to the same role. |
| `GetDiscordName(src)` | `username`, or `username#1234` for legacy accounts. |
| `GetDiscordNickname(src, guild?)` | Guild nickname, or `nil`. |
| `GetDiscordAvatar(src)` | CDN URL (`.gif` when animated), or `nil`. |
| `GetGuildName` / `GetGuildDescription` / `GetGuildIcon` / `GetGuildSplash` / `GetGuildMemberCount` / `GetGuildOnlineMemberCount` `(guild?)` | Value, or `nil`. |
| `GetGuildRoleList(guild?)` | `{ [roleName] = roleId }`, or `nil`. |
| `SetNickname(src, nickname?, reason?, guild?)` | `boolean`. `nil` or `''` resets the nickname. Maximum 32 characters. |
| `AddRole(src, role, reason?, guild?)` / `RemoveRole(...)` | `boolean`. `role` may be an ID, alias or name. |
| `SetRoles(src, roles, reason?, guild?)` | `boolean`. Replaces all roles. All-or-nothing: an unknown role aborts the whole call. |
| `AddTempRole(target, role, hours, reason?, guild?)` | `true, endsAt` (unix time) or `false, reason`. `target` is a server ID or a Discord ID. Calling it again changes the end time. |
| `RemoveTempRole(target, role, guild?)` | `true`, or `false, reason`. Only removes roles given with `AddTempRole` or the command. |
| `GetTempRoles(target?)` | List of `{ discordId, guildId, roleId, role, expires, by, reason }`, soonest first. |
| `SetBanRole(target, banId, expires?, reason?)` / `ClearBanRole(target, banId)` | `boolean`. For ban scripts other than txAdmin. `expires` is a unix time, `nil` for permanent. |
| `ChangeDiscordVoice(src, channelId?, reason?, guild?)` | `boolean`. `nil` disconnects the member from voice. |
| `RefreshPermissions(src)` | Re-syncs one online player's groups now. Returns `true` on success, `false` if ACE sync is off, the player is unknown, or Discord is unreachable. |
| `GetDiscordStatus()` | `{ ok = true }`, or `{ ok = false, reason, downSeconds }` while Discord isn't answering. `reason` is `unavailable` (network, timeout or Discord 5xx), `unauthorized` (wrong or reset token) or `not_configured`. Doesn't yield. |
| `ClearCache(discordId)` | Forgets cached member and user data for one Discord user. |
| `ResetCaches()` | Clears every cache. |

Commands:

- `/refreshPerms`, when ACE sync is enabled; the name is configurable. A player refreshes their own groups, subject to the cooldown. From the server console, use `refreshPerms <serverId>`.
- `shepherd check` and `shepherd reload`, restricted; the name is configurable. See [Health check and reload](#health-check-and-reload).
- `temprole add|remove|list`, restricted; the name is configurable. See [Temporary roles](#temporary-roles).
- `discordinfo <serverId>`, restricted; the name is configurable. Prints, for example:

  ```
  #3 Shep | discord: 111111111111111111
  user: sheep | nickname: Shep | joined: 2025-05-01 | boosting: no
  roles: Member, Moderator
  ACE groups: group.member, group.mod
  ```

Events:

- The resource registers **no net events**.
- After a successful ACE sync it triggers each event in `AcePerms.AfterSyncEvents` locally, with the player's server ID. By default that is `vMenu:RequestPermissions`.
- `shepherd-discord:rolesChanged` (server, local) fires when a member's roles differ from the last time they were read from Discord:

  ```lua
  AddEventHandler('shepherd-discord:rolesChanged', function(src, change)
      -- src: server ID if the player is online, otherwise nil
      -- change = { discordId, guildId, added = { roleIds }, removed = { roleIds }, roles = { all current roleIds } }
  end)
  ```

  Roles are read when something asks for them: ACE sync, `AutoRefresh`, `RoleWatch`, or any export such as `HasRole`. The first read of a member only records their roles, so it is not reported as a change. A member who leaves the Discord server is reported with all their roles in `removed`. Changes made in Discord between two reads arrive as one event. Role IDs are strings, sorted.

### Usage examples

```lua
local discord = exports['shepherd-discord']

RegisterCommand('staffonly', function(src)
    if not discord:HasRole(src, { 'Staff', 'Admin' }) then
        return
    end
    local member = discord:GetDiscordMember(src)
    print(('%s joined Discord on %s'):format(member.nickname or member.username, member.joinedAt))
end, false)

RegisterCommand('whoami', function(src)
    local result = discord:GetDiscordRolesResult(src)
    if not result.ok then
        print(('no roles for %d: %s'):format(src, result.reason))
        return
    end
    print(('%s has %d roles'):format(discord:GetDiscordName(src), #result.roles))
    if discord:CheckEqual('Staff', result.roles[1]) then
        print('first role is Staff')
    end
end, false)

AddEventHandler('myjob:promoted', function(src)
    if not discord:AddRole(src, 'Police', 'Promoted in game') then
        print('could not add role; check bot permissions and role hierarchy')
    end
end)
```

## Health check and reload

Run `shepherd check` in the server console (or in game, with `add_ace group.admin command.shepherd allow`). Each line is `[ OK ]`, `[WARN]` or `[FAIL]`, followed by a summary:

```
[ OK ] bot token: valid, logged in as MyBot
[ OK ] guild: My Server (111111111111111111)
[ OK ] guild: bot's highest role is Bot (position 4)
[WARN] guild: bot lacks MANAGE_NICKNAMES, so SetNickname will fail
[WARN] guild: roles at or above the bot can't be given or removed by it: Admin, Bot
[ OK ] ACE: resource.shepherd-discord may run add_principal
[FAIL] ACE: add `add_ace resource.shepherd-discord command.remove_principal allow` to server.cfg
[ OK ] queue: database: oxmysql answers
done: 5 ok, 2 warnings, 1 failures
```

It checks:

- **Token**: `GET /users/@me` succeeds.
- **Guilds**: the bot can read each configured guild and its roles.
- **Bot permissions and role position**: Manage Roles (needed for role changes), Manage Nicknames, Move Members, and which roles are at or above the bot's highest role, so the bot can't manage them.
- **ACE lines**: whether `resource.shepherd-discord` may run `add_principal` and `remove_principal` (needed for ACE sync).
- **Mappings**: every `AcePerms.Mappings` role resolves.
- **Log webhook**: the `shepherd_discord_log_webhook` URL is a Discord webhook and Discord accepts it. The check reads the webhook; it posts nothing.
- **Staff commands**: whether `group.admin` may use them.
- **shepherd-queue**, when it runs: its webhooks, database, Steam setup (`sv_enforceSteamAuth`, server build) and settings.

`shepherd reload` reads `config.lua` again and applies it straight away. It also reloads shepherd-queue's config when that runs. If the new file has an error, nothing changes and the error is printed. Most settings apply immediately: guilds, aliases, mappings, cache times, HTTP limits, the language, the not-in-guild card text and the log settings. Settings that are read once at start are listed with a "needs a restart" note: turning a feature on or off, command names, the splash card and the AutoRefresh or RoleWatch intervals. The bot token and webhook URLs come from convars and are not part of `config.lua`; changing them needs a restart.

## Live permission updates

With `AcePerms.AutoRefresh.Enabled` (the default), the resource re-reads every online player's Discord roles every `IntervalSeconds`, spaced one second apart, and applies the difference immediately:

- Groups for newly gained roles are added with `add_principal`, and groups for removed roles are taken away with `remove_principal`. ACE checks see the change at once.
- The `AfterSyncEvents` (by default `vMenu:RequestPermissions`) fire, and the player gets a notification, **only when their groups actually changed**. A quiet cycle is invisible.
- If Discord is unreachable during a cycle, nothing is revoked; the next cycle tries again.
- With Multiguild, if one guild can't be read, nothing is revoked for that cycle, since roles from that guild may be missing.
- When a player finishes joining, their groups are checked again if they were removed while waiting in a long queue.

Ways to make a change apply sooner than the interval:

- The player runs `/refreshPerms`.
- An admin runs `refreshPerms <serverId>` in the server console.
- Another resource calls `exports['shepherd-discord']:RefreshPermissions(src)`, for example a Discord bot integration reacting to a role change.

Cost: one Discord request per online player per interval. At 300 seconds that's well under Discord's limits even on a full server. Don't go below 60 seconds.

Instant push updates would need a permanent Discord gateway (websocket) connection, which the FiveM Lua runtime doesn't provide, so polling is used.

## Temporary roles

```
temprole add 12 VIP 7d Won the event
temprole add 111111111111111111 "Event Host" 12h
temprole remove 12 VIP
temprole list
```

The time is minutes, hours, days or weeks (`30m`, `12h`, `7d`, `2w`). The role goes within about 15 seconds of its end. That survives restarts, and if Discord can't be reached it keeps trying.

- In game, staff can only give roles listed in `TempRoles.Roles`. The console and other resources can give any role the bot can manage.
- A role the member already has is refused, so a permanent role is never removed by accident.
- Turning `TempRoles` off stops new ones; roles already given still expire.

## Ban role

With `BanRole.Enabled = true`, a player banned with txAdmin gets the role `BanRole.Role`, and loses it when the last ban ends or is revoked.

To tell permanent and timed bans apart, also set `TemporaryRole`:

```lua
BanRole = {
    Enabled = true,
    Role = 'GameBanned', -- permanent bans
    TemporaryRole = 'GameSuspended', -- bans with an end date
},
```

- A player with both kinds of ban has both roles, and each goes when its own bans are over. Without `TemporaryRole`, every ban gives `Role`.
- Bans made before you set `TemporaryRole` keep the role they gave.
- It works for bans that include a `discord:` identifier, also when the player is offline. txAdmin only reports bans made while the server runs.
- Only roles this resource gave are removed. If someone already had the role by hand, it stays.
- Discord drops roles when someone leaves the server, so a banned player who leaves and rejoins doesn't have it any more. The txAdmin ban isn't affected.

## Languages

Player-facing text lives in `locales/`: English (`en`), German (`de`), French (`fr`) and Spanish (`es`). Pick one with `Locale` in `config.lua`. An unknown code falls back to English, with a warning in the console. Console logs and staff command output stay in English.

The German, French and Spanish files were written without a native speaker's review. Corrections are welcome.

To add a language:

1. Copy `locales/en.lua` to `locales/<code>.lua`, for example `locales/pt.lua`.
2. Change `Shepherd.Locales.en` to `Shepherd.Locales.pt` and translate the text. Keep every `{PLACEHOLDER}` and `^` colour code as it is.
3. Add `'locales/pt.lua',` to `server_scripts` in `fxmanifest.lua`, next to the other locales.
4. Set `Locale = 'pt'`.

Any key you leave out falls back to English.

## Security notes

- The log webhook URL is a secret too. It is read only from the `shepherd_discord_log_webhook` convar, must be a `discord.com` webhook URL, and is scrubbed from logs. Posts mention the player (`<@id>`) without pinging anyone.
- `discordinfo`, `shepherd` and `temprole` are registered as restricted, so only principals you grant `command.<name>` can use them. The health check never prints the token or webhook URLs.
- `rolesChanged` handlers run in a protected call, so an error in another resource's handler can't break the sync.
- The bot token is read only from the `shepherd_discord_token` convar.
  - It is never written to `config.lua`. A token found in `config.lua` is ignored, with a warning.
  - It is never sent anywhere but `discord.com`.
  - Log output is scrubbed of it.
- The resource is server-only and has no client code or net events. Identity always comes from FiveM's identifiers for the given server ID.
- Exports are callable by any server resource you run, and that includes the role- and nickname-changing ones. Only install resources you trust.
- ACE group names are validated before they reach `ExecuteCommand`, and Discord IDs are digit-only.
- Adaptive cards are built with `json.encode`, and only `http(s)` links are included, so configured text cannot break or inject card JSON.
- The promotional chat and console messages of the original have been removed.
- To keep `GetDiscordStatus` current, the resource asks Discord who the bot is (`GET /users/@me`) when it has made no other request for a minute, and every 30 seconds while Discord is down. These checks don't log failures; one line is logged when Discord goes down and one when it is back.
- The update check (`UpdateCheck`) sends one anonymous `GET` to `api.github.com` at start. It sends no server or player data, and it can be turned off.

## Troubleshooting

Start with `shepherd check`: it finds most of the problems below.

| Symptom | Fix |
| --- | --- |
| `no bot token` at startup | Add `set shepherd_discord_token "..."` before `ensure shepherd-discord`. |
| `HTTP 401` | Wrong or reset token. |
| `Discord is not answering (...)` | Logged once when Discord stops answering: `unauthorized` means the token is wrong or was reset, and `unavailable` means a network problem or a Discord outage. `Discord is reachable again` follows when it recovers. shepherd-queue can post both to a staff channel. |
| `could not read guild ...` | Wrong `GuildId`, or the bot was not invited to that server. |
| `HTTP 403` when changing roles or nicknames | Missing permission, or the bot's role is not above the target role or member. |
| Everyone gets `no_discord` | Players must have the Discord desktop app open before launching FiveM. |
| Groups not applied | Add the two `add_ace resource.shepherd-discord command.*_principal allow` lines. Check that the mapping roles resolve: an unresolvable role is logged once. |
| `role "X" could not be resolved` | The role name must match exactly (case-sensitive), or use the role ID. |
| Exports return `nil` immediately | The resource is misconfigured (see the console), or `shepherd-discord` isn't started. |
| `attempt to yield across a C-call boundary` | You called an export outside a thread. Wrap it in `CreateThread`. |

## Testing

To check your setup on your own server:

1. Start the server and confirm `connected to guild ...` in the console.
2. In the server console run `refreshPerms <id>` for an online player with a mapped role. Confirm `granted group.x`, then check with `test_ace identifier.discord:<id> <some ace>`.
3. Remove the role in Discord and run `/refreshPerms` in game. Confirm `revoked group.x`.
4. Disconnect, and confirm the revoke in the console.
5. Connect with an account that isn't in the guild, and confirm the card appears and Play continues.
6. Run `shepherd check` in the console, and fix anything marked `[FAIL]`.
7. Change a value in `config.lua` (for example `Cache.MemberSeconds`), run `shepherd reload`, and confirm `config.lua reloaded`.

## Migrating from Badger_Discord_API / DiscordAcePerms

1. Stop and remove `Badger_Discord_API` and `DiscordAcePerms`.
2. Install `shepherd-discord` as above. Move the token to the convar.
3. In every resource that used the old API, replace `exports.Badger_Discord_API:` or `exports['Badger_Discord_API']:` with `exports['shepherd-discord']:`. **No alias under the old name is provided.**
4. Rename the `add_ace resource.DiscordAcePerms ...` lines to `resource.shepherd-discord`.
5. Review the behaviour changes below.

### Export mapping

| Old (`Badger_Discord_API`) | New (`shepherd-discord`) | Change |
| --- | --- | --- |
| `GetDiscordRoles` | `GetDiscordRoles` | Returns `nil` instead of `false` on failure. Code that checks `roles == false` must use `not roles`. |
| `GetRoleIdFromRoleName`, `FetchRoleID` | same | Return role IDs as **strings**, not numbers. |
| `CheckEqual` | same | Compares normalised string IDs. An unresolvable role is never equal. |
| `GetDiscordName`, `GetDiscordNickname`, `GetDiscordAvatar` | same | Avatar uses `.gif` only for animated (`a_`) hashes. |
| `GetGuildIcon`, `GetGuildName`, `GetGuildDescription`, `GetGuildMemberCount`, `GetGuildOnlineMemberCount`, `GetGuildRoleList` | same | Icon URLs now use the requested guild's ID instead of always the primary guild. |
| `GetGuildSplash` | same | Fixed: it built the URL from the *icon* hash. It now uses the splash hash, and returns `nil` when there is no splash. |
| `SetNickname`, `SetRoles`, `AddRole`, `RemoveRole`, `ChangeDiscordVoice` | same | Return `boolean`. Accept an optional 4th `guild` argument. Roles may be names or aliases. `AddRole`/`RemoveRole` use Discord's single-role endpoints instead of read-modify-write, which also fixes roles from other guilds being written into the primary guild in multiguild setups. |
| `ClearCache`, `ResetCaches` | same | No change. |
| `GetDiscordEmail`, `IsDiscordEmailVerified` | **removed** | Discord only returns `email`/`verified` with a user's OAuth2 `email` scope, never to a bot token. These could not return real data. |
| (none) | `GetDiscordRolesResult` | New. Tells "not in guild" apart from "Discord unavailable"; shepherd-queue uses it. |
| Unknown `guild` name | same | Now returns `nil` instead of silently using the primary guild. |

### Events and commands

| Old | New |
| --- | --- |
| `Badger_Discord_API:PlayerLoaded` (client to server) | **Removed**, along with the client script. It only printed credit and advertising chat messages. |
| `/refreshPerms` | Same default name (configurable). The console form `refreshPerms <id>` is new. Lost roles are now revoked. |
| `vMenu:RequestPermissions` triggered after sync | Still triggered by default; configurable via `AcePerms.AfterSyncEvents`. |

### Config mapping

| Old | New |
| --- | --- |
| `Config.Bot_Token` | `set shepherd_discord_token "..."` in `server.cfg` |
| `Config.Guild_ID`, `Multiguild`, `Guilds` | `GuildId`, `Multiguild`, `Guilds` |
| `Config.RoleList` | `RoleAliases` |
| `DebugScript` | `Debug` |
| `CacheDiscordRoles`, `CacheDiscordRolesTime` | `Cache.MemberSeconds` (`0` = off) |
| `Config.Splash` (`Header_IMG`, `Wait`, `Heading1`, `Heading2`, `Discord_Link`, `Website_Link`) | `Splash` (`HeaderImage`, `Seconds`, `Heading`, `Subheading`, `DiscordLink`, `WebsiteLink`). Now **disabled by default**. |
| DiscordAcePerms `roleList = { {id, 'group'} }` | `AcePerms.Mappings`. The tuple form still works. |
| `Allow_Refresh_Command`, `Refresh_Throttle` | `AcePerms.RefreshCommand.Enabled`, `.CooldownSeconds` |
| `Print_Perm_Grants_And_Removals` | `AcePerms.LogChanges` |
| `Server_Name`, `Discord_Link`, `Website_Link` | `AcePerms.NotInGuild.ServerName`, `.DiscordLink`, `.WebsiteLink` |

## Caveats

- Grants apply to the principal `identifier.discord:<id>`. If you also add the same principal to the same group by hand in `server.cfg`, a revoke by this resource also removes your manual grant. Use either manual grants or mappings for a given group, not both.
- A sync during `playerConnecting` delays the connection by one Discord request (usually well under a second). If Discord is down, players connect without groups after the request times out (`Http.TimeoutSeconds` × retries).

## For developers

- Type definitions for every export are in `types/shepherd-discord.lua`. With the Lua language server (for example the sumneko Lua extension in VS Code) and this folder in your workspace, write `local discord = exports['shepherd-discord'] ---@type ShepherdDiscord` to get autocomplete and parameter hints. FiveM doesn't load the file.
- Changes between releases are in [CHANGELOG.md](CHANGELOG.md).

## Credits and license

`shepherd-discord` is a remake of these projects by [JaredScar](https://github.com/JaredScar):

- [Badger_Discord_API](https://github.com/JaredScar/Badger_Discord_API), MIT, © 2020 Jared Scarito
- [DiscordAcePerms](https://github.com/JaredScar/DiscordAcePerms), MIT, © 2019 Jared

They were used as behavioural references; this code is a rewrite. The project is not affiliated with or endorsed by the original author. It is released under the MIT License with the Commons Clause, and [LICENSE](LICENSE) includes the upstream copyright notices.

Running this on a server that takes donations is allowed. Selling the script itself, or a modified version of it, is not.
