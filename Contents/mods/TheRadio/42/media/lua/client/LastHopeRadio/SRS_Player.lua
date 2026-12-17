-- Last Hope Radio player, changed by The Radio (client; also runs in SP). This copy replaces Last Hope Radio's own file:
-- it finds radios in the game's own list instead of searching map squares, boosts the DJ, plays songs of any length and
-- shows lines that have no recording. Plays the unit the station says is on air, on every radio / TV /
-- car stereo tuned to our frequency, and shows timed subtitles. See docs/static_suppression.md for why the
-- placeholder sounds exist.
require "LastHopeRadio/SRS_Config"
require "LastHopeRadio/SRS_Catalog"
require "TheRadio/DJs"
require "TheRadio/Shoutouts"

SRS_Player = SRS_Player or {}
local P = SRS_Player
local C = SRS_Config
local log, dlog = C.log, C.dlog

C.now()

local NEAR = 12              -- tiles
local REBUILD_MS = 1000      -- look for radios this often
local REARM_MS = 500         -- min gap between placeholder re-arms per device
local RETRY_ZERO_MS = 5000   -- retry gap for a placeholder name whose playSoundImpl returned 0
local MAX_REARM_LOGS = 20
local SYNC_RETRY_MS = 3000
local JOIN_TOL = C.SEGMENT_JOIN_TOL_MS or 1500
local LATE_SONG_MIN_MS = 20000   -- tuning in mid-song starts the song only if at least this much of its slot is left
local LATE_FADE_MS = 2500        -- such a song is cut off by the next unit, so it fades out over this long
local CAR_POLL_MS = 2000
-- window part id -> weight in the openness score (0 sealed .. 1 fully open to the air)
local CAR_WINDOWS = {Windshield = 0.35, WindshieldRear = 0.35, WindowFrontLeft = 0.15, WindowFrontRight = 0.15,
                     WindowMiddleLeft = 0.15, WindowMiddleRight = 0.15, WindowRearLeft = 0.15, WindowRearRight = 0.15}
local CAR_OUTSIDE_VOL = 0.45   -- stereo level when no local player is inside the car
local CAR_RAMP_MS = 300
local SIGNAL_HOLD_MS = 6000  -- keep the talk placeholder this long after our last doReceiveSignal

-- DjVolume percent -> gain on the DJ clips. They sit around -20 LUFS, music packs around -12, so the DJ needs a boost to
-- match. The game and FMOD accept a sound volume above 1.
local function djGain()
    local v = tonumber(SandboxVars.TheRadio and SandboxVars.TheRadio.DjVolume) or 250
    return math.max(100, math.min(400, v)) / 100
end

local FREQ = nil   -- resolved lazily: station-announced frequency, else sandbox
local function freq()
    return (P.cur and P.cur.freq) or FREQ or C.frequency()
end
P.freq = freq

-- ---------------------------------------------------------------- station state
local cur = nil   -- {seq, id, kind, ms, freq, title, noMusic, elapsed0, recv}
P.cur = nil

function P.onNow(args)
    if not args or not args.seq then return end
    cur = {seq = args.seq, id = args.id, kind = args.kind or "silence", ms = args.ms or 0,
           freq = args.freq, title = args.title, noMusic = args.noMusic, elapsed0 = args.elapsedMs or 0, recv = C.now()}
    P.cur = cur
    dlog("now seq=" .. tostring(cur.seq) .. " kind=" .. cur.kind .. " id=" .. tostring(cur.id) ..
         " elapsed=" .. cur.elapsed0)
end

local function elapsed()
    if not cur then return 0 end
    return cur.elapsed0 + (C.now() - cur.recv)
end

-- sound script name and subtitle lines for a unit. A True Music song's id is its sound name; its lines are the title,
-- then a music note every few seconds.
local function soundFor(u)
    if u.kind == "song" then
        local lines = {{ms = 500, text = "[img=music] " .. tostring(u.title or "") .. " [img=music]"}}
        for ms = 6500, u.ms - 3000, 6000 do lines[#lines + 1] = {ms = ms, text = "[img=music]"} end
        return u.id, lines
    end
    local clip = u.id and SRS_Catalog.clips[u.id]
    if not clip then return nil end
    if clip.tags and clip.tags.guest and clip.sound and not GameSounds.isKnownSound(clip.sound) then return nil, clip.lines end
    return clip.sound, clip.lines
end

-- ---------------------------------------------------------------- devices
local records = setmetatable({}, {__mode = "k"})    -- deviceData -> per-device playback record
local recentText = setmetatable({}, {__mode = "k"}) -- deviceData -> last ms (C.now) a line on our freq was shown
local candidates = {}
local lastRebuild = 0

local function addCand(list, seen, dd)
    if dd and not seen[dd] then seen[dd] = true; list[#list + 1] = dd end
end

-- devices the local player carries/wears (inventory) or sits next to in a vehicle; used for the music duck
local ownDevs = setmetatable({}, {__mode = "k"})

local function inventoryDevices(player, list, seen)
    pcall(function()
        local items = player:getInventory():getItems()
        for i = 0, items:size() - 1 do
            local it = items:get(i)
            if instanceof(it, "Radio") then
                local dd = it:getDeviceData()
                addCand(list, seen, dd)
                if dd then ownDevs[dd] = "inv" end
            end
        end
    end)
    pcall(function()
        local a, b = player:getPrimaryHandItem(), player:getSecondaryHandItem()
        if a and instanceof(a, "Radio") then local dd = a:getDeviceData(); addCand(list, seen, dd); if dd then ownDevs[dd] = "inv" end end
        if b and instanceof(b, "Radio") then local dd = b:getDeviceData(); addCand(list, seen, dd); if dd then ownDevs[dd] = "inv" end end
    end)
    pcall(function()
        local v = player:getVehicle()
        if v then
            local part = v:getPartById("Radio")
            if part then
                local dd = part:getDeviceData()
                addCand(list, seen, dd)
                if dd then ownDevs[dd] = "veh" end
            end
        end
    end)
end

-- The game keeps its own list of every loaded radio, TV and car stereo, so no map squares are searched. Only those on the
-- player's floor and within hearing range count.
local function nearbyDevices(player, list, seen)
    local devices = getZomboidRadio():getDevices()
    local px, py, pz = player:getX(), player:getY(), math.floor(player:getZ())
    for i = 0, devices:size() - 1 do
        local o = devices:get(i)
        if instanceof(o, "IsoWaveSignal") or instanceof(o, "VehiclePart") then
            if math.abs(o:getX() - px) <= NEAR and math.abs(o:getY() - py) <= NEAR and math.floor(o:getZ()) == pz then
                addCand(list, seen, o:getDeviceData())
            end
        end
    end
end

local function rebuildCandidates(player, t)
    local list, seen = {}, {}
    inventoryDevices(player, list, seen)
    pcall(nearbyDevices, player, list, seen)
    for dd, ts in pairs(recentText) do
        if t - ts < 10000 then addCand(list, seen, dd) end
    end
    candidates = list
end

-- returns active, reason, emitter
local function evalDevice(dd)
    if not dd:getIsTurnedOn() then return false, "off" end
    if dd:getChannel() ~= freq() then return false, "channel" end
    local powered = true
    local ok, res = pcall(function() return dd:canBePoweredHere() or dd:getPower() > 0 end)
    if ok then powered = res end
    if not powered then return false, "nopower" end
    if dd:getDeviceVolume() <= 0 then return false, "mute" end
    local em = dd:getEmitter()
    if not em then return false, "noemitter" end
    return true, "ok", em
end

-- The square the device sits on: world object -> its square; vehicle -> vehicle square; held/inventory -> player square.
-- Kahlua resolves playSoundImpl(name, nil) to the (String, IsoGridSquare) overload and NPEs, so always pass a real square.
local function deviceSquare(dd)
    local sq = nil
    pcall(function()
        local parent = dd:getParent()
        if parent and parent.getSquare then sq = parent:getSquare() end
    end)
    if not sq then pcall(function() local v = dd:getVehicle(); if v then sq = v:getSquare() end end) end
    if not sq then pcall(function() sq = getPlayer():getSquare() end) end
    return sq
end

local function playOn(em, name, sq)
    if not sq then log("no square for " .. name); return 0 end
    local ok, res = pcall(function() return em:playSoundImpl(name, sq) end)
    if ok and res and res ~= 0 then return res end
    log("FAILED playSoundImpl(" .. name .. ", square) ok=" .. tostring(ok) .. " res=" .. tostring(res))
    return 0
end

local function isPlaying(em, h)
    if not h or h == 0 then return false end
    local ok, r = pcall(function() return em:isPlaying(h) end)
    return ok and r
end

local function stopHandle(rec, key)
    local h = rec[key]
    if h and h ~= 0 and rec.emitter then
        local ok, err = pcall(function() rec.emitter:stopSound(h) end)
        dlog("stop " .. key .. " handle=" .. tostring(h) .. " ok=" .. tostring(ok) .. (ok and "" or (" err=" .. tostring(err))))
    end
    rec[key] = nil
end

-- take down our placeholders so the radio's own static/talk can play again
local function dropPlaceholders(rec)
    if rec.phStat or rec.phTalk then
        stopHandle(rec, "phStat"); stopHandle(rec, "phTalk")
    end
    rec.armed = false
    rec.lastArm = nil
end

local function stopAllOn(rec, why)
    if rec.handle or rec.phStat or rec.phTalk or rec.seq then dlog("deactivate device (" .. tostring(why) .. ")") end
    stopHandle(rec, "handle")
    dropPlaceholders(rec)
    rec.seq = nil
    rec.waiting = false
    rec.lineIdx = nil
    rec.lines = nil
    rec.late = nil
    rec.textOnly = nil
    rec.carF = nil
    rec.carPoll = nil
    rec.carT = nil
    rec.zero = nil
    rec.wasPlaying = nil
end

-- ---------------------------------------------------------------- placeholder suppression
-- DeviceData only starts RadioStatic/RadioTalk when emitter:isPlaying(name) is false. We keep a silent
-- instance of each name alive on the device's emitter so it never starts its own. See docs/static_suppression.md.
local rearmLogs = 0

local namesLogged = setmetatable({}, {__mode = "k"})
local function flag(dd, method)
    local ok, v = pcall(function() return dd[method](dd) end)
    if ok then return v and true or false end
    return "ERR"
end
local function placeholderNames(dd)
    local tv, veh, emrg = flag(dd, "getIsTelevision"), flag(dd, "isVehicleDevice"), flag(dd, "isEmergencyBroadcast")
    local stat = (tv == true) and "TelevisionTestBeep" or "RadioStatic"
    local talk = "RadioTalk"
    if veh == true then stat = "VehicleRadioStatic"; talk = "VehicleRadioProgram" end
    if emrg == true then talk = "BroadcastEmergency" end
    if not namesLogged[dd] then
        namesLogged[dd] = true
        dlog("device type: tv=" .. tostring(tv) .. " vehicle=" .. tostring(veh) .. " emergency=" .. tostring(emrg) ..
             " inventory=" .. tostring(flag(dd, "isInventoryDevice")) .. " -> placeholders " .. stat .. " + " .. talk)
    end
    return stat, talk
end

-- replace the real (or stale placeholder) instance with a silent one. Returns handle or 0.
local function occupy(rec, em, name, sq, t, zkey)
    pcall(function() em:stopSoundByName(name) end)
    local ok, h = pcall(function() return em:playSoundImpl(name, sq) end)
    if not ok then
        log("placeholder playSoundImpl(" .. name .. ") error: " .. tostring(h))
        h = 0
    end
    if h and h ~= 0 then
        pcall(function() em:setVolume(h, 0) end)
        return h
    end
    rec.zero = rec.zero or {}
    local z = rec.zero[zkey]
    if not z then
        log("placeholder " .. name .. " returned 0 (sound script missing?), retrying only every " .. RETRY_ZERO_MS .. " ms")
        z = {}
        rec.zero[zkey] = z
    end
    z.nextTry = t + RETRY_ZERO_MS
    return 0
end

local function keepPlaceholders(dd, rec, em, t, fresh)
    local need = {}
    local stat, talk = placeholderNames(dd)
    local items = {{"phStat", stat}, {"phTalk", talk}}
    for _, it in ipairs(items) do
        local key = it[1]
        local z = rec.zero and rec.zero[key]
        local blocked = z and z.nextTry and t < z.nextTry
        if not blocked and (fresh or not isPlaying(em, rec[key])) then need[#need + 1] = it end
    end
    if #need == 0 then return end
    if rec.lastArm and t - rec.lastArm < REARM_MS then return end
    rec.lastArm = t
    local sq = deviceSquare(dd)
    if not sq then return end
    for _, it in ipairs(need) do
        local key, name = it[1], it[2]
        rec[key] = occupy(rec, em, name, sq, t, key)
        if rearmLogs < MAX_REARM_LOGS then
            rearmLogs = rearmLogs + 1
            dlog("placeholder re-arm " .. name .. " handle=" .. tostring(rec[key]) .. (fresh and " (fresh)" or "") ..
                 (rearmLogs == MAX_REARM_LOGS and " [further re-arm logs suppressed]" or ""))
        end
    end
end

-- ---------------------------------------------------------------- subtitles
-- AddDeviceText resolves to the (String,int,int,int,...) overload: colours are 0..255. SayRadio takes 0..1 floats.
local subFailLogged = false

local function showLine(dd, text)
    local r, g, b = C.subtitleColor()
    local ok, err = pcall(function()
        local parent = dd:getParent()
        if dd:isInventoryDevice() then
            local p = nil
            pcall(function() p = parent:getPlayer() end)
            p = p or getPlayer()
            if p then p:SayRadio(text, r / 255, g / 255, b / 255, UIFont.Medium, dd:getDeviceVolumeRange(), dd:getChannel(), "radio") end
        else
            parent:AddDeviceText(text, r, g, b, nil, nil, -1)
        end
    end)
    if not ok and not subFailLogged then
        subFailLogged = true
        log("subtitle show failed: " .. tostring(err))
    end
    dlog("subtitle (" .. (dd:isInventoryDevice() and "SayRadio" or "AddDeviceText") .. " ok=" .. tostring(ok) .. "): " .. text)
end

-- Line times are relative to the start of the clip, so the position is the time since OUR audio started.
local function tickSubtitles(dd, rec, t)
    if not rec.lines or not rec.audioStart or not (rec.textOnly or (rec.handle and rec.handle ~= 0)) then return end
    local lines = rec.lines
    local pos = t - rec.audioStart
    local idx = rec.lineIdx or 1
    local due = nil
    while lines[idx] and pos >= lines[idx].ms do
        due = lines[idx]
        idx = idx + 1
    end
    rec.lineIdx = idx
    if due then showLine(dd, due.text) end
end

-- ---------------------------------------------------------------- per-device step
-- 0 (sealed) .. 1 (open): windshields 0.35 each, side windows 0.15 each. A window is open to the air when its part is
-- missing/uninstalled (getInventoryItem()==nil), broken (VehicleWindow.isDestroyed(): health 0, or part condition 0)
-- or an open openable window (VehicleWindow.isOpen()).
local function carOpenness(dd)
    local veh = dd:getParent():getVehicle()
    local score = 0
    for id, w in pairs(CAR_WINDOWS) do
        local part = veh:getPartById(id)
        if part then
            local open = (part:getInventoryItem() == nil) or part:getCondition() <= 0
            if not open then
                local win = part:getWindow()
                open = win and (win:isDestroyed() or win:isOpen()) and true or false
            end
            if open then score = score + w end
        end
    end
    return math.min(1.0, score)
end

local function pollCar(dd, rec, t)
    if rec.carPoll and t - rec.carPoll < CAR_POLL_MS then return end
    rec.carPoll = t
    local ok, score = pcall(carOpenness, dd)
    if not ok then score = 0 end
    if rec.score ~= score then dlog(string.format("car windows score=%.2f", score)) end
    rec.score = score
end

local function startUnitOn(dd, rec, em, t, joining)
    stopHandle(rec, "handle")
    local name, lines = soundFor(cur)
    rec.lines = lines
    rec.lineIdx = 1
    rec.audioStart = t
    rec.late = joining and cur.kind == "song" and elapsed() > JOIN_TOL
    -- A DJ line nobody has recorded yet: subtitles over the game's own radio chatter, which is our silent talk placeholder
    -- turned up for as long as the line lasts.
    rec.textOnly = not name and lines ~= nil
    if not rec.textOnly and rec.phTalk then pcall(function() em:setVolume(rec.phTalk, 0) end) end
    if rec.textOnly then return end
    if not name then log("no sound for unit id=" .. tostring(cur.id)); return end
    -- vehicle stereos play the normal sound; the window score only sets the volume heard outside the car.
    if rec.car == nil then rec.car = (flag(dd, "isVehicleDevice") == true) end
    if rec.car then pollCar(dd, rec, t) end
    rec.handle = playOn(em, name, deviceSquare(dd))
    rec.wasPlaying = nil
    dlog("start " .. name .. " handle=" .. tostring(rec.handle) .. " seq=" .. tostring(cur.seq) ..
         (joining and " (join)" or ""))
end

-- true when a local player sits in the vehicle that owns this stereo
local function playerInVehicleOf(dd)
    local inside = false
    pcall(function()
        local veh = dd:getParent():getVehicle()
        for i = 0, 3 do
            local pl = getSpecificPlayer(i)
            if pl and veh and pl:getVehicle() == veh then inside = true; return end
        end
    end)
    return inside
end

-- Lua cannot start a song in the middle. A radio tuned in mid-song plays it from the top until the station moves on,
-- unless little of the slot is left, or another radio already plays it (two copies out of step sound awful).
local function canJoinSong(rec)
    if cur.kind ~= "song" or cur.ms - elapsed() < LATE_SONG_MIN_MS then return false end
    for _, other in pairs(records) do
        if other ~= rec and other.seq == cur.seq and other.handle and other.handle ~= 0 then return false end
    end
    return true
end

local noMusicShown = false
local CHATTER_VOL = 0.4      -- radio chatter under a line that has no recording

local function stepDevice(dd, em)
    local rec = records[dd]
    if not rec then rec = {}; records[dd] = rec end
    if rec.emitter and rec.emitter ~= em then stopAllOn(rec, "emitter changed") end
    rec.emitter = em
    rec.activeTick = true
    if not cur then return end
    local t = C.now()
    local silent = (cur.kind == "silence")
    local needPlay, joining = false, false

    if rec.seq == nil then
        -- device just became active
        rec.seq = cur.seq
        if silent then
            rec.waiting = false
        elseif elapsed() > JOIN_TOL then
            rec.waiting = true   -- late join: vanilla static plays until the next unit, or until canJoinSong
            dlog("late join " .. tostring(elapsed()) .. " ms into seq " .. cur.seq)
        else
            rec.waiting = false; needPlay = true; joining = true
        end
    elseif rec.seq ~= cur.seq then
        rec.seq = cur.seq
        if silent then
            rec.waiting = false
        elseif rec.waiting and elapsed() > JOIN_TOL then
            -- the boundary message itself arrived late; wait for the following one
            dlog("boundary seen too late (" .. tostring(elapsed()) .. " ms), still waiting")
        else
            needPlay = true
            joining = rec.waiting
            rec.waiting = false
        end
    end
    if rec.waiting and canJoinSong(rec) then
        rec.waiting = false; needPlay = true; joining = true
    end
    if silent and cur.noMusic and not noMusicShown then
        noMusicShown = true
        showLine(dd, getText("UI_TheRadio_NoMusic"))
    end

    if silent or rec.waiting then
        -- let the real static play: no placeholders, nothing of ours
        stopHandle(rec, "handle")
        -- we kept DeviceData.signalCounter at 300 while playing; until it runs out (~4 s) vanilla would start its
        -- garbled RadioTalk the moment our talk placeholder goes. Keep that one a little longer, drop the static one now.
        if rec.sigT and t - rec.sigT < SIGNAL_HOLD_MS and rec.phTalk then
            stopHandle(rec, "phStat")
            rec.armed = false
            rec.lastArm = nil
        else
            dropPlaceholders(rec)
            rec.sigT = nil
        end
        rec.lines = nil
        return
    end

    local fresh = not rec.armed
    rec.armed = true
    pcall(keepPlaceholders, dd, rec, em, t, fresh)
    if needPlay then startUnitOn(dd, rec, em, t, joining) end

    local handle = rec.handle
    if rec.textOnly then handle = rec.phTalk end
    if handle and handle ~= 0 then
        local playing = isPlaying(em, handle) and true or false
        if playing ~= rec.wasPlaying then
            dlog("handle " .. tostring(handle) .. " playing=" .. tostring(playing) .. " at elapsed=" .. tostring(elapsed()))
            rec.wasPlaying = playing
        end
        local vol = dd:getDeviceVolume()
        if rec.textOnly then
            vol = vol * CHATTER_VOL
        elseif cur.kind == "dj" then
            vol = vol * djGain()
        elseif rec.late then
            vol = vol * math.max(0, math.min(1, (cur.ms - elapsed()) / LATE_FADE_MS))
        end
        if rec.car then
            -- quieter when nobody is inside the car; ramp ~0.3 s so getting in/out does not click
            pollCar(dd, rec, t)
            local outside = CAR_OUTSIDE_VOL + (1.0 - CAR_OUTSIDE_VOL) * (rec.score or 0)  -- open windows: louder outside
            local target = playerInVehicleOf(dd) and 1.0 or outside
            local f = rec.carF or target
            local dt = rec.carT and (t - rec.carT) or 0
            rec.carT = t
            if dt < 0 or dt > 1000 then dt = 0 end
            local step = (1.0 - CAR_OUTSIDE_VOL) * dt / CAR_RAMP_MS  -- full-range rate; fine for any smaller change
            if f < target then f = math.min(target, f + step) else f = math.max(target, f - step) end
            rec.carF = f
            vol = vol * f
        end
        pcall(function() em:setVolume(handle, vol) end)
        -- keep vanilla's signal timer topped up so it never emits its own <bzzt>/<wzzt> text while our unit plays.
        -- DeviceData.doReceiveSignal(int) is public; the talk placeholder above absorbs the RadioTalk it enables.
        pcall(function() dd:doReceiveSignal(-1) end)
        rec.sigT = t
    end
    pcall(tickSubtitles, dd, rec, t)
end


-- ---------------------------------------------------------------- game music duck
-- Lowers the game's own soundtrack while our station is audible to the local player.
-- Method: SoundManager.setMusicVolume(float) sets only the FMOD VCA "vca:/Settings_Music" (+ a field). It does NOT
-- touch Core options (Core.setOptionMusicVolume is what saves them), so nothing is persisted. The game itself
-- reapplies the saved option at startup/main menu (GameWindow, MainScreenState). Base level = the user's current
-- option (Core.getOptionMusicVolume() / 10), read live, so we never need to remember a stale value.
local DUCK_LEVEL = 0.10
local DUCK_DOWN_MS = 2000
local DUCK_UP_MS = 3000
local DUCK_RANGE = 12
local duck = {f = 1.0, applied = false, last = 0, on = false, audible = false}

local function musicBase()
    local v = getCore():getOptionMusicVolume()
    return (v or 10) / 10
end

local function duckRestore(why)
    local was = duck.applied
    duck.f = 1.0
    duck.audible = false
    if was then
        pcall(function() getSoundManager():setMusicVolume(musicBase()) end)
        duck.applied = false
    end
    if duck.on then
        duck.on = false
        dlog("duck off (" .. tostring(why) .. ") method=SoundManager.setMusicVolume")
    end
end
P.duckRestore = duckRestore

local function duckEnabled()
    return C.sv().DuckGameMusic ~= false
end

-- called for a device that stepDevice just ran on (it is on, tuned to us, powered, has an emitter)
local function markAudible(p, dd)
    if duck.audible or not cur or cur.kind == "silence" then return end
    local rec = records[dd]
    if not rec or rec.waiting or not (rec.textOnly or (rec.handle and rec.handle ~= 0)) or rec.wasPlaying == false then return end
    local own = ownDevs[dd]
    if own == "inv" then duck.audible = true; return end
    if own == "veh" and p:getVehicle() then duck.audible = true; return end
    local sq = deviceSquare(dd)
    if not sq then return end
    local dx, dy = sq:getX() + 0.5 - p:getX(), sq:getY() + 0.5 - p:getY()
    local d = math.sqrt(dx * dx + dy * dy)
    local range = dd:getDeviceVolumeRange() or DUCK_RANGE
    if d <= DUCK_RANGE and d <= range then duck.audible = true end
end

local function duckStep(p, t)
    if not duckEnabled() or p:isDead() then
        if duck.applied then duckRestore("disabled or dead") end
        return
    end
    local dt = t - duck.last
    duck.last = t
    if dt < 0 or dt > 1000 then dt = 0 end
    local span = 1.0 - DUCK_LEVEL
    if duck.audible then
        if not duck.on then
            duck.on = true
            dlog("duck on method=SoundManager.setMusicVolume (VCA vca:/Settings_Music, not persisted) base=" .. tostring(musicBase()))
        end
        duck.f = math.max(DUCK_LEVEL, duck.f - span * dt / DUCK_DOWN_MS)
    else
        if duck.f >= 1.0 then
            if duck.applied then duckRestore("not audible") end
            return
        end
        duck.f = math.min(1.0, duck.f + span * dt / DUCK_UP_MS)
        if duck.f >= 1.0 then duckRestore("not audible"); return end
    end
    duck.applied = true
    getSoundManager():setMusicVolume(musicBase() * duck.f)
end

Events.OnPlayerDeath.Add(function() pcall(duckRestore, "player death") end)
Events.OnMainMenuEnter.Add(function() pcall(duckRestore, "main menu") end)
Events.OnDisconnect.Add(function() pcall(duckRestore, "disconnect") end)

-- ---------------------------------------------------------------- tick
local synced = false
local lastSync = 0

local function requestSync(p, t)
    lastSync = t
    if isClient() then
        local ok = pcall(sendClientCommand, p, C.MODULE, "sync", {})
        dlog("sync sent ok=" .. tostring(ok))
    elseif SRS_Station and SRS_Station.snapshot then
        local snap = SRS_Station.snapshot()
        if snap then P.onNow(snap) end
    end
end

local function onTick()
    local p = getPlayer()
    if not p then return end
    local t = C.now()
    if not FREQ then FREQ = C.frequency() end
    -- ask for the current unit until we have one; ask again if the station seems to have gone quiet
    if (not cur or elapsed() > (cur.ms or 0) + 2500) and t - lastSync > SYNC_RETRY_MS then requestSync(p, t) end

    if t - lastRebuild >= REBUILD_MS then
        lastRebuild = t
        pcall(rebuildCandidates, p, t)
    end

    for _, rec in pairs(records) do rec.activeTick = false end
    duck.audible = false
    for _, dd in ipairs(candidates) do
        pcall(function()
            local active, why, em = evalDevice(dd)
            if active then
                stepDevice(dd, em)
                markAudible(p, dd)
            else
                local rec = records[dd]
                if rec and (rec.handle or rec.phStat or rec.phTalk or rec.seq) then stopAllOn(rec, why) end
            end
        end)
    end
    for dd, rec in pairs(records) do
        if not rec.activeTick and (rec.handle or rec.phStat or rec.phTalk or rec.seq) then stopAllOn(rec, "gone") end
    end
end
Events.OnTick.Add(onTick)

local function duckTick()
    local p = getPlayer()
    if not p then return end
    local ok, err = pcall(duckStep, p, C.now())
    if not ok then
        duckRestore("error")
        if not duck.errLogged then duck.errLogged = true; log("duck error, music restored: " .. tostring(err)) end
    end
end
-- True Music Radio sets the music volume itself on every tick. Registering this late runs it after theirs, so ours holds.
Events.OnGameStart.Add(function() Events.OnTick.Add(duckTick) end)

Events.OnServerCommand.Add(function(module, command, args)
    if module == C.MODULE and command == "now" then P.onNow(args) end
end)

-- a device that shows one of our lines (or any line on our frequency) is a candidate even if the scan missed it
Events.OnDeviceText.Add(function(guid, codes, x, y, z, line, device)
    pcall(function()
        if device then
            local dd = device:getDeviceData()
            if dd and dd:getChannel() == freq() then recentText[dd] = C.now() end
        end
    end)
end)

-- ---------------------------------------------------------------- debug console API + hotkeys (Debug sandbox only)
function P.skip()
    if isClient() then
        sendClientCommand(getPlayer(), C.MODULE, "skip", {})
    elseif SRS_Station then
        SRS_Station.skip()
    end
end

function P.status()
    log("status: debug=" .. tostring(C.debug()) .. " freq=" .. tostring(freq()))
    if cur then
        log("current seq=" .. tostring(cur.seq) .. " kind=" .. cur.kind .. " id=" .. tostring(cur.id) ..
            " elapsed=" .. tostring(elapsed()) .. "/" .. tostring(cur.ms))
    else
        log("no station state yet")
    end
    log("candidates=" .. #candidates)
    for _, dd in ipairs(candidates) do
        pcall(function()
            local active, why = evalDevice(dd)
            local rec = records[dd]
            log("  device on=" .. tostring(dd:getIsTurnedOn()) .. " ch=" .. tostring(dd:getChannel()) ..
                " vol=" .. tostring(dd:getDeviceVolume()) .. " active=" .. tostring(active) .. "(" .. why .. ")" ..
                " handle=" .. tostring(rec and rec.handle) .. " waiting=" .. tostring(rec and rec.waiting) ..
                " seq=" .. tostring(rec and rec.seq))
        end)
    end
end

local function note(text)
    log(text)
    local p = getPlayer()
    if p then pcall(function() p:Say(text) end) end
end

-- Shift+F7 status, Shift+F9 skip to the next unit. Ignored unless LastHopeRadio.Debug is on.
Events.OnKeyPressed.Add(function(key)
    if not C.debug() then return end
    local shift = isKeyDown(Keyboard.KEY_LSHIFT) or isKeyDown(Keyboard.KEY_RSHIFT)
    if not shift then return end
    if key == Keyboard.KEY_F7 then
        P.status()
        note("SR: " .. (cur and (cur.kind .. " " .. tostring(cur.id)) or "no station") .. " devices=" .. #candidates)
    elseif key == Keyboard.KEY_F9 then
        P.skip()
        note("SR: skip")
    end
end)

dlog("client loaded")
