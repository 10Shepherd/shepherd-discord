fx_version 'cerulean'
game 'gta5'

name 'shepherd-discord'
description 'Discord REST API helpers and Discord-role based ACE permissions for FiveM servers'
version '1.5.0'
author '10Shepherd'
repository 'https://github.com/10Shepherd/shepherd-discord'

server_scripts {
    'config.lua',
    'locales/en.lua',
    'locales/de.lua',
    'locales/fr.lua',
    'locales/es.lua',
    'server/locale.lua',
    'server/util.lua',
    'server/version.lua',
    'server/cache.lua',
    'server/config_check.lua',
    'server/http.lua',
    'server/api.lua',
    'server/cards.lua',
    'server/logwebhook.lua',
    'server/timedroles.lua',
    'server/rolecommands.lua',
    'server/health.lua',
    'server/aceperms.lua',
    'server/main.lua',
}
