-- The Radio on Last Hope Radio's station: the songs of the installed True Music packs instead of its AI songs,
-- shout-outs, added DJs and added songs. Nothing of Last Hope Radio is copied or replaced here: its scheduler and
-- station are global tables, and a few of their functions are wrapped.
--   TheRadioStation.addSong(entry) / removeSong(sound)   used by TheRadioMusic while the station is on the air
require "LastHopeRadio/SRS_Config"
require "LastHopeRadio/SRS_Catalog"
require "LastHopeRadio/SRS_Scheduler"
require "LastHopeRadio/SRS_Station"
require "TheRadio/API"
require "TheRadio/DJs"
require "TheRadio/Shoutouts"
require "TheRadio/Songs"

if isClient() then return end

local function log(msg) print("[The Radio] " .. tostring(msg)) end

local Sch, St = SRS_Scheduler, SRS_Station
if not (Sch and Sch.new and Sch.next and Sch.CFG and St and St.snapshot and SRS_Catalog and SRS_Catalog.clips) then
    log("ERROR: Last Hope Radio's station was not found, or it changed. The Radio is off.")
    return
end
local CFG = Sch.CFG
local SHOUT_P = 0.2          -- chance that a DJ break starts with a shout-out

TheRadioStation = TheRadioStation or {}
local R = TheRadioStation

---------------------------------------------------------------------------------------------------
-- Small helpers
---------------------------------------------------------------------------------------------------
local function rand(st)      -- own random stream in the save, so Last Hope Radio's running order is left alone
    local s = (math.floor(tonumber(st.radioSeed) or 777) * 16807) % 2147483647
    if s == 0 then s = 1 end
    st.radioSeed = s
    return (s - 1) / 2147483646
end

local function ring(list, v, cap)
    if v == nil then return end
    list[#list + 1] = v
    while #list > cap do table.remove(list, 1) end
end

local function removeValue(list, v)
    for i = #list, 1, -1 do if list[i] == v then table.remove(list, i) end end
end

local function todOf(hour)
    if hour >= 6 and hour < 11 then return "morning" end
    if hour >= 11 and hour < 17 then return "day" end
    if hour >= 17 and hour < 22 then return "evening" end
    return "night"
end

-- What added DJs and shout-outs need to know about the game right now
local function view(ctx)
    local w, any = {}, false
    for k, on in pairs(ctx.weather or {}) do if on then w[k] = true; any = true end end
    if not any then w.clear = true end
    local cal, hour = math.floor(ctx.cal or ctx.day or 0), ctx.hour or 0
    return { hour = hour, cal = cal, gday = math.max(1, cal), tod = todOf(hour), weather = w, season = ctx.season or "",
             power = ctx.power or "on", water = ctx.water or "on", talk = ctx.talk or 1 }
end

---------------------------------------------------------------------------------------------------
-- 1. The catalog: Last Hope Radio's DJ, and the True Music songs. Its AI songs, its sung jingles and the intros that
-- name those songs stay off the air.
---------------------------------------------------------------------------------------------------
-- Last Hope Radio keeps a song away when its genre has run too long or its artist played recently. Songs from packs
-- carry neither, so each gets its own; a pack with few artists would otherwise bring repeats.
local function distinctTags(clips, songs)
    local artists, n = {}, 0
    for _, c in ipairs(songs) do
        local a = c.tags.artist
        if a and not artists[a] then artists[a] = true; n = n + 1 end
    end
    local few = n < 4 * (CFG.artistGap or 3)
    for _, c in ipairs(songs) do
        c.tags.genre = c.tags.genre or ("~" .. c.id)
        if few or not c.tags.artist then c.tags.artist = "~" .. c.id end
    end
end

-- Runs whenever the station starts (once per game load). Songs from an earlier start are replaced.
local function prepare(catalog)
    local clips, drop = catalog.clips, {}
    for id, c in pairs(clips) do
        if c.kind == "song" or c.kind == "jingle" or (c.tags and c.tags.for_song) then drop[#drop + 1] = id end
    end
    for _, id in ipairs(drop) do clips[id] = nil end
    local added = {}
    local n = TheRadioSongs.addSongs(added)
    local songs = {}
    for id, c in pairs(added) do clips[id] = c; songs[#songs + 1] = c end
    distinctTags(clips, songs)
    if n == 0 then log("WARNING: no True Music songs found. Enable a True Music song pack; until then only the DJ talks.") end
    log("on the air: " .. n .. " songs; " .. #drop .. " of Last Hope Radio's songs, jingles and song intros left out")
end

-- A save can name clips that are gone (Last Hope Radio's own songs, a removed pack): forget them.
local function dropUnknown(catalog, st)
    for _, k in ipairs({ "songHist", "djHist", "jingleHist" }) do
        local keep = {}
        for _, id in ipairs(st[k] or {}) do if catalog.clips[id] then keep[#keep + 1] = id end end
        st[k] = keep
    end
    local queue, count = {}, {}
    for _, u in ipairs(st.queue or {}) do if not u.id or catalog.clips[u.id] then queue[#queue + 1] = u end end
    for id, k in pairs(st.playCount or {}) do if catalog.clips[id] then count[id] = k end end
    st.queue, st.playCount = queue, count
end

local schedNew = Sch.new
function Sch.new(catalog, state)
    if catalog == SRS_Catalog then prepare(catalog) end
    state = state or {}
    if state.seed == nil then state.seed = ZombRand(1, 2147483646) end      -- every save gets its own running order
    local S = schedNew(catalog, state)
    dropUnknown(catalog, S.state)
    return S
end

---------------------------------------------------------------------------------------------------
-- 2. What airs next
---------------------------------------------------------------------------------------------------
-- A song's real length, read once (TheRadioSongs keeps it). False if the song can't play: it is dropped.
local function measure(S, u)
    local c = S.catalog.clips[u.id]
    local ms = c and TheRadioSongs.lengthMs(c)
    if not ms then
        if c then removeValue(S.idx.songs, c) end
        return false
    end
    c.ms = ms
    c.segments = { { sound = c.id, ms = ms } }       -- Last Hope Radio plays a song as segments: here, one
    u.ms = ms
    return true
end

local function absorb(st, ctx)
    for _, e in ipairs(ctx.events or {}) do
        local have = false
        for _, p in ipairs(st.pendingEvents) do if p == e then have = true end end
        if not have then st.pendingEvents[#st.pendingEvents + 1] = e end
    end
end

-- A unit an added DJ queued: aired here, so Last Hope Radio's own DJ doesn't change shifts in the middle of it
local function guestUnit(S, st)
    local q = table.remove(st.queue, 1)
    if q.kind == "song" then
        local c = S.catalog.clips[q.id]
        local tags = c and c.tags or {}
        ring(st.songHist, q.id, math.max(1, math.floor(CFG.noRepeatFrac * #S.idx.songs)))
        ring(st.artistHist, tags.artist, CFG.otherHistCap)
        ring(st.genreHist, tags.genre, CFG.genreHistCap)
        st.playCount[q.id] = (st.playCount[q.id] or 0) + 1
    else
        ring(st.djHist, q.id, CFG.djHistCap)
    end
    local nxt = st.queue[1]
    return { id = q.id, kind = q.kind, ms = q.ms, reason = q.reason,
             padMs = (q.kind == "dj" and nxt and nxt.kind == "dj") and CFG.talkGapMs or nil }
end

-- Now and then a DJ break starts with a shout-out, from whoever has the board
local function shoutOut(S, st, u, v)
    if u.kind ~= "dj" or st.radioLast ~= "song" or st.mode ~= "awake" or st.lastLead then return end
    if rand(st) >= SHOUT_P then return end
    local c = TheRadioShoutouts.pick(S.halEra and "hal" or "milo", v, function() return rand(st) end)
    if not c then return end
    local nxt = st.queue[1]
    table.insert(st.queue, 1, { id = c.id, kind = "dj", ms = c.ms, reason = "shout-out", cat = "radio_shoutout",
                                padMs = (nxt and nxt.kind == "dj") and CFG.talkGapMs or nil })
    u.padMs = CFG.talkGapMs
end

local schedNext = Sch.next
function Sch:next(ctx)
    ctx = ctx or {}
    local st = self.state
    absorb(st, ctx)
    local v = view(ctx)
    for _ = 1, 50 do
        local u
        if #st.queue == 0 then pcall(TheRadioDJ.fill, self, v) end
        if st.queue[1] and st.queue[1].guest then
            u = guestUnit(self, st)
        else
            u = schedNext(self, ctx)
            shoutOut(self, st, u, v)
            if u.kind == "silence" and u.reason == "no song available" then
                st.songsSinceBreak = (st.songsSinceBreak or 0) + 1         -- no songs installed: the DJ still talks
            end
        end
        if u.kind ~= "song" or measure(self, u) then
            st.radioLast = u.kind
            return u
        end
    end
    return { kind = "silence", ms = CFG.silenceMs, reason = "no song can play" }
end

---------------------------------------------------------------------------------------------------
-- 3. What players are told: the song's title, and whether any music is installed
---------------------------------------------------------------------------------------------------
local snapshot = St.snapshot
function St.snapshot()
    local s = snapshot()
    if s then
        if s.kind == "song" and St.clip and St.clip.tags then s.title = St.clip.tags.title end
        if St.sched and #St.sched.idx.songs == 0 then s.noMusic = true end
    end
    return s
end

---------------------------------------------------------------------------------------------------
-- 4. Songs added or removed while the station is on the air
---------------------------------------------------------------------------------------------------
function R.addSong(e)
    if not (St.ready and St.sched) or SRS_Catalog.clips[e.sound] then return end
    local clip = TheRadioSongs.apiClip(e)
    if not clip then return end
    SRS_Catalog.clips[clip.id] = clip
    distinctTags(SRS_Catalog.clips, { clip })
    table.insert(St.sched.idx.songs, clip)
end

function R.removeSong(sound)
    if not (St.ready and St.sched) then return end
    local songs, queue = St.sched.idx.songs, St.sched.state.queue
    for i = #songs, 1, -1 do if songs[i].id == sound then table.remove(songs, i) end end
    for i = #queue, 1, -1 do if queue[i].id == sound then table.remove(queue, i) end end
end

function R.ready() return St.ready == true end

log("loaded")
