-- Shout-outs to lilBubby. Text lines (no recordings): they show as subtitles over quiet radio chatter.
-- Station.lua rolls one at the start of a DJ break. Lines with days = { max = 2 } are Milo's first, nervous days.
require "LastHopeRadio/SRS_Catalog"

TheRadioShoutouts = TheRadioShoutouts or {}
local T = TheRadioShoutouts

local LINES = {
    milo = {
        { "Um, shout out to lilBubby.", "I've never done a shout out before. I think that was one.", days = { max = 2 } },
        { "There's a note here. It says, shout out to lilBubby.", "So. That's done. I did the note.", days = { max = 2 } },
        { "Shout out to lilBubby.", days = { min = 3 } },
        { "Quick one before we go on. Shout out to lilBubby.", "You know what you did.", days = { min = 3 } },
        { "Shout out to lilBubby, wherever you are tonight.", "The cat says hi too. Well, he blinked.", days = { min = 3 } },
        { "Hey, shout out to lilBubby.", "That's it. That's the whole announcement.", days = { min = 3 } },
        { "I promised myself I'd say this on the air.", "Shout out to lilBubby. Okay. I feel better.", days = { min = 3 } },
        { "Big Doug is running smooth, and I'm in a good mood.", "So, shout out to lilBubby.", days = { min = 3 } },
    },
    hal = {
        { "And a big shout out to lilBubby this fine day." },
        { "Before I forget, folks, shout out to lilBubby.", "Good people. Always have been." },
        { "Shout out to lilBubby. Thanks for listening, friend." },
    },
}

T.clips = { milo = {}, hal = {} }
for voice, list in pairs(LINES) do
    for n, line in ipairs(list) do
        local clip = { id = "radio_shout_" .. voice .. "_" .. n, kind = "dj", lines = {}, days = line.days,
                       tags = { category = "radio_shoutout", voice = voice } }
        local ms = 400
        for _, text in ipairs(line) do
            clip.lines[#clip.lines + 1] = { ms = ms, text = text }
            ms = ms + 900 + 62 * #text                     -- reading time
        end
        clip.ms = ms + 600
        SRS_Catalog.clips[clip.id] = clip
        T.clips[voice][n] = clip
    end
end

-- A shout-out for `voice` ("milo" or "hal") that fits the day, or nil. rand() returns 0..1.
function T.pick(voice, v, rand)
    local fits = {}
    for _, c in ipairs(T.clips[voice] or {}) do
        local d = c.days
        if not d or ((not d.min or v.gday >= d.min) and (not d.max or v.gday <= d.max)) then fits[#fits + 1] = c end
    end
    if #fits == 0 then return nil end
    return fits[math.min(#fits, math.floor(rand() * #fits) + 1)]
end
