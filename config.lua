-- Bot token goes in server.cfg, not here: set shepherd_discord_token "TOKEN" (use set, not setr/sets)

Config = {
    GuildId = '',

    -- Multiguild merges roles from every guild below when no guild is given.
    Multiguild = false,
    Guilds = {
        -- staff = '000000000000000000',
    },

    RoleAliases = {
        -- Admin = '000000000000000000',
    },

    Debug = false,
    UpdateCheck = true, -- log when a newer GitHub release exists

    Cache = {
        MemberSeconds = 60,
        UserSeconds = 300,
        GuildSeconds = 60,
        RoleListSeconds = 300,
    },

    Http = {
        TimeoutSeconds = 10,
        MaxRetries = 2,
        MaxRateLimitWaitSeconds = 10,
    },

    Splash = {
        Enabled = false,
        Seconds = 10, -- 1..12
        HeaderImage = '',
        Title = 'Welcome',
        Heading = 'Welcome to our server',
        Subheading = 'Make sure to join our Discord and check out our website!',
        DiscordLink = '',
        WebsiteLink = '',
    },

    AcePerms = {
        Enabled = false,
        -- role: role ID, RoleAliases key, or exact Discord role name
        Mappings = {
            -- { role = '000000000000000000', group = 'group.member' },
        },
        LogChanges = true,
        SyncOnConnect = true,

        RefreshCommand = {
            Enabled = true,
            Name = 'refreshPerms',
            CooldownSeconds = 600,
        },

        AutoRefresh = {
            Enabled = true,
            IntervalSeconds = 300, -- minimum 60
            NotifyPlayer = true,
        },

        AfterSyncEvents = { 'vMenu:RequestPermissions' },

        NotInGuild = {
            Action = 'card', -- 'card' or 'allow'
            RemindOncePerSession = true,
            CardTimeoutSeconds = 300,
            ServerName = 'our server',
            DiscordLink = '',
            WebsiteLink = '',
        },
    },
}
