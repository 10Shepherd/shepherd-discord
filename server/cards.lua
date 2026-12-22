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

local function linkActions(discordLink, websiteLink, t)
    local actions = {}
    if Util.isHttpUrl(discordLink) then
        actions[#actions + 1] = { type = 'Action.OpenUrl', title = t('BUTTON_DISCORD'), url = discordLink }
    end
    if Util.isHttpUrl(websiteLink) then
        actions[#actions + 1] = { type = 'Action.OpenUrl', title = t('BUTTON_WEBSITE'), url = websiteLink }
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

function Cards.splash(splash, t)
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
    return card(body, linkActions(splash.discordLink, splash.websiteLink, t))
end

function Cards.notInGuild(options, reason, t)
    local noDiscord = reason == 'no_discord'
    local headline = t(noDiscord and 'CARD_NO_DISCORD_TITLE' or 'CARD_NOT_MEMBER_TITLE')
    local hint = t(noDiscord and 'CARD_NO_DISCORD_HINT' or 'CARD_NOT_MEMBER_HINT')
    local actions = linkActions(options.discordLink, options.websiteLink, t)
    table.insert(actions, 1, {
        type = 'Action.Submit',
        title = t('BUTTON_PLAY'),
        id = Cards.PLAY_SUBMIT_ID,
        data = { submitId = Cards.PLAY_SUBMIT_ID },
    })
    return card({
        text(t('CARD_WELCOME', { SERVER = options.serverName }), 'ExtraLarge', 'Bolder'),
        text(headline, 'Large', 'Bolder'),
        text(hint),
    }, actions)
end

Shepherd.Cards = Cards
