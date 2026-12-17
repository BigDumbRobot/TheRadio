-- LastHopeMusic: add songs from any mod to Last Hope Radio. True Music packs need nothing: they are found by themselves.
-- Call it while your Lua files load, or at any time later (on the server in multiplayer; calling it everywhere is fine).
--
--   if getActivatedMods():contains("\\LastHopeRadioTrueMusic") then require "LastHopeRadioTrueMusic/API" end
--   if LastHopeMusic then
--       LastHopeMusic.add("MySongSound")                                     -- a sound from your sound script
--       LastHopeMusic.add({ sound = "MyOther", title = "Blue Road", artist = "The Band", seconds = 184 })
--       LastHopeMusic.addSource("My mod", function() return { ... } end)     -- asked once, when the station starts
--       LastHopeMusic.remove("SomeSound")                                    -- never play it, True Music songs included
--   end
--
-- Fields: sound (required: the name of a sound script, the same on the server and every client), title, artist,
-- seconds (needed only if the sound is not an .ogg file; an .ogg is measured), and optional hints for when it fits:
-- genre (any word), energy (1 calm to 5 driving), tod ("morning", "day", "evening", "night"), weather ("clear", "rain",
-- "storm", "fog", "snow", "hot", "cold"), season ("spring", "summer", "fall", "winter"). Each hint may also be a list.

LastHopeMusic = LastHopeMusic or { VERSION = 1, songs = {}, order = {}, removed = {}, sources = {} }
local A = LastHopeMusic

local HINTS = { "tod", "weather", "season" }

-- -> entry, or nil and what is wrong with it
local function check(song)
    if type(song) == "string" then song = { sound = song } end
    if type(song) ~= "table" then return nil, "a song is a sound name or a table" end
    local sound = song.sound
    if type(sound) ~= "string" or sound == "" then return nil, "sound is missing" end
    local e = { sound = sound, tags = {} }
    if song.seconds ~= nil then
        local s = tonumber(song.seconds)
        if not s or s < 1 or s > 7200 then return nil, "seconds must be a number from 1 to 7200" end
        e.ms = math.floor(s * 1000)
    end
    for _, k in ipairs({ "title", "artist", "genre" }) do
        if song[k] ~= nil then
            if type(song[k]) ~= "string" then return nil, k .. " must be text" end
            e.tags[k] = song[k]
        end
    end
    if song.energy ~= nil then
        local n = tonumber(song.energy)
        if not n or n < 1 or n > 5 then return nil, "energy must be a number from 1 to 5" end
        e.tags.energy = n
    end
    for _, k in ipairs(HINTS) do
        local v = song[k]
        if type(v) == "string" then v = { v } end
        if v ~= nil then
            if type(v) ~= "table" then return nil, k .. " must be text or a list" end
            e.tags[k] = v
        end
    end
    return e
end

-- Add one song. Returns true, or false and why.
function A.add(song)
    local e, why = check(song)
    if e and A.songs[e.sound] then e, why = nil, "already added" end
    if not e then
        print("[LHR] LastHopeMusic.add refused: " .. why .. (type(song) == "table" and " (" .. tostring(song.sound) .. ")" or ""))
        return false, why
    end
    A.removed[e.sound] = nil
    A.songs[e.sound] = e
    A.order[#A.order + 1] = e.sound
    if SRS_Station and SRS_Station.addSong then SRS_Station.addSong(e) end     -- already on the air: joins the rotation now
    return true
end

-- Add a list of songs. Returns how many were accepted.
function A.addMany(list)
    local n = 0
    if type(list) ~= "table" then return 0 end
    for _, song in ipairs(list) do
        if A.add(song) then n = n + 1 end
    end
    return n
end

-- fn returns a list of songs. It is asked when the station starts, so it can build the list from other mods' data.
function A.addSource(name, fn)
    if type(fn) ~= "function" then return false, "the second argument must be a function" end
    A.sources[#A.sources + 1] = { name = tostring(name), fn = fn }
    if SRS_Station and SRS_Station.ready then A.askSources() end
    return true
end

-- Keep a song off the air, whoever added it.
function A.remove(sound)
    if type(sound) ~= "string" then return false end
    A.removed[sound] = true
    if A.songs[sound] then
        A.songs[sound] = nil
        for i = #A.order, 1, -1 do if A.order[i] == sound then table.remove(A.order, i) end end
    end
    if SRS_Station and SRS_Station.removeSong then SRS_Station.removeSong(sound) end
    return true
end

-- Used by the station. A source that fails is logged and skipped.
function A.askSources()
    local waiting = A.sources
    A.sources = {}
    for _, s in ipairs(waiting) do
        local ok, list = pcall(s.fn)
        if ok then
            print("[LHR] music source " .. s.name .. ": " .. A.addMany(list) .. " songs")
        else
            print("[LHR] music source " .. s.name .. " failed: " .. tostring(list))
        end
    end
end
