-- ================================================================
--  Yazu | features/gpo.lua   (Grand Piece Online)
--  Source of every path/remote below: universal dump
--    placeId 7465136166, gameId 648454481, placeVersion 1662,
--    generated 2026-11-30T19:55:27Z, executor Potassium v2.7.0.
--  Anything the dump did not show is not used; those features are listed
--  in GPO.UNKNOWN and stay off. Remote argument shapes are copied from the
--  game's own client call sites (cited next to each use).
--  Not run in-game by the author of this file.
-- ================================================================

-- >>> PURE  (plain Lua only, no Roblox globals; tests/gpo_test.lua)
local Pure = {}

-- Route entries come from QuestTracker.Recommended.Routes[sea]; each has
-- QuestName, NPC, MobName, LevelRequirement, UntilLevel (optional).
-- Entries with HoldUntilComplete / AppliesUntilQuestCompleted are multi-step
-- or item quests that a kill loop cannot finish, so they are skipped.
function Pure.candidates(route, level, skipMobs)
    local out = {}
    if type(route) ~= 'table' or type(level) ~= 'number' then return out end
    for _, e in ipairs(route) do
        if type(e) == 'table' and type(e.QuestName) == 'string' and type(e.MobName) == 'string'
            and type(e.NPC) == 'string' and type(e.LevelRequirement) == 'number'
            and not e.HoldUntilComplete and not e.AppliesUntilQuestCompleted
            and not (skipMobs and skipMobs[e.MobName])
            and level >= e.LevelRequirement
            and (e.UntilLevel == nil or level < e.UntilLevel) then
            out[#out + 1] = e
        end
    end
    table.sort(out, function(a, b) return a.LevelRequirement > b.LevelRequirement end)
    return out
end

function Pure.findByQuestName(route, name)
    if type(route) ~= 'table' then return nil end
    for _, e in ipairs(route) do
        if type(e) == 'table' and e.QuestName == name then return e end
    end
    return nil
end

local function finite(n) return type(n) == 'number' and n == n and n > -1e9 and n < 1e9 end
function Pure.validPos(p)
    return type(p) == 'table' and finite(p.x) and finite(p.y) and finite(p.z)
end

function Pure.dist(a, b)
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

-- items: { { pos = {x,y,z}, ... }, ... }; returns the nearest item and its distance.
function Pure.nearest(items, from)
    local best, bestD
    for _, it in ipairs(items) do
        if Pure.validPos(it.pos) then
            local d = Pure.dist(it.pos, from)
            if not bestD or d < bestD then best, bestD = it, d end
        end
    end
    return best, bestD
end

-- Point `standoff` studs from the target on the side facing `from`, `height` studs up.
function Pure.approachPoint(target, from, standoff, height)
    local dx, dz = from.x - target.x, from.z - target.z
    local len = math.sqrt(dx * dx + dz * dz)
    if len < 1e-3 then dx, dz, len = 0, 1, 1 end
    return { x = target.x + dx / len * standoff, y = target.y + height, z = target.z + dz / len * standoff }
end

-- Move at most speed*dt studs toward goal. Returns next point and whether it arrived.
function Pure.stepToward(cur, goal, speed, dt)
    local d = Pure.dist(cur, goal)
    local maxStep = speed * dt
    if d <= maxStep or d < 1e-6 then return { x = goal.x, y = goal.y, z = goal.z }, true end
    local k = maxStep / d
    return { x = cur.x + (goal.x - cur.x) * k, y = cur.y + (goal.y - cur.y) * k,
        z = cur.z + (goal.z - cur.z) * k }, false
end

-- Split `points` across `names` by integer weights; remainder goes to the first name.
function Pure.splitPoints(points, names, weights)
    local out, total = {}, 0
    if type(points) ~= 'number' or points < 1 then return out end
    for _, n in ipairs(names) do total = total + math.max(0, weights[n] or 0) end
    if total <= 0 then return out end
    local used = 0
    for _, n in ipairs(names) do
        local share = math.floor(points * math.max(0, weights[n] or 0) / total)
        if share > 0 then out[n] = share; used = used + share end
    end
    if used < points and names[1] then out[names[1]] = (out[names[1]] or 0) + (points - used) end
    return out
end

function Pure.healthFraction(h, maxH)
    if not finite(h) or not finite(maxH) or maxH <= 0 then return nil end
    return math.max(0, math.min(1, h / maxH))
end
-- <<< PURE

return function(State, Tabs, Services, Library)
    local Players = Services.Players
    local RunService = Services.RunService
    local ReplicatedStorage = Services.ReplicatedStorage
    local LocalPlayer = Services.LocalPlayer
    local VirtualInputManager = game:GetService('VirtualInputManager')
    local Options, Toggles = getgenv().Options, getgenv().Toggles

    -- ── Config: every build-dependent value with its source ───────────────
    local GPO = {
        BUILD = { placeId = 7465136166, gameId = 648454481, placeVersion = 1662 }, -- dump manifest
        -- Remote argument shapes, from the game's own client scripts (dump):
        --   Events.Quest:InvokeServer({'takequest', questName})   Modules.NPCInteractions.QuestFunctions L21
        --   Events.Quest:InvokeServer({'quit'})                   Guis.Core.Quest L163
        --   Events.Quest:InvokeServer({'getQuestLocations'})      Guis.Core.QuestTracker L99
        --   Events.Haki:FireServer('Buso')                        Backpack.InputCallbacks.Buso L38
        --   Events.stats:FireServer(statName, nil, amount)        Guis.Core.Statistics L197
        -- Route entries whose MobName is a carried item, not an NPC (Recommended route 'Find Sarah's
        -- necklace' MobName='Necklace'; QuestHandle L249-L304 uses RItem / Backpack for it).
        ITEM_QUEST_MOBS = { Necklace = true },
        UNKNOWN = {
            'Auto Bounty (BountyHunting remotes not walked in the dump)',
            'Auto Jozu / Baal / Kraken / Impel boss loops (spawn rules not in the dump)',
            'Auto Factory, Candy, World Scroll, Fishing (no matching remotes or paths in the dump)',
            'Anticheat / stamina handling (not built)',
        },
    }

    -- ── Safety state ──────────────────────────────────────────────────────
    local generation = 0           -- bumping it stops every running loop
    local status = 'idle'
    local conns, espObjects = {}, {}
    local remoteFailures = 0
    local MAX_REMOTE_FAILURES = 5

    local function notify(msg) pcall(function() Library:Notify('[GPO] ' .. msg, 4) end) end
    local function setStatus(s) status = s end

    local function statsFolder()
        return ReplicatedStorage:FindFirstChild('Stats' .. LocalPlayer.Name)
    end
    local function stat(name)
        local sf = statsFolder()
        local s = sf and sf:FindFirstChild('Stats')
        return s and s:FindFirstChild(name)
    end
    local function character() return LocalPlayer.Character end
    local function root()
        local c = character()
        return c and c:FindFirstChild('HumanoidRootPart')
    end
    local function humanoid()
        local c = character()
        return c and c:FindFirstChildOfClass('Humanoid')
    end
    local function toPos(v) return { x = v.X, y = v.Y, z = v.Z } end
    local function toV3(p) return Vector3.new(p.x, p.y, p.z) end

    -- A remote that keeps failing switches the feature off instead of looping.
    local function callRemote(kind, remote, ...)
        local args = table.pack(...)
        local ok, res = pcall(function()
            if kind == 'invoke' then return remote:InvokeServer(table.unpack(args, 1, args.n)) end
            return remote:FireServer(table.unpack(args, 1, args.n))
        end)
        if ok then remoteFailures = 0 return true, res end
        remoteFailures = remoteFailures + 1
        if remoteFailures >= MAX_REMOTE_FAILURES then
            generation = generation + 1
            for _, id in ipairs({ 'GPOAutoLevel', 'GPOTargetFarm', 'GPOAutoBuso', 'GPOAutoStats' }) do
                if Toggles[id] then Toggles[id]:SetValue(false) end
            end
            notify('Remote kept failing; all automation switched off.')
        end
        return false, res
    end
    local function events() return ReplicatedStorage:FindFirstChild('Events') end
    local function remote(name)
        local ev = events()
        return ev and ev:FindFirstChild(name)
    end

    -- ── Movement: speed-limited stepping, never a blind teleport ──────────
    local function placeAt(pos, lookAt)
        local hrp = root()
        if not hrp or not Pure.validPos(pos) then return false end
        hrp.CFrame = lookAt and CFrame.lookAt(toV3(pos), toV3(lookAt)) or CFrame.new(toV3(pos))
        hrp.AssemblyLinearVelocity = Vector3.zero
        hrp.AssemblyAngularVelocity = Vector3.zero
        return true
    end

    -- Moves toward goal until arrived, the generation changes, or timeout seconds pass.
    local function travel(goal, lookAt, gen, timeout)
        local t0 = os.clock()
        while gen == generation do
            local hrp = root()
            if not hrp then return false end
            local nextPos, arrived = Pure.stepToward(toPos(hrp.Position), goal, Options.GPOSpeed.Value,
                RunService.Heartbeat:Wait())
            if not placeAt(nextPos, lookAt) then return false end
            if arrived then return true end
            if os.clock() - t0 > timeout then return false end
        end
        return false
    end

    -- ── Combat input: the game's own M1 path, driven by a real click ──────
    local function equipWeapon()
        local hum, char = humanoid(), character()
        if not hum or not char then return false end
        if char:FindFirstChildWhichIsA('Tool') then return true end
        local bp = LocalPlayer:FindFirstChildOfClass('Backpack')
        if not bp then return false end
        local want = Options.GPOWeapon and Options.GPOWeapon.Value
        local tool = want and want ~= '' and bp:FindFirstChild(want) or bp:FindFirstChildWhichIsA('Tool')
        if tool then pcall(function() hum:EquipTool(tool) end) end
        return char:FindFirstChildWhichIsA('Tool') ~= nil
    end

    local function click()
        local cam = workspace.CurrentCamera
        if not cam then return end
        local vp = cam.ViewportSize
        pcall(function()
            VirtualInputManager:SendMouseButtonEvent(vp.X / 2, vp.Y / 2, 0, true, game, 0)
            task.wait(0.03 + math.random() * 0.03)
            VirtualInputManager:SendMouseButtonEvent(vp.X / 2, vp.Y / 2, 0, false, game, 0)
        end)
    end

    -- ── Targets: living models under workspace.NPCs (QuestTracker L186/L272) ──
    local function livingMob(model)
        if not model:IsA('Model') then return nil end
        local hum = model:FindFirstChildOfClass('Humanoid')
        local hrp = model:FindFirstChild('HumanoidRootPart') or model.PrimaryPart
        if not hum or not hrp or hum.Health <= 0 then return nil end
        return hum, hrp
    end

    local function collectMobs(nameFilter)
        local out = {}
        local folder = workspace:FindFirstChild('NPCs')
        if not folder then return out end
        for _, d in ipairs(folder:GetDescendants()) do
            if d:IsA('Humanoid') then
                local model = d.Parent
                if model and (not nameFilter or model.Name == nameFilter) then
                    local hum, hrp = livingMob(model)
                    if hum then out[#out + 1] = { model = model, hum = hum, pos = toPos(hrp.Position) } end
                end
            end
        end
        return out
    end

    local function playerNearby(radius)
        if radius <= 0 then return false end
        local hrp = root()
        if not hrp then return false end
        for _, p in ipairs(Players:GetPlayers()) do
            local c = p ~= LocalPlayer and p.Character
            local r = c and c:FindFirstChild('HumanoidRootPart')
            if r and (r.Position - hrp.Position).Magnitude <= radius then return true end
        end
        return false
    end

    -- Returns nil when it is safe to act, otherwise the reason to pause.
    local function safetyPause()
        local hum = humanoid()
        if not hum or hum.Health <= 0 then return 'dead / no character' end
        local f = Pure.healthFraction(hum.Health, hum.MaxHealth)
        if f and f * 100 < Options.GPOMinHealth.Value then return 'health below limit' end
        if playerNearby(Options.GPOPlayerRadius.Value) then return 'player nearby' end
        return nil
    end

    -- ── Ability keys: real key presses, so the game's own cooldown/stamina checks run ──
    local ABILITY_KEYS = { 'Z', 'X', 'C', 'V', 'B', 'F', 'G', 'R', 'T', 'Y', 'Q', 'E', 'One', 'Two', 'Three', 'Four' }
    local function pressKey(name)
        local code = Enum.KeyCode[name]
        if not code then return end
        pcall(function()
            VirtualInputManager:SendKeyEvent(true, code, false, game)
            task.wait(0.04 + math.random() * 0.03)
            VirtualInputManager:SendKeyEvent(false, code, false, game)
        end)
    end

    -- Camera (and cursor, when the executor has mousemoveabs) pointed at the target so
    -- skills that read the mouse aim at it. Only active while a target is being fought.
    local function aimAt(worldPos)
        local cam = workspace.CurrentCamera
        if not cam or not Pure.validPos(worldPos) then return end
        local p = toV3(worldPos)
        cam.CFrame = CFrame.lookAt(cam.CFrame.Position, p)
        if type(mousemoveabs) == 'function' then
            local v, onScreen = cam:WorldToViewportPoint(p)
            if onScreen then pcall(mousemoveabs, v.X, v.Y) end
        end
    end

    -- Hitbox extender: grows the target's HumanoidRootPart on THIS client only. The game's own
    -- hitbox test (Modules.Hitbox, RotatedRegion3 over _G.getTargets) runs on the client; whether
    -- the server re-checks range is not visible in the dump, so reach beyond that is UNCONFIRMED.
    local extended = {}   -- [HumanoidRootPart] = { size, canCollide, transparency, massless }
    local function restoreHitboxes()
        for part, o in pairs(extended) do
            if part.Parent then
                pcall(function()
                    part.Size, part.CanCollide, part.Transparency, part.Massless = o.size, o.canCollide, o.transparency, o.massless
                end)
            end
            extended[part] = nil
        end
    end
    local function applyHitboxes(size)
        for _, t in ipairs(collectMobs(nil)) do
            local part = t.model:FindFirstChild('HumanoidRootPart')
            if part and not extended[part] then
                extended[part] = { size = part.Size, canCollide = part.CanCollide,
                    transparency = part.Transparency, massless = part.Massless }
            end
            if part and extended[part] then
                part.Size = Vector3.new(size, size, size)
                part.CanCollide = false
                part.Massless = true
                part.Transparency = 0.9
            end
        end
        for part in pairs(extended) do          -- drop entries for despawned mobs
            if not part.Parent then extended[part] = nil end
        end
    end

    -- Hit the target until it dies, it despawns, or something unsafe happens.
    local function fightTarget(target, gen)
        local lastClick, lastAbility = 0, 0
        local keyIdx = 0
        while gen == generation and target.model.Parent and target.hum.Health > 0 do
            local reason = safetyPause()
            if reason then setStatus('paused: ' .. reason) task.wait(0.5) return false end
            local hrp = root()
            local _, trp = livingMob(target.model)
            if not hrp or not trp then return false end
            local tpos = toPos(trp.Position)
            local above = Options.GPOPosition.Value == 'Above'
            local goal = Pure.approachPoint(tpos, toPos(hrp.Position),
                above and 0.5 or Options.GPOStandoff.Value, Options.GPOHeight.Value)
            local nextPos = Pure.stepToward(toPos(hrp.Position), goal, Options.GPOSpeed.Value, RunService.Heartbeat:Wait())
            placeAt(nextPos, tpos)
            if Toggles.GPOAimLock.Value then aimAt(tpos) end
            local inRange = Pure.dist(toPos(hrp.Position), goal) < 6
            if equipWeapon() and inRange then
                if os.clock() - lastClick > 0.22 + math.random() * 0.12 then
                    lastClick = os.clock()
                    click()
                end
                local keys = {}
                for k, on in pairs(Options.GPOAbilityKeys.Value or {}) do if on then keys[#keys + 1] = k end end
                table.sort(keys)
                if Toggles.GPOAbilities.Value and #keys > 0
                    and os.clock() - lastAbility > Options.GPOAbilityInterval.Value then
                    lastAbility = os.clock()
                    keyIdx = keyIdx % #keys + 1
                    pressKey(keys[keyIdx])
                end
            end
        end
        return true
    end

    -- ── Quest data (read from the game, not copied) ───────────────────────
    local function loadRoutes()
        local ok, mod = pcall(function()
            local node = ReplicatedStorage
            for _, n in ipairs({ 'Modules', 'Client', 'UIController', 'Guis', 'Core', 'QuestTracker', 'Recommended' }) do
                node = node:WaitForChild(n, 5)
                if not node then return nil end
            end
            return require(node)
        end)
        if not ok or type(mod) ~= 'table' or type(mod.Routes) ~= 'table' then return nil end
        return mod.Routes
    end
    local function currentSea()
        return ReplicatedStorage:FindFirstChild('2ndSea') == nil and 'FirstSea' or 'SecondSea'
    end
    local function questNpcPosition(npcName, locations)
        local folder = workspace:FindFirstChild('NPCs')
        local m = folder and folder:FindFirstChild(npcName, true)
        local part = m and (m:IsA('BasePart') and m or m:FindFirstChild('HumanoidRootPart') or m.PrimaryPart)
        if part then return toPos(part.Position) end
        local loc = type(locations) == 'table' and locations[npcName]
        if typeof(loc) == 'CFrame' then return toPos(loc.Position) end
        if typeof(loc) == 'Vector3' then return toPos(loc) end
        return nil
    end

    -- ── Auto Level ────────────────────────────────────────────────────────
    local function autoLevel(gen)
        local routes = loadRoutes()
        if not routes then
            notify('Quest route table not found (Recommended module). Auto Level stopped.')
            Toggles.GPOAutoLevel:SetValue(false)
            return
        end
        local questRemote = remote('Quest')
        if not questRemote then
            notify('Events.Quest not found. Auto Level stopped.')
            Toggles.GPOAutoLevel:SetValue(false)
            return
        end
        local okLoc, locations = callRemote('invoke', questRemote, { 'getQuestLocations' })
        if not okLoc then locations = nil end

        while gen == generation do
            local reason = safetyPause()
            if reason then setStatus('paused: ' .. reason) task.wait(1)
            else
                local levelV, questV = stat('Level'), statsFolder() and statsFolder():FindFirstChild('Quest')
                local current = questV and questV:FindFirstChild('CurrentQuest')
                if not levelV or not current then
                    setStatus('stats folder not ready') task.wait(1)
                else
                    local route = routes[currentSea()]
                    local list = Pure.candidates(route, levelV.Value, GPO.ITEM_QUEST_MOBS)
                    local entry = Pure.findByQuestName(route, current.Value) or list[1]
                    if not entry then
                        setStatus('no farmable quest for level ' .. tostring(levelV.Value)) task.wait(2)
                    else
                        if current.Value == 'None' then
                            setStatus('going to ' .. entry.NPC)
                            local npcPos = questNpcPosition(entry.NPC, locations)
                            if not npcPos then
                                setStatus('no position for ' .. entry.NPC) task.wait(2)
                            else
                                local hrp0 = root()
                                local arrived = hrp0 and travel(Pure.approachPoint(npcPos, toPos(hrp0.Position), 4, 1), npcPos, gen, 60)
                                if gen == generation and arrived then
                                    callRemote('invoke', questRemote, { 'takequest', entry.QuestName })
                                    task.wait(0.8)
                                elseif gen == generation then
                                    setStatus('could not reach ' .. entry.NPC) task.wait(2)
                                end
                            end
                        end
                        if gen == generation and current.Value ~= 'None' then
                            local mobs = collectMobs(entry.MobName)
                            local hrp = root()
                            local target = hrp and Pure.nearest(mobs, toPos(hrp.Position))
                            if target then
                                setStatus('fighting ' .. entry.MobName)
                                fightTarget(target, gen)
                            else
                                setStatus('waiting for ' .. entry.MobName .. ' to stream in')
                                local npcPos = questNpcPosition(entry.NPC, locations)
                                if npcPos and hrp and Pure.dist(npcPos, toPos(hrp.Position)) > 40 then
                                    travel(Pure.approachPoint(npcPos, toPos(hrp.Position), 6, 3), npcPos, gen, 60)
                                end
                                task.wait(1.5)
                            end
                        end
                    end
                end
            end
        end
        setStatus('idle')
    end

    -- ── Target Farm: a named mob or boss, whatever is alive right now ─────
    local function targetFarm(gen)
        while gen == generation do
            local name = Options.GPOTargetName.Value
            local reason = safetyPause()
            if reason then setStatus('paused: ' .. reason) task.wait(1)
            elseif not name or name == '' then setStatus('pick a target name') task.wait(1)
            else
                local hrp = root()
                local target = hrp and Pure.nearest(collectMobs(name), toPos(hrp.Position))
                if target then
                    setStatus('fighting ' .. name)
                    fightTarget(target, gen)
                else
                    setStatus('no living ' .. name .. ' found') task.wait(1.5)
                end
            end
        end
        setStatus('idle')
    end

    -- ── Auto Stats helper: names come from the game's own Statistics UI ──
    local function statNamesFromUi()
        local out = {}
        pcall(function()
            local main = LocalPlayer.PlayerGui:FindFirstChild('Statistics')
            main = main and main:FindFirstChild('Main')
            local list = main and main:FindFirstChild('Stats')
            if list then
                for _, c in ipairs(list:GetChildren()) do
                    if c:IsA('ImageLabel') then out[#out + 1] = c.Name end
                end
            end
        end)
        table.sort(out)
        return out
    end

    local function clearEsp()
        for m, o in pairs(espObjects) do
            for _, i in ipairs(o) do pcall(function() i:Destroy() end) end
            espObjects[m] = nil
        end
    end

    -- ── Compass locations (ReplicatedStorage.CompassGuider: Vector3Values) ──
    local function compassList()
        local out, map = {}, {}
        local f = ReplicatedStorage:FindFirstChild('CompassGuider')
        if f then
            for _, v in ipairs(f:GetChildren()) do
                if v:IsA('Vector3Value') then out[#out + 1] = v.Name map[v.Name] = v end
            end
        end
        table.sort(out)
        return out, map
    end

    -- ── UI ────────────────────────────────────────────────────────────────
    local Tab = Tabs.GPO
    local Left = Tab:AddLeftGroupbox('Farming')
    local Right = Tab:AddRightGroupbox('Utility')
    local Info = Tab:AddRightGroupbox('Safety + status')

    local statusLabel = Info:AddLabel('Status: idle', true)
    Info:AddSlider('GPOSpeed', { Text = 'Move speed (studs/s)', Default = 55, Min = 20, Max = 120, Rounding = 0 })
    Info:AddSlider('GPOStandoff', { Text = 'Distance from target', Default = 4, Min = 2, Max = 10, Rounding = 0 })
    Info:AddSlider('GPOHeight', { Text = 'Height above target', Default = 2, Min = 0, Max = 8, Rounding = 0 })
    Info:AddSlider('GPOMinHealth', { Text = 'Pause below health %', Default = 40, Min = 5, Max = 90, Rounding = 0 })
    Info:AddSlider('GPOPlayerRadius', { Text = 'Pause if player within (0 = off)', Default = 45, Min = 0, Max = 150, Rounding = 0 })
    Info:AddButton({ Text = 'Panic stop (all off)', Func = function()
        generation = generation + 1
        for _, id in ipairs({ 'GPOAutoLevel', 'GPOTargetFarm', 'GPOAutoBuso', 'GPOAutoStats', 'GPOMobEsp', 'GPOHitbox', 'GPOAbilities', 'GPOAimLock' }) do
            if Toggles[id] then Toggles[id]:SetValue(false) end
        end
        setStatus('stopped')
    end })

    Info:AddDropdown('GPOPosition', { Text = 'Position vs target', Values = { 'Beside', 'Above' }, Default = 1 })
    Left:AddToggle('GPOAimLock', { Text = 'Aim camera/cursor at target while fighting', Default = false })
    Left:AddToggle('GPOAbilities', { Text = 'Use abilities (presses the keys below)', Default = false })
    Left:AddDropdown('GPOAbilityKeys', { Text = 'Ability keys (cycled in order)', Values = ABILITY_KEYS, Multi = true, Default = {} })
    Left:AddSlider('GPOAbilityInterval', { Text = 'Seconds between ability presses', Default = 0.8, Min = 0.2, Max = 5, Rounding = 1 })
    Left:AddToggle('GPOHitbox', { Text = 'Hitbox extender (client side)', Default = false })
    Left:AddSlider('GPOHitboxSize', { Text = 'Hitbox size (studs)', Default = 8, Min = 3, Max = 20, Rounding = 0 })
    Left:AddDropdown('GPOWeapon', { Text = 'Weapon tool name (blank = first tool)', Values = {}, Default = nil, AllowNull = true })
    Left:AddButton({ Text = 'Refresh weapon list', Func = function()
        local names = {}
        local bp = LocalPlayer:FindFirstChildOfClass('Backpack')
        if bp then for _, t in ipairs(bp:GetChildren()) do if t:IsA('Tool') then names[#names + 1] = t.Name end end end
        Options.GPOWeapon:SetValues(names)
    end })

    Left:AddToggle('GPOAutoLevel', { Text = 'Auto Level (route quests)', Default = false })
    Left:AddDivider()
    Left:AddInput('GPOTargetName', { Text = 'Target mob / boss name', Default = '', Placeholder = 'exact model name' })
    Left:AddButton({ Text = 'List living names to console', Func = function()
        local seen = {}
        for _, t in ipairs(collectMobs(nil)) do seen[t.model.Name] = (seen[t.model.Name] or 0) + 1 end
        for n, c in pairs(seen) do print('[GPO] ' .. n .. ' x' .. c) end
    end })
    Left:AddToggle('GPOTargetFarm', { Text = 'Target Farm (named mob / boss)', Default = false })

    -- Level, target farm and ESP use separate generations so only one farming loop runs.
    local farmActive = nil
    local function startFarm(id, fn)
        Toggles[id]:OnChanged(function()
            if Toggles[id].Value then
                for _, other in ipairs({ 'GPOAutoLevel', 'GPOTargetFarm' }) do
                    if other ~= id and Toggles[other].Value then Toggles[other]:SetValue(false) end
                end
                generation = generation + 1
                farmActive = id
                task.spawn(fn, generation)
            elseif farmActive == id then
                generation = generation + 1
                farmActive = nil
                setStatus('idle')
            end
        end)
    end
    startFarm('GPOAutoLevel', autoLevel)
    startFarm('GPOTargetFarm', targetFarm)

    Right:AddToggle('GPOAutoBuso', { Text = 'Auto Buso Haki', Default = false })
    Right:AddToggle('GPOMobEsp', { Text = 'Mob ESP', Default = false })
    Right:AddToggle('GPOAutoStats', { Text = 'Auto stats', Default = false })
    Right:AddDropdown('GPOStatPick', { Text = 'Stats to raise', Values = statNamesFromUi(), Multi = true, Default = {} })
    Right:AddButton({ Text = 'Refresh stat list', Func = function() Options.GPOStatPick:SetValues(statNamesFromUi()) end })

    -- Buso, stats and ESP run independently of the farm loop, each with its own token.
    local sideGen = { GPOAutoBuso = 0, GPOAutoStats = 0, GPOMobEsp = 0, GPOHitbox = 0 }
    local function runSide(id, body)
        Toggles[id]:OnChanged(function()
            sideGen[id] = sideGen[id] + 1
            local mine = sideGen[id]
            if Toggles[id].Value then task.spawn(body, function() return sideGen[id] == mine end) end
        end)
    end
    local function sideAutoBuso(alive)
        local lastFire = 0
        while alive() do
            task.wait(0.5)
            local char, mastery = character(), stat('BusoMastery')
            local sf = statsFolder()
            local bar = sf and sf:FindFirstChild('BusoBar')
            local hakiRemote = remote('Haki')
            if char and hakiRemote and mastery and bar and mastery.Value > 0
                and char:FindFirstChildWhichIsA('Tool')
                and not char:FindFirstChild('BusoMelee')
                and bar.Value >= bar.MaxValue * 0.1
                and os.clock() - lastFire > 6 then
                lastFire = os.clock()
                callRemote('fire', hakiRemote, 'Buso')
            end
        end
    end
    local function sideAutoStats(alive)
        while alive() do
            task.wait(1.5)
            local points, statsRemote = stat('SkillPoints'), remote('stats')
            local chosen, weights = {}, {}
            for n, on in pairs(Options.GPOStatPick.Value or {}) do
                if on then chosen[#chosen + 1] = n weights[n] = 1 end
            end
            table.sort(chosen)
            if points and statsRemote and points.Value > 0 and #chosen > 0 then
                for n, amt in pairs(Pure.splitPoints(points.Value, chosen, weights)) do
                    if not alive() then break end
                    callRemote('fire', statsRemote, n, nil, amt)
                    task.wait(0.6)
                end
            end
        end
    end
    local function sideEsp(alive)
        while alive() do
            local seen, count = {}, 0
            for _, t in ipairs(collectMobs(nil)) do
                if count >= 60 then break end
                count = count + 1
                seen[t.model] = true
                if not espObjects[t.model] then
                    local hl = Instance.new('Highlight')
                    hl.FillTransparency = 0.7
                    hl.OutlineColor = Color3.fromRGB(255, 120, 200)
                    hl.Adornee = t.model
                    hl.Parent = t.model
                    espObjects[t.model] = { hl }
                end
            end
            for m, o in pairs(espObjects) do
                if not seen[m] or not m.Parent then
                    for _, i in ipairs(o) do pcall(function() i:Destroy() end) end
                    espObjects[m] = nil
                end
            end
            task.wait(1)
        end
        clearEsp()
    end
    local function sideHitbox(alive)
        while alive() do
            applyHitboxes(Options.GPOHitboxSize.Value)
            task.wait(0.5)
        end
        restoreHitboxes()
    end
    runSide('GPOAutoBuso', sideAutoBuso)
    runSide('GPOHitbox', sideHitbox)
    runSide('GPOAutoStats', sideAutoStats)
    runSide('GPOMobEsp', sideEsp)

    local compassNames, compassMap = compassList()
    Right:AddDropdown('GPOCompass', { Text = 'Compass location', Values = compassNames, Default = nil, AllowNull = true })
    Right:AddButton({ Text = 'Go there (speed-limited)', Func = function()
        local v = compassMap[Options.GPOCompass.Value]
        if not v then return notify('Pick a location first.') end
        generation = generation + 1
        local gen = generation
        task.spawn(function()
            setStatus('travelling to ' .. v.Name)
            travel(toPos(v.Value), nil, gen, 120)
            setStatus('idle')
        end)
    end })

    Info:AddLabel('Not built in this file:', true)
    for _, line in ipairs(GPO.UNKNOWN) do Info:AddLabel('- ' .. line, true) end

    -- keep the status label current and clean up on unload
    conns[#conns + 1] = RunService.Heartbeat:Connect(function()
        if statusLabel then statusLabel:SetText('Status: ' .. status) end
    end)
    Library:OnUnload(function()
        generation = generation + 1
        for k in pairs(sideGen) do sideGen[k] = sideGen[k] + 1 end
        for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
        clearEsp()
        restoreHitboxes()
    end)

    if game.PlaceId ~= GPO.BUILD.placeId then
        notify('PlaceId differs from the dumped build (' .. GPO.BUILD.placeId .. '). Paths unverified here.')
    end
end
