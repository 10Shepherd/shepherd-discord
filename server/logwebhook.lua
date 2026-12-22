Shepherd = Shepherd or {}

local Util = Shepherd.Util

-- Posts permission changes to a Discord channel webhook, one message every 2 seconds at most.
local LogWebhook = {}
LogWebhook.__index = LogWebhook

local MAX_BACKLOG = 50
local SEND_INTERVAL_MS = 2000
local GREEN, RED, BLUE = 5763719, 15548997, 3447003

function LogWebhook.isValidUrl(url)
    return type(url) == 'string'
        and (
            url:match('^https://discord%.com/api/webhooks/%d+/[%w_%-]+$') ~= nil
            or url:match('^https://discordapp%.com/api/webhooks/%d+/[%w_%-]+$') ~= nil
        )
end

function LogWebhook.new(opts)
    return setmetatable({
        url = opts.url,
        username = opts.username,
        logger = opts.logger,
        rt = opts.runtime,
        backlog = {},
        running = false,
    }, LogWebhook)
end

function LogWebhook.payload(username, change)
    local fields = {}
    if #change.added > 0 then
        fields[#fields + 1] = { name = 'Granted', value = '`' .. table.concat(change.added, '`, `') .. '`' }
    end
    if #change.removed > 0 then
        fields[#fields + 1] = { name = 'Revoked', value = '`' .. table.concat(change.removed, '`, `') .. '`' }
    end
    local color = #change.removed == 0 and GREEN or (#change.added == 0 and RED or BLUE)
    return {
        username = username,
        allowed_mentions = { parse = {} },
        embeds = {
            {
                title = 'Permissions updated',
                description = ('<@%s> **%s**'):format(change.discordId, Util.escapeMarkdown(change.playerName)),
                color = color,
                fields = fields,
                footer = { text = 'reason: ' .. change.context },
            },
        },
    }
end

function LogWebhook:post(change)
    if #self.backlog >= MAX_BACKLOG then
        table.remove(self.backlog, 1)
    end
    self.backlog[#self.backlog + 1] = self.rt.json.encode(LogWebhook.payload(self.username, change))
    if not self.running then
        self.running = true
        self.rt.createThread(function()
            while #self.backlog > 0 do
                local body = table.remove(self.backlog, 1)
                self.rt.send(self.url, function(status)
                    if status ~= 204 and status ~= 200 then
                        self.logger.debug(('log webhook returned HTTP %s'):format(tostring(status)))
                    end
                end, 'POST', body, { ['Content-Type'] = 'application/json' })
                self.rt.sleep(SEND_INTERVAL_MS)
            end
            self.running = false
        end)
    end
end

Shepherd.LogWebhook = LogWebhook
