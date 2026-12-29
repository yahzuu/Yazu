-- ================================================================
--  Yazu | features/bloodlines_drops.lua
--  Server-wide drop scanner: find a drop anywhere the client can reach it,
--  go to it, pick it up, go to the next one.
--
--  rin: "in Zero Hub a cool feature they had was it was able to detect any
--  life fruits, if there were any life fruits in the server, not around me,
--  in the server, and it would teleport me there. I'd like for you to do this
--  with life fruit, as well as any drops. It can be schematics or eyes."
--
--  HOW THE GAME ITSELF SURFACES A DROP, which is the whole answer and is
--  CONFIRMED from the client dump at L456085 and L456141:
--
--      local InvokeServer = DataFunction:InvokeServer("NearbyFruitsPlease")
--      ...
--      InvokeServer[Index4].Parent = workspace
--      InvokeServer[Index4]:SetAttribute("RealName", InvokeServer[Index4].Name)
--      GameManager:generateValue("StringValue", "Pickupable").Parent = ...
--
--      local InvokeServer2 = DataFunction:InvokeServer("NearbyTrinketsPlease")
--      ... same shape, for trinkets
--
--  So a drop is NOT sitting in the workspace waiting to be found. The server
--  holds it and hands it over when asked, and the game's own client then
--  parents it into the world, stamps a RealName attribute on it and tags it
--  with a StringValue named Pickupable. That is why a hub can find a fruit
--  "in the server, not around me": it asks, rather than looks.
--
--  THE STATE OF IT IN THIS HUB BEFORE TODAY. BUILD.FruitsFunction was wired
--  and called by the fruit pass, which also scanned the world within 900
--  studs. BUILD.TrinketsFunction was declared at line 1437 of bloodlines.lua
--  and called by nothing at all, which is the dodge fault again: trinkets are
--  exactly the schematics and the eyes rin named, and the hub had never once
--  asked for them.
--
--  WHAT IS HONESTLY REACHABLE, because this decides what the feature can
--  promise. Two limits stack, and neither is this hub's to lift:
--
--    1. The server filters. The remote is called NearbyFruitsPlease, not
--       AllFruitsPlease, so the server decides a radius. What that radius is
--       is UNKNOWN -- nothing in the client states it. So the scanner
--       measures it instead of claiming it: every pass records the furthest
--       find, and the card reports that number. After a night of farming
--       that figure is the real answer, taken from his own server.
--
--    2. StreamingEnabled hides far geometry from the client. A drop the
--       server has not handed over and that is outside the streamed radius
--       cannot be seen by any client-side scan, however it is written.
--
--  What this does NOT do, stated plainly rather than implied: it does not
--  read a drop the server declines to mention. No client can. A scan with no
--  distance cap over the whole workspace plus both invokes is the largest net
--  available from here, and the furthest-find number says how big that net
--  actually turned out to be.
-- ================================================================

return function(State, Tabs, Services, Library)
    local genv = (type(getgenv) == 'function' and getgenv()) or _G
    local Toggles = genv.Toggles or Toggles
    local Options = genv.Options or Options

    local Players = Services.Players or game:GetService('Players')
    local RunService = Services.RunService or game:GetService('RunService')
    local ReplicatedStorage = Services.ReplicatedStorage or game:GetService('ReplicatedStorage')
    local Workspace = Services.Workspace or game:GetService('Workspace')
    local LocalPlayer = Players.LocalPlayer

    local Tab = Tabs.blItems or Tabs.blFarm or Tabs.bloodlines or Tabs.main
    if not Tab then return end
    local Grp = Tab:AddRightGroupbox('Drop Scanner')

    -- ── the groups rin named ──────────────────────────────────
    --  Matched on the name rather than on an item table, so a drop whose name
    --  this build added after the 2026-12-28 dump still matches. Every
    --  pattern is a plain substring, lowercased on both sides.
--  rin's voice-to-text writes "chocolate" where he says chakra, which is
    --  worth a line here so nobody later reads his messages and goes looking
    --  for a chocolate fruit. There isn't one. Chakra Fruit is the item.
    local GROUPS = {
        -- Both of the fruits that restore life force, which is why they share
        -- a group: when he is low, either one answers.
        ['Life fruit']  = { 'life up fruit', 'chakra fruit' },
        ['Eyes']        = { 'sharingan', 'rinnegan', 'byakugan', 'ketsuryugan',
                            'mangekyo', 'tenseigan', 'jougan', ' eyes' },
        ['Schematics']  = { 'schematics' },
        ['Souls']       = { ' soul' },
        ['Gems']        = { ' gem' },
        ['Keys']        = { ' key' },
        ['Rings']       = { 'ring of', ' ring' },
        ['Weapons']     = { 'kusanagi', 'samehada', 'gunbai', 'raijin',
                            'executioner', 'greatsword', 'katana', ' staff' },
        ['Other fruit'] = { 'fruit', 'apple', 'pear', 'berry' },
    }
    local GROUP_ORDER = { 'Life fruit', 'Eyes', 'Schematics', 'Souls', 'Gems',
                          'Keys', 'Rings', 'Weapons', 'Other fruit' }

    local function picked(which)
        local pick = Options.BL_DropWant and Options.BL_DropWant.Value
        if type(pick) ~= 'table' then return false end
        if pick[which] == true then return true end
        -- This library hands a multi dropdown back in either shape, and
        -- reading only one of them is how the staff watch shipped with both
        -- of its signals silently off.
        for key, entry in pairs(pick) do
            if type(key) == 'number' and entry == which then return true end
        end
        return false
    end

    --- Whether a found name is one rin asked for, and which group said so.
    local function wanted(name)
        if type(name) ~= 'string' or name == '' then return false end
        local lowered = ' ' .. string.lower(name) .. ' '

        local extra = tostring(Options.BL_DropExtra and Options.BL_DropExtra.Value or '')
        for piece in string.gmatch(extra, '[^,]+') do
            local trimmed = string.lower((string.gsub(piece, '^%s*(.-)%s*$', '%1')))
            if trimmed ~= '' and string.find(lowered, trimmed, 1, true) then
                return true, 'your own list'
            end
        end

        if Toggles.BL_DropAnything and Toggles.BL_DropAnything.Value then
            return true, 'anything'
        end

        for _, group in ipairs(GROUP_ORDER) do
            if picked(group) then
                for _, pattern in ipairs(GROUPS[group]) do
                    if string.find(lowered, pattern, 1, true) then return true, group end
                end
            end
        end
        return false
    end

    -- ── asking the server ─────────────────────────────────────
    local function dataFunction()
        local events = ReplicatedStorage:FindFirstChild('Events')
        local remote = events and events:FindFirstChild('DataFunction')
        if remote and remote:IsA('RemoteFunction') then return remote end
        return nil
    end

    --- Ask the server for what it will admit to. Returns the instances and a
    --- note. A failed invoke returns nil, never an empty list: "the server
    --- said no drops" and "the call did not go through" are different
    --- answers and must not collapse into one.
    local function askServer(action)
        local remote = dataFunction()
        if not remote then return nil, 'no DataFunction' end
        local ok, result = pcall(function() return remote:InvokeServer(action) end)
        if not ok then return nil, 'invoke threw' end
        if result == false or result == nil then return {}, 'server says none' end
        if type(result) ~= 'table' then return nil, 'unexpected ' .. typeof(result) end
        return result, nil
    end

    --- The position of whatever the server handed back, which may be a Model,
    --- a BasePart or a Tool.
    local function anchorOf(inst)
        if typeof(inst) ~= 'Instance' then return nil end
        if inst:IsA('BasePart') then return inst end
        if inst:IsA('Model') then
            return inst.PrimaryPart or inst:FindFirstChildWhichIsA('BasePart', true)
        end
        return inst:FindFirstChildWhichIsA('BasePart', true)
    end

    --- The name the game considers real. The client stamps RealName on the
    --- instance before renaming happens, so that attribute wins where it is
    --- there.
    local function realName(inst)
        local ok, attr = pcall(function() return inst:GetAttribute('RealName') end)
        if ok and type(attr) == 'string' and attr ~= '' then return attr end
        local parent = inst.Parent
        if parent then
            local ok2, attr2 = pcall(function() return parent:GetAttribute('RealName') end)
            if ok2 and type(attr2) == 'string' and attr2 ~= '' then return attr2 end
        end
        return inst.Name
    end

    -- ── looking in the world ──────────────────────────────────
    --  No distance cap. The existing fruit pass scans 900 studs around the
    --  character, which is the thing rin is objecting to: a drop across the
    --  map is the one he wants to be told about.
    local SCAN_CAP = 60000

    local function sweepWorld(found, seen)
        local scanned = 0
        local ok = pcall(function()
            for _, inst in ipairs(Workspace:GetDescendants()) do
                scanned = scanned + 1
                if scanned > SCAN_CAP then break end
                -- Pickupable is the game's own tag for a drop it has placed.
                if inst.Name == 'Pickupable' and inst:IsA('StringValue') then
                    local holder = inst.Parent
                    if holder and not seen[holder] then
                        local part = anchorOf(holder)
                        if part then
                            seen[holder] = true
                            found[#found + 1] = {
                                inst = holder, part = part,
                                name = realName(holder), via = 'Pickupable tag',
                            }
                        end
                    end
                end
            end
        end)
        return scanned, ok
    end

    local function collect()
        local found, seen = {}, {}
        local notes = {}

        local fruits, fruitNote = askServer('NearbyFruitsPlease')
        local trinkets, trinketNote = askServer('NearbyTrinketsPlease')
        if fruitNote then notes[#notes + 1] = 'fruits: ' .. fruitNote end
        if trinketNote then notes[#notes + 1] = 'trinkets: ' .. trinketNote end

        for label, list in pairs({ ['server fruits'] = fruits, ['server trinkets'] = trinkets }) do
            if type(list) == 'table' then
                for _, inst in ipairs(list) do
                    if typeof(inst) == 'Instance' and not seen[inst] then
                        local part = anchorOf(inst)
                        if part then
                            seen[inst] = true
                            found[#found + 1] = {
                                inst = inst, part = part,
                                name = realName(inst), via = label,
                            }
                        end
                    end
                end
            end
        end

        local scanned = select(1, sweepWorld(found, seen))

        -- Distances last, from one origin, so every row is comparable.
        local _, _, root = nil, nil, nil
        local char = LocalPlayer.Character
        root = char and char:FindFirstChild('HumanoidRootPart')
        local origin = root and root.Position
        for _, row in ipairs(found) do
            row.pos = row.part.Position
            row.dist = origin and (row.pos - origin).Magnitude or nil
            row.want, row.why = wanted(row.name)
        end
        return found, {
            scanned = scanned,
            fruitCall = fruitNote or 'ok',
            trinketCall = trinketNote or 'ok',
            notes = notes,
            haveOrigin = origin ~= nil,
        }
    end

    -- ── icons ─────────────────────────────────────────────────
    --  rin: "just put the asset or the icon, whatever, so I can understand
    --  like what item it is". D.itemIcon reads GameManager.Items[name].ID off
    --  the live build first and falls back to the 385 baked ids, so a drop
    --  whose icon changed in an update still draws the current one.
    local gmCache, gmTried = nil, false
    local function gmData()
        if gmTried then return gmCache end
        gmTried = true
        local gm = ReplicatedStorage:FindFirstChild('GameManager')
        local ok, data = pcall(function() return gm and require(gm) or nil end)
        if ok and type(data) == 'table' then gmCache = data end
        return gmCache
    end

    local iconCache = {}
    local function iconFor(name)
        if type(name) ~= 'string' or name == '' then return nil end
        if iconCache[name] ~= nil then
            return iconCache[name] ~= false and iconCache[name] or nil
        end
        local data = State.BloodlinesData
        local url = nil
        if data and type(data.itemIcon) == 'function' then
            local ok, got = pcall(data.itemIcon, name, gmData())
            if ok and type(got) == 'string' then url = got end
        end
        iconCache[name] = url or false
        return url
    end

    -- ── the running figures ───────────────────────────────────
    local stats = {
        furthest = 0, furthestName = nil,
        taken = 0, vanished = 0, ghosts = 0, passes = 0, lastFound = 0,
    }

    --  rin: "sometimes it gives false signals ... I would teleport to it, but
    --  after I teleport to it and there's nothing, it updates the thing as
    --  like there's no chakra fruit." So a name that proved to be a ghost is
    --  remembered as one, and the list says so instead of offering it again
    --  as though it were real. The memory expires, because a ghost now is not
    --  a ghost in two minutes: the server may genuinely drop one there later.
    local ghostUntil = {}
    local GHOST_FOR = 90

    local function ghosted(name)
        local until_ = ghostUntil[name]
        if until_ == nil then return false end
        if os.clock() >= until_ then
            ghostUntil[name] = nil
            return false
        end
        return true
    end

    State.BloodlinesDropScan = function()
        local found, info = collect()
        local wantedRows = {}
        for _, row in ipairs(found) do
            if row.want then wantedRows[#wantedRows + 1] = row end
        end
        table.sort(wantedRows, function(a, b) return (a.dist or math.huge) < (b.dist or math.huge) end)
        return wantedRows, found, {
            scanned = info.scanned,
            fruitCall = info.fruitCall,
            trinketCall = info.trinketCall,
            haveOrigin = info.haveOrigin,
            furthest = stats.furthest,
            furthestName = stats.furthestName,
            taken = stats.taken,
            vanished = stats.vanished,
            ghosts = stats.ghosts,
            passes = stats.passes,
        }
    end

    -- ── controls ──────────────────────────────────────────────
    Grp:AddToggle('BL_DropScan', { Text = 'Scan For Drops', Default = false,
        Tooltip = 'Asks the server for fruits and trinkets, then sweeps the whole world' })
    Grp:AddToggle('BL_DropGo', { Text = 'Go And Pick Up', Default = true,
        Tooltip = 'Teleports to the nearest wanted drop and waits for it to vanish' })
    Grp:AddDropdown('BL_DropWant', { Text = 'Want', Multi = true, Values = GROUP_ORDER,
        Default = { ['Life fruit'] = true, ['Eyes'] = true, ['Schematics'] = true,
                    ['Souls'] = true },
        Tooltip = 'The groups rin named, matched on the drop\'s own name' })
    Grp:AddToggle('BL_DropAnything', { Text = 'Take Anything', Default = false,
        Tooltip = 'Ignores the groups and takes every drop found' })
    Grp:AddInput('BL_DropExtra', { Text = 'Also Want', Default = '',
        Placeholder = 'Part of a name, comma separated',
        Tooltip = 'Matched as plain text, so Kusanagi catches every Kusanagi' })
    Grp:AddSlider('BL_DropInterval', { Text = 'Scan Every (s)', Default = 6,
        Min = 2, Max = 60, Rounding = 0,
        Tooltip = 'Each pass is two server calls and one world sweep' })
    Grp:AddSlider('BL_DropWait', { Text = 'Wait At A Drop (s)', Default = 3,
        Min = 1, Max = 20, Rounding = 0,
        Tooltip = 'How long to stand on it before giving up and moving on' })
    local dropLabel = Grp:AddLabel('Drop scanner: not run yet.', true)

    local dropList = Grp:AddIconList({
        emptyText = 'No drops found.',
        rowHeight = 24,
    })
    Grp:AddDropdown('BL_DropChase', { Text = 'Keep Taking', Values = {}, AllowNull = true,
        Tooltip = 'One drop name, taken over and over until the server has none left' })

    -- ── going and taking ──────────────────────────────────────
    local busy = false
    local chaseRun = 0

    --- Go to one drop and find out what actually happened. Three outcomes,
    --- kept apart because rin's whole complaint about Zero Hub is that it
    --- collapses them into one:
    ---   'taken'    the drop left the world while we stood on it
    ---   'vanished' it was gone before we arrived, so somebody else had it
    ---   'ghost'    it is still listed and still there and nothing happened
    local function goTake(row)
        local travel = State.BloodlinesTravel
        if type(travel) ~= 'function' then return 'ghost', 'no travel' end
        if not (row.inst and row.inst.Parent and row.part and row.part.Parent) then
            return 'vanished', 'gone before the teleport'
        end

        -- Three studs up, because landing inside the drop's own part is how a
        -- teleport ends up wedged under the map.
        local went = travel('drops', CFrame.new(row.pos + Vector3.new(0, 3, 0)))
        if not went then return 'ghost', 'travel refused' end

        local waited = 0
        local limit = Options.BL_DropWait.Value
        while waited < limit do
            task.wait(0.25)
            waited = waited + 0.25
            if not (row.inst and row.inst.Parent) then return 'taken', nil end
            if not (row.part and row.part.Parent) then return 'taken', nil end
        end
        -- Standing on it for the full wait and it is still there. Either the
        -- pickup needs something this is not doing, or the server listed a
        -- drop that is not really in play. Either way it is not a find, and
        -- saying so is the point.
        return 'ghost', 'stood on it for ' .. tostring(limit) .. 's and it stayed'
    end

    --- Redraw the list from a scan. Every row carries the item's own icon and
    --- teleports to that drop when clicked.
    local function show(wantedRows, found, info)
        local rows = {}
        for index = 1, math.min(#wantedRows, 12) do
            local row = wantedRows[index]
            local detail = row.dist and string.format('%.0f studs', row.dist) or 'unknown'
            if ghosted(row.name) then detail = 'was a ghost' end
            rows[#rows + 1] = {
                icon = iconFor(row.name),
                text = row.name,
                detail = detail,
                onClick = function()
                    task.spawn(function()
                        if busy then
                            Library:Notify('Already going to a drop', 4)
                            return
                        end
                        busy = true
                        local outcome, why = goTake(row)
                        busy = false
                        if outcome == 'taken' then
                            stats.taken = stats.taken + 1
                            Library:Notify('Picked up ' .. row.name, 6)
                        elseif outcome == 'vanished' then
                            stats.vanished = stats.vanished + 1
                            Library:Notify(row.name .. ' was already gone', 6)
                        else
                            stats.ghosts = stats.ghosts + 1
                            ghostUntil[row.name] = os.clock() + GHOST_FOR
                            Library:Notify(row.name .. ': ' .. tostring(why), 8)
                        end
                        task.spawn(State.BloodlinesDropPass)
                    end)
                end,
            }
        end
        dropList:SetRows(rows)

        local names = {}
        local seenName = {}
        for _, row in ipairs(found) do
            if not seenName[row.name] then seenName[row.name] = true names[#names + 1] = row.name end
        end
        table.sort(names)
        if Options.BL_DropChase then
            pcall(function() Options.BL_DropChase:SetValues(names) end)
        end

        local line = string.format(
            '%d reachable, %d wanted. Taken %d, already gone %d, ghosts %d. Furthest %.0f studs%s. Fruits %s, trinkets %s.',
            #found, #wantedRows, stats.taken, stats.vanished, stats.ghosts,
            stats.furthest, stats.furthestName and (' (' .. stats.furthestName .. ')') or '',
            tostring(info.fruitCall), tostring(info.trinketCall))
        dropLabel:SetText(line)
        State.BL_DropNote = line
        return line
    end

    local function pass()
        if busy then return end
        local ok, err = pcall(function()
            stats.passes = stats.passes + 1
            local wantedRows, found, info = State.BloodlinesDropScan()
            stats.lastFound = #found

            -- The furthest find is the measurement that answers the question
            -- the remote's own name raises: how far does "Nearby" actually go.
            for _, row in ipairs(found) do
                if row.dist and row.dist > stats.furthest then
                    stats.furthest = row.dist
                    stats.furthestName = row.name
                end
            end

            show(wantedRows, found, info)
            if not Toggles.BL_DropGo.Value then return end

            -- The life force guard and the staff watch both outrank this.
            -- Walking the map collecting fruit while a staff member is in the
            -- server is the exact thing rin asked the watch to prevent.
            if State.BL_LifeHold then return end

            busy = true
            for _, row in ipairs(wantedRows) do
                if not Toggles.BL_DropScan.Value then break end
                if not ghosted(row.name) then
                    local outcome, why = goTake(row)
                    if outcome == 'taken' then
                        stats.taken = stats.taken + 1
                        Library:Notify('Picked up ' .. tostring(row.name)
                            .. (row.why and (' (' .. row.why .. ')') or ''), 6)
                    elseif outcome == 'vanished' then
                        stats.vanished = stats.vanished + 1
                    else
                        stats.ghosts = stats.ghosts + 1
                        ghostUntil[row.name] = os.clock() + GHOST_FOR
                        -- Said out loud, because a drop that is listed and
                        -- not really there is the thing rin asked to be told
                        -- about rather than quietly skipped.
                        Library:Notify(tostring(row.name) .. ': ' .. tostring(why), 8)
                    end
                    task.wait(0.3)
                end
            end
            busy = false
        end)
        if not ok then
            busy = false
            dropLabel:SetText('Drop scanner error: ' .. tostring(err))
        end
    end

    Grp:AddButton({ Text = 'Scan Now', Func = function()
        task.spawn(function()
            local wantedRows, found, info = State.BloodlinesDropScan()
            Library:Notify(show(wantedRows, found, info), 14)
        end)
    end })

    --- rin's second way in: pick one name and keep going until the server has
    --- no more of it, then say so rather than going quiet.
    Grp:AddButton({ Text = 'Keep Taking The Picked One', Func = function()
        local want = Options.BL_DropChase and Options.BL_DropChase.Value
        if type(want) ~= 'string' or want == '' then
            Library:Notify('Pick a drop in "Keep Taking" first. Scan once to fill the list.', 8)
            return
        end
        chaseRun = chaseRun + 1
        local mine = chaseRun
        task.spawn(function()
            local took, misses = 0, 0
            while chaseRun == mine do
                if State.BL_LifeHold then
                    Library:Notify('Stopped taking ' .. want .. ': ' .. tostring(State.BL_LifeHold), 10)
                    return
                end
                local _, found = State.BloodlinesDropScan()
                local mine2 = nil
                for _, row in ipairs(found) do
                    if row.name == want and (mine2 == nil or (row.dist or math.huge) < (mine2.dist or math.huge)) then
                        mine2 = row
                    end
                end
                if mine2 == nil then
                    Library:Notify(string.format('No %s left that the server will admit to. Took %d.', want, took), 12)
                    return
                end
                busy = true
                local outcome = goTake(mine2)
                busy = false
                if outcome == 'taken' then
                    took = took + 1
                    stats.taken = stats.taken + 1
                    misses = 0
                else
                    if outcome == 'vanished' then stats.vanished = stats.vanished + 1
                    else stats.ghosts = stats.ghosts + 1 end
                    misses = misses + 1
                    -- Three in a row that are not really there means the list
                    -- is lying, and going round again would only teleport him
                    -- across the map to nothing.
                    if misses >= 3 then
                        ghostUntil[want] = os.clock() + GHOST_FOR
                        Library:Notify(string.format(
                            '%s: three in a row were not there. Took %d. Marked stale for %ds.',
                            want, took, GHOST_FOR), 12)
                        return
                    end
                end
                task.spawn(State.BloodlinesDropPass)
                task.wait(0.5)
            end
        end)
    end })

    Grp:AddButton({ Text = 'Stop Taking', Func = function()
        chaseRun = chaseRun + 1
        Library:Notify('Stopped.', 4)
    end })

    --- Draw a row for each named item, with its own picture, and leave it on
    --- screen. rin asked to see the fruit icons rendering rather than read
    --- that they are wired: five runs have found no drops in the world, so
    --- the list has never had anything to draw. The rows are inert -- no
    --- position, no click -- and the next scan replaces them.
    State.BloodlinesIconShow = function(names)
        if type(names) ~= 'table' then return false, 'no names given' end
        local rows, drawn, missing = {}, 0, {}
        for _, name in ipairs(names) do
            local url = iconFor(name)
            if url then drawn = drawn + 1 else missing[#missing + 1] = name end
            rows[#rows + 1] = {
                icon = url,
                text = name,
                detail = url and 'icon ok' or 'no picture',
            }
        end
        dropList:SetRows(rows)
        local line = drawn .. ' of ' .. #names .. ' drew the game\'s own picture'
            .. (#missing > 0 and ('. No picture: ' .. table.concat(missing, ', ')) or '')
        dropLabel:SetText(line)
        return true, line
    end

    -- ── WHAT THIS SESSION HAS PICKED UP ──────────────────────
    --  rin asked for the game's own pictures where he can see and use them.
    --  The session tally was a number in a webhook; this is the same figures
    --  with a row and an icon each, in the tab where the farming happens.
    local HaulGrp = Tab:AddLeftGroupbox('This Session')
    local haulLabel = HaulGrp:AddLabel('Nothing picked up yet.', true)
    local haulList = HaulGrp:AddIconList({
        emptyText = 'Nothing picked up yet.',
        rowHeight = 26,
    })

    local function drawHaul()
        local reader = State.BloodlinesInventoryRead
        if type(reader) ~= 'function' then
            haulLabel:SetText('The inventory reader is not published on this build.')
            haulList:SetRows({})
            return
        end
        local okRead, inv = pcall(reader)
        if not okRead or type(inv) ~= 'table' then
            haulLabel:SetText('The inventory reader threw: ' .. tostring(inv))
            haulList:SetRows({})
            return
        end
        local rows = {}
        for _, line in ipairs(inv.sessionBy or {}) do
            -- sessionBy entries read "Name xN", so the name is everything
            -- before the last space.
            local name, count = string.match(tostring(line), '^(.*)%s+x(%d+)$')
            name = name or tostring(line)
            rows[#rows + 1] = {
                icon = iconFor(name),
                text = name,
                detail = count and ('x' .. count) or '',
            }
        end
        haulList:SetRows(rows)
        haulLabel:SetText(string.format(
            '%s item(s) gained this session. Carrying %s name(s), %s unit(s), read through %s.',
            tostring(inv.sessionItems), tostring(inv.distinct),
            tostring(inv.units), tostring(inv.source)))
    end

    HaulGrp:AddButton({ Text = 'Refresh The Haul', Func = drawHaul })
    HaulGrp:AddToggle('BL_HaulLive', { Text = 'Keep It Live', Default = true,
        Tooltip = 'Redraws every five seconds off the reader already running' })
    State.BloodlinesHaulRedraw = drawHaul

    State.BloodlinesDropPass = pass

    local connections = {}
    do
        local lastHaul = 0
        connections[#connections + 1] = RunService.Heartbeat:Connect(function()
            if not (Toggles.BL_HaulLive and Toggles.BL_HaulLive.Value) then return end
            local now = os.clock()
            if now - lastHaul < 5 then return end
            lastHaul = now
            pcall(drawHaul)
        end)
    end
    local lastPass = 0
    connections[#connections + 1] = RunService.Heartbeat:Connect(function()
        if not (Toggles.BL_DropScan and Toggles.BL_DropScan.Value) then return end
        local now = os.clock()
        if now - lastPass < Options.BL_DropInterval.Value then return end
        lastPass = now
        task.spawn(pass)
    end)

    return function()
        for _, conn in ipairs(connections) do pcall(function() conn:Disconnect() end) end
        connections = {}
        State.BL_DropNote = nil
        State.BloodlinesHaulRedraw = nil
        State.BloodlinesIconShow = nil
    end
end
