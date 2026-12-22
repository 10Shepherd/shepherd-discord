fx_version 'cerulean'
game 'gta5'

name 'shepherd-discord'
description 'Discord REST API helpers and Discord-role based ACE permissions for FiveM servers'
version '1.0.0'

server_only 'yes'

server_scripts {
    'config.lua',
    'server/util.lua',
    'server/cache.lua',
    'server/config_check.lua',
    'server/http.lua',
    'server/api.lua',
    'server/cards.lua',
    'server/aceperms.lua',
    'server/main.lua',
}
