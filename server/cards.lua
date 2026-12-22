Shepherd = Shepherd or {}

local Util = Shepherd.Util
local Cards = {}

Cards.PLAY_SUBMIT_ID = 'shepherd_play'

local function text(value, size, weight)
    return {
        type = 'TextBlock',
        text = value,
        wrap = true,
        size = size or 'Medium',
        weight = weight or 'Default',
        horizontalAlignment = 'Center',
    }
end

local function linkActions(discordLink, websiteLink)
    local actions = {}
    if Util.isHttpUrl(discordLink) then
        actions[#actions + 1] = { type = 'Action.OpenUrl', title = 'Discord', url = discordLink }
    end
    if Util.isHttpUrl(websiteLink) then
        actions[#actions + 1] = { type = 'Action.OpenUrl', title = 'Website', url = websiteLink }
    end
    return actions
end

local function card(body, actions)
    local doc = {
        type = 'AdaptiveCard',
        ['$schema'] = 'http://adaptivecards.io/schemas/adaptive-card.json',
        version = '1.4',
        body = body,
    }
    if #actions > 0 then
        doc.actions = actions
    end
    return doc
end

function Cards.splash(splash)
    local body = {}
    if Util.isHttpUrl(splash.headerImage) then
        body[#body + 1] = { type = 'Image', url = splash.headerImage, horizontalAlignment = 'Center' }
    end
    if splash.title ~= '' then
        body[#body + 1] = text(splash.title, 'ExtraLarge', 'Bolder')
    end
    if splash.heading ~= '' then
        body[#body + 1] = text(splash.heading, 'Large', 'Bolder')
    end
    if splash.subheading ~= '' then
        body[#body + 1] = text(splash.subheading)
    end
    return card(body, linkActions(splash.discordLink, splash.websiteLink))
end

function Cards.notInGuild(options, reason)
    local headline = reason == 'no_discord' and 'We could not detect Discord on your FiveM client.'
        or 'You were not detected in our Discord!'
    local hint = reason == 'no_discord'
            and 'Open the Discord desktop app, then restart FiveM to link it. You can still press Play.'
        or 'Please join using the button below, then press Play. Have fun!'
    local actions = linkActions(options.discordLink, options.websiteLink)
    table.insert(actions, 1, {
        type = 'Action.Submit',
        title = 'Play',
        id = Cards.PLAY_SUBMIT_ID,
        data = { submitId = Cards.PLAY_SUBMIT_ID },
    })
    return card({
        text('Welcome to ' .. options.serverName, 'ExtraLarge', 'Bolder'),
        text(headline, 'Large', 'Bolder'),
        text(hint),
    }, actions)
end

Shepherd.Cards = Cards
