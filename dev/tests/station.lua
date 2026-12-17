-- The add-on on top of the real Last Hope Radio download, against a stand-in for the game.
--   bash dev/tests/run.sh
-- A file in this mod replaces the one with the same path in Last Hope Radio, as in the game.
-- Checks the song list and lengths, the music API, 45 game days on the air, and playback on a radio.
-- An offline pass does not show that it works in the game.
WORK = WORK or arg[1]
local ROOTS = { WORK .. "/addon/42/media/lua/", WORK .. "/base/42/media/lua/" }
local failed = 0
local function check(name, ok, info)
    if not ok then failed = failed + 1 end
    realPrint((ok and "PASS " or "FAIL ") .. name .. (info and ("   " .. tostring(info)) or ""))
end
realPrint = realPrint or print
local logs = {}
print = function(s) logs[#logs + 1] = s end
local function logged(text)
    for _, l in ipairs(logs) do if string.find(l, text, 1, true) then return true end end
    return false
end

---------------------------------------------------------------- stand-in for the game
local function list(t) return { size = function() return #t end, get = function(_, i) return t[i + 1] end } end
local realMs, hour, day = 1000000, 9, 0
local handlers = {}
Events = setmetatable({}, { __index = function(t, k)
    handlers[k] = {}
    local e = { Add = function(f) handlers[k][#handlers[k] + 1] = f end }
    rawset(t, k, e)
    return e
end })
local function fire(k, ...) for _, f in ipairs(handlers[k] or {}) do f(...) end end
isClient, isServer = function() return false end, function() return false end
isGamePaused = function() return false end
getTimestampMs = function() return realMs end
ZombRand = function(a, b) return a + 4242 end
SandboxVars = { LastHopeRadio = {}, TrueMusicRadio = {}, ElecShutModifier = 99, WaterShutModifier = 99 }
DynamicRadio = { channels = {}, cache = {} }
local saved = {}
ModData = { getOrCreate = function(k) saved[k] = saved[k] or {}; return saved[k] end,
            exists = function(k) return saved[k] ~= nil end, get = function(k) return saved[k] end }
getGameTime = function() return {
    getTimeOfDay = function() return hour end, getWorldAgeHours = function() return day * 24 + hour - 9 end,
    getYear = function() return 1993 end, getMonth = function() return 6 end, getDay = function() return 8 + day end,
    getNightsSurvived = function() return day end, getHelicopterDay1 = function() return 6 end } end
getSandboxOptions = function() return { getTimeSinceApo = function() return 1 end } end
getWorld = function() return { isHydroPowerOn = function() return true end } end
getClimateManager = function() return {
    getRainIntensity = function() return 0 end, getIsThunderStorming = function() return false end,
    getFogIntensity = function() return 0 end, getSnowIntensity = function() return 0 end,
    getTemperature = function() return 20 end, getSeasonName = function() return "Summer" end } end
getText = function(k) return k end
UIFont = {}
local names, files = {}, {}
GameSounds = { isKnownSound = function(k) return files[k] ~= nil end,
    getSound = function(k) return { getRandomClip = function() return { getFile = function() return files[k] end } end } end }
getScriptManager = function() return { getAllItems = function()
    local t = {}
    for k, n in pairs(names) do t[#t + 1] = { getName = function() return k end, getDisplayName = function() return n end } end
    return list(t)
end } end
if not getGameFilesInput then           -- the engine run (real Kahlua) brings the real byte reader
    local open
    getGameFilesInput = function(p)
        local f = io.open(p, "rb")
        if not f then return nil end
        open = f
        return { available = function() local c = f:seek(); local n = f:seek("end"); f:seek("set", c); return n - c end,
                 readInt = function()
                     local a, b, c, d = assert(f:read(4), "EOF"):byte(1, 4)
                     local v = ((a * 256 + b) * 256 + c) * 256 + d
                     return v >= 2147483648 and v - 4294967296 or v
                 end,
                 readUnsignedByte = function() return assert(f:read(1), "EOF"):byte() end,
                 skipBytes = function(_, n) f:seek("cur", n); return n end }
    end
    endFileInput = function() if open then open:close(); open = nil end end
end

local disk = { "junk", "123456 media/sound/known song.ogg" }      -- Zomboid/Lua/LastHopeRadio_songs.txt
getFileReader = function() local i = 0; return { readLine = function() i = i + 1; return disk[i] end, close = function() end } end
getFileWriter = function(_, _, append)
    assert(append == true, "would wipe the file")
    return { write = function(_, s) disk[#disk + 1] = string.gsub(s, "\n$", "") end, close = function() end }
end

---------------------------------------------------------------- packs
GlobalMusic = {}
local function song(key, name, file) GlobalMusic[key] = "x"; names[key] = name; files[key] = file end
song("CassetteOneA", "Cassette Band One - Song A", WORK .. "/a.ogg")
song("VinylOneA", "Vinyl Band One - Song A", WORK .. "/a2.ogg")            -- same song, other carrier
song("OneACD", "01 Song A - Band One (CD)", WORK .. "/a.ogg")              -- same file
song("CassetteBad", "Cassette Band Two - Bad", WORK .. "/bad.ogg")
song("CassetteGone", "Cassette Band Two - Gone", WORK .. "/gone.ogg")
song("CassetteBanned", "Cassette Band Two - Banned", WORK .. "/b.ogg")
GlobalMusic.CassetteNoSound = "x"
saved.TMRadioBlacklist = { "CassetteBanned" }

local loaded = {}
function require(p)
    if loaded[p] then return end
    loaded[p] = true
    for _, d in ipairs({ "shared/", "server/", "client/" }) do
        for _, root in ipairs(ROOTS) do if loadMod(root .. d .. p .. ".lua") then return end end
    end
    error("cannot load " .. p)
end
loadMod = loadMod or function(p)
    local f = io.open(p); if not f then return false end
    f:close(); dofile(p); return true
end

---------------------------------------------------------------- 1. songs and lengths
require "LastHopeRadio/SRS_Catalog"
local recorded = {}
for id, c in pairs(SRS_Catalog.clips) do recorded[id] = c.sound or true end
require "LastHopeRadio/SRS_Config"
require "LastHopeRadioTrueMusic/API"
-- another mod adds songs before the station exists
song("ModSong", nil, WORK .. "/b.ogg"); GlobalMusic.ModSong = nil
song("ModWav", nil, "x.wav"); GlobalMusic.ModWav = nil
song("LateSong", nil, WORK .. "/a.ogg"); GlobalMusic.LateSong = nil
check("API: a table", LastHopeMusic.add({ sound = "ModWav", title = "Blue Road", artist = "The Band", seconds = 184, energy = 2, tod = "night" }))
check("API: a list from a source", LastHopeMusic.addSource("test mod", function() return { "ModSong", { sound = "Nowhere", seconds = 60 } } end))
check("API: a failing source is survived", LastHopeMusic.addSource("broken mod", function() error("oops") end))
for _, bad in ipairs({ 5, "", { title = "x" }, { sound = "Q", seconds = "long" }, { sound = "Q", energy = 9 }, { sound = "Q", tod = 4 }, "ModWav" }) do
    local ok, why = LastHopeMusic.add(bad)
    check("API refuses: " .. tostring(why), ok == false and why ~= nil)
end
-- an album, as New Music packs store it: one item, several sounds
song("AlbumOwn", nil, "media/music/tunedeath.ogg"); GlobalMusic.AlbumOwn = nil
song("Album01", nil, WORK .. "/many1.ogg"); song("Album02", nil, WORK .. "/album2.ogg"); GlobalMusic.Album01, GlobalMusic.Album02 = nil, nil
GlobalMusic.AlbumCD = "nm_carrier_cd"
NMTrackCatalog = { entries = { ["Pack.AlbumCD"] = { tracks = { { sound = "AlbumOwn", label = "Death" }, { sound = "Album01", label = "Opener" }, { sound = "Album02", label = "The Outlaw Song" } } } } }
require "LastHopeRadioTrueMusic/DJs"
getActivatedMods = function() return { contains = function(_, id) return id == "\\LastHopeRadioTrueMusic" end } end
check("the example DJ loads", loadMod(WORK .. "/addon/../../../examples/ExampleDJ.lua") and LastHopeDJ.get("roxy") ~= nil)
check("its words are filled in", SRS_Catalog.clips.dj_roxy_signon_1.lines[1].text == "Evening, Knox. Roxy Vance, live from the Rusty Rifle in Muldraugh. Bar's closed. Radio's open.")
for _, bad in ipairs({ 7, {}, { id = "a b", name = "X" }, { id = "x" }, { id = "x", name = "X" }, { id = "x", name = "X", hours = { 5, 5 } },
                       { id = "x", name = "X", hours = { 1, 2 } }, { id = "x", name = "X", hours = { 1, 2 }, lines = { banter = { {} } } },
                       { id = "x", name = "X", hours = { 1, 2 }, personality = { talk = 4 }, story = "a" },
                       { id = "x", name = "X", hours = { 1, 2 }, lines = { banter = { { text = "a", days = 4 } } } },
                       { id = "roxy", name = "X", hours = { 1, 2 }, story = "a" } }) do
    local ok, why = LastHopeDJ.add(bad)
    check("DJ refused: " .. tostring(why), ok == false and why ~= nil)
end
require "LastHopeRadio/SRS_Station"
local pool = {}
local n = SRS_Music.addSongs(pool)
check("copies, blacklisted and silent entries are left out", n == 7 and pool.CassetteOneA and not pool.VinylOneA
      and not pool.OneACD and not pool.CassetteBanned, n .. " songs")
check("title and artist", pool.CassetteOneA.tags.title == "Band One - Song A" and pool.CassetteOneA.tags.artist == "band one")
check("API songs are in, with artist and length", pool.ModWav.tags.title == "The Band - Blue Road" and pool.ModWav.ms == 184000
      and SRS_Music.lengthMs(pool.ModSong) == SRS_Music.oggMs(WORK .. "/b.ogg") and not pool.Nowhere and logged("broken mod failed"))
check("album tracks are in, under their own titles", pool.Album01 and pool.Album02 and not pool.AlbumCD and not pool.AlbumOwn and pool.Album02.tags.title == "The Outlaw Song")
local a, b = SRS_Music.oggMs(WORK .. "/a.ogg"), SRS_Music.oggMs(WORK .. "/b.ogg")
check("ogg length 31.5 s", a and math.abs(a - 31500) <= 5, a)
check("ogg length 200.25 s at 48 kHz", b and math.abs(b - 200250) <= 5, b)
check("a broken or missing file is dropped", not SRS_Music.lengthMs(pool.CassetteBad) and not SRS_Music.lengthMs(pool.CassetteGone))
TMRadioServer = { CreatePlaylist = function() return { "CassetteBad" } end }
check("True Music Radio's own playlist is used", SRS_Music.addTrueMusic({}) == 3)   -- and the two album tracks
TMRadioServer = nil
for _, p in ipairs(REAL_OGGS or {}) do
    local ms, why = SRS_Music.oggMs(p[1])
    if not ms or math.abs(ms - p[2] * 1000) > 60 then check("real file " .. p[1], false, tostring(ms) .. " " .. tostring(why)) end
end
check("real pack files measured", true, #(REAL_OGGS or {}))

for i = 1, 40 do song("CassetteMany" .. i, "Cassette Artist " .. (i % 12) .. " - Tune " .. i, WORK .. "/many" .. i .. ".ogg") end
local oggMs = SRS_Music.oggMs
SRS_Music.oggMs = function(p)
    if string.find(p, "/many") then return 200000 end
    return oggMs(p)
end

---------------------------------------------------------------- 2. an old save, then 14 days on the air
saved.LastHopeRadio = { sched = { seed = 7, queue = { { kind = "song", id = "s0001_ai", ms = 5 }, { kind = "dj", id = "j001_ai", ms = 5 } },
    songHist = { "s0001_ai" }, playCount = { s0001_ai = 3 }, genreHist = { "country" }, lastEnergy = 5 } }
local MS_PER_H = 150000
local function tick(ms)
    realMs = realMs + ms
    hour = hour + ms / MS_PER_H
    if hour >= 24 then hour = hour - 24; day = day + 1 end
    fire("OnTickEvenPaused"); fire("OnTick")
end
tick(100); tick(100)
local S = SRS_Station
check("API: a song added on the air joins the rotation", LastHopeMusic.add("LateSong") and S.catalog.clips.LateSong ~= nil)
LastHopeMusic.add({ sound = "ModSong2", seconds = 100 })
LastHopeMusic.remove("CassetteMany1")
local reads = {}
local measure = SRS_Music.oggMs
SRS_Music.oggMs = function(p) reads[p] = (reads[p] or 0) + 1; return measure(p) end
check("the station starts on an old save", S.ready and S.seq == 1, logs[#logs])
local air, seq, last, repeats, hist = {}, 0, nil, 0, {}
local shout, shoutHal, songs, dj, silence, wrong, silentSong = 0, 0, 0, 0, 0, nil, false
local knox, ads, heard, order = {}, 0, {}, {}
local roxy = { n = 0, story = 0, talk = 0, shout = 0, on = 0, off = 0, over = 0, songs = 0 }
while day < 45 do
    if S.seq ~= seq then
        seq = S.seq
        local u, c = S.unit, S.clip
        if u.kind == "song" then
            songs = songs + 1
            for i = math.max(1, #hist - 20), #hist do if hist[i] == u.id then repeats = repeats + 1 end end
            hist[#hist + 1] = u.id
            heard[u.id] = true
            if u.id == "CassetteMany1" or (recorded[u.id] and not GameSounds.isKnownSound(u.id)) then wrong = u.id end
        elseif u.kind == "dj" then
            dj = dj + 1
            if c.tags.for_song or c.tags.match then wrong = u.id end
            local cat, g = c.tags.category, math.max(1, day)
            if cat == "guest" then
                local part, shift = c.tags.part, day
                roxy.n = roxy.n + 1
                if hour < 12 then shift = day - 1 end
                if not (hour >= 21 or hour < (part == "signoff" and 2.6 or 1.4)) or shift < 4 then roxy.bad = u.id .. string.format(" at %.1f on day %d", hour, day) end
                if part == "story" then
                    roxy.story = roxy.story + 1
                    if u.id ~= "dj_roxy_story_" .. roxy.story or roxy.day == day then roxy.bad = "story " .. u.id end
                    roxy.day = day
                elseif part == "shoutout" then roxy.shout = roxy.shout + 1
                elseif part == "signon" then roxy.on = roxy.on + 1
                elseif part == "signoff" then roxy.off = roxy.off + 1
                elseif part == "handover" then roxy.over = roxy.over + 1
                else roxy.talk = roxy.talk + 1 end
            elseif hour >= 21.5 and hour < 24 and day >= 4 and not string.find(tostring(S.md.sched.guestOn), "roxy") then
                roxy.bad = "Milo talks on her shift: " .. u.id
            end
            if cat == "knox" then
                if knox[u.id] then wrong = "twice: " .. u.id end
                knox[u.id] = g; order[#order + 1] = u.id
                local d = c.tags.days
                if d and (g < d.min or (d.max and g > d.max)) then wrong = u.id .. " on day " .. g end
            end
            if cat == "ad" then
                ads = ads + 1
                if c.tags.voice ~= "hal" then wrong = "ad voice" end
            end
            if cat == "ad_react" and heard.last ~= c.tags.after then wrong = "remark without its ad: " .. u.id end
            heard.last = u.id
            if c.tags.category == "shoutout" then
                if c.tags.voice == "hal" then shoutHal = shoutHal + 1 else shout = shout + 1 end
            end
        elseif u.kind == "silence" then silence = silence + 1
        else wrong = u.kind end
        local snap = S.snapshot()
        if u.kind == "song" and (not snap.title or snap.ms ~= c.ms) then wrong = "snapshot " .. u.id end
    end
    tick(1000)
end
check("songs and DJ air, no gaps", songs > 600 and dj > 600 and silence == 0, songs .. " songs, " .. dj .. " DJ clips, " .. silence .. " silences")
check("nothing that needs an AI song airs", wrong == nil, wrong)
check("no song repeats within the last 21 of 43", repeats == 0, repeats)
check("Milo shouts out lilBubby now and then", shout >= 3 and shout < dj / 10, shout .. " in 45 days")
local lost = nil
for id, c in pairs(S.catalog.clips) do
    if c.tags.after and c.kind == "dj" and not recorded[id] and not S.catalog.clips[c.tags.after] then lost = id end
end
check("every line that follows another finds it", lost == nil, lost)
local missed = {}
for id, c in pairs(S.catalog.clips) do
    if c.tags.category == "knox" and not knox[id] then missed[#missed + 1] = id end
end
table.sort(missed)
check("the Knox story airs, each line once, in its days", #order >= 34 and #missed <= 4, #order .. " lines; missed: " .. table.concat(missed, " "))
check("the added DJ keeps to the shift, and Milo stays out of it", roxy.bad == nil and roxy.n > 60, roxy.bad or roxy.n .. " lines")
check("signs on and off every night, with Milo handing over", roxy.on >= 38 and roxy.off >= 36 and roxy.over > 10, roxy.on .. " on, " .. roxy.off .. " off, " .. roxy.over .. " handed over")
check("tells the story in order, one part a day", roxy.story == 5, roxy.story)
check("and shouts out lilBubby", roxy.shout >= 3, roxy.shout)
check("Nashville ends after Zach", knox.knox_nashville_06 and knox.knox_nashville_06 > knox.knox_nashville_05, knox.knox_nashville_06)
check("old commercials with Milo's remark", ads > 8 and ads < 90, ads .. " in 45 days")
check("songs from other mods are played", heard.ModWav and heard.ModSong and heard.LateSong)
local again = nil
for p, k in pairs(reads) do if k > 1 then again = p .. " x" .. k end end
check("each song file is measured once", again == nil, again)
local lines = {}
for _, l in ipairs(disk) do lines[l] = (lines[l] or 0) + 1; if lines[l] > 1 then again = l end end
check("lengths are kept on disk, one line each", #disk > 30 and again == nil and lines["200250 " .. WORK .. "/b.ogg"] == 1, #disk)
check("a length already on disk is used without opening the file",
      SRS_Music.lengthMs({ id = "k", file = "media/sound/known song.ogg" }) == 123456 and not reads["media/sound/known song.ogg"])
check("the save holds no lengths", S.md.songMs == nil)
check("no errors logged", not logged("ERROR"))
do  -- Hal: his first day, over many seeds
    local days, hit = 60, 0
    for seed = 1, days do
        local sch = SRS_Scheduler.new(S.catalog, { seed = seed * 7919 })
        local t = 7
        while t < 23 do
            local u = sch:next({ hour = t, day = 0, cal = 0, weather = {}, season = "summer" })
            local c = S.catalog.clips[u.id]
            if c and c.tags.category == "shoutout" then
                if c.tags.voice == "hal" then hit = hit + 1 else hit = -9999 end
            end
            t = t + u.ms / MS_PER_H
        end
    end
    check("Hal shouts out lilBubby too, at random", hit > 10 and hit < days * 5, hit .. " in " .. days .. " runs of July 9")
end

---------------------------------------------------------------- 3. a radio next to the player
Keyboard = {}
isKeyDown = function() return false end
local playing, nextH, stopped = {}, 0, 0
local em = { playSoundImpl = function(_, nm) nextH = nextH + 1; playing[nextH] = { name = nm, vol = 1 }; return nextH end,
    stopSound = function(_, h) playing[h] = nil end, stopSoundByName = function() end,
    isPlaying = function(_, h) return playing[h] ~= nil end, setVolume = function(_, h, v) if playing[h] then playing[h].vol = v end end }
local sq = { getX = function() return 0 end, getY = function() return 0 end }
local shown = {}
local function radio(on)
    local r = { on = on }
    r.dd = { getIsTurnedOn = function() return r.on end, getChannel = function() return 100400 end, canBePoweredHere = function() return true end,
        getPower = function() return 1 end, getDeviceVolume = function() return 0.5 end, getEmitter = function() return em end,
        getParent = function() return { getSquare = function() return sq end, AddDeviceText = function(_, s) shown[#shown + 1] = s end } end,
        getIsTelevision = function() return false end, isVehicleDevice = function() return false end,
        isEmergencyBroadcast = function() return false end, isInventoryDevice = function() return false end,
        getDeviceVolumeRange = function() return 10 end, doReceiveSignal = function() end }
    r.getDeviceData = function() return r.dd end
    return r
end
local r1, r2 = radio(false), radio(false)
instanceof = function(o, k) return k == "IsoWaveSignal" end
local farOff, upstairs = radio(true), radio(true)
local function at(r, x, z) r.getX = function() return x end; r.getY = function() return 0 end; r.getZ = function() return z end end
at(r1, 1, 0); at(r2, 2, 0); at(farOff, 40, 0); at(upstairs, 1, 1)
getCell = function() mapSearched = true end
getZomboidRadio = function() return { getDevices = function() return list({ r1, r2, farOff, upstairs }) end } end
local player = { getInventory = function() return { getItems = function() return list({}) end } end, getPrimaryHandItem = function() end,
    getSecondaryHandItem = function() end, getVehicle = function() end, getX = function() return 0 end, getY = function() return 0 end,
    getZ = function() return 0 end, isDead = function() return false end, getSquare = function() return sq end }
getPlayer = function() return player end
getSpecificPlayer = function(i) if i == 0 then return player end end
getCore = function() return { getOptionMusicVolume = function() return 10 end } end
local music = 1
getSoundManager = function() return { setMusicVolume = function(_, v) music = v end } end
require "LastHopeRadio/SRS_Player"
Events.OnTick.Add(function() music = 1 end)                  -- True Music Radio resets the music volume every tick
fire("OnGameStart")
local function ours()
    local out = {}
    for _, p in pairs(playing) do if not string.find(p.name, "Radio", 1, true) then out[#out + 1] = p end end
    return out
end
local function run(ms) for _ = 1, ms / 50 do tick(50) end end
local function skipTo(kind)       -- the clock moves on with every skip: at night no DJ would ever come
    for _ = 1, 500 do
        hour = hour + 0.1
        if hour >= 24 then hour = hour - 24; day = day + 1 end
        S.skip()
        if S.unit.kind == kind and (kind ~= "song" or S.ms > 60000) then return end
    end
    error("no " .. kind .. " in 500 units, day " .. day .. ", hour " .. hour)
end
skipTo("song"); run(30000)
check("a radio that is off, far away or on another floor plays nothing", #ours() == 0)
check("no map squares are searched", not mapSearched)
r1.on = true; run(1000)
local o = ours()
check("tuning in mid-song starts the song", #o == 1 and o[1].name == S.unit.id and o[1].vol == 0.5, #o)
check("the song title is shown", shown[1] == "[img=music] " .. S.clip.tags.title .. " [img=music]", shown[1])
run(5000)
check("the game's own music is turned down, also with True Music Radio", music < 0.2, music)
r2.on = true; run(1000)
check("a second radio does not start an echo", #ours() == 1, #ours())
run(S.ms - (SRS_Config.now() - S.startClock) - 1000)
o = ours()
check("the late song fades out before the next unit", #o == 1 and o[1].vol < 0.25, o[1] and o[1].vol)
run(1500); r2.on = false
repeat skipTo("dj") until S.clip.sound
run(200)
o = ours()
check("the DJ is boosted, 2.5 x the radio's volume", #o == 1 and o[1].name == S.clip.sound and math.abs(o[1].vol - 1.25) < 0.001, o[1] and o[1].vol)
SandboxVars.LastHopeRadio.DjVolume = 100; run(100)
check("DJ volume option", math.abs(ours()[1].vol - 0.5) < 0.001)
skipTo("song"); run(200)
o = ours()
check("a recorded line keeps its recording", recorded.banter_microphone_01 == S.catalog.clips.banter_microphone_01.sound)
skipTo("song"); repeat skipTo("dj") until not S.clip.sound
shown = {}; run(2500)
local chatter = 0
for _, p in pairs(playing) do if p.name == "RadioTalk" then chatter = math.max(chatter, p.vol) end end
check("a line without a recording shows its text over quiet chatter", #ours() == 0 and shown[1] == S.clip.lines[1].text and math.abs(chatter - 0.2) < 0.001, chatter)
skipTo("song"); run(200)
chatter = 0
for _, p in pairs(playing) do if p.name == "RadioTalk" then chatter = math.max(chatter, p.vol) end end
check("then the chatter stops", chatter == 0, chatter)
o = ours()
check("on time, the song plays at the radio's volume", #o == 1 and o[1].name == S.unit.id and o[1].vol == 0.5)

check("a DJ can be taken off the air", LastHopeDJ.remove("roxy") and not LastHopeDJ.remove("roxy"))
LastHopeDJ.add({ id = "dawn", name = "Dawn", hours = { 0, 24 }, personality = { talk = 1 }, lines = { banter = { { text = "Recorded.", sound = "LateSong" }, { text = "Gone.", sound = "NoSuchSound" } } } })
local dawn = {}
for _ = 1, 60 do skipTo("dj"); if S.clip.tags.guest == "dawn" and S.clip.sound then
    run(300); dawn[S.unit.id] = { sound = ours()[1] and ours()[1].name, text = shown[#shown], ms = S.ms } end end
check("a DJ added on the air comes on, with a recording of measured length", dawn.dj_dawn_banter_1 and dawn.dj_dawn_banter_1.sound == "LateSong"
      and math.abs(dawn.dj_dawn_banter_1.ms - 31500) < 10)
check("a recording that does not exist falls back to its text", dawn.dj_dawn_banter_2 and dawn.dj_dawn_banter_2.sound == nil)
LastHopeDJ.remove("dawn")

---------------------------------------------------------------- 4. no packs at all
GlobalMusic, NMTrackCatalog, saved.LastHopeRadio = {}, nil, nil
LastHopeMusic.songs, LastHopeMusic.order = {}, {}
S.ready, S.seq = false, 0
shown = {}
day, hour = 20, 9
local talk = 0
tick(100); seq = 0
for _ = 1, 12000 do
    tick(100)
    if S.seq ~= seq then seq = S.seq; if S.unit.kind == "dj" then talk = talk + 1 end end
end
local told = false
for _, s in ipairs(shown) do if s == "UI_LastHopeRadio_NoMusic" then told = true end end
check("without packs the DJ still talks and the player is told why", talk > 3 and told and logged("no True Music songs found"), talk .. " DJ clips")
check("no errors logged at the end", not logged("ERROR") and not logged("FAILED"))
realPrint(failed == 0 and "ALL PASS" or (failed .. " FAILED"))
if os and os.exit then os.exit(failed == 0 and 0 or 1) end
