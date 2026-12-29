-- ================================================================
--  Yazu | features/bloodlines_recovery.lua
--  Drop recovery: when the game senses you while you are standing in a boss
--  reward room, the room is parked, the retreat runs, and once the sense
--  clears the character goes back to that exact room and holds there long
--  enough for the loot loop to clear it.
--
--  Why this is its own file: bloodlines.lua already owns the retreat, the
--  movers and the loot loop. All this module adds is the memory between the
--  two, so nothing in there had to be restructured.
--
--  What it rests on, and where each piece came from:
--    * DataEvent "InDanger" / "OutOfDanger" -- CONFIRMED on 1695, recorded in
--      the 2026-12-28 captures. bloodlines.lua listens; this module reacts.
--    * The 14 reward-room coordinates -- from the Zero Hub workspace rin
--      supplied, surfaced as State.BloodlinesData.RewardRooms. Not
--      cross-checked against the dump, which is why a radius is used rather
--      than an exact match.
--    * The retreat itself -- State.BloodlinesSafety, exported by
--      bloodlines.lua.
--
--  Nothing here fires a remote. It reads a position, moves the character the
--  same way every other mover does, and writes one small file.
-- ================================================================

return function(State, Tabs, Services, Library)
    -- Toggles and Options are published into the script environment by the UI
    -- library, through getgenv on an executor. Read them the same way every
    -- other feature file does, with a fallback for a plain environment.
    local genv = (type(getgenv) == 'function' and getgenv()) or _G
    local Toggles = genv.Toggles or Toggles
    local Options = genv.Options or Options
    local RunService = Services.RunService

    local Safety = State.BloodlinesSafety
    local Travel = State.BloodlinesTravel
    local Data = State.BloodlinesData

    local Tab = Tabs and (Tabs.blItemFarm or Tabs.blDrops or Tabs.bloodlines or Tabs.Bloodlines)
    if not Tab then
        warn('[Yazu] recovery: no Bloodlines tab, nothing to attach to')
        return
    end

    -- ── pure helpers (no game objects, so the suite can check them) ──

    local Pure = {}

    function Pure.isFinite(n)
        return type(n) == 'number' and n == n and n ~= math.huge and n ~= -math.huge
    end

    --- Nearest reward room within radius. Returns name, distance, position.
    -- @param rooms table  name -> { x, y, z } or Vector3-like with X/Y/Z
    function Pure.nearestRoom(rooms, x, y, z, radius)
        if type(rooms) ~= 'table' then return nil end
        if not (Pure.isFinite(x) and Pure.isFinite(y) and Pure.isFinite(z)) then return nil end
        local bestName, bestDist, bestPos = nil, math.huge, nil
        for name, pos in pairs(rooms) do
            local px, py, pz
            if type(pos) == 'table' then
                px, py, pz = pos[1] or pos.X, pos[2] or pos.Y, pos[3] or pos.Z
            else
                px, py, pz = pos.X, pos.Y, pos.Z
            end
            if Pure.isFinite(px) and Pure.isFinite(py) and Pure.isFinite(pz) then
                local dx, dy, dz = x - px, y - py, z - pz
                local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
                if dist < bestDist then
                    bestName, bestDist, bestPos = name, dist, { px, py, pz }
                end
            end
        end
        if bestName and bestDist <= (radius or 0) then
            return bestName, bestDist, bestPos
        end
        return nil, bestDist, nil
    end

    --- A parked room is worth going back to only while it is fresh. Returns
    --- true when the entry should be dropped.
    function Pure.isStale(at, now, maxMinutes)
        if type(at) ~= 'number' or type(now) ~= 'number' then return true end
        if type(maxMinutes) ~= 'number' or maxMinutes <= 0 then return false end
        return (now - at) > (maxMinutes * 60)
    end

    --- The return decision. Split out because it is the part that gets the
    --- order wrong when it lives inline: the sense has to be gone, the hold
    --- has to have elapsed, and there has to be something parked.
    -- @return 'return' | 'hold' | 'wait' | 'none'
    function Pure.returnDecision(hasPending, sensed, clearedAt, holdSeconds, now)
        if not hasPending then return 'none' end
        if sensed then return 'wait' end
        if type(clearedAt) ~= 'number' then return 'return' end
        if (now - clearedAt) >= (holdSeconds or 0) then return 'return' end
        return 'hold'
    end

    --- How long to stand in the room. A floor of one second, because a
    --- zero-length hold teleports in and straight back out again.
    function Pure.collectWindow(seconds)
        if type(seconds) ~= 'number' or seconds < 1 then return 1 end
        return seconds
    end

    State.BloodlinesRecoveryPure = Pure

    -- ── the parked entry ──────────────────────────────────────

    local PENDING_FILE = 'Yazu/bloodlines_pending.json'
    local HttpService = game:GetService('HttpService')
    local LocalPlayer = Services.LocalPlayer or Services.Players.LocalPlayer

    local pending = nil        -- { room, pos = {x,y,z}, at, tries }
    local clearedAt = nil      -- os.clock() when the sense last went away
    local collecting = false
    local statusLabel = nil
    local lastStatus = nil

    local function canWrite()
        return type(writefile) == 'function' and type(readfile) == 'function'
            and type(isfile) == 'function'
    end

    local function pendingSave()
        if not canWrite() then return false end
        local ok = pcall(function()
            if pending then
                writefile(PENDING_FILE, HttpService:JSONEncode(pending))
            elseif type(delfile) == 'function' and isfile(PENDING_FILE) then
                delfile(PENDING_FILE)
            end
        end)
        return ok
    end

    local function pendingLoad()
        if not canWrite() then return end
        local ok, raw = pcall(function()
            if isfile(PENDING_FILE) then return readfile(PENDING_FILE) end
            return nil
        end)
        if not ok or type(raw) ~= 'string' then return end
        local decoded, value = pcall(function() return HttpService:JSONDecode(raw) end)
        if not decoded or type(value) ~= 'table' then return end
        if type(value.pos) == 'table' and type(value.at) == 'number' then
            pending = value
        end
    end

    local function setStatus(text)
        if text ~= lastStatus then
            lastStatus = text
            if statusLabel then statusLabel:SetText(text) end
        end
    end

    local function describePending()
        if not pending then return 'Nothing parked.' end
        local age = math.floor(os.time() - (pending.at or os.time()))
        return string.format('Parked: %s, %ds ago, %d return(s) so far.',
            tostring(pending.room), age, tonumber(pending.tries) or 0)
    end

    local function rootPosition()
        local char = LocalPlayer.Character
        if not char then return nil end
        local root = char:FindFirstChild('HumanoidRootPart')
        local hum = char:FindFirstChildOfClass('Humanoid')
        if not root or not hum or hum.Health <= 0 then return nil end
        return root.Position
    end

    --- Park the room we are standing in, if we are standing in one.
    local function park(why)
        if not Data or type(Data.RewardRooms) ~= 'table' then return false end
        local position = rootPosition()
        if not position then return false end
        local radius = (Options.BLR_RoomRadius and Options.BLR_RoomRadius.Value) or 220
        local name, _, pos = Pure.nearestRoom(Data.RewardRooms,
            position.X, position.Y, position.Z, radius)
        if not name then return false end
        pending = {
            room = name,
            pos = pos,
            at = os.time(),
            tries = 0,
            why = tostring(why or 'sensed'),
        }
        pendingSave()
        setStatus(describePending())
        Library:Notify('Drop recovery: parked ' .. name .. ', will come back for the drops', 5)
        return true
    end

    local function forget(quiet)
        if not pending then return false end
        local room = pending.room
        pending = nil
        pendingSave()
        setStatus(describePending())
        if not quiet then
            Library:Notify('Drop recovery: forgot ' .. tostring(room), 3)
        end
        return true
    end

    --- Go back to the parked room and stand there while the loot loop works.
    local function collect()
        if collecting or not pending then return false end
        if not Travel then
            Library:Notify('Drop recovery: no mover available', 4)
            return false
        end
        local pos = pending.pos
        if type(pos) ~= 'table' or not (Pure.isFinite(pos[1]) and Pure.isFinite(pos[2])
            and Pure.isFinite(pos[3])) then
            forget(true)
            return false
        end

        collecting = true
        pending.tries = (tonumber(pending.tries) or 0) + 1
        pendingSave()

        local room = tostring(pending.room)
        setStatus('Returning to ' .. room .. ' for the drops.')

        task.spawn(function()
            local target = CFrame.new(Vector3.new(pos[1], pos[2] + 4, pos[3]))
            local moved = Travel('recovery', target)
            if not moved then
                collecting = false
                setStatus('Could not move to ' .. room .. '; another mover held the character.')
                return
            end
            local window = Pure.collectWindow(
                (Options.BLR_CollectSeconds and Options.BLR_CollectSeconds.Value) or 20)
            setStatus(string.format('Holding in %s for %ds.', room, math.floor(window)))
            local started = os.clock()
            while os.clock() - started < window do
                -- A fresh sense while collecting means leave again and keep
                -- the entry, which is the whole point of the ledger.
                if Safety and Safety.inDanger() then
                    setStatus('Sensed again while collecting; leaving and keeping ' .. room .. '.')
                    collecting = false
                    return
                end
                task.wait(0.25)
            end
            collecting = false
            Library:Notify('Drop recovery: finished in ' .. room, 4)
            forget(true)
        end)
        return true
    end

    -- ── UI ────────────────────────────────────────────────────

    local Grp = Tab:AddRightGroupbox('Drop Recovery')

    Grp:AddToggle('BLR_SenseRetreat', {
        Text = 'Retreat when the game senses you',
        Default = true,
        Tooltip = 'Reacts to the server\'s own InDanger event, confirmed on 1695. Nothing is sent to detect it.',
    })
    Grp:AddToggle('BLR_ReturnCollect', {
        Text = 'Come back for the drops',
        Default = true,
        Tooltip = 'After the sense clears, returns to the reward room you were parked in so the loot loop can finish.',
    })
    Grp:AddSlider('BLR_SenseHold', {
        Text = 'Wait After Sense Clears (s)', Default = 8, Min = 0, Max = 120, Rounding = 0,
        Tooltip = 'Going straight back the instant the sense drops is how you get sensed a second time.',
    })
    Grp:AddSlider('BLR_CollectSeconds', {
        Text = 'Hold In Room (s)', Default = 20, Min = 1, Max = 300, Rounding = 0,
    })
    Grp:AddSlider('BLR_RoomRadius', {
        Text = 'Room Radius (studs)', Default = 220, Min = 30, Max = 1500, Rounding = 0,
        Tooltip = 'How close to a reward room you have to be for it to count as the room you are in. Uncalibrated.',
    })
    Grp:AddSlider('BLR_PendingMaxMinutes', {
        Text = 'Forget After (min, 0 = never)', Default = 30, Min = 0, Max = 240, Rounding = 0,
    })
    Grp:AddDivider()

    statusLabel = Grp:AddLabel(describePending(), true)

    Grp:AddButton({ Text = 'Park This Room Now', Func = function()
        if not park('manual') then
            Library:Notify('Drop recovery: you are not in a known reward room', 4)
        end
    end })
    Grp:AddButton({ Text = 'Return And Collect Now', Func = function()
        if not pending then
            Library:Notify('Drop recovery: nothing parked', 3)
            return
        end
        collect()
    end })
    Grp:AddButton({ Text = 'Forget Parked Room', Func = function()
        if not forget(false) then
            Library:Notify('Drop recovery: nothing parked', 3)
        end
    end })

    -- ── wiring ────────────────────────────────────────────────

    pendingLoad()
    setStatus(describePending())

    if not Safety then
        Grp:AddLabel('Retreat hooks are unavailable: bloodlines.lua did not export '
            .. 'State.BloodlinesSafety, so only the manual buttons above work.', true)
        return
    end

    Safety.onDanger(function(sensed)
        if sensed then
            clearedAt = nil
            if Toggles.BLR_SenseRetreat and Toggles.BLR_SenseRetreat.Value then
                -- Park before retreating: once the retreat has moved the
                -- character, the room it was standing in is no longer readable.
                park('sensed')
                Safety.force('sensed by a player')
            end
        else
            clearedAt = os.clock()
        end
    end)

    -- The sense clearing is what releases the retreat; the return leg then
    -- runs off the safety module's own come-back, so there is one mover and
    -- one order of operations rather than two racing.
    local lastTick = 0
    RunService.Heartbeat:Connect(function()
        local now = os.clock()
        if now - lastTick < 0.5 then return end
        lastTick = now

        if pending and Pure.isStale(pending.at, os.time(),
            (Options.BLR_PendingMaxMinutes and Options.BLR_PendingMaxMinutes.Value) or 0) then
            setStatus('Parked room went stale and was dropped.')
            forget(true)
            return
        end

        if collecting then return end

        local sensed = Safety.inDanger()
        local hold = (Options.BLR_SenseHold and Options.BLR_SenseHold.Value) or 0
        local verdict = Pure.returnDecision(pending ~= nil, sensed, clearedAt, hold, now)

        if verdict == 'wait' then
            setStatus('Sensed. Holding away from ' .. tostring(pending and pending.room) .. '.')
            return
        end
        if verdict == 'hold' then
            local left = math.max(0, hold - (now - (clearedAt or now)))
            setStatus(string.format('Sense cleared. Going back in %ds.', math.ceil(left)))
            return
        end
        if verdict ~= 'return' then
            setStatus(describePending())
            return
        end

        -- Let the retreat put the character back first; collecting on top of a
        -- running retreat is how you end up stuck on the safety platform.
        if Safety.isActive() then
            if not Safety.isReturning() then
                Safety.release()
            end
            setStatus('Coming off the safety platform first.')
            return
        end

        if Toggles.BLR_ReturnCollect and Toggles.BLR_ReturnCollect.Value then
            collect()
        else
            setStatus(describePending() .. ' Coming back is switched off.')
        end
    end)
end
