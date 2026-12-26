Shepherd = Shepherd or {}

local Util = {}

function Util.snowflake(value)
    local kind = type(value)
    if kind == 'string' then
        if #value >= 15 and #value <= 21 and value:match('^%d+$') then
            return value
        end
    elseif kind == 'number' then
        if math.type(value) == 'integer' and value > 0 then
            local str = string.format('%d', value)
            if #str >= 15 then
                return str
            end
        end
    end
    return nil
end

function Util.findIdentifier(identifiers, kind)
    if type(identifiers) ~= 'table' then
        return nil
    end
    local prefix = kind .. ':'
    for _, identifier in ipairs(identifiers) do
        if type(identifier) == 'string' and identifier:sub(1, #prefix) == prefix then
            local value = identifier:sub(#prefix + 1)
            if value ~= '' then
                return value
            end
        end
    end
    return nil
end

function Util.playerSource(src)
    local id = tonumber(src)
    if id == nil or id <= 0 or id ~= math.floor(id) then
        return nil
    end
    return math.tointeger(id)
end

function Util.discordIdOf(src)
    local id = Util.playerSource(src)
    if not id then
        return nil
    end
    return Util.snowflake(Util.findIdentifier(GetPlayerIdentifiers(id), 'discord'))
end

function Util.template(text, vars)
    return (
        tostring(text):gsub('{([%w_]+)}', function(key)
            local value = vars[key]
            if value == nil then
                return nil
            end
            return tostring(value)
        end)
    )
end

function Util.copyArray(list)
    local out = {}
    for i = 1, #list do
        out[i] = list[i]
    end
    return out
end

function Util.copyMap(map)
    local out = {}
    for k, v in pairs(map) do
        out[k] = v
    end
    return out
end

function Util.sortedKeys(map)
    local keys = {}
    for k in pairs(map) do
        keys[#keys + 1] = k
    end
    table.sort(keys)
    return keys
end

function Util.truncate(text, maxChars)
    text = tostring(text)
    if not utf8.len(text) then
        text = text:gsub('[\128-\255]', '?')
    end
    local cut = utf8.offset(text, maxChars + 1)
    return cut and text:sub(1, cut - 1) or text
end

-- Player names are user-controlled: strip colour codes and control characters before logging.
function Util.safeName(name)
    local text = tostring(name):gsub('%^%d', ''):gsub('%c', ' ')
    return Util.truncate(text, 64)
end

function Util.escapeMarkdown(text)
    text = Util.truncate((tostring(text):gsub('[\r\n]', ' ')), 100)
    text = text:gsub('([\\`*_~|>#%[%]%(%)])', '\\%1')
    return (text:gsub('@', '@\u{200B}'))
end

function Util.isArray(value)
    return type(value) == 'table' and (#value > 0 or next(value) == nil)
end

function Util.deepEqual(a, b)
    if type(a) ~= 'table' or type(b) ~= 'table' then
        return a == b
    end
    for k, v in pairs(a) do
        if not Util.deepEqual(v, b[k]) then
            return false
        end
    end
    for k in pairs(b) do
        if a[k] == nil then
            return false
        end
    end
    return true
end

-- Replace dst's contents with src's while keeping dst's nested map tables, so modules holding them see the change.
function Util.replaceInto(dst, src)
    for key in pairs(dst) do
        if src[key] == nil then
            dst[key] = nil
        end
    end
    for key, value in pairs(src) do
        if type(value) == 'table' and type(dst[key]) == 'table' and not Util.isArray(value) then
            Util.replaceInto(dst[key], value)
        else
            dst[key] = value
        end
    end
end

function Util.urlEncode(text)
    return (
        tostring(text):gsub('[^A-Za-z0-9%-._~]', function(char)
            return string.format('%%%02X', string.byte(char))
        end)
    )
end

function Util.isHttpUrl(value)
    return type(value) == 'string' and value:match("^https?://[%w%-%._~:/%?#%[%]@!%$&'%(%)%*%+,;=%%]+$") ~= nil
end

function Util.now()
    return GetGameTimer()
end

function Util.newLogger(prefix, debugEnabled)
    local secrets = {}
    local logger = { debugEnabled = debugEnabled == true }

    local function scrub(message)
        message = tostring(message)
        for i = 1, #secrets do
            local secret = secrets[i]
            local first, last = message:find(secret, 1, true)
            while first do
                message = message:sub(1, first - 1) .. '[redacted]' .. message:sub(last + 1)
                first, last = message:find(secret, first + 10, true)
            end
        end
        return message
    end

    local function emit(level, color, message)
        print(('^%s[%s] %s^7 %s'):format(color, prefix, level, scrub(message)))
    end

    function logger.addSecret(secret)
        if type(secret) == 'string' and #secret >= 8 then
            secrets[#secrets + 1] = secret
        end
    end

    function logger.info(message)
        emit('info', '5', message)
    end
    function logger.warn(message)
        emit('warn', '3', message)
    end
    function logger.error(message)
        emit('error', '1', message)
    end
    function logger.debug(message)
        if logger.debugEnabled then
            emit('debug', '6', message)
        end
    end

    return logger
end

-- Shows an ox_lib notification in the top right corner of the player's screen.
function Util.notify(src, title, message)
    message = tostring(message):gsub('%^%d', '')
    local duration = math.min(20000, math.max(5000, #message * 60))
    -- ox_lib renders markdown, and messages can hold player names: escape it, but keep line breaks
    message = message:gsub('[\\`*_~<>%[%]!#|&]', '\\%0'):gsub('\n', '  \n')
    TriggerClientEvent('ox_lib:notify', src, {
        title = title,
        description = message,
        type = 'inform',
        position = 'top-right',
        duration = duration,
    })
end

local MAX_NOTIFY_LINES = 20

-- For command output. The console gets every line at once; a player gets them together in one notification
-- when send() is called. Returns reply, send.
function Util.replier(src, title)
    if src == 0 then
        return print, function() end
    end
    local lines = {}
    local function reply(message)
        lines[#lines + 1] = tostring(message)
    end
    local function send()
        if #lines == 0 then
            return
        end
        local text = table.concat(lines, '\n', 1, math.min(#lines, MAX_NOTIFY_LINES))
        if #lines > MAX_NOTIFY_LINES then
            text = ('%s\n...and %d more. Use the server console to see everything'):format(text, #lines - MAX_NOTIFY_LINES)
        end
        lines = {}
        Util.notify(src, title, text)
    end
    return reply, send
end

Shepherd.Util = Util
