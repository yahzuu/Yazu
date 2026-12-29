-- ================================================================
--  Yazu | features/bloodlines_guard.lua
--  The two guards that stop a run rather than drive one: rin's life force
--  floor, and the staff watch.
--
--  They live here and not in features/bloodlines.lua for a mechanical
--  reason worth writing down, because it will come up again. That file is on
--  Luau's ceiling of 200 locals at chunk scope. Adding these two blocks to it
--  compiled until it did not, with
--
--      CompileError: Out of local registers when trying to allocate
--      player: exceeded limit 200
--
--  and wrapping each block in a called closure did not save it either. A
--  separate feature file is a function body of its own, with its own 200, and
--  is the answer rather than a workaround.
--
--  What crosses the file boundary, all through State, because rt is private
--  to bloodlines.lua:
--      State.BL_LifeHold   a reason string while the farm is held, else nil
--      State.BL_LifeNote   one line for the status panel
--      State.BL_StaffNote  one line for the status panel
--      State.BloodlinesHop the server picker bloodlines.lua already owns
--
--  combatTick in bloodlines.lua returns early on State.BL_LifeHold, so the
--  hold stops swings whoever switched the farm on.
-- ================================================================

return function(State, Tabs, Services, Library)
    local genv = (type(getgenv) == 'function' and getgenv()) or _G
    local Toggles = genv.Toggles or Toggles
    local Options = genv.Options or Options

    local Players = Services.Players or game:GetService('Players')
    local RunService = Services.RunService or game:GetService('RunService')
    local LocalPlayer = Players.LocalPlayer

    local Tab = Tabs.blSafety or Tabs.bloodlines or Tabs.main
    if not Tab then return end
    local Grp = Tab

    -- Last-run stamps for the two Heartbeat passes. A table rather than two
    -- locals because this file will grow more of them.
    local watchAt = { life = 0, staff = 0, census = 0, health = 0, shelter = 0 }

    local connections = {}
    local function connect(signal, fn)
        local conn = signal:Connect(fn)
        connections[#connections + 1] = conn
        return conn
    end

    --- The hop bloodlines.lua owns. Doing nothing is the right failure here:
    --- a staff watch that cannot hop must not invent its own teleport.
    local function hop()
        local picker = State.BloodlinesHop
        if type(picker) == 'function' then return picker() end
        Library:Notify('Cannot hop: bloodlines.lua did not publish a server picker', 8)
    end

    -- ================================================================
    --  LIFE FORCE
    -- ================================================================
    --  rin: he is around 45 and does not want testing to take him under 25.
    --
    --  CONFIRMED, read from the client twice over. The decompile binds it as
    --
    --      local HUD = Loadout:WaitForChild("HUD")
    --      local LifeForce = HUD:WaitForChild("LifeForce")
    --      HUD:WaitForChild("LifeForce"):WaitForChild("Value").Value = Value.LifeForce
    --
    --  and its own HUD script reads script.Parent.Value.Value to fill
    --  LifeForceAmountHolder.LifeForce.Text. The icon sweep of his running
    --  client found the same path standing there:
    --
    --      PlayerGui.ClientGui.Mainframe.Loadout.HUD.LifeForce.LifeForceBack
    --
    --  with the numbered ImageButtons 10, 20, 30 beside it, which is how the
    --  HUD draws the bar. So the number is the game's own, not an estimate.
    --
    --  The value object is read first and the text second. The text is what he
    --  is actually looking at on screen, so it is worth having as a fallback,
    --  but it is a string the HUD writes and can lag a frame behind the value.
    --
    --  nil is not zero here, and that matters more than usual. A life force
    --  that cannot be read must never satisfy a floor check by reading as 0 and
    --  never pass one by reading as 100. Unreadable means the guard holds.
    --
    --  UNKNOWN: nothing in the client says what spends life force or at what
    --  rate. Exactly one item in the whole item table restores it --
    --  Life Up Fruit, LifeForceAddition = 25. Chakra Fruit has no such field.
    do
        local LifeGuardGrp = Grp:AddLeftGroupbox('Life Force')

        -- What restores life force, and how each number is known.
        --
        -- Life Up Fruit 25 is CONFIRMED from GameManager.Items in the client
        -- dump: LifeForceAddition = 25, the only occurrence of that field in
        -- the whole client.
        --
        -- Chakra Fruit 50 is rin's, from playing it, and it is worth saying
        -- why his number wins over the dump. I first read the missing field
        -- as "Chakra Fruit does not restore life force". That inference was
        -- too strong. LifeForceAddition appears exactly once in the client and
        -- is never READ there -- no eat handler exists client-side, the same
        -- way addFoodCounters is defined and never called. Consumable effects
        -- are applied on the server, which is not in this dump. So the item
        -- table is a hint about the server's table, not a list of effects, and
        -- the absence of a field proves nothing about what eating one does.
        -- He can see the result on his own HUD; the dump cannot.
        local RESTORES = {
            { name = 'Chakra Fruit',  amount = 50, source = "rin, observed in game" },
            { name = 'Life Up Fruit', amount = 25, source = 'GameManager.Items, LifeForceAddition' },
        }
        local LIFE_UP_FRUIT = RESTORES[1].name     -- his stated first priority

        local function lifeForceHolder()
            local gui = LocalPlayer and LocalPlayer:FindFirstChild('PlayerGui')
            local client = gui and gui:FindFirstChild('ClientGui')
            local mainframe = client and client:FindFirstChild('Mainframe')
            local loadout = mainframe and mainframe:FindFirstChild('Loadout')
            local hud = loadout and loadout:FindFirstChild('HUD')
            return hud and hud:FindFirstChild('LifeForce') or nil
        end

        --- Life force, and where the number came from. nil when it cannot be read
        --- at all, which the guard treats as a stop rather than as a pass.
        local function lifeForce()
            local holder = lifeForceHolder()
            if not holder then return nil, 'no HUD' end

            local value = holder:FindFirstChild('Value')
            if value then
                local number = tonumber(value.Value)
                if type(number) == 'number' and number == number then return number, 'Value' end
            end

            local amount = holder:FindFirstChild('LifeForceAmountHolder')
            local text = amount and amount:FindFirstChild('LifeForce')
            if text then
                local number = tonumber(text.Text)
                if type(number) == 'number' and number == number then return number, 'Text' end
            end

            return nil, 'HUD found, no readable number'
        end

        local function reanimated()
            local holder = lifeForceHolder()
            local flag = holder and holder:FindFirstChild('Reanimated')
            if not flag then return nil end
            return flag.Value == true
        end

        --- What is held of each restoring fruit, and the life force it is
        --- worth in total. Counted in rin's own priority order: chakra fruit
        --- first, life up fruit second.
        local function fruitHeld()
            local counts, total, lines = {}, 0, {}
            for _, row in ipairs(RESTORES) do counts[row.name] = 0 end

            local function tally(container, toolsOnly)
                if not container then return end
                for _, item in ipairs(container:GetChildren()) do
                    if counts[item.Name] ~= nil and (not toolsOnly or item:IsA('Tool')) then
                        counts[item.Name] = counts[item.Name] + 1
                    end
                end
            end
            tally(LocalPlayer and LocalPlayer:FindFirstChild('Backpack'), false)
            tally(LocalPlayer and LocalPlayer.Character, true)

            for _, row in ipairs(RESTORES) do
                local n = counts[row.name]
                total = total + n * row.amount
                lines[#lines + 1] = string.format('%d %s', n, row.name)
            end
            return counts, total, table.concat(lines, ', ')
        end

        --- Eat one. rin asked for this explicitly: "if you can, find a live
        --- fruit and eat that live fruit to recover my thing."
        ---
        --- CONFIRMED from his own captured traffic on 2026-12-28:
        ---     Consumed("Life Up Fruit", 1)   FireServer
        ---     Consumed("Candy Cane", 1)      FireServer
        --- so the eat is an event with the item's name and a count. It
        --- answers nothing, which is why this reads life force again
        --- afterwards instead of reporting success on the send.
        local function eat(name)
            local events = (Services.ReplicatedStorage
                or game:GetService('ReplicatedStorage')):FindFirstChild('Events')
            local remote = events and events:FindFirstChild('DataEvent')
            if not (remote and remote:IsA('RemoteEvent')) then
                return false, 'no DataEvent'
            end
            local held = select(1, fruitHeld())
            if (held[name] or 0) < 1 then return false, 'none held' end
            local before = lifeForce()
            local ok, err = pcall(function() remote:FireServer('Consumed', name, 1) end)
            if not ok then return false, tostring(err) end
            -- The server moves life force, not the client, so the only honest
            -- test is whether the number went up.
            task.wait(1.2)
            local after = lifeForce()
            if before and after and after > before then
                return true, string.format('%d to %d', before, after)
            end
            return false, string.format('sent, but life force read %s then %s',
                tostring(before), tostring(after))
        end

        --- His order, not mine: chakra fruit first, life up fruit only if
        --- there is no chakra fruit. Both restore it.
        local function eatBest()
            local held = select(1, fruitHeld())
            for _, row in ipairs(RESTORES) do
                if (held[row.name] or 0) > 0 then
                    local ok, note = eat(row.name)
                    if ok then return true, row.name .. ': ' .. note end
                    return false, row.name .. ': ' .. note
                end
            end
            return false, 'nothing that restores life force in the backpack'
        end

        State.BloodlinesEatFruit = eatBest

        State.BloodlinesLifeForce = function()
            local value, source = lifeForce()
            return value, {
                source = source,
                floor = Options.BL_LifeFloor and Options.BL_LifeFloor.Value or nil,
                guarding = Toggles.BL_LifeGuard and Toggles.BL_LifeGuard.Value or false,
                reanimated = reanimated(),
                fruitHeld = select(1, fruitHeld()),
                fruitWorth = select(2, fruitHeld()),
                fruitLine = select(3, fruitHeld()),
                restores = RESTORES,
                holding = State.BL_LifeHold,
            }
        end

        LifeGuardGrp:AddToggle('BL_LifeEat', { Text = 'Eat A Fruit At The Floor', Default = true,
            Tooltip = 'Chakra fruit first, life up fruit second, which is rin\'s own order' })
        LifeGuardGrp:AddButton({ Text = 'Eat One Now', Func = function()
            task.spawn(function()
                local ate, note = eatBest()
                Library:Notify(ate and ('Ate a fruit: ' .. tostring(note))
                    or ('Could not: ' .. tostring(note)), 12)
            end)
        end })
        LifeGuardGrp:AddToggle('BL_LifeGuard', { Text = 'Guard Life Force', Default = true,
            Tooltip = 'Stops the farm once life force reaches the floor, or cannot be read' })
        LifeGuardGrp:AddSlider('BL_LifeFloor', { Text = 'Stop At Life Force', Default = 25,
            Min = 0, Max = 100, Rounding = 0,
            Tooltip = 'rin\'s own floor. The game says nothing about what spends life force.' })
        local lifeText = LifeGuardGrp:AddLabel('Life force: not read yet.', true)

        LifeGuardGrp:AddButton({ Text = 'Read Life Force Now', Func = function()
            local value, source = lifeForce()
            if value == nil then
                Library:Notify('Life force could not be read (' .. tostring(source) .. ')', 8)
                return
            end
            local _, worth, line = fruitHeld()
            Library:Notify(string.format('Life force %d, read off the HUD %s. Held: %s, worth %d.',
                value, tostring(source), line, worth), 8)
        end })

        local warnedAt = nil
        -- One shelter at a time: the sit travels, so a second attempt while
        -- the first is still walking would fight it for the character.
        local sheltering = false
        connect(RunService.Heartbeat, function()
            local now = os.clock()
            if now - (watchAt.life or 0) < 5 then return end
            watchAt.life = now

            if not (Toggles.BL_LifeGuard and Toggles.BL_LifeGuard.Value) then
                State.BL_LifeHold = nil
                lifeText:SetText('Life force: guard off.')
                State.BL_LifeNote = nil
                return
            end

            local value, source = lifeForce()
            local floor = Options.BL_LifeFloor.Value

            if value == nil then
                -- Unreadable holds. Guessing a number here is the one thing that
                -- would cost him the life force the guard exists to protect.
                State.BL_LifeHold = 'life force cannot be read (' .. tostring(source) .. '); holding'
                lifeText:SetText('Life force: cannot be read (' .. tostring(source) .. '). Holding.')
                State.BL_LifeNote = 'life force unreadable, holding'
                return
            end

            local _, worth, line = fruitHeld()
            lifeText:SetText(string.format('Life force %d, floor %d. Held: %s (worth %d).',
                value, floor, line, worth))
            State.BL_LifeNote = string.format('life force %d / floor %d', value, floor)

            if value <= floor then
                State.BL_LifeHold = string.format('life force %d is at the floor of %d; stopped', value, floor)

                -- The hold used to stop the farm swinging and nothing else,
                -- which left him standing in front of a boss with his low
                -- health retreat possibly off. On 2026-12-29 that cost rin
                -- his slot: deaths kept spending the life force this block
                -- exists to protect, while the hold sat there reporting
                -- itself every sixty seconds.
                --
                -- At the floor, three things now happen before anything
                -- else, every one of them reversible by him:
                --   the farm toggles go down, so nothing restarts a fight
                --   Retreat goes back up, whoever put it down
                --   he is sheltered where he stands
                for _, key in ipairs({ 'BL_AutoFarm', 'BL_AutoAttack',
                    'BL_AutoHarvest', 'BL_AutoLoot', 'BL_AutoFruits' }) do
                    local toggle = Toggles[key]
                    if toggle and toggle.Value then
                        pcall(function() toggle:SetValue(false) end)
                    end
                end
                if Toggles.BL_AutoSafety and Toggles.BL_AutoSafety.Value ~= true then
                    pcall(function() Toggles.BL_AutoSafety:SetValue(true) end)
                end
                -- Sitting at a chakra point is what grants the force field
                -- on this build, measured on d17: he went from no field to
                -- having one on a sit the server accepted. The shelter block
                -- further down publishes it. It is spawned because it
                -- travels, and a travel inside a Heartbeat would hold the
                -- whole loop.
                if type(State.BloodlinesShelterSit) == 'function' and not sheltering then
                    sheltering = true
                    task.spawn(function()
                        local okSit, note = pcall(State.BloodlinesShelterSit)
                        Library:Notify('Life force at the floor. Sheltering: '
                            .. tostring(note), 12)
                        sheltering = false
                    end)
                end

                -- He asked for the fruit to be eaten rather than for the run
                -- to simply stop, so it is tried first and the hold stays up
                -- until the number has actually moved. One attempt per
                -- minute, because eating a fruit that does not help would
                -- otherwise empty the backpack into a wall.
                if Toggles.BL_LifeEat and Toggles.BL_LifeEat.Value
                    and (warnedAt == nil or now - warnedAt > 60) then
                    task.spawn(function()
                        local ate, note = eatBest()
                        Library:Notify(ate and ('Ate a fruit: ' .. tostring(note))
                            or ('Could not restore it: ' .. tostring(note)), 12)
                    end)
                end
                if warnedAt == nil or now - warnedAt > 60 then
                    warnedAt = now
                    local extra = worth > 0
                        and string.format(' You are holding %s, worth %d life force. %s first.',
                            line, worth, LIFE_UP_FRUIT)
                        or ' Nothing that restores it in the backpack.'
                    Library:Notify(string.format('Life force %d has reached your floor of %d. Farming stopped.%s',
                        value, floor, extra), 12)
                end
                return
            end

            State.BL_LifeHold = nil
        end)
    end

    -- ================================================================
    --  STAFF WATCH
    -- ================================================================
    --  rin asked whether the hub kicks him when a staff member joins, and
    --  whether the safety is up to date. The honest answer before this was no,
    --  on every count, and it is worth writing down how it looked like a yes.
    --
    --  features/bloodlines_data.lua publishes D.StaffIds, 119 user ids with
    --  names beside them, out of the Zero Hub workspace dump of 2026-12-28,
    --  and defines D.isStaff(userId) over it. Nothing called D.isStaff.
    --  Nothing watched Players.PlayerAdded. Nothing left, hopped or warned.
    --  The ESP's own tag row has a chip labelled STAFF whose reader is
    --  literally function() return false end, so the only visible sign of the
    --  feature was a tag that could never light. The comment over D.StaffIds
    --  claimed "the runtime also checks group rank"; it did not, and IsInGroup
    --  appears once in this whole hub, in the aimbot's generic whitelist.
    --
    --  Worse: tests/check_sense.py allow-listed StaffIds with the reason
    --  "read through D.isStaff, not by name", true of the name and false of
    --  the fact, because D.isStaff had no callers either. The check that
    --  exists to catch this fault was the thing hiding it.
    --
    --  WHAT ZERO HUB ACTUALLY DOES, and what it does not.
    --
    --  rin said theirs checks ranks and friends, so theirs was read rather
    --  than guessed at. What his dump holds is Zero Hub's saved config, not
    --  its source, so this is their option surface and not their code. From
    --  configs/Auto.json, verbatim:
    --
    --      "BlStaffTreat": { "Staff Friends": true, "Server Followers": true }
    --      "BlStaffWhitelist": ""
    --      "BlKnownStaff": ""
    --      "BlNotifyPick": { "Staff Join": true, ... }
    --      "BlEspTagShow": { "Staff": true, "Village / rank": true, ... }
    --
    --  So two signals beyond an id list are CONFIRMED to exist in theirs:
    --  friends of known staff, and server followers. Plus two inputs, one for
    --  staff rin knows about himself and one to exempt people.
    --
    --  One correction, because it changes what gets built. Nothing in the
    --  dump shows a Roblox group rank check. Their ESP tag "Village / rank"
    --  is the in-game village rank -- the game's own rank table keys rewards
    --  by Anbu, Akatsuki, Kage and Akatsuki Leader -- which is a Bloodlines
    --  rank, not a Roblox group one. Their group id and rank threshold are
    --  not in the dump either, and neither is their id list. So the rank
    --  check here is built and left UNKNOWN at the group id, as an input
    --  defaulting to 0, meaning unset rather than group zero.
    --
    --  Reproduced from theirs: id list, known-staff input, whitelist, staff
    --  friends, server followers. Not reproduced: whatever their id list
    --  holds beyond the 119 in the dump, and their group id, because neither
    --  is in anything rin has given.
    do
        local StaffGrp = Grp:AddLeftGroupbox('Staff Watch')

        -- Explicitly listed rather than "every toggle", because the config,
        -- webhook and UI toggles are toggles too, and flipping those would
        -- lose his settings on the way out the door. These are the ones that
        -- move the character, hit something or send a remote.
        local PANIC_TOGGLES = {
            'BL_AutoFarm', 'BL_AutoAttack', 'BL_AutoTarget', 'BL_AutoHarvest',
            'BL_AutoLoot', 'BL_AutoFruits', 'BL_AutoGrip', 'BL_AutoQuest',
            'BL_AutoProgress', 'BL_AutoParry', 'BL_AutoChakraRest', 'BL_FruitRoam',
            'BL_GripNpcs', 'BL_GripPlayers', 'BL_GripAnyNpc', 'BL_Fly', 'BL_Speed',
            'BL_Noclip', 'BL_FarmNoclip', 'BL_MultiJump', 'BL_NoFall', 'BL_Platform',
            'BL_SilentAim', 'BL_IdleHigh', 'BL_SmoothFollow', 'BL_NoCooldowns',
            'BL_FireDash', 'BL_AvoidPlayers',
        }

        local function panic()
            local off = 0
            for _, key in ipairs(PANIC_TOGGLES) do
                local toggle = Toggles[key]
                if toggle and toggle.Value then
                    pcall(function() toggle:SetValue(false) end)
                    off = off + 1
                end
            end
            return off
        end

        --- The staff id list as a set, so a friend list can be intersected
        --- with it in one pass instead of 119 IsFriendsWith calls per player.
        local staffSet, staffSetFrom = nil, nil
        local function staffIds()
            local data = State.BloodlinesData
            local list = data and data.StaffIds
            if type(list) ~= 'table' then return nil end
            if staffSet and staffSetFrom == list then return staffSet end
            local set = {}
            for id, name in pairs(list) do
                local number = tonumber(id)
                if number then set[number] = name end
            end
            staffSet, staffSetFrom = set, list
            return set
        end

        --- Split one of rin's own text inputs into a set of ids and a set of
        --- lowercased names. He may type either, and typing a name is the
        --- normal case because that is what he sees on screen.
        local function parseList(text)
            local ids, names = {}, {}
            for piece in string.gmatch(tostring(text or ''), '[^,%s]+') do
                local number = tonumber(piece)
                if number then ids[number] = true else names[string.lower(piece)] = true end
            end
            return ids, names
        end

        local function whitelisted(player)
            local ids, names = parseList(Options.BL_StaffWhitelist and Options.BL_StaffWhitelist.Value)
            if ids[player.UserId] then return true end
            if names[string.lower(player.Name)] then return true end
            if player.DisplayName and names[string.lower(player.DisplayName)] then return true end
            return false
        end

        -- A friend lookup is a web call. Caching it per user id is not an
        -- optimisation here, it is the difference between the watch working
        -- and the watch being throttled into silence in a full server.
        local friendCache = {}

        --- Which listed staff this player is friends with, or nil when the
        --- lookup could not be made. nil is not "no friends": a throttled or
        --- blocked lookup must not read as a clean result.
        local function staffFriendsOf(player)
            local cached = friendCache[player.UserId]
            if cached ~= nil then
                if cached == false then return nil end
                return cached
            end

            local set = staffIds()
            if not set then return nil end

            local ok, pages = pcall(function() return Players:GetFriendsAsync(player.UserId) end)
            if not ok or pages == nil then
                friendCache[player.UserId] = false
                return nil
            end

            local hits = {}
            local scanned, guard = 0, 0
            local fine = pcall(function()
                while true do
                    for _, friend in ipairs(pages:GetCurrentPage()) do
                        scanned = scanned + 1
                        local id = tonumber(friend.Id)
                        if id and set[id] then
                            hits[#hits + 1] = set[id] or tostring(id)
                        end
                    end
                    -- Bounded, because a friend list has no documented
                    -- ceiling and a runaway page walk here would hang the
                    -- Heartbeat pass that called it.
                    guard = guard + 1
                    if pages.IsFinished or guard >= 20 then break end
                    pages:AdvanceToNextPageAsync()
                end
            end)
            if not fine and #hits == 0 then
                friendCache[player.UserId] = false
                return nil
            end
            friendCache[player.UserId] = hits
            return hits
        end

        --- FollowUserId is the user this player followed into the game, or 0.
        --- Zero Hub's "Server Followers" is this: somebody who did not find
        --- the server, they found you.
        local function followedMe(player)
            local ok, id = pcall(function() return player.FollowUserId end)
            if not ok then return false end
            local number = tonumber(id) or 0
            return number ~= 0 and number == LocalPlayer.UserId
        end

        -- The live run on 2026-12-29 reported "staff friends: false, server
        -- followers: false" with both set on by default, which is the dodge
        -- fault in miniature: the toggle was lit and the signal was off. This
        -- library hands a multi dropdown back as either { ['X'] = true } or
        -- { 'X' }, and reading only the first shape made both signals read as
        -- off. Both shapes now, the same way Pure.asFilter does it.
        local function treating(which)
            local pick = Options.BL_StaffTreat and Options.BL_StaffTreat.Value
            if type(pick) ~= 'table' then return false end
            if pick[which] == true then return true end
            for key, entry in pairs(pick) do
                if type(key) == 'number' and entry == which then return true end
            end
            return false
        end

        --- Whether a player counts as staff, and the reason it fired on.
        --- Reasons are returned so a notify can say which signal it was,
        --- because "staff detected" with no reason is unauditable.
        local function staffReason(player)
            if player == nil or player == LocalPlayer then return false end
            if whitelisted(player) then return false end

            local set = staffIds()
            if set and set[player.UserId] then
                local name = set[player.UserId]
                return true, 'in the staff id list'
                    .. (type(name) == 'string' and (' as ' .. name) or '')
            end

            local ids, names = parseList(Options.BL_KnownStaff and Options.BL_KnownStaff.Value)
            if ids[player.UserId] or names[string.lower(player.Name)] then
                return true, 'on your own known-staff list'
            end

            -- The group check is the half that does not go stale, and it only
            -- runs once rin supplies a group id. 0 means unset, not group 0.
            local groupId = tonumber(Options.BL_StaffGroupId and Options.BL_StaffGroupId.Value) or 0
            if groupId > 0 then
                local ok, rank = pcall(function() return player:GetRankInGroup(groupId) end)
                if ok and type(rank) == 'number' and rank >= Options.BL_StaffMinRank.Value then
                    return true, string.format('rank %d in group %d', rank, groupId)
                end
            end

            if treating('Server Followers') and followedMe(player) then
                return true, 'followed you into this server'
            end

            if treating('Staff Friends') then
                local friends = staffFriendsOf(player)
                if friends and #friends > 0 then
                    local shown = {}
                    for index = 1, math.min(#friends, 3) do shown[index] = friends[index] end
                    return true, 'friends with listed staff (' .. table.concat(shown, ', ')
                        .. (#friends > 3 and (' and %d more'):format(#friends - 3) or '') .. ')'
                end
            end

            return false
        end

        State.BloodlinesStaffScan = function()
            local rows = {}
            for _, player in ipairs(Players:GetPlayers()) do
                local hit, why = staffReason(player)
                if hit then
                    rows[#rows + 1] = { name = player.Name, userId = player.UserId, why = why }
                end
            end
            local set = staffIds()
            local listed = 0
            if set then for _ in pairs(set) do listed = listed + 1 end end
            local lookupsFailed = 0
            for _, value in pairs(friendCache) do
                if value == false then lookupsFailed = lookupsFailed + 1 end
            end
            local data = State.BloodlinesData
            return rows, {
                players = #Players:GetPlayers(),
                listed = listed,
                source = data and data.SOURCE or nil,
                groupId = tonumber(Options.BL_StaffGroupId and Options.BL_StaffGroupId.Value) or 0,
                watching = Toggles.BL_StaffWatch and Toggles.BL_StaffWatch.Value or false,
                action = Options.BL_StaffAction and Options.BL_StaffAction.Value or nil,
                friendsOn = treating('Staff Friends'),
                followersOn = treating('Server Followers'),
                friendLookupsFailed = lookupsFailed,
                panicList = #PANIC_TOGGLES,
            }
        end

        StaffGrp:AddToggle('BL_StaffWatch', { Text = 'Watch For Staff', Default = true,
            Tooltip = 'Checks everyone here and everyone who joins' })
        StaffGrp:AddDropdown('BL_StaffTreat', { Text = 'Also Treat As Staff', Multi = true,
            Values = { 'Staff Friends', 'Server Followers' },
            Default = { ['Staff Friends'] = true, ['Server Followers'] = true },
            Tooltip = 'Both signals Zero Hub\'s own config carries beside its id list' })
        StaffGrp:AddDropdown('BL_StaffAction', { Text = 'On Staff', Default = 'Leave the game',
            Values = { 'Leave the game', 'Hop to another server', 'Warn only' },
            Tooltip = 'Everything that moves you is switched off first, whichever you pick' })
        StaffGrp:AddInput('BL_KnownStaff', { Text = 'Known Staff', Default = '',
            Placeholder = 'Names or ids, comma separated',
            Tooltip = 'Anyone you know of that the dumped list is too old to hold' })
        StaffGrp:AddInput('BL_StaffWhitelist', { Text = 'Never Staff', Default = '',
            Placeholder = 'Names or ids, comma separated',
            Tooltip = 'Checked first, so a false positive can be silenced without the watch off' })
        StaffGrp:AddInput('BL_StaffGroupId', { Text = 'Staff Group ID', Default = '0', Numeric = true,
            Placeholder = 'Unknown, 0 is off',
            Tooltip = 'No dump names the group, so the rank check waits for you' })
        StaffGrp:AddSlider('BL_StaffMinRank', { Text = 'Staff Rank At Least', Default = 1,
            Min = 1, Max = 255, Rounding = 0,
            Tooltip = 'Only used once a group id is set above' })
        local staffLabel = StaffGrp:AddLabel('Staff watch: not run yet.', true)

        local acted = false

        local function act(player, why)
            local off = panic()
            local action = Options.BL_StaffAction.Value
            local line = string.format('%s (%d) is %s.', player.Name, player.UserId, tostring(why))
            State.BL_StaffNote = line

            if action == 'Warn only' then
                Library:Notify(line .. ' ' .. off .. ' feature(s) switched off. Not leaving: set to warn only.', 15)
                return
            end

            -- Once is enough. Two staff arriving together must not fire two
            -- teleports, and a kick already asked for needs no second ask.
            if acted then return end
            acted = true

            if action == 'Hop to another server' then
                Library:Notify(line .. ' ' .. off .. ' feature(s) off, hopping.', 10)
                task.spawn(hop)
                return
            end

            Library:Notify(line .. ' ' .. off .. ' feature(s) off, leaving.', 10)
            task.delay(0.5, function()
                pcall(function()
                    LocalPlayer:Kick('Yazu: ' .. line .. ' Left on the staff watch.')
                end)
            end)
        end

        local function consider(player)
            if not (Toggles.BL_StaffWatch and Toggles.BL_StaffWatch.Value) then return end
            local hit, why = staffReason(player)
            if hit then act(player, why) end
        end

        local function describe()
            local rows, info = State.BloodlinesStaffScan()
            if #rows == 0 then
                staffLabel:SetText(string.format(
                    'Staff watch: %d player(s), none flagged. %d ids from %s.%s',
                    info.players, info.listed, tostring(info.source),
                    info.friendLookupsFailed > 0
                        and (' ' .. info.friendLookupsFailed .. ' friend lookup(s) failed.') or ''))
                return rows
            end
            local names = {}
            for _, row in ipairs(rows) do names[#names + 1] = row.name .. ' (' .. row.why .. ')' end
            staffLabel:SetText('Staff here: ' .. table.concat(names, ', '))
            return rows
        end

        StaffGrp:AddButton({ Text = 'Check Who Is Here Now', Func = function()
            local rows, info = State.BloodlinesStaffScan()
            describe()
            if #rows > 0 then
                Library:Notify('Flagged in this server: ' .. tostring(#rows), 10)
                return
            end
            Library:Notify(string.format(
                'Nobody flagged among %d player(s). %d ids from %s. Friends %s, followers %s, group %s.%s',
                info.players, info.listed, tostring(info.source),
                info.friendsOn and 'on' or 'off', info.followersOn and 'on' or 'off',
                info.groupId > 0 and tostring(info.groupId) or 'unset',
                info.friendLookupsFailed > 0
                    and (' ' .. info.friendLookupsFailed .. ' friend lookup(s) failed.') or ''), 14)
        end })

        -- Both halves, because a staff member already standing there when the
        -- hub loaded never fires PlayerAdded, and that is the case a
        -- join-only watch misses every single time.
        connect(Players.PlayerAdded, function(player)
            -- The friend lookup yields, so this runs off the signal rather
            -- than in it.
            task.spawn(function()
                task.wait(0.5)
                consider(player)
            end)
        end)
        for _, player in ipairs(Players:GetPlayers()) do
            task.spawn(function() consider(player) end)
        end

        connect(Players.PlayerRemoving, function(player)
            friendCache[player.UserId] = nil
        end)

        connect(RunService.Heartbeat, function()
            local now = os.clock()
            if now - (watchAt.staff or 0) < 10 then return end
            watchAt.staff = now
            if not (Toggles.BL_StaffWatch and Toggles.BL_StaffWatch.Value) then
                staffLabel:SetText('Staff watch: off.')
                State.BL_StaffNote = nil
                return
            end
            -- The sweep runs because a friend lookup can fail on the join and
            -- succeed later, and because PlayerAdded is not guaranteed to have
            -- fired for somebody mid-join when the hub started.
            task.spawn(function()
                for _, row in ipairs(describe()) do
                    local player = Players:FindFirstChild(row.name)
                    if player then consider(player) end
                end
            end)
        end)
    end


    -- ================================================================
    --  IDLE SHELTER
    -- ================================================================
    --  rin, going to sleep: "make sure you have this force field around you
    --  ... when you load into the game, if you don't move, you will maintain
    --  this force field ... another way to get this force field is if you sit
    --  at any chakra points ... I just want to be safe in the open."
    --
    --  His description is a claim about the game, so the game was read rather
    --  than taken as spec, and it checks out. The force field is a real
    --  instance on the character and it is the protection itself, not a
    --  decoration. The game's own code skips a character that has one, in
    --  every place that matters:
    --
    --      if Object:FindFirstChild("ForceField") then return end       L16649
    --      if Settings and (Settings.Knocked.Value ~= true
    --          and not Value:FindFirstChild("ForceField")) then         L13687
    --      if Character:FindFirstChild("ForceField") then continue end  L13723
    --
    --  which are the damage handler, the nearest-target pick and the
    --  area-effect loop. A character carrying one is not hit and is not
    --  chosen. The menu hides it rather than removing it:
    --
    --      local ForceField = Character:WaitForChild("ForceField")      L441484
    --      ForceField.Visible = false
    --      ... on load in: ForceField.Visible = true                    L441576
    --
    --  WHAT IS UNKNOWN, and it matters: what REMOVES it. The server owns the
    --  instance and the rule that takes it away is server-side, so nothing in
    --  this dump says whether it is movement, an attack, a timer or all
    --  three. rin says movement. This hub therefore does not claim to grant
    --  or hold a force field. It does three things it can honestly do:
    --
    --    1. Read whether he has one. That is a confirmed, exact test.
    --    2. Stop moving him while he has one, so if movement is what takes it
    --       away, nothing here is what takes it away.
    --    3. Sit him at a chakra point when he has none, which is his other
    --       route, and then read again and RECORD whether sitting actually
    --       produced one. After a night that record is the answer to whether
    --       his second route works, taken from his own client.
    --
    --  Auto Continue and the autoplay are suspended while sheltering and put
    --  back afterwards, because he raised that himself: a shelter that the
    --  menu presser drags him out of is not a shelter.
    do
        local ShelterGrp = Grp:AddRightGroupbox('Idle Shelter')

        -- The toggles that mean a test is running. While any of these is on
        -- the shelter stays out of the way, because parking the character
        -- mid-farm would look exactly like the Avoid Players fault.
        local TESTING_TOGGLES = {
            'BL_AutoFarm', 'BL_AutoAttack', 'BL_AutoHarvest', 'BL_AutoLoot',
            'BL_AutoFruits', 'BL_AutoQuest', 'BL_AutoProgress', 'BL_AutoGrip',
            'BL_FruitRoam', 'BL_DropScan', 'BL_AutoTarget',
        }
        -- Suspended while sheltering, and only these, so a restore cannot
        -- turn something on that he had off.
        local PULLERS = { 'BL_AutoContinue', 'BL_PressAnything', 'BL_AutoProgress' }

        -- Where he actually was, sampled by the shelter loop. A toggle being
        -- on is not the same as the character being busy: the d17 run on his
        -- client stood the shelter down for the whole session because
        -- BL_FruitRoam was on, while the character sat in one place. He asked
        -- to be safe when he is not moving, so movement is what is measured.
        local lastSpot = nil
        local lastMovedAt = os.clock()
        local STILL_STUDS = 8

        --- Updates the movement record and answers whether he has moved in the
        --- last `window` seconds. nil position (no character) counts as not
        --- moving, because a character that is not there cannot be mid-fight.
        local function movedWithin(window)
            local char = LocalPlayer.Character
            local root = char and char:FindFirstChild('HumanoidRootPart')
            local spot = root and root.Position or nil
            local now = os.clock()
            if spot then
                if lastSpot == nil or (spot - lastSpot).Magnitude > STILL_STUDS then
                    lastSpot = spot
                    lastMovedAt = now
                end
            end
            return (now - lastMovedAt) < window, now - lastMovedAt
        end

        local function testing()
            local onKey = nil
            for _, key in ipairs(TESTING_TOGGLES) do
                local toggle = Toggles[key]
                if toggle and toggle.Value then onKey = key break end
            end
            if onKey == nil then return false, nil, 0 end
            -- 'Never' is the old behaviour: any farm toggle holds the shelter
            -- off, whatever the character is doing.
            local when = Options.BL_ShelterWhileFarming
                and Options.BL_ShelterWhileFarming.Value or 'When he stops moving'
            if when == 'Never' then return true, onKey, 0 end
            local moving, stillFor = movedWithin(Options.BL_ShelterAfter
                and Options.BL_ShelterAfter.Value or 20)
            return moving, onKey, stillFor
        end

        --- Whether the character is carrying a force field right now.
        --- CONFIRMED: this is the same test the game's own damage handler
        --- makes. nil means there is no character to ask about, which is not
        --- the same as unprotected.
        local function protected()
            local char = LocalPlayer.Character
            if not char then return nil end
            return char:FindFirstChild('ForceField') ~= nil
        end

        local record = {
            sits = 0, sitsThatGranted = 0, lastSit = nil,
            heldFor = 0, lastSeen = nil, lostAt = nil, losses = 0,
        }

        State.BloodlinesShelter = function()
            local on = protected()
            local busy, which, stillFor = testing()
            return {
                protected = on,
                testing = busy,
                testingBecause = which,
                stillFor = stillFor,
                whileFarming = Options.BL_ShelterWhileFarming
                    and Options.BL_ShelterWhileFarming.Value or nil,
                sits = record.sits,
                sitsThatGranted = record.sitsThatGranted,
                lastSit = record.lastSit,
                losses = record.losses,
                heldFor = record.heldFor,
                mode = Options.BL_ShelterMode and Options.BL_ShelterMode.Value or nil,
                watching = Toggles.BL_Shelter and Toggles.BL_Shelter.Value or false,
            }
        end

        ShelterGrp:AddToggle('BL_Shelter', { Text = 'Shelter When Idle', Default = true,
            Tooltip = 'Keeps him still, and sits him at a chakra point when he is exposed' })
        ShelterGrp:AddDropdown('BL_ShelterMode', { Text = 'How', Default = 'Both',
            Values = { 'Only stay still', 'Sit at a chakra point', 'Both' },
            Tooltip = 'Staying still cannot be what loses the field if nothing moves him' })
        ShelterGrp:AddDropdown('BL_ShelterWhileFarming', { Text = 'While Farming',
            Default = 'When he stops moving',
            Values = { 'Never', 'When he stops moving' },
            Tooltip = 'Never leaves him exposed whenever a farm toggle is on' })
        ShelterGrp:AddSlider('BL_ShelterAfter', { Text = 'Idle For (s)', Default = 20,
            Min = 5, Max = 300, Rounding = 0,
            Tooltip = 'How long with no test running before he is parked' })
        local shelterLabel = ShelterGrp:AddLabel('Shelter: not run yet.', true)

        local suspended = {}
        local function suspendPullers()
            for _, key in ipairs(PULLERS) do
                local toggle = Toggles[key]
                if toggle and toggle.Value and suspended[key] == nil then
                    suspended[key] = true
                    pcall(function() toggle:SetValue(false) end)
                end
            end
        end
        local function restorePullers()
            for key, was in pairs(suspended) do
                if was then
                    local toggle = Toggles[key]
                    if toggle then pcall(function() toggle:SetValue(true) end) end
                end
            end
            suspended = {}
        end

        --- Sit at the nearest chakra point and find out whether it granted a
        --- force field. The answer is recorded either way, because "sitting
        --- grants it" is rin's claim and this is the measurement of it.
        local function sitAndCheck()
            local sit = State.BloodlinesChakraRestNow
            if type(sit) ~= 'function' then return false, 'no chakra rest on this build' end
            local before = protected()
            local ok, note = pcall(sit)
            record.sits = record.sits + 1
            -- The server has to place the instance, so this waits before
            -- reading rather than reading on the same frame.
            task.wait(2)
            local after = protected()
            if after and not before then
                record.sitsThatGranted = record.sitsThatGranted + 1
                record.lastSit = 'granted a force field'
            elseif after then
                record.lastSit = 'already had one'
            else
                record.lastSit = 'no force field after sitting'
            end
            return ok == true, tostring(note) .. '; ' .. record.lastSit
        end

        State.BloodlinesShelterSit = sitAndCheck

        ShelterGrp:AddButton({ Text = 'Shelter Him Now', Func = function()
            task.spawn(function()
                suspendPullers()
                local ok, note = sitAndCheck()
                Library:Notify('Shelter: ' .. tostring(note), 12)
            end)
        end })

        ShelterGrp:AddButton({ Text = 'Is He Protected', Func = function()
            local on = protected()
            Library:Notify(on == nil and 'No character loaded'
                or (on and 'Yes, he is carrying a force field'
                    or 'No force field; he can be hit'), 10)
        end })

        local idleSince = nil
        local sheltering = false
        local lastSitAt = 0

        connect(RunService.Heartbeat, function()
            local now = os.clock()
            if now - (watchAt.shelter or 0) < 5 then return end
            watchAt.shelter = now

            if not (Toggles.BL_Shelter and Toggles.BL_Shelter.Value) then
                if sheltering then
                    sheltering = false
                    State.BL_ShelterHold = nil
                    restorePullers()
                end
                shelterLabel:SetText('Shelter: off.')
                State.BL_ShelterNote = nil
                return
            end

            local on = protected()
            if on then
                record.lastSeen = now
            elseif record.lastSeen and not record.lostAt then
                record.lostAt = now
                record.losses = record.losses + 1
            end

            local busy, which, stillFor = testing()
            if busy then
                idleSince = nil
                if sheltering then
                    sheltering = false
                    State.BL_ShelterHold = nil
                    restorePullers()
                end
                shelterLabel:SetText(string.format('Shelter: standing down, %s is moving him.%s',
                    tostring(which), on and ' He is protected anyway.' or ''))
                State.BL_ShelterNote = 'standing down for ' .. tostring(which)
                return
            end

            idleSince = idleSince or now
            local idleFor = now - idleSince
            if idleFor < Options.BL_ShelterAfter.Value then
                shelterLabel:SetText(string.format('Shelter: idle %.0fs of %d.%s',
                    idleFor, Options.BL_ShelterAfter.Value,
                    on and ' Protected.' or ' NOT protected.'))
                return
            end

            if not sheltering then
                sheltering = true
                suspendPullers()
                -- Read by every mover in bloodlines.lua the same way the life
                -- force hold is, so nothing walks him out of the shelter.
                State.BL_ShelterHold = 'sheltering while idle'
            end

            local mode = Options.BL_ShelterMode.Value
            if on == false and mode ~= 'Only stay still' and now - lastSitAt > 60 then
                lastSitAt = now
                task.spawn(sitAndCheck)
            end

            local held = ''
            if which ~= nil then
                held = string.format(' %s is on but has not moved him for %.0fs, so it is held.',
                    tostring(which), stillFor or 0)
            end
            shelterLabel:SetText(string.format(
                '%s. Sat %d time(s), %d granted a field. Lost it %d time(s).%s',
                on and 'Sheltering, protected' or 'Sheltering, NOT protected',
                record.sits, record.sitsThatGranted, record.losses, held))
            State.BL_ShelterNote = on and 'sheltered and protected' or 'sheltered, no field'
        end)
    end

    -- ================================================================
    --  CLIENT HEALTH
    -- ================================================================
    --  rin, looking at his own monitor: "why is the CPU, like the stats, all
    --  of that, why are they genuinely so high? And why am I on 2 FPS? ...
    --  Maybe you forgot to unload the previous scripts."
    --
    --  He was right. main.lua called each feature file and threw away what it
    --  returned, and every feature file ends with a function that disconnects
    --  what it built. None of them were ever called, so each reload left the
    --  previous run's Heartbeat and RenderStepped connections running and
    --  stacked a fresh set on top. Seven runs were alive in his VM.
    --
    --  The collection is fixed in main.lua. This card is the part he can see
    --  and press: what is connected now, and the two ways out. A rejoin is
    --  the only thing that clears connections an earlier run leaked, because
    --  nothing in this session can reach them.
    do
        local HealthGrp = Grp:AddRightGroupbox('Client Health')

        local function frameConnections()
            if type(getconnections) ~= 'function' then return nil end
            local total, parts = 0, {}
            for _, name in ipairs({ 'Heartbeat', 'RenderStepped', 'Stepped' }) do
                local ok, list = pcall(function() return getconnections(RunService[name]) end)
                if ok and type(list) == 'table' then
                    total = total + #list
                    parts[#parts + 1] = name .. ' ' .. #list
                end
            end
            if #parts == 0 then return nil end
            return total, table.concat(parts, ', ')
        end

        local healthLabel = HealthGrp:AddLabel('Client health: not read yet.', true)

        local function readHealth()
            local held, swept = nil, nil
            if type(State.YazuFeatureCleanups) == 'function' then
                local ok, a, b = pcall(State.YazuFeatureCleanups)
                if ok then held, swept = a, b end
            end
            local total, parts = frameConnections()
            local line
            if total == nil then
                line = string.format('Cleanups held %s, swept %s. Per-frame connections cannot be counted here.',
                    tostring(held), tostring(swept))
            else
                line = string.format('%d per-frame connections (%s). Cleanups held %s, swept %s.',
                    total, parts, tostring(held), tostring(swept))
            end
            healthLabel:SetText(line)
            return line
        end

        State.BloodlinesClientHealth = readHealth

        HealthGrp:AddButton({ Text = 'Read Client Health', Func = function()
            Library:Notify(readHealth(), 14)
        end })

        HealthGrp:AddButton({ Text = 'Rejoin Another Server', Func = function()
            local rejoin = State.YazuRejoin
            if type(rejoin) ~= 'function' then
                Library:Notify('This build cannot rejoin by itself; relaunch Roblox', 8)
                return
            end
            Library:Notify('Leaving for another server. A fresh client is the only'
                .. ' thing that clears what an older run left behind.', 8)
            task.spawn(rejoin)
        end })

        HealthGrp:AddButton({ Text = 'Unload The Hub', Func = function()
            local unload = State.YazuUnload
            if type(unload) ~= 'function' then
                Library:Notify('This build has no clean unload; relaunch Roblox', 8)
                return
            end
            task.spawn(unload)
        end })

        connect(RunService.Heartbeat, function()
            local now = os.clock()
            if now - (watchAt.health or 0) < 15 then return end
            watchAt.health = now
            pcall(readHealth)
        end)
    end

    -- ================================================================
    --  BOSS CENSUS
    -- ================================================================
    --  rin: "the uptime on bosses, if it's alive, how long it's been dead,
    --  the HP, the status, the percentage. Or I don't want the percentage, I
    --  want raw HP. But if that's too much work or too heavy a load, I don't
    --  mind a percentage."
    --
    --  Raw HP costs nothing, so he gets raw HP. The watch in bloodlines.lua
    --  already records the number every five seconds off the model's own
    --  Humanoid; this card is the part he can actually read. Both are shown,
    --  raw first, because "415 / 750" tells him it is worth going and "55%"
    --  does not tell him whether that is a 300 HP boss or a 1000 HP one.
    --
    --  Where each column comes from, so nothing here is mistaken for a guess:
    --      state       Knocked and Stunned off the model's own Settings
    --                  folder, otherwise alive, dead or gone
    --      hp, maxHp   the model's Humanoid while it is in the world, and the
    --                  last reading the watch took once it is not
    --      down for     stamped once, when the boss left the world
    --      last seen    the watch's own last sighting
    --
    --  A boss that is not in the world is not the same as a dead one and the
    --  card keeps them apart: Roblox streams distant models out, so "gone"
    --  usually means too far away rather than killed.
    do
        local CensusGrp = (Tabs.blBossFarm or Tabs.blFarm or Grp):AddRightGroupbox('Boss Census')

        local gmCache2, gmTried2 = nil, false
        local function gmData2()
            if gmTried2 then return gmCache2 end
            gmTried2 = true
            local gm = (Services.ReplicatedStorage or game:GetService('ReplicatedStorage'))
                :FindFirstChild('GameManager')
            local ok, data = pcall(function() return gm and require(gm) or nil end)
            if ok and type(data) == 'table' then gmCache2 = data end
            return gmCache2
        end

        local iconFor2
        do
            local cache = {}
            iconFor2 = function(name)
                if type(name) ~= 'string' or name == '' then return nil end
                if cache[name] ~= nil then return cache[name] ~= false and cache[name] or nil end
                local data = State.BloodlinesData
                local url = nil
                -- A boss has no entry in the item table, so this usually
                -- comes back nil and the row draws its first letter instead.
                -- That is the designed outcome, not a failure: inventing a
                -- picture for a boss would be worse than a letter.
                if data and type(data.itemIcon) == 'function' then
                    local ok, got = pcall(data.itemIcon, name, gmData2())
                    if ok and type(got) == 'string' then url = got end
                end
                cache[name] = url or false
                return url
            end
        end

        local function clock(seconds)
            local n = tonumber(seconds)
            if n == nil then return nil end
            if n < 60 then return string.format('%ds', math.floor(n)) end
            if n < 3600 then return string.format('%dm %02ds', math.floor(n / 60), math.floor(n % 60)) end
            return string.format('%dh %02dm', math.floor(n / 3600), math.floor(n % 3600 / 60))
        end

        CensusGrp:AddToggle('BL_CensusLive', { Text = 'Keep The Census Live', Default = true,
            Tooltip = 'Redraws every few seconds from the watch already running' })
        CensusGrp:AddSlider('BL_CensusEvery', { Text = 'Redraw Every (s)', Default = 5,
            Min = 2, Max = 60, Rounding = 0,
            Tooltip = 'The watch itself samples every five seconds regardless' })
        CensusGrp:AddToggle('BL_CensusAliveOnly', { Text = 'Only The Ones Standing', Default = false,
            Tooltip = 'Hides every boss the client cannot currently see' })
        local censusList = CensusGrp:AddIconList({
            emptyText = 'No boss seen yet.',
            rowHeight = 24,
        })
        local censusLabel = CensusGrp:AddLabel('Census: not run yet.', true)

        local function rowsNow()
            local watch = State.BloodlinesBossWatch
            if type(watch) ~= 'function' then return nil end
            local ok, got = pcall(watch)
            if not ok or type(got) ~= 'table' then return nil end
            return got
        end

        local function redraw()
            local census = rowsNow()
            if census == nil then
                censusLabel:SetText('Census: the boss watch is not published on this build.')
                return
            end

            local aliveOnly = Toggles.BL_CensusAliveOnly and Toggles.BL_CensusAliveOnly.Value
            local rows, standing, down = {}, 0, 0
            for _, row in ipairs(census) do
                if row.present then standing = standing + 1 else down = down + 1 end
                if not (aliveOnly and not row.present) then
                    local hp = tonumber(row.hp)
                    local maxHp = tonumber(row.maxHp)
                    local health
                    if hp and maxHp and maxHp > 0 then
                        health = string.format('%d/%d', math.floor(hp), math.floor(maxHp))
                    elseif hp then
                        health = string.format('%d', math.floor(hp))
                    else
                        health = 'HP unknown'
                    end

                    local when
                    if row.present then
                        when = tostring(row.state)
                    elseif row.neverSeen then
                        when = 'never seen'
                    else
                        local downFor = clock(row.secondsDown)
                        local lastSeen = clock(row.secondsSinceSeen)
                        when = tostring(row.state)
                            .. (downFor and (' ' .. downFor) or (lastSeen and (' seen ' .. lastSeen .. ' ago') or ''))
                    end

                    -- Click a row to stand in that boss's region. The spot
                    -- comes from rin's own Zero Hub dump and is a place to
                    -- stand, not the boss's position: the three floors this
                    -- hub has measured sit 48 to 215 studs from theirs. So
                    -- the row says "go to its room", never "go to it".
                    local goTo = nil
                    local data = State.BloodlinesData
                    local x, y, z, key
                    if data and type(data.bossRewardSpot) == 'function' then
                        local okSpot, gx, gy, gz, gkey = pcall(data.bossRewardSpot, row.name)
                        if okSpot and gx then x, y, z, key = gx, gy, gz, gkey end
                    end
                    if x then
                        goTo = function()
                            local travel = State.BloodlinesTravel
                            if type(travel) ~= 'function' then
                                Library:Notify('Travel is not published on this build', 4)
                                return
                            end
                            Library:Notify('Going to the ' .. tostring(key) .. ' room', 4)
                            task.spawn(function()
                                local okGo = pcall(travel, 'bosscensus',
                                    CFrame.new(Vector3.new(x, y, z)))
                                Library:Notify(okGo and ('Arrived at the ' .. tostring(key) .. ' room')
                                    or 'Could not travel there', 5)
                            end)
                        end
                    end
                    rows[#rows + 1] = {
                        icon = iconFor2(row.name),
                        text = row.name .. '  ' .. when,
                        detail = health .. (x and '  · click: its room' or ''),
                        onClick = goTo,
                    }
                end
            end
            censusList:SetRows(rows)
            censusLabel:SetText(string.format('%d boss(es) known: %d standing, %d not in the world.',
                #census, standing, down))
        end

        State.BloodlinesCensusRedraw = redraw

        CensusGrp:AddButton({ Text = 'Redraw The Census', Func = function()
            redraw()
            local census = rowsNow()
            Library:Notify(census and (tostring(#census) .. ' boss(es) in the census')
                or 'The boss watch is not published on this build', 8)
        end })

        connect(RunService.Heartbeat, function()
            if not (Toggles.BL_CensusLive and Toggles.BL_CensusLive.Value) then return end
            local now = os.clock()
            if now - (watchAt.census or 0) < (Options.BL_CensusEvery and Options.BL_CensusEvery.Value or 5) then return end
            watchAt.census = now
            pcall(redraw)
        end)
    end

    return function()
        for _, conn in ipairs(connections) do pcall(function() conn:Disconnect() end) end
        connections = {}
        State.BL_LifeHold = nil
    end
end
