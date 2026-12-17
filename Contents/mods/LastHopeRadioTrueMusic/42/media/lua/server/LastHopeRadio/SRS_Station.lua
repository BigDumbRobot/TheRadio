-- Last Hope Radio station: runs in SP and on a dedicated server (never on an MP client).
-- Registers the 100.4 channel, drives the scheduler, and tells clients what is "on air".
-- Audio itself plays on the clients. The music comes from the installed True Music packs (SRS_Music).
require "LastHopeRadio/SRS_Config"
require "LastHopeRadio/SRS_Catalog"
require "LastHopeRadioTrueMusic/Scripts"
require "LastHopeRadioTrueMusic/DJs"
require "LastHopeRadio/SRS_Scheduler"
require "LastHopeRadio/SRS_Context"
require "LastHopeRadio/SRS_Music"

if isClient() then return end

SRS_Station = SRS_Station or {}
local S = SRS_Station
local C = SRS_Config
local log, dlog = C.log, C.dlog

C.now()   -- starts the pause-aware clock

local FREQ = C.frequency()
local UUID, EMRG_UUID = C.UUID, C.EMRG_UUID

-- ---------------------------------------------------------------- 1. channel registration
-- Vanilla's emergency channel picks a random frequency in 88000..108000 and would sometimes land on ours.
-- Narrow its range to the larger side that excludes our frequency (100400 -> {88000, 100200}).
if DynamicRadio and DynamicRadio.channels then
    local found = false
    for _, c in ipairs(DynamicRadio.channels) do
        if c.uuid == EMRG_UUID and type(c.freq) == "table" then
            local lo, hi = c.freq[1], c.freq[2]
            if FREQ >= lo - 200 and FREQ <= hi + 200 then
                if FREQ - 200 - lo >= hi - (FREQ + 200) then c.freq = {lo, FREQ - 200}
                else c.freq = {FREQ + 200, hi} end
                log("narrowed emergency channel range to " .. c.freq[1] .. ".." .. c.freq[2])
            end
        end
        if c.uuid == UUID then found = true end
    end
    if not found then
        table.insert(DynamicRadio.channels, {
            name = "Last Hope Radio", freq = FREQ, category = "Radio",
            uuid = UUID, register = true,
        })
        log("registered channel at " .. FREQ .. " (sandbox " .. tostring(C.sv().Frequency) .. ")")
    end
else
    log("ERROR: DynamicRadio.channels not found")
end

if Events.OnLoadRadioScripts then
    Events.OnLoadRadioScripts.Add(function()
        local ok, err = pcall(function()
            local e, s = DynamicRadio.cache[EMRG_UUID], DynamicRadio.cache[UUID]
            dlog("emergency freq=" .. tostring(e and e:GetFrequency()) .. " station freq=" .. tostring(s and s:GetFrequency()))
            if e and s and e:GetFrequency() == s:GetFrequency() then
                log("WARNING: emergency channel collided with our frequency (old save?). Last Hope Radio will be dropped.")
            end
        end)
        if not ok then dlog("collision check error: " .. tostring(err)) end
    end)
end

-- ---------------------------------------------------------------- 2. state
S.seq = 0
S.ready = false
S.unit = nil        -- scheduler unit {id, kind, ms, reason}
S.clip = nil        -- catalog clip for song/dj
S.ms = 0            -- duration of the current unit
S.startClock = 0    -- C.now() at which the current unit started (carries overshoot, so no drift)
local lastPoll, lastCheck = 0, 0
local INIT_RETRY_MS = 10000
local nextInit = 0   -- after a failed init, wait before retrying so an error cannot flood the log every tick

-- What the station may air: the DJ clips, plus the True Music songs. Last Hope Radio's own songs, its sung jingles and the
-- intros that announce those songs by name stay off the air.
local function stationCatalog()
    local clips = {}
    for id, c in pairs(SRS_Catalog.clips) do
        if c.kind == "dj" and not (c.tags and c.tags.for_song) then clips[id] = c end
    end
    if SRS_Music.addSongs(clips) == 0 then
        log("WARNING: no True Music songs found. Enable a True Music song pack; until then only the DJ airs.")
    end
    return { clips = clips, songMs = SRS_Music.lengthMs }
end

local function init()
    local ok, err = pcall(function()
        S.md = ModData.getOrCreate(C.MODULE)       -- persisted with the save
        S.md.sched = S.md.sched or { seed = ZombRand(1, 2147483646) }    -- every save gets its own running order
        S.catalog = stationCatalog()
        S.sched = SRS_Scheduler.new(S.catalog, S.md.sched)
    end)
    if not ok then log("ERROR init: " .. tostring(err)); return false end
    S.ready = true
    log("station ready (True Music add-on), frequency " .. FREQ)
    return true
end

-- LastHopeMusic.add / remove while the station is on the air
function S.addSong(e)
    if not S.ready or S.catalog.clips[e.sound] then return end
    local clip = SRS_Music.apiClip(e)
    if clip then
        S.catalog.clips[clip.id] = clip
        table.insert(S.sched.idx.songs, clip)
    end
end

function S.removeSong(sound)
    if not S.ready then return end
    local songs, queue = S.sched.idx.songs, S.md.sched.queue
    for i = #songs, 1, -1 do if songs[i].id == sound then table.remove(songs, i) end end
    for i = #queue, 1, -1 do if queue[i].id == sound then table.remove(queue, i) end end
end

function S.snapshot()
    if S.seq == 0 then return nil end
    local freq = FREQ
    pcall(function()   -- an old save may carry a different frequency than the sandbox (DynamicRadio persists it)
        local ch = DynamicRadio.cache[UUID]
        if ch then freq = ch:GetFrequency() end
    end)
    return {seq = S.seq, id = S.unit.id, kind = S.unit.kind, ms = S.ms, freq = freq,
            title = S.unit.kind == "song" and S.clip.tags.title or nil,
            noMusic = #S.sched.idx.songs == 0 or nil,
            elapsedMs = math.max(0, C.now() - S.startClock)}
end

local function broadcast(args)
    if isServer() then
        local ok, err = pcall(sendServerCommand, C.MODULE, "now", args)
        if not ok then log("sendServerCommand error: " .. tostring(err)) end
    elseif SRS_Player and SRS_Player.onNow then
        SRS_Player.onNow(args)    -- SP: same VM, call the client handler directly
    end
end

-- ---------------------------------------------------------------- 3. unit selection
local function silence(ms, why)
    return {id = nil, kind = "silence", ms = ms or 60000, reason = why or "silence"}
end

local function pickNext()
    local ok, unit = pcall(function() return S.sched:next(SRS_Context.build(S.md)) end)
    if not ok then
        log("ERROR scheduler: " .. tostring(unit))
        return silence(10000, "scheduler error")
    end
    if type(unit) ~= "table" then return silence(10000, "no unit") end
    if unit.kind == "silence" then
        unit.ms = unit.ms or 60000
        return unit
    end
    local clip = unit.id and S.catalog.clips[unit.id]
    if not clip or clip.kind ~= unit.kind then
        log("ERROR unknown clip " .. tostring(unit.id))
        return silence(10000, "unknown clip")
    end
    return unit
end

local function beginUnit()
    S.unit = pickNext()
    S.clip = S.unit.id and S.catalog.clips[S.unit.id] or nil
    S.ms = S.unit.ms + (S.unit.padMs or 0)   -- padMs: short pause before the next DJ clip
end

local function announce()
    S.seq = S.seq + 1
    local a = S.snapshot()
    dlog("seq=" .. S.seq .. " kind=" .. tostring(S.unit.kind) .. " id=" .. tostring(S.unit.id) ..
         " ms=" .. S.ms .. " reason=" .. tostring(S.unit.reason))
    broadcast(a)
end

local function advance(t)
    -- carry the overshoot so unit boundaries do not drift; if we fell far behind (hitch) restart from now
    S.startClock = S.startClock + S.ms
    if t - S.startClock > 2000 then S.startClock = t end
    beginUnit()
    announce()
end

-- debug: skip to the next scheduler unit
function S.skip()
    if S.seq == 0 then return end
    S.startClock = C.now() - S.ms
    advance(C.now())
end

local function onTick()
    local t = C.now()
    if not S.ready then
        if not (getGameTime and getGameTime() and getClimateManager and getClimateManager()) then return end
        if t < nextInit then return end
        if not init() then nextInit = t + INIT_RETRY_MS; return end
    end
    if t - lastPoll >= 5000 then
        lastPoll = t
        pcall(SRS_Context.poll, S.md)
    end
    if t - lastCheck < 50 then return end
    lastCheck = t
    if S.seq == 0 then
        beginUnit()
        S.startClock = t
        announce()
    elseif t - S.startClock >= S.ms then
        advance(t)
    end
end
Events.OnTick.Add(onTick)

Events.OnClientCommand.Add(function(module, command, player, args)
    if module ~= C.MODULE then return end
    if command == "sync" then
        local snap = S.snapshot()
        dlog("sync requested")
        if not snap then return end
        if isServer() then
            pcall(sendServerCommand, player, C.MODULE, "now", snap)
        elseif SRS_Player and SRS_Player.onNow then
            SRS_Player.onNow(snap)
        end
    elseif command == "skip" and C.debug() then
        S.skip()
    end
end)

log("station loaded (isServer=" .. tostring(isServer()) .. ")")
