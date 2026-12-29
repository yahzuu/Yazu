-- ================================================================
--  Yazu | features/bloodlines_autoplay.lua   (Lobby tab > Autoplay)
--  Walk the menu by itself: pick up the slot you were already on and
--  press Play, so a hop that drops you in the lobby does not end the
--  session.
--
--  GROUND TRUTH. Everything below is read out of the lobby dump
--  (PlaceId 5571328985, GameId 1946714362, dumped 2026-12-28), from
--  ReplicatedFirst.LocalScript, which is the script that owns the menu.
--
--  CONFIRMED -- the Play button, line 962 of that script:
--      if not DataFunction:InvokeServer("Play") then  <restore the UI>
--    No arguments. A truthy return means the server accepted and the
--    teleport is coming. A falsy return means it refused, and the menu
--    fades itself back in. We call the same remote and read the same
--    return value, so a refusal is a refusal here too.
--
--  CONFIRMED -- the guard the game itself applies, line 927:
--      if not Value7[Slot1] then newNotification("Please select a valid Slot!")
--    where Value7 is DataFunction:InvokeServer("getMainData"). An empty
--    slot cannot be played. We check the same thing before firing, which
--    is why this never lands you on a character creation screen.
--
--  CONFIRMED -- which slot you are on, line 767:
--      local SelectedSlot = Value7.SelectedSlot or "Slot1"
--    The server remembers it. We read it and leave it alone.
--
--  CONFIRMED -- changing slot, lines 613 and 635:
--      DataEvent:FireServer("SelectSlot", "Slot" .. Number2)
--    Fired ONLY when you pick a specific slot in the dropdown and it is
--    not the one the server already has you on. On "Current" it never
--    fires at all.
--
--  CONFIRMED -- the slot list: GameManager.Slots, 20 entries, "Slot1"
--    upward. Read live rather than hard-coded, so a slot added in a
--    later update appears on its own.
--
--  CONFIRMED -- what a slot holds, read by UpdateSlotInfo at line 144:
--    Name, Title, Village, Rank, Bloodline, PreviousBloodline, Age,
--    LifeForce, ChakraShardsGiven. The status line prints these so you
--    can see which character it is about to play before it plays it.
--
--  NEVER FIRED BY THIS FILE, and this is deliberate: "WipeSlot",
--    "randomBloodline", "revertBloodline", "UnlockSlot". Those are the
--    four remotes in that menu that destroy or reroll a character. New
--    Game is not a thing this file can press by accident, because it
--    does not know how.
--
--  DERIVED -- Return To Lobby uses TeleportService:Teleport(5571328985).
--    The lobby and the game carry the same GameId (1946714362, both
--    manifests), so they are places in one universe and a client-side
--    teleport between them is permitted. Not observed happening, so it
--    is a button you press, not something that fires on its own.
--
--  UNKNOWN -- the third argument to ServerTeleport, the 3 in
--      DataFunction:InvokeServer("ServerTeleport", <serverName>, 3)
--    at line 139 of ServersGui.MainFrame.Handler. We do not use that
--    remote, so the unknown costs nothing here.
-- ================================================================

return function(State, Tabs, Services, Library)
    local genv = (type(getgenv) == 'function' and getgenv()) or _G
    local Toggles = genv.Toggles or Toggles
    local Options = genv.Options or Options

    local Players = Services.Players
    local RunService = Services.RunService
    local ReplicatedStorage = Services.ReplicatedStorage or game:GetService('ReplicatedStorage')
    local TeleportService = game:GetService('TeleportService')
    local LocalPlayer = Services.LocalPlayer or Players.LocalPlayer

    local LOBBY_PLACE = 5571328985    -- lobby dump manifest
    local GAME_PLACE  = 10266164381   -- main game dump manifest
    local REEXEC_URL  = 'https://raw.githubusercontent.com/yahzuu/Yazu/main/main.lua'

    local inLobby = (game.PlaceId == LOBBY_PLACE)

    local Tab = Tabs and (Tabs.lobby or Tabs.Lobby or Tabs.blBossFarm or Tabs.blFarm or Tabs.bloodlines or Tabs.Bloodlines)
    if not Tab then
        warn('[Yazu] autoplay: no Lobby or Bloodlines tab, nothing to attach to')
        return
    end

    -- ── pure ──────────────────────────────────────────────────

    local Pure = {}

    --- "Slot12" -> 12. Anything else -> nil.
    function Pure.slotNumber(name)
        if type(name) ~= 'string' then return nil end
        local digits = string.match(name, '^Slot(%d+)$')
        if not digits then return nil end
        return tonumber(digits)
    end

    --- Which slot to play. `want` is either 'Current' or a slot name.
    --- Returns the slot name and whether we have to tell the server about
    --- it. On 'Current' the second return is always false, which is the
    --- guarantee that nothing swaps your slot behind your back.
    function Pure.resolveSlot(mainData, want)
        local current = nil
        if type(mainData) == 'table' and type(mainData.SelectedSlot) == 'string' then
            current = mainData.SelectedSlot
        end
        current = current or 'Slot1'
        if type(want) ~= 'string' or want == '' or want == 'Current' then
            return current, false
        end
        if not Pure.slotNumber(want) then
            return current, false
        end
        return want, want ~= current
    end

    --- The game's own precondition for Play, applied before we fire it.
    --- Returns ok, reason.
    function Pure.slotReady(mainData, slot)
        if type(mainData) ~= 'table' then
            return false, 'no character data from the server yet'
        end
        if type(slot) ~= 'string' then
            return false, 'no slot resolved'
        end
        local entry = mainData[slot]
        if type(entry) ~= 'table' then
            return false, slot .. ' is empty, so Play would be refused'
        end
        return true, 'ready'
    end

    --- One line describing the character about to be played, out of the
    --- fields UpdateSlotInfo reads. Every one of them is optional, because
    --- a freshly unlocked slot carries fewer of them.
    function Pure.describeSlot(slot, entry)
        if type(entry) ~= 'table' then
            return tostring(slot) .. ': empty'
        end
        local name = type(entry.Name) == 'string' and entry.Name ~= '' and entry.Name or '???'
        if type(entry.Title) == 'string' and entry.Title ~= '' then
            if string.sub(entry.Title, 1, 6) == 'of the' then
                name = name .. ' ' .. entry.Title
            else
                name = name .. ', ' .. entry.Title
            end
        end
        local bits = { tostring(slot) .. ': ' .. name }
        if type(entry.Bloodline) == 'string' and entry.Bloodline ~= '' then
            bits[#bits + 1] = entry.Bloodline
        end
        local village = (type(entry.Village) == 'string' and entry.Village ~= '') and entry.Village or 'Neutral'
        local rank = (type(entry.Rank) == 'string' and entry.Rank ~= '') and entry.Rank or 'None'
        bits[#bits + 1] = village .. ' ' .. rank
        if type(entry.Age) == 'number' then
            bits[#bits + 1] = 'age ' .. tostring(entry.Age)
        end
        if type(entry.LifeForce) == 'number' then
            bits[#bits + 1] = 'life ' .. tostring(entry.LifeForce) .. '%'
        end
        return table.concat(bits, ' | ')
    end

    --- What the loop should do this tick.
    ---   'off'    the toggle is off, or we are not in the lobby
    ---   'wait'   still inside the join delay, or inside the retry gap
    ---   'play'   fire it
    ---   'giveup' tries exhausted
    ---   'done'   Play was accepted; the teleport is the game's problem now
    function Pure.playDecision(state, enabled, now)
        if not enabled then return 'off' end
        if state.accepted then return 'done' end
        local tries = state.tries or 0
        local maxTries = state.maxTries or 1
        if tries >= maxTries then return 'giveup' end
        if tries == 0 then
            if now - (state.joinedAt or 0) < (state.delay or 0) then return 'wait' end
            return 'play'
        end
        if now - (state.lastTry or 0) < (state.retry or 1) then return 'wait' end
        return 'play'
    end

    --- The slot names to offer in the dropdown: 'Current' first, then
    --- every slot the game lists, then any slot key the save carries that
    --- the list somehow missed.
    function Pure.slotChoices(slots, mainData)
        local out, seen = { 'Current' }, {}
        if type(slots) == 'table' then
            for _, name in ipairs(slots) do
                if type(name) == 'string' and Pure.slotNumber(name) and not seen[name] then
                    seen[name] = true
                    out[#out + 1] = name
                end
            end
        end
        if type(mainData) == 'table' then
            local extra = {}
            for key, value in pairs(mainData) do
                if type(key) == 'string' and type(value) == 'table'
                    and Pure.slotNumber(key) and not seen[key] then
                    seen[key] = true
                    extra[#extra + 1] = key
                end
            end
            table.sort(extra, function(a, b)
                return (Pure.slotNumber(a) or 0) < (Pure.slotNumber(b) or 0)
            end)
            for _, name in ipairs(extra) do out[#out + 1] = name end
        end
        return out
    end

    State.BloodlinesAutoplayPure = Pure

    -- ── remotes ───────────────────────────────────────────────

    local Events = ReplicatedStorage:FindFirstChild('Events')
    local DataEvent = Events and Events:FindFirstChild('DataEvent')
    local DataFunction = Events and Events:FindFirstChild('DataFunction')

    local statusLabel
    local function setStatus(text)
        if statusLabel then pcall(function() statusLabel:SetText(text) end) end
    end

    local function notify(text, seconds)
        if Toggles and Toggles.BLP_Notify and Toggles.BLP_Notify.Value == false then return end
        pcall(function() Library:Notify(text, seconds or 5) end)
    end

    --- Yields. Returns the table or nil plus an error string.
    local function readMainData()
        if not DataFunction then return nil, 'ReplicatedStorage.Events.DataFunction is missing' end
        local ok, result = pcall(function()
            return DataFunction:InvokeServer('getMainData')
        end)
        if not ok then return nil, tostring(result) end
        if type(result) ~= 'table' then return nil, 'getMainData returned ' .. typeof(result) end
        return result
    end

    local function readSlots()
        local module = ReplicatedStorage:FindFirstChild('GameManager')
        if not module or not module:IsA('ModuleScript') then return nil end
        local ok, manager = pcall(require, module)
        if not ok or type(manager) ~= 'table' or type(manager.Slots) ~= 'table' then return nil end
        return manager.Slots
    end

    local function queueReexec()
        if not Toggles or not Toggles.BLP_Reexec or Toggles.BLP_Reexec.Value ~= true then return false end
        if type(queue_on_teleport) ~= 'function' then return false end
        local script = (Options and Options.BLP_Script and Options.BLP_Script.Value) or ''
        if script == '' then return false end
        local ok = pcall(queue_on_teleport, script)
        return ok
    end

    -- ── the press ─────────────────────────────────────────────

    local state = {
        joinedAt = os.clock(),
        tries = 0,
        lastTry = 0,
        accepted = false,
        maxTries = 1,
        delay = 0,
        retry = 1,
    }

    --- Yields. The whole press, guards included. Returns ok, text.
    local function pressPlay(manual)
        if not inLobby then
            return false, 'Not in the lobby; nothing to press.'
        end
        if not DataFunction or not DataEvent then
            return false, 'ReplicatedStorage.Events is missing; the lobby has not loaded.'
        end

        local mainData, readError = readMainData()
        if not mainData then
            return false, 'No character data: ' .. tostring(readError)
        end

        local want = (Options and Options.BLP_Slot and Options.BLP_Slot.Value) or 'Current'
        local slot, mustSelect = Pure.resolveSlot(mainData, want)
        local ready, why = Pure.slotReady(mainData, slot)
        if not ready then
            return false, 'Refusing to press Play: ' .. why
        end

        if mustSelect then
            local okSelect, selectError = pcall(function()
                DataEvent:FireServer('SelectSlot', slot)
            end)
            if not okSelect then
                return false, 'SelectSlot failed: ' .. tostring(selectError)
            end
            -- The server answers with its own SelectSlot broadcast and a
            -- fresh mainData; give it a moment, then read again so Play is
            -- judged against what the server now believes.
            task.wait(1)
            local again = readMainData()
            if again then mainData = again end
            local readyAgain, whyAgain = Pure.slotReady(mainData, slot)
            if not readyAgain then
                return false, 'Refusing to press Play: ' .. whyAgain
            end
        end

        setStatus('Pressing Play on ' .. Pure.describeSlot(slot, mainData[slot]))
        queueReexec()

        local ok, result = pcall(function()
            return DataFunction:InvokeServer('Play')
        end)
        if not ok then
            return false, 'Play errored: ' .. tostring(result)
        end
        if not result then
            return false, 'The server refused Play. It does that when the slot is not playable yet.'
        end

        state.accepted = true
        local text = 'Play accepted on ' .. slot .. '. Waiting on the teleport.'
        if manual then notify(text, 6) end
        return true, text
    end

    -- ── the loop ──────────────────────────────────────────────

    if inLobby then
        task.spawn(function()
            while true do
                task.wait(0.5)

                local enabled = Toggles and Toggles.BLP_Auto and Toggles.BLP_Auto.Value == true
                state.delay = (Options and Options.BLP_Delay and Options.BLP_Delay.Value) or 5
                state.retry = (Options and Options.BLP_Retry and Options.BLP_Retry.Value) or 10
                state.maxTries = (Options and Options.BLP_MaxTries and Options.BLP_MaxTries.Value) or 5

                local verdict = Pure.playDecision(state, enabled, os.clock())

                if verdict == 'play' then
                    state.tries = state.tries + 1
                    state.lastTry = os.clock()
                    local ok, text = pressPlay(false)
                    if ok then
                        setStatus(text)
                    else
                        setStatus(string.format('Try %d of %d failed: %s',
                            state.tries, state.maxTries, text))
                        if state.tries >= state.maxTries then
                            notify('Autoplay gave up after ' .. state.tries .. ' tries: ' .. text, 10)
                        end
                    end
                elseif verdict == 'wait' and state.tries == 0 then
                    local left = state.delay - (os.clock() - state.joinedAt)
                    if left > 0 then
                        setStatus(string.format('Autoplay in %.0fs.', left))
                    end
                elseif verdict == 'off' and state.tries == 0 then
                    setStatus('Autoplay off. Press Play Now to do it once.')
                end
            end
        end)
    else
        setStatus('This is the game, not the lobby. Autoplay runs when you land in the menu.')
    end

    -- ── UI ────────────────────────────────────────────────────

    local Grp = Tab:AddLeftGroupbox('Autoplay')

    Grp:AddToggle('BLP_Auto', {
        Text = 'Press Play on join',
        -- On. rin: "the autoplay works, why can't you just make it on by
        -- default." It is the whole point of the lobby page: land in the
        -- lobby, play the slot the server already has you on, and carry on.
        -- It never creates a character and an empty slot is refused before
        -- anything is fired, so the worst case is that it gives up and says
        -- so.
        Default = true,
        Tooltip = 'In the lobby only. Plays the slot the server already has you on and never creates a character.',
        Callback = function(on)
            if on then
                state.tries = 0
                state.accepted = false
                state.joinedAt = os.clock()
            end
        end,
    })
    Grp:AddDropdown('BLP_Slot', {
        Text = 'Slot',
        Values = Pure.slotChoices(inLobby and readSlots() or nil, nil),
        Default = 1,
        Tooltip = 'Current keeps whatever slot the server has you on and fires nothing. Pick a number only if you want it switched.',
    })
    Grp:AddSlider('BLP_Delay', {
        Text = 'Wait After Join (s)', Default = 5, Min = 0, Max = 60, Rounding = 0,
        Tooltip = 'The menu asks the server for your data on a loop until it answers. Five seconds is usually past that.',
    })
    Grp:AddSlider('BLP_Retry', {
        Text = 'Retry Every (s)', Default = 10, Min = 2, Max = 120, Rounding = 0,
    })
    Grp:AddSlider('BLP_MaxTries', {
        Text = 'Give Up After (tries)', Default = 5, Min = 1, Max = 30, Rounding = 0,
    })
    Grp:AddToggle('BLP_Reexec', {
        Text = 'Re-run script after Play',
        Default = true,
        Tooltip = 'Queued with queue_on_teleport, so the hub comes back up in the game instead of dying with the lobby.',
    })
    Grp:AddInput('BLP_Script', {
        Default = "loadstring(game:HttpGet('" .. REEXEC_URL .. "'))()",
        Text = 'Script to re-run',
        Placeholder = 'queued with queue_on_teleport',
    })
    Grp:AddToggle('BLP_Notify', {
        Text = 'Notify on give up',
        Default = true,
    })

    Grp:AddDivider()

    statusLabel = Grp:AddLabel('Idle.', true)

    Grp:AddButton({ Text = 'Press Play Now', Func = function()
        task.spawn(function()
            local ok, text = pressPlay(true)
            setStatus(text)
            if not ok then notify(text, 8) end
        end)
    end })

    Grp:AddButton({ Text = 'Read My Slots', Func = function()
        task.spawn(function()
            if not inLobby then
                setStatus('Slots are only readable in the lobby.')
                return
            end
            local mainData, readError = readMainData()
            if not mainData then
                setStatus('No character data: ' .. tostring(readError))
                return
            end
            local choices = Pure.slotChoices(readSlots(), mainData)
            pcall(function() Options.BLP_Slot:SetValues(choices) end)
            local current = Pure.resolveSlot(mainData, 'Current')
            setStatus('On ' .. Pure.describeSlot(current, mainData[current])
                .. ' | ' .. tostring(#choices - 1) .. ' slots listed')
        end)
    end })

    Grp:AddButton({ Text = 'Return To Lobby', Func = function()
        if inLobby then
            setStatus('Already in the lobby.')
            return
        end
        queueReexec()
        setStatus('Teleporting to the lobby.')
        local ok, teleportError = pcall(function()
            TeleportService:Teleport(LOBBY_PLACE, LocalPlayer)
        end)
        if not ok then
            setStatus('The teleport was refused: ' .. tostring(teleportError))
            notify('Return To Lobby was refused: ' .. tostring(teleportError), 8)
        end
    end })

    do
        local failed = false
        TeleportService.TeleportInitFailed:Connect(function(player, _, message)
            if player ~= LocalPlayer then return end
            failed = true
            state.accepted = false
            setStatus('The teleport failed: ' .. tostring(message) .. '. Will retry.')
        end)
        RunService.Heartbeat:Connect(function()
            if failed and state.accepted then state.accepted = false end
        end)
    end

    if game.PlaceId == GAME_PLACE then
        setStatus('In the game. Return To Lobby sends you back to the menu.')
    end
end
