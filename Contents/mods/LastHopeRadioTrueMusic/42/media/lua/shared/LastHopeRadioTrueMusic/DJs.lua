-- LastHopeDJ: put your own DJ on Last Hope Radio (100.4). They take shifts, from their own place, with their own
-- personality, lines and story. Between shifts Milo has the station. A DJ needs no recordings: lines without one show as
-- subtitles over radio chatter.
--
-- Put the file in your mod's media/lua/shared folder, so the server and every player have the same lines:
--
--   if getActivatedMods():contains("\\LastHopeRadioTrueMusic") then
--       require "LastHopeRadioTrueMusic/DJs"
--       LastHopeDJ.add({
--           id = "roxy", name = "Roxy Vance", location = "the Rusty Rifle in Muldraugh",
--           hours = { 21, 1 },                         -- on the air from 21:00 to 1:00
--           days = { min = 3 },                        -- optional; day 1 is July 10, 1993, and 2 is the earliest
--           personality = { talk = 0.6,                -- 0 hardly talks, 1 talks after every song
--                           favorites = { "johnny cash", "outlaw" } },   -- words in song titles and artists they pick more often
--           lines = {
--               signon  = { "Evening, Knox. {name} here, at {location}." },
--               signoff = { "That's me. Lock up." },
--               banter  = { "The jukebox still works. It only plays one song.", { "First line.", "Second line." } },
--               lore    = { { text = "The bridge went up tonight. We felt it here.", days = { min = 7, max = 8 }, once = true } },
--           },
--           story  = { "Someone knocked today.", "They knocked again.", "I opened the door." },   -- in order, one a day
--           events = { power_off = { "And there go the lights." } },
--       })
--   end
--
-- A line is text, a list of texts (shown one after another), or a table with `text` and any of:
--   sound    the name of a sound script with the recording      seconds  its length (an .ogg is measured)
--   days     { min =, max = }     once = true      weight (1 is normal)
--   tod      "morning" "day" "evening" "night"     weather  "clear" "rain" "storm" "fog" "snow" "hot" "cold"
--   season   "spring" "summer" "fall" "winter"     power, water  "on" "off"
-- lines: signon, signoff, intro (before a song), shoutout and handover (what Milo says first) have a fixed place. Any other name
--   (banter, lore, news, weather, jokes...) is talk between songs.
-- events: power_off, water_off, storm_over, first_snow, helicopter, day3, day7, day30, day100.
-- {name}, {location}, {station} and {frequency} are filled in.
require "LastHopeRadio/SRS_Config"
require "LastHopeRadio/SRS_Catalog"

LastHopeDJ = LastHopeDJ or { VERSION = 1, djs = {}, order = {} }
local D = LastHopeDJ

local FIXED = { signon = true, signoff = true, intro = true, shoutout = true, handover = true, event = true, story = true }
local CONDS = { "tod", "weather", "season", "power", "water" }
-- Every DJ on this station does this one.
local SHOUT = { "Shout out to lilBubby.", "And a shout out to lilBubby, from {location}." }
local HANDOVER = { "That's me for a while. {name} has the board next, out at {location}.",
                   "I'm going to go feed the cat. Here's {name}, from {location}.",
                   "There's a light on at {location}. That means it's time for {name}." }
local TALK_P, SHOUT_P, INTRO_P, FAVORITE_P, RECENT = 0.5, 0.2, 0.3, 0.5, 6

---------------------------------------------------------------------------------------------------
-- Checking and adding
---------------------------------------------------------------------------------------------------
local function fill(dj, text)
    local words = { name = dj.name, location = dj.location or "somewhere in Knox County", station = "Last Hope Radio", frequency = "100.4" }
    return (string.gsub(text, "{(%a+)}", words))
end

-- One line as a catalog clip, or nil and what is wrong
local function makeClip(dj, kind, n, line)
    if type(line) == "string" then line = { text = line } end
    if type(line) ~= "table" then return nil, "a line is text or a table" end
    local text = line.text or line
    if type(text) == "string" then text = { text } end
    if type(text) ~= "table" or #text == 0 then return nil, "a line has no text" end
    local tags = { category = "guest", guest = dj.id, part = kind }
    for _, k in ipairs(CONDS) do tags[k] = line[k] end
    if line.days ~= nil then
        if type(line.days) ~= "table" or (line.days.min and not tonumber(line.days.min)) or (line.days.max and not tonumber(line.days.max)) then
            return nil, "days must be { min = number, max = number }"
        end
        tags.days = { min = tonumber(line.days.min), max = tonumber(line.days.max) }
    end
    tags.weight = tonumber(line.weight) or 1
    local clip = { id = "dj_" .. dj.id .. "_" .. kind .. "_" .. n, kind = "dj", tags = tags, lines = {}, once = line.once == true }
    local chars, ms = 0, 400
    for _, t in ipairs(text) do
        if type(t) ~= "string" then return nil, "a line's text must be text" end
        t = fill(dj, t)
        clip.lines[#clip.lines + 1] = { ms = ms, text = t }
        ms = ms + 900 + 62 * #t                                  -- reading time
    end
    clip.ms = ms + 600
    if line.sound ~= nil then
        if type(line.sound) ~= "string" then return nil, "sound must be the name of a sound" end
        clip.sound = line.sound
        local s = tonumber(line.seconds)
        if s and s > 0 then
            for _, l in ipairs(clip.lines) do l.ms = math.floor(l.ms * s * 1000 / clip.ms) end
            clip.ms = math.floor(s * 1000)
        else
            clip.measure = true
        end
    end
    return clip
end

local function makeAll(dj, kind, list, out, extra)
    if type(list) ~= "table" or list.text then list = { list } end
    for n, line in ipairs(list) do
        local clip, why = makeClip(dj, kind, n, line)
        if not clip then return kind .. " " .. n .. ": " .. why end
        for k, v in pairs(extra or {}) do clip.tags[k] = v end
        out[#out + 1] = clip
    end
end

local function check(def)
    if type(def) ~= "table" then return nil, "a DJ is a table" end
    local id = def.id
    if type(id) ~= "string" or not string.match(id, "^[%w_]+$") then return nil, "id must be letters, digits and _" end
    if D.djs[id] then return nil, id .. " is already on the station" end
    if type(def.name) ~= "string" or def.name == "" then return nil, "name is missing" end
    if def.location ~= nil and type(def.location) ~= "string" then return nil, "location must be text" end
    local h = def.hours
    local from, to = type(h) == "table" and tonumber(h[1]), type(h) == "table" and tonumber(h[2])
    if not from or not to or from < 0 or from > 24 or to < 0 or to > 24 or from == to then
        return nil, "hours must be { from, to }, such as { 21, 1 }"
    end
    local p = def.personality or {}
    if type(p) ~= "table" then return nil, "personality must be a table" end
    local talk = p.talk == nil and TALK_P or tonumber(p.talk)
    if not talk or talk < 0 or talk > 1 then return nil, "personality.talk must be a number from 0 to 1" end
    local dj = { id = id, name = def.name, location = def.location, from = from, to = to, talk = talk, favorites = {}, parts = {}, clips = {},
                 firstDay = math.max(2, type(def.days) == "table" and tonumber(def.days.min) or 2),
                 lastDay = type(def.days) == "table" and tonumber(def.days.max) or nil, about = def.about }
    if type(p.favorites) == "table" then
        for _, w in ipairs(p.favorites) do if type(w) == "string" and w ~= "" then dj.favorites[#dj.favorites + 1] = string.lower(w) end end
    end
    if def.lines ~= nil and type(def.lines) ~= "table" then return nil, "lines must be a table" end
    local lines, kinds = {}, {}
    for kind, list in pairs(def.lines or {}) do
        if type(kind) ~= "string" or not string.match(kind, "^[%w_]+$") then return nil, "lines needs names, such as lines.banter" end
        if kind == "event" or kind == "story" then return nil, "put " .. kind .. " beside lines, not in it" end
        lines[kind] = list
    end
    lines.shoutout = lines.shoutout or SHOUT
    lines.handover = lines.handover or HANDOVER
    for kind in pairs(lines) do kinds[#kinds + 1] = kind end
    table.sort(kinds)
    local made = {}
    for _, kind in ipairs(kinds) do
        local why = makeAll(dj, kind, lines[kind], made)
        if why then return nil, why end
    end
    if def.story then
        local why = makeAll(dj, "story", def.story, made)
        if why then return nil, why end
    end
    if def.events ~= nil and type(def.events) ~= "table" then return nil, "events must be a table" end
    for event, list in pairs(def.events or {}) do
        local why = makeAll(dj, "event_" .. tostring(event), list, made, { part = "event", on = event })
        if why then return nil, why end
    end
    for _, c in ipairs(made) do
        local part = FIXED[c.tags.part] and c.tags.part or "talk"
        dj.parts[part] = dj.parts[part] or {}
        table.insert(dj.parts[part], c)
        dj.clips[#dj.clips + 1] = c
    end
    if not dj.parts.talk and not dj.parts.story then return nil, "the DJ has nothing to say: add lines or a story" end
    return dj
end

-- Add a DJ. Returns true, or false and why.
function D.add(def)
    local dj, why = check(def)
    if not dj then
        print("[LHR] LastHopeDJ.add refused: " .. why .. (type(def) == "table" and def.name and " (" .. tostring(def.name) .. ")" or ""))
        return false, why
    end
    D.djs[dj.id] = dj
    D.order[#D.order + 1] = dj.id
    table.sort(D.order)
    for _, c in ipairs(dj.clips) do
        SRS_Catalog.clips[c.id] = c
        if SRS_Station and SRS_Station.ready then SRS_Station.catalog.clips[c.id] = c end      -- already on the air
    end
    print("[LHR] new DJ: " .. dj.name .. ", " .. dj.from .. " to " .. dj.to .. " o'clock, " .. #dj.clips .. " lines")
    return true
end

-- Take a DJ off the station. A line already on the air plays to its end.
function D.remove(id)
    if not D.djs[id] then return false end
    D.djs[id] = nil
    for i = #D.order, 1, -1 do if D.order[i] == id then table.remove(D.order, i) end end
    return true
end

function D.get(id) return D.djs[id] end

---------------------------------------------------------------------------------------------------
-- On the air. The scheduler calls this when its queue is empty; tools are its own functions.
---------------------------------------------------------------------------------------------------
local function onShift(dj, v)
    local day, hour = v.gday, v.hour
    local inside
    if dj.from < dj.to then inside = hour >= dj.from and hour < dj.to
    else
        inside = hour >= dj.from or hour < dj.to
        if hour < dj.to then day = day - 1 end                      -- after midnight it is still last night's shift
    end
    return inside and v.cal >= 2 and day >= dj.firstDay and (not dj.lastDay or day <= dj.lastDay)
end

-- Who has the board: whoever is on stays to the end of the shift; DJs with the same hours take turns by day.
local function whoIsOn(st, v)
    local due = {}
    for _, id in ipairs(D.order) do
        if onShift(D.djs[id], v) then
            if st.guestOn == id then return D.djs[id] end
            due[#due + 1] = D.djs[id]
        end
    end
    return due[v.gday % math.max(1, #due) + 1]
end

local function pick(S, T, mem, list)
    local items, total = {}, 0
    for _, c in ipairs(list or {}) do
        local fits = T.condScore(c.tags, S.view, {})
        if fits and not (c.once and mem.once[c.id]) then
            local w = c.tags.weight * 2 ^ fits
            for _, id in ipairs(mem.recent) do if id == c.id then w = w * 0.02 end end
            items[#items + 1] = { c = c, w = w }
            total = total + w
        end
    end
    local r = T.rand(S) * total
    for _, it in ipairs(items) do
        r = r - it.w
        if r < 0 then return it.c end
    end
    return items[#items] and items[#items].c
end

-- The length of a recording, the first time it is needed (the server's job; a player never asks).
local function measured(c)
    if not c.measure then return c end
    c.measure = nil
    pcall(function()
        local file = GameSounds.isKnownSound(c.sound) and GameSounds.getSound(c.sound):getRandomClip():getFile()
        local ms = file and file ~= "" and SRS_Music.lengthMs({ id = c.id, file = file, anyLength = true })
        if ms then c.ms = ms end
    end)
    return c
end

local function say(S, T, mem, c, reason)
    if not c then return false end
    measured(c)
    T.push(S, { id = c.id, kind = "dj", ms = c.ms, reason = reason, cat = "guest" })
    if c.once then mem.once[c.id] = true end
    mem.recent[#mem.recent + 1] = c.id
    while #mem.recent > RECENT do table.remove(mem.recent, 1) end
    return true
end

-- Songs whose title or artist holds one of the DJ's favorite words, worked out again when the song list changes
local function favorites(S, dj)
    local songs = S.idx.songs
    if dj.favFor == songs and dj.favCount == #songs then return dj.favSongs end
    local out = {}
    for _, c in ipairs(songs) do
        local hay = string.lower(c.tags.title or "") .. " " .. string.lower(c.tags.artist or "")
        for _, w in ipairs(dj.favorites) do
            if string.find(hay, w, 1, true) then out[#out + 1] = c; break end
        end
    end
    dj.favFor, dj.favCount, dj.favSongs = songs, #songs, out
    return out
end

local function song(S, T, dj)
    local all, q = S.idx.songs, S.state.queue
    if #dj.favorites > 0 then
        local fav = favorites(S, dj)
        if #fav >= 3 and T.rand(S) < math.min(FAVORITE_P, #fav / 20) then
            local few = {}
            for i, c in ipairs(fav) do few[i] = c end
            S.idx.songs = few                                        -- the same picker, so nothing repeats too soon
            local got = T.pushSong(S, false, dj.id .. "'s favorite")
            S.idx.songs = all
            for _, c in ipairs(fav) do                               -- the picker drops a song whose file is broken
                local kept = false
                for _, k in ipairs(few) do kept = kept or k == c end
                if not kept then T.removeValue(all, c) end
            end
            if got then return end
            table.remove(q)
        end
    end
    T.pushSong(S, false, dj.id .. ": song")
end

-- Fills the queue if a guest DJ is on. Returns false if the station is Milo's.
function D.fill(S, T)
    local st, v = S.state, S.view
    if #D.order == 0 and not st.guestOn then return false end
    st.guests = st.guests or {}
    local function memory(id)
        st.guests[id] = st.guests[id] or { story = 0, once = {}, recent = {} }
        return st.guests[id]
    end
    local dj = whoIsOn(st, v)
    local out = st.guestOn and st.guestOn ~= (dj and dj.id) and D.djs[st.guestOn]
    if st.guestOn and st.guestOn ~= (dj and dj.id) then
        st.guestOn = nil
        if out and say(S, T, memory(out.id), pick(S, T, memory(out.id), out.parts.signoff), out.id .. ": sign-off") and not dj then return true end
    end
    if not dj then return false end
    local mem = memory(dj.id)
    if st.guestOn ~= dj.id then
        st.guestOn = dj.id
        if not out and st.mode == "awake" then say(S, T, mem, pick(S, T, mem, dj.parts.handover), "Milo hands over to " .. dj.id) end
        say(S, T, mem, pick(S, T, mem, dj.parts.signon), dj.id .. ": sign-on")
        song(S, T, dj)
        return true
    end
    local talked = false
    for _, e in ipairs(st.pendingEvents) do                           -- the game's events; one without a line waits for Milo
        local mine = {}
        for _, c in ipairs(dj.parts.event or {}) do if c.tags.on == e then mine[#mine + 1] = c end end
        if say(S, T, mem, pick(S, T, mem, mine), dj.id .. ": event " .. e) then
            T.removeValue(st.pendingEvents, e)
            talked = true
            break
        end
    end
    if not talked and T.rand(S) < dj.talk * v.talk then
        local step = dj.parts.story and dj.parts.story[mem.story + 1]
        if step and mem.storyDay ~= v.gday and T.condScore(step.tags, v, {}) then
            talked = say(S, T, mem, step, dj.id .. ": story " .. (mem.story + 1))
            mem.story, mem.storyDay = mem.story + 1, v.gday
        else
            talked = say(S, T, mem, pick(S, T, mem, dj.parts.talk), dj.id .. ": talk")
        end
    end
    if talked and T.rand(S) < SHOUT_P then say(S, T, mem, pick(S, T, mem, dj.parts.shoutout), dj.id .. ": shout-out") end
    if T.rand(S) < INTRO_P then say(S, T, mem, pick(S, T, mem, dj.parts.intro), dj.id .. ": intro") end
    song(S, T, dj)
    return true
end
