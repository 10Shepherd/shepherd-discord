# Changelog

All notable changes to shepherd-discord. Versions follow [Semantic Versioning](https://semver.org/).

## 1.5.0

### Added
- Temporary roles that expire, also across restarts: the `temprole` command and the `AddTempRole`, `RemoveTempRole` and `GetTempRoles` exports.
- `BanRole`: players banned with txAdmin get a Discord role until the ban ends or is revoked. `BanRole.TemporaryRole` sets another role for bans with an end date. `SetBanRole` and `ClearBanRole` do the same for other ban scripts.

### Changed
- Permission log posts that pile up go out together, up to 10 per message, and are sent again after a rate limit or a Discord outage.
- The sweep for abandoned grants reads each online player's identifiers once a minute at most, instead of once per tracked player.

## 1.4.0

### Changed
- In-game messages are ox_lib notifications in the top right corner instead of chat messages. Command output with several lines comes as one notification. Players need ox_lib running to see them.
- The license includes the Commons Clause.

## 1.3.0

### Added
- `GetDiscordStatus()` export: whether Discord is answering, and why not (`unavailable`, `unauthorized`, `not_configured`).
- A quiet reachability check (`GET /users/@me`) when the resource has been idle for a minute, and every 30 seconds while Discord is down. One console line when Discord goes down, one when it is back.
- Editor type definitions for every export in `types/shepherd-discord.lua`.
- This changelog.

## 1.2.0

### Added
- `shepherd check`: tests the bot token, guild access, bot permissions and role position, the `add_ace` lines, the mappings, the log webhook and staff command access, plus shepherd-queue's checks when it runs.
- `shepherd reload`: reloads `config.lua` (and shepherd-queue's) without a restart, and lists changes that need one.
- `shepherd-discord:rolesChanged` event with the roles added and removed.
- `RoleWatch` to re-read online players' roles on a timer when ACE AutoRefresh is off.
- `AdminCommand` config.

## 1.1.0

### Added
- `HasRole` and `GetDiscordMember` exports.
- `discordinfo <id>` staff command.
- Permission log channel through the `shepherd_discord_log_webhook` webhook.
- Translations: English, German, French and Spanish.
- Update notice at start (`UpdateCheck`).
- GitHub Actions luacheck workflow.

### Fixed
- An "Unknown Guild" answer was treated as "not a member".
- With Multiguild, an outage in one guild could revoke groups.
- Groups swept during a long queue wait were not granted again on join.
- vMenu was refreshed with the temporary connecting ID.
- Player names could inject colour codes or control characters into logs.
- Long text could be cut in the middle of a UTF-8 character.

## 1.0.0

First release. Combines and replaces Badger_Discord_API and DiscordAcePerms, with new export and config names (see the migration section in the README). Includes ACE permission sync with live updates (`AcePerms.AutoRefresh`).
