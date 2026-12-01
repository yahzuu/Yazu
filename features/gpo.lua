-- ================================================================
--  Yazu | features/gpo.lua   (Grand Piece Online, ONE file for the whole GPO tab)
--  PlaceId 7465136166, GameId 648454481, dump PlaceVersion 1662.
--  Four parts, loaded in order, each wrapped so one failing cannot stop the others:
--    1. Base   Auto Level, Target Farm, combat helpers, Auto Buso / Stats, Mob ESP, compass travel
--    2. Plus   ESP, boss tracker and alerts, bounty targets, streamer mode, FOV, server tools
--    3. Auto   boss farms, Auto Skills, Factory / Bounty / Merchant / Mob farms, travel, movement
--  features/gpo_record.lua stays a separate file (the Record button).
--  Every part keeps its own header, PURE section and provenance comments below.
-- ================================================================

-- ================================================================
--  SHARED by every part below: movement-safety math, input guard, safe stepping.
--  Thresholds come from the three alerts the game showed on screen (screenshots in the thread):
--    "+Y Axis too fast: 34 / 17 | Ground: Not Grounded"  -> vertical limit about 17 studs/s in the air
--    "Minor Flight Strike ... Distance from Floor: 16.66" -> alert at about 16.7 studs above floor
--    "OverlapHead Noclip Detection: ...Terrain.Terrain.Part" -> head overlapping terrain
--  The checks themselves run on the server and are NOT in the dump, so these are observed
--  trigger points, not the real limits. The sliders (Farm Settings) let you move them.
-- ================================================================
-- >>> PURE  (no Roblox globals; tests/gpo_test.py section 0)
local SharedPure = {}

function SharedPure.dist(a, b)
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

function SharedPure.stepToward(cur, goal, speed, dt)
    local d = SharedPure.dist(cur, goal)
    local maxStep = speed * dt
    if d <= maxStep or d < 1e-6 then return { x = goal.x, y = goal.y, z = goal.z }, true end
    local k = maxStep / d
    return { x = cur.x + (goal.x - cur.x) * k, y = cur.y + (goal.y - cur.y) * k,
        z = cur.z + (goal.z - cur.z) * k }, false
end

-- clamp the vertical part of one step: at most maxUp studs/s up, maxDown studs/s down
function SharedPure.limitVertical(cur, nxt, dt, maxUp, maxDown)
    local dy = nxt.y - cur.y
    local up, down = maxUp * dt, maxDown * dt
    local y = nxt.y
    if dy > up then y = cur.y + up elseif dy < -down then y = cur.y - down end
    return { x = nxt.x, y = y, z = nxt.z }
end

-- never ask for more than maxH above the floor; no floor known = no cap
function SharedPure.capHeight(y, floorY, maxH)
    if type(floorY) ~= 'number' or type(maxH) ~= 'number' then return y end
    if y > floorY + maxH then return floorY + maxH end
    return y
end

-- Swim.lua (SwimClientV2) puts you in the water when HumanoidRootPart.Y + 1 < wave height
-- (it uses -1 once already swimming). Standing height is hip height + half root height.
function SharedPure.waterStand(wave, hrpY, stand)
    return { top = wave, standY = wave + stand, swimming = hrpY + 1 < wave, lift = math.max(0, wave + stand - hrpY) }
end
-- <<< PURE

-- The game's _G (StamCheck, canuse, getWavePosition, SeaLevel ...) is getrenv()._G. The executor's own _G is a
-- different table, which is why Jesus Mode could not see getWavePosition.
local GG = (function()
    local ok, r = pcall(function() return getrenv()._G end)
    if ok and type(r) == 'table' then return r end
    return _G
end)()

local GPOInput = { cursorWarp = false, lastWarp = 0, focused = true, down = {} }
do
    local UIS = game:GetService('UserInputService')
    UIS.WindowFocused:Connect(function() GPOInput.focused = true end)
    UIS.WindowFocusReleased:Connect(function() GPOInput.focused = false end)
end
-- false while the Roblox window is not the active window: every synthetic input stops, so alt-tab / the
-- Windows key always frees your mouse
function GPOInput.active()
    if not GPOInput.focused then return false end
    if type(isrbxactive) == 'function' then
        local ok, a = pcall(isrbxactive)
        if ok and a == false then return false end
    end
    return true
end
-- moving the real cursor is what locks your mouse: off unless you tick "Move cursor to target"
function GPOInput.warp(x, y)
    if not GPOInput.cursorWarp or not GPOInput.active() or type(mousemoveabs) ~= 'function' then return end
    if os.clock() - GPOInput.lastWarp < 0.2 then return end
    GPOInput.lastWarp = os.clock()
    pcall(mousemoveabs, x, y)
end
function GPOInput.key(name, hold)
    local code = Enum.KeyCode[name]
    if not code or not GPOInput.active() then return false end
    local VIM = game:GetService('VirtualInputManager')
    GPOInput.down[code] = true
    pcall(function() VIM:SendKeyEvent(true, code, false, game) end)
    task.wait(hold)
    pcall(function() VIM:SendKeyEvent(false, code, false, game) end)
    GPOInput.down[code] = nil
    return true
end
local function backpackModule(name)
    local bp = game:GetService('Players').LocalPlayer:FindFirstChildOfClass('Backpack')
    local m = bp and bp:FindFirstChild(name)
    if m and m:IsA('ModuleScript') then
        local ok, mod = pcall(require, m)
        if ok and type(mod) == 'table' then return mod end
    end
    return nil
end
GPOInput.backpackModule = backpackModule
-- M1 without any input: Backpack.MeleeScript calls InputCallbacks.Callbacks.Attack:PC_Activate() on a mouse press
-- while InputCallbacks.Utils.canAutoM1() is true. Calling the same two things works with the window tabbed out.
-- Returns true when handled that way; false means "module not found" and the caller may fall back to a click.
function GPOInput.m1Direct()
    local IC = backpackModule('InputCallbacks')
    local attack = IC and IC.Callbacks and IC.Callbacks.Attack
    if not attack or type(attack.PC_Activate) ~= 'function' then return false end
    local ok, can = true, true
    if IC.Utils and type(IC.Utils.canAutoM1) == 'function' then ok, can = pcall(IC.Utils.canAutoM1) end
    if ok and can == true then pcall(function() attack:PC_Activate() end) end
    return true
end
function GPOInput.click()
    if GPOInput.m1Direct() then return end
    if not GPOInput.active() then return end
    local cam = workspace.CurrentCamera
    if not cam then return end
    local VIM = game:GetService('VirtualInputManager')
    local vp = cam.ViewportSize
    GPOInput.down.mouse = true
    pcall(function() VIM:SendMouseButtonEvent(vp.X / 2, vp.Y / 2, 0, true, game, 0) end)
    task.wait(0.03 + math.random() * 0.03)
    pcall(function() VIM:SendMouseButtonEvent(vp.X / 2, vp.Y / 2, 0, false, game, 0) end)
    GPOInput.down.mouse = nil
end
-- release anything still held (panic key, panic button, unload)
function GPOInput.releaseAll()
    local VIM = game:GetService('VirtualInputManager')
    for code in pairs(GPOInput.down) do
        if code == 'mouse' then
            local cam = workspace.CurrentCamera
            local vp = cam and cam.ViewportSize
            if vp then pcall(function() VIM:SendMouseButtonEvent(vp.X / 2, vp.Y / 2, 0, false, game, 0) end) end
        else
            pcall(function() VIM:SendKeyEvent(false, code, false, game) end)
        end
        GPOInput.down[code] = nil
    end
end

local GPOSafe = {}
function GPOSafe.on()
    local T = getgenv().Toggles
    return not (T and T.GASafeMove) or T.GASafeMove.Value
end
function GPOSafe.maxVy()
    local O = getgenv().Options
    return O and O.GAMaxVy and O.GAMaxVy.Value or 14
end
function GPOSafe.maxSpeed()
    local O = getgenv().Options
    return O and O.GAMaxSpeed and O.GAMaxSpeed.Value or 44
end
function GPOSafe.maxHeight()
    local O = getgenv().Options
    return O and O.GAMaxHeight and O.GAMaxHeight.Value or 12
end
function GPOSafe.wave(pos)
    local f = GG.getWavePosition -- the game's own sea-surface height (SwimClientV2); a function at runtime
    if type(f) == 'function' then
        local ok, y = pcall(f, Vector3.new(pos.x, pos.y, pos.z))
        if ok and type(y) == 'number' then return y end
    end
    if type(GG.SeaLevel) == 'number' then return GG.SeaLevel end
    return nil
end
local function solidFolders()
    local inc = {}
    for _, n in ipairs({ 'Islands', 'Ships' }) do
        local f = workspace:FindFirstChild(n)
        if f then inc[#inc + 1] = f end
    end
    return inc
end
-- ground height below pos (islands / ships / env), else the sea surface, else nil
function GPOSafe.floorY(pos)
    local inc = solidFolders()
    if #inc > 0 then
        local p = RaycastParams.new()
        p.FilterType = Enum.RaycastFilterType.Include
        p.FilterDescendantsInstances = inc
        local hit = workspace:Raycast(Vector3.new(pos.x, pos.y + 2, pos.z), Vector3.new(0, -300, 0), p)
        if hit then return hit.Position.Y, 'ground' end
    end
    return GPOSafe.wave(pos), 'sea'
end
function GPOSafe.headBlocked(pos)
    local f = workspace:FindFirstChild('Islands')
    if not f then return false end
    local p = OverlapParams.new()
    p.FilterType = Enum.RaycastFilterType.Include
    p.FilterDescendantsInstances = { f }
    local ok, parts = pcall(function()
        return workspace:GetPartBoundsInRadius(Vector3.new(pos.x, pos.y + 1.5, pos.z), 2.4, p)
    end)
    return ok and #parts > 0
end
-- one movement step toward goal that respects the observed limits: bounded vertical speed, bounded
-- height above floor, and it never advances into terrain (it climbs in place until the head is clear)
function GPOSafe.step(cur, goal, speed, dt)
    if not GPOSafe.on() then return SharedPure.stepToward(cur, goal, speed, dt) end
    local maxVy, maxH = GPOSafe.maxVy(), GPOSafe.maxHeight()
    speed = math.min(speed, GPOSafe.maxSpeed()) -- "TP Check: 80 your Threshold: 48" fired at 70 and 80
    local g = goal
    local gFloor = GPOSafe.floorY(goal)
    if gFloor then g = { x = goal.x, y = SharedPure.capHeight(goal.y, gFloor, maxH), z = goal.z } end
    local nxt, arrived = SharedPure.stepToward(cur, g, speed, dt)
    nxt = SharedPure.limitVertical(cur, nxt, dt, maxVy, maxVy * 2.5)
    local nFloor = GPOSafe.floorY(nxt)
    if nFloor and nxt.y > nFloor + maxH and nxt.y > cur.y then nxt = { x = nxt.x, y = cur.y, z = nxt.z } end
    if GPOSafe.headBlocked(nxt) then
        local cFloor = GPOSafe.floorY(cur)
        if cFloor and cur.y >= cFloor + maxH then return { x = cur.x, y = cur.y, z = cur.z }, false end -- cannot climb higher: hold
        return { x = cur.x, y = cur.y + maxVy * dt, z = cur.z }, false
    end
    return nxt, arrived
end

local GPO_PART_BASE = (function()
    -- >>> PURE  (no Roblox globals)
    local Pure = {}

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

    function Pure.approachPoint(target, from, standoff, height)
        local dx, dz = from.x - target.x, from.z - target.z
        local len = math.sqrt(dx * dx + dz * dz)
        if len < 1e-3 then dx, dz, len = 0, 1, 1 end
        return { x = target.x + dx / len * standoff, y = target.y + height, z = target.z + dz / len * standoff }
    end

    function Pure.stepToward(cur, goal, speed, dt)
        local d = Pure.dist(cur, goal)
        local maxStep = speed * dt
        if d <= maxStep or d < 1e-6 then return { x = goal.x, y = goal.y, z = goal.z }, true end
        local k = maxStep / d
        return { x = cur.x + (goal.x - cur.x) * k, y = cur.y + (goal.y - cur.y) * k,
            z = cur.z + (goal.z - cur.z) * k }, false
    end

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

        local GPO = {
            BUILD = { placeId = 7465136166, gameId = 648454481, placeVersion = 1662 },
            ITEM_QUEST_MOBS = { Necklace = true },
        }

        local generation = 0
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
                for _, id in ipairs({ 'GPOAutoLevel', 'GPOTargetFarm', 'GPOAutoStats' }) do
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

        local function placeAt(pos, lookAt)
            local hrp = root()
            if not hrp or not Pure.validPos(pos) then return false end
            hrp.CFrame = lookAt and CFrame.lookAt(toV3(pos), toV3(lookAt)) or CFrame.new(toV3(pos))
            hrp.AssemblyLinearVelocity = Vector3.zero
            hrp.AssemblyAngularVelocity = Vector3.zero
            return true
        end

        local function travel(goal, lookAt, gen, timeout)
            local t0 = os.clock()
            while gen == generation do
                local hrp = root()
                if not hrp then return false end
                local nextPos, arrived = GPOSafe.step(toPos(hrp.Position), goal, Options.GPOSpeed.Value,
                    RunService.Heartbeat:Wait())
                if not placeAt(nextPos, lookAt) then return false end
                if arrived then return true end
                if os.clock() - t0 > timeout then return false end
            end
            return false
        end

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

        local function click() GPOInput.click() end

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

        local function safetyPause()
            local hum = humanoid()
            if not hum or hum.Health <= 0 then return 'dead / no character' end
            local f = Pure.healthFraction(hum.Health, hum.MaxHealth)
            if f and f * 100 < Options.GPOMinHealth.Value then return 'health below limit' end
            if playerNearby(Options.GPOPlayerRadius.Value) then return 'player nearby' end
            return nil
        end

        local ABILITY_KEYS = { 'Z', 'X', 'C', 'V', 'B', 'F', 'G', 'R', 'T', 'Y', 'Q', 'E', 'One', 'Two', 'Three', 'Four' }
        local function pressKey(name) GPOInput.key(name, 0.04 + math.random() * 0.03) end

        local function aimAt(worldPos)
            local cam = workspace.CurrentCamera
            if not cam or not Pure.validPos(worldPos) then return end
            local p = toV3(worldPos)
            cam.CFrame = CFrame.lookAt(cam.CFrame.Position, p)
            local v, onScreen = cam:WorldToViewportPoint(p)
            if onScreen then GPOInput.warp(v.X, v.Y) end
        end

        local extended = {}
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
            for part in pairs(extended) do
                if not part.Parent then extended[part] = nil end
            end
        end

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
                local nextPos = GPOSafe.step(toPos(hrp.Position), goal, Options.GPOSpeed.Value, RunService.Heartbeat:Wait())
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

        local Tab = Tabs.GPO
        local Farm = Tab:AddLeftGroupbox('Farm')
        local Combat = Tab:AddLeftGroupbox('Combat')
        local Utility = Tab:AddRightGroupbox('Utility')
        local Settings = Tab:AddRightGroupbox('Settings')

        Farm:AddToggle('GPOAutoLevel', { Text = 'Auto Level', Default = false })
        Farm:AddToggle('GPOTargetFarm', { Text = 'Target Farm', Default = false })
        Farm:AddInput('GPOTargetName', { Text = 'Target name', Default = '', Placeholder = 'exact model name' })
        Farm:AddButton({ Text = 'Print nearby mob names', Func = function()
            local seen = {}
            for _, t in ipairs(collectMobs(nil)) do seen[t.model.Name] = (seen[t.model.Name] or 0) + 1 end
            for n, c in pairs(seen) do print('[GPO] ' .. n .. ' x' .. c) end
        end })
        Farm:AddDropdown('GPOWeapon', { Text = 'Weapon', Values = {}, Default = nil, AllowNull = true })
        Farm:AddButton({ Text = 'Refresh weapons', Func = function()
            local names = {}
            local bp = LocalPlayer:FindFirstChildOfClass('Backpack')
            if bp then for _, t in ipairs(bp:GetChildren()) do if t:IsA('Tool') then names[#names + 1] = t.Name end end end
            Options.GPOWeapon:SetValues(names)
        end })
        Farm:AddDropdown('GPOPosition', { Text = 'Position', Values = { 'Beside', 'Above' }, Default = 1 })

        Combat:AddToggle('GPOAimLock', { Text = 'Aim at target', Default = false })
        Combat:AddToggle('GPOAbilities', { Text = 'Use abilities', Default = false })
        Combat:AddDropdown('GPOAbilityKeys', { Text = 'Ability keys', Values = ABILITY_KEYS, Multi = true, Default = {} })
        Combat:AddSlider('GPOAbilityInterval', { Text = 'Ability interval (s)', Default = 0.8, Min = 0.2, Max = 5, Rounding = 1 })
        Combat:AddToggle('GPOHitbox', { Text = 'Hitbox extender', Default = false })
        Combat:AddSlider('GPOHitboxSize', { Text = 'Hitbox size', Default = 8, Min = 3, Max = 20, Rounding = 0 })

        Utility:AddToggle('GPOMobEsp', { Text = 'Mob ESP', Default = false })
        Utility:AddToggle('GPOAutoStats', { Text = 'Auto stats', Default = false })
        Utility:AddDropdown('GPOStatPick', { Text = 'Stats to raise', Values = statNamesFromUi(), Multi = true, Default = {} })
        Utility:AddButton({ Text = 'Refresh stats', Func = function() Options.GPOStatPick:SetValues(statNamesFromUi()) end })

        local compassNames, compassMap = compassList()
        Utility:AddDropdown('GPOCompass', { Text = 'Location', Values = compassNames, Default = nil, AllowNull = true })
        Utility:AddButton({ Text = 'Go there', Func = function()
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

        local statusLabel = Settings:AddLabel('Status: idle', true)
        Settings:AddSlider('GPOSpeed', { Text = 'Move speed', Default = 55, Min = 20, Max = 120, Rounding = 0 })
        Settings:AddSlider('GPOStandoff', { Text = 'Distance', Default = 4, Min = 2, Max = 10, Rounding = 0 })
        Settings:AddSlider('GPOHeight', { Text = 'Height', Default = 2, Min = 0, Max = 8, Rounding = 0 })
        Settings:AddSlider('GPOMinHealth', { Text = 'Pause below HP %', Default = 40, Min = 5, Max = 90, Rounding = 0 })
        Settings:AddSlider('GPOPlayerRadius', { Text = 'Pause if player within', Default = 45, Min = 0, Max = 150, Rounding = 0 })
        Settings:AddButton({ Text = 'Panic stop', Func = function()
            generation = generation + 1
            for _, id in ipairs({ 'GPOAutoLevel', 'GPOTargetFarm', 'BG_AutoBuso', 'GPOAutoStats', 'GPOMobEsp', 'GPOHitbox', 'GPOAbilities', 'GPOAimLock' }) do
                if Toggles[id] then Toggles[id]:SetValue(false) end
            end
            GPOInput.releaseAll()
            setStatus('stopped')
        end })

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

        local sideGen = { GPOAutoStats = 0, GPOMobEsp = 0, GPOHitbox = 0 }
        local function runSide(id, body)
            Toggles[id]:OnChanged(function()
                sideGen[id] = sideGen[id] + 1
                local mine = sideGen[id]
                if Toggles[id].Value then task.spawn(body, function() return sideGen[id] == mine end) end
            end)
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
        runSide('GPOHitbox', sideHitbox)
        runSide('GPOAutoStats', sideAutoStats)
        runSide('GPOMobEsp', sideEsp)

        local shown = ''
        conns[#conns + 1] = RunService.Heartbeat:Connect(function()
            if status ~= shown then
                shown = status
                statusLabel:SetText('Status: ' .. status)
            end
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

end)()

local GPO_PART_PLUS = (function()
    -- ================================================================
    --  Yazu | features/gpo_plus.lua
    --  Grand Piece Online add-on (goes on the GPO tab from features/gpo.lua): PlaceId 7465136166, GameId 648454481,
    --  dump PlaceVersion 1662. Every path, attribute and remote below comes
    --  from that dump. Unknowns are marked UNCONFIRMED.
    --  Info, alerts, visuals and quality of life only. No movement, no
    --  farming, no combat changes, and nothing here ever touches the mouse.
    -- ================================================================

    -- >>> PURE  (no Roblox globals; tests/gpo_plus_test.luau)
    local Pure = {}

    -- islands = { { name=, pos={x,y,z}, size={x,y,z} } } from workspace.Islands
    -- attributes islandPosition / islandSize. Returns the smallest island box
    -- that holds p, or else the nearest island centre and its distance.
    function Pure.islandAt(islands, p)
        local inside, insideVol, near, nearD
        for _, isl in ipairs(islands or {}) do
            local c, s = isl.pos, isl.size
            if c and s then
                local dx, dy, dz = math.abs(p.x - c.x), math.abs(p.y - c.y), math.abs(p.z - c.z)
                if dx <= s.x / 2 and dy <= s.y / 2 + 150 and dz <= s.z / 2 then
                    local vol = s.x * s.y * s.z
                    if not insideVol or vol < insideVol then inside, insideVol = isl.name, vol end
                end
                local d = math.sqrt(dx * dx + dz * dz)
                if not nearD or d < nearD then near, nearD = isl.name, d end
            end
        end
        if inside then return inside, 0 end
        return near, nearD
    end

    function Pure.where(islands, p)
        local name, d = Pure.islandAt(islands, p)
        if not name then return 'open sea' end
        if d == 0 then return name end
        if d < 2500 then return 'near ' .. name end
        return 'open sea'
    end

    function Pure.fmtNum(n)
        n = tonumber(n) or 0
        local a = math.abs(n)
        if a >= 1e9 then return string.format('%.2fB', n / 1e9) end
        if a >= 1e6 then return string.format('%.2fM', n / 1e6) end
        if a >= 1e4 then return string.format('%.1fK', n / 1e3) end
        return tostring(math.floor(n + 0.5))
    end

    -- "1,234,567", "$1.2M", "Bounty: 50K" -> number (nil when none)
    function Pure.parseBounty(text)
        if type(text) == 'number' then return text end
        if type(text) ~= 'string' then return nil end
        local s = text:gsub(',', '')
        local num, suf = s:match('(%d+%.?%d*)%s*([KkMmBb]?)')
        num = tonumber(num)
        if not num then return nil end
        local mult = ({ k = 1e3, m = 1e6, b = 1e9 })[suf:lower()] or 1
        return math.floor(num * mult + 0.5)
    end

    function Pure.fmtSec(s)
        s = math.max(0, math.floor(tonumber(s) or 0))
        if s >= 3600 then return string.format('%dh%02dm', s // 3600, (s % 3600) // 60) end
        if s >= 60 then return string.format('%dm%02ds', s // 60, s % 60) end
        return s .. 's'
    end

    -- Mirrors Backpack.InputCallbacks.Buso.PC_Activate:
    -- needs a Tool out, BusoMastery > 0, BusoBar >= 10% of max, not already on,
    -- the game's own 2 s gate, and _G.canuse when we can read it.
    -- s = { tool, active, mastery, bar, maxBar, now, last, cooldown, canuse }
    function Pure.shouldBuso(s)
        if s.active then return false, 'already on' end
        if not s.tool then return false, 'no tool out' end
        if (tonumber(s.mastery) or 0) <= 0 then return false, 'no buso mastery' end
        local maxBar = tonumber(s.maxBar) or 0
        if maxBar <= 0 or (tonumber(s.bar) or 0) < maxBar * 0.1 then return false, 'bar under 10%' end
        if s.canuse == false then return false, 'game says busy' end
        if s.last and s.now - s.last < math.max(2.1, s.cooldown or 0) then return false, 'cooldown' end
        return true, 'ready'
    end

    -- before/after = { [key] = name }. Returns sorted name lists.
    function Pure.diff(before, after)
        local added, removed = {}, {}
        for k, n in pairs(after) do if before[k] == nil then added[#added + 1] = n end end
        for k, n in pairs(before) do if after[k] == nil then removed[#removed + 1] = n end end
        table.sort(added); table.sort(removed)
        return added, removed
    end

    -- rows = { { name=, hp=, max=, dist=, where= } } -> sorted lines, nearest first
    function Pure.bossLines(rows)
        table.sort(rows, function(a, b)
            local da, db = a.dist or math.huge, b.dist or math.huge
            if da ~= db then return da < db end
            return a.name < b.name
        end)
        local out = {}
        for i, r in ipairs(rows) do
            local pct = (r.max and r.max > 0) and math.floor(100 * (r.hp or 0) / r.max + 0.5) or nil
            out[i] = string.format('%s  %s  %s%s', r.name, pct and (pct .. '%') or '?',
                r.where or '?', r.dist and string.format('  %dm', math.floor(r.dist)) or '')
        end
        return out
    end

    -- "Juzo the Diamondback's Bounty Poster" -> "Juzo the Diamondback"
    function Pure.posterTarget(toolName)
        if type(toolName) ~= 'string' then return nil end
        return toolName:match("^(.-)'s Bounty Poster$")
    end

    -- Pick who gets the limited Highlights (Roblox caps them near 31).
    -- items = { { key=, dist=, prio= } }, higher prio first, then nearest.
    function Pure.pickHighlights(items, cap)
        table.sort(items, function(a, b)
            if (a.prio or 0) ~= (b.prio or 0) then return (a.prio or 0) > (b.prio or 0) end
            return (a.dist or math.huge) < (b.dist or math.huge)
        end)
        local keep = {}
        for i = 1, math.min(cap, #items) do keep[items[i].key] = true end
        return keep
    end

    function Pure.smallServers(list, currentJobId, maxPlayers, limit)
        local ok = {}
        for _, s in ipairs(list or {}) do
            if type(s) == 'table' and s.id ~= currentJobId and type(s.playing) == 'number'
                and type(s.maxPlayers) == 'number' and s.playing < s.maxPlayers
                and (maxPlayers == nil or s.playing <= maxPlayers) then
                ok[#ok + 1] = s
            end
        end
        table.sort(ok, function(a, b)
            if a.playing ~= b.playing then return a.playing < b.playing end
            return (tonumber(a.ping) or 9999) < (tonumber(b.ping) or 9999)
        end)
        while limit and #ok > limit do table.remove(ok) end
        return ok
    end
    -- <<< PURE

    return function(State, Tabs, Services, Library)

    -- Adds onto your GPO tab (features/gpo.lua) when it exists, else its own tab.
    local onGpoTab = Tabs.GPO ~= nil
    local Tab = Tabs.GPO or Tabs.BossGame
    if not Tab then return end

    local RunService  = Services.RunService
    local Players     = Services.Players
    local LocalPlayer = Services.LocalPlayer
    local RepStorage  = game:GetService('ReplicatedStorage')
    local HttpService = game:GetService('HttpService')
    local TeleportService = game:GetService('TeleportService')
    local Lighting    = game:GetService('Lighting')
    local StarterGui  = game:GetService('StarterGui')

    local cleanups = {}
    local function onCleanup(fn) cleanups[#cleanups + 1] = fn end
    if type(Library.OnUnload) == 'function' then
        Library:OnUnload(function() for i = #cleanups, 1, -1 do pcall(cleanups[i]) end end)
    end
    local function connect(sig, fn) local c = sig:Connect(fn); onCleanup(function() c:Disconnect() end); return c end
    local function on(n) return Toggles and Toggles[n] and Toggles[n].Value == true end
    local function opt(n, d) local o = Options and Options[n]; if o and o.Value ~= nil then return o.Value end; return d end
    local function notify(t, d) pcall(function() Library:Notify(t, d or 4) end) end

    -- ================================================================
    --  GAME OBJECTS (dump)
    -- ================================================================
    -- workspace.PlayerCharacters.<name>          player characters (Humanoid, realPos)
    -- workspace.NPCs                              streamed NPC models (attrs Sea, SpawnIsland)
    -- ReplicatedStorage.Replication.Bosses        ObjectValues: .Value = boss Humanoid,
    --     boss model = Value.Parent, live only while Parent == workspace.NPCs and it has a
    --     PrimaryPart. Attrs: viewRange (ObjectValue); BossHPInactive (model);
    --     notNPC (Humanoid) excludes it. Same filter as BossHPs L1135.
    -- workspace.Effects.BossRespawnTimers         server BillboardGuis (template
    --     Assets.MiscUI.BossRespawnTimer -> Frame.TextLabel). Empty in the dump: UNCONFIRMED names.
    -- workspace.BountyCharacters                  hunted characters; attrs Bounty, NPC
    -- Poster tools "<name>'s Bounty Poster" with Render (ObjectValue -> hunted character)
    -- workspace.Islands.<name>                    attrs islandPosition, islandSize
    -- PlayerGui.HealthBars.<name>                 overhead: NameT, CrewName, CrewFlag, Level,
    --     TotalBounty, Ping (TextLabels), Ocu (StringValue "Marine"/..., child Color)
    -- ReplicatedStorage["Stats"..Name]            Stats.BusoMastery, BusoBar (Value/MaxValue)
    -- ReplicatedStorage.Events.Haki:FireServer("Buso")   the game's own J key
    -- Buso is on when the character holds a NumberValue whose name has "Buso" (MeleeScript getBuso)
    local Replication = RepStorage:FindFirstChild('Replication')
    local BossFolder = Replication and Replication:FindFirstChild('Bosses')
    local Events = RepStorage:FindFirstChild('Events')
    local HakiRemote = Events and Events:FindFirstChild('Haki')

    local function playerChars() return workspace:FindFirstChild('PlayerCharacters') end
    local function npcFolder() return workspace:FindFirstChild('NPCs') end
    local function humOf(m) return m and m:FindFirstChildOfClass('Humanoid') end
    local function rootOf(m)
        if not m then return nil end
        return m.PrimaryPart or m:FindFirstChild('HumanoidRootPart') or m:FindFirstChild('Head')
    end
    local function posOf(m)
        local r = rootOf(m)
        if r then return r.Position end
        local rp = m and m:FindFirstChild('realPos')
        if rp and rp:IsA('CFrameValue') then return rp.Value.Position end
        return nil
    end
    local function charOf(p)
        local pc = playerChars()
        return p.Character or (pc and pc:FindFirstChild(p.Name))
    end
    local function myPos()
        return posOf(charOf(LocalPlayer)) or workspace.CurrentCamera.CFrame.Position
    end
    local function overhead(name)
        local pg = LocalPlayer:FindFirstChildOfClass('PlayerGui')
        local hb = pg and pg:FindFirstChild('HealthBars')
        return hb and hb:FindFirstChild(name)
    end
    local function bountyOf(p)
        local ls = p:FindFirstChild('leaderstats')
        local v = ls and ls:FindFirstChild('Bounty')
        if v and tonumber(v.Value) then return v.Value end
        local oh = overhead(p.Name)
        local tb = oh and oh:FindFirstChild('TotalBounty')
        if tb and tb:IsA('TextLabel') then return Pure.parseBounty(tb.Text) end
        local c = charOf(p)
        return c and tonumber(c:GetAttribute('Bounty')) or nil
    end
    local function factionOf(p)
        local oh = overhead(p.Name)
        local o = oh and oh:FindFirstChild('Ocu')
        if not o then return nil, nil end
        local col = o:FindFirstChild('Color')
        return o.Value, col and col.Value or nil
    end

    local islands = {}
    local function loadIslands()
        islands = {}
        local f = workspace:FindFirstChild('Islands')
        for _, m in ipairs(f and f:GetChildren() or {}) do
            local p, s = m:GetAttribute('islandPosition'), m:GetAttribute('islandSize')
            if typeof(p) == 'Vector3' and typeof(s) == 'Vector3' then
                islands[#islands + 1] = { name = m.Name, pos = { x = p.X, y = p.Y, z = p.Z }, size = { x = s.X, y = s.Y, z = s.Z } }
            end
        end
    end
    pcall(loadIslands)
    local function whereIs(v3, model)
        if v3 then return Pure.where(islands, { x = v3.X, y = v3.Y, z = v3.Z }) end
        local si = model and model:GetAttribute('SpawnIsland')
        return si and ('spawns ' .. si) or '?'
    end

    local function uiParent()
        if type(gethui) == 'function' then
            local ok, h = pcall(gethui)
            if ok and h then return h end
        end
        local ok, cg = pcall(function() return game:GetService('CoreGui') end)
        if ok and cg then return cg end
        return LocalPlayer:FindFirstChildOfClass('PlayerGui')
    end

    local COL = {
        boss = Color3.fromRGB(255, 120, 40),
        bounty = Color3.fromRGB(255, 215, 60),
        player = Color3.fromRGB(235, 235, 235),
        hpHi = Color3.fromRGB(80, 220, 120), hpMid = Color3.fromRGB(240, 200, 60), hpLo = Color3.fromRGB(235, 70, 70),
    }
    local function hpColor(f) return f > 0.6 and COL.hpHi or (f > 0.3 and COL.hpMid or COL.hpLo) end

    -- ================================================================
    --  ESP OBJECTS (one billboard + optional highlight per target)
    -- ================================================================
    local tags = {} -- [key] = { gui, title, info, fill, hl, adornee }

    local function makeTag(key, color)
        local gui = Instance.new('BillboardGui')
        gui.Name, gui.AlwaysOnTop, gui.LightInfluence = 'YazuTag', true, 0
        gui.Size, gui.StudsOffset = UDim2.fromOffset(190, 44), Vector3.new(0, 3.2, 0)
        gui.MaxDistance = 1e6
        local title = Instance.new('TextLabel')
        title.BackgroundTransparency, title.Size = 1, UDim2.new(1, 0, 0, 16)
        title.Font, title.TextSize, title.TextColor3, title.TextStrokeTransparency = Enum.Font.GothamBold, 13, color, 0.35
        title.Parent = gui
        local info = Instance.new('TextLabel')
        info.BackgroundTransparency, info.Position, info.Size = 1, UDim2.fromOffset(0, 16), UDim2.new(1, 0, 0, 14)
        info.Font, info.TextSize, info.TextColor3, info.TextStrokeTransparency = Enum.Font.Gotham, 12, Color3.new(1, 1, 1), 0.35
        info.Parent = gui
        local bg = Instance.new('Frame')
        bg.Position, bg.Size = UDim2.fromOffset(35, 33), UDim2.new(1, -70, 0, 4)
        bg.BackgroundColor3, bg.BorderSizePixel = Color3.fromRGB(35, 35, 40), 0
        bg.Parent = gui
        local fill = Instance.new('Frame')
        fill.Size, fill.BorderSizePixel = UDim2.fromScale(1, 1), 0
        fill.Parent = bg
        gui.Parent = uiParent()
        local t = { gui = gui, title = title, info = info, fill = fill, bar = bg }
        tags[key] = t
        return t
    end
    local function dropTag(key)
        local t = tags[key]
        if not t then return end
        pcall(function() t.gui:Destroy() end)
        if t.hl then pcall(function() t.hl:Destroy() end) end
        tags[key] = nil
    end
    onCleanup(function() for k in pairs(tags) do dropTag(k) end end)

    local function setHighlight(t, model, color, want)
        if want and model then
            if not t.hl or t.hl.Parent == nil then
                t.hl = Instance.new('Highlight')
                t.hl.Name, t.hl.DepthMode = 'YazuHL', Enum.HighlightDepthMode.AlwaysOnTop
                t.hl.FillTransparency, t.hl.OutlineTransparency = 0.8, 0.1
                t.hl.Parent = uiParent()
            end
            t.hl.Adornee, t.hl.FillColor, t.hl.OutlineColor = model, color, color
        elseif t.hl then
            pcall(function() t.hl:Destroy() end)
            t.hl = nil
        end
    end

    -- ================================================================
    --  BOSSES
    -- ================================================================
    local function liveBosses()
        local out = {}
        local npcs = npcFolder()
        for _, ov in ipairs(BossFolder and BossFolder:GetChildren() or {}) do
            local hum = ov:IsA('ObjectValue') and ov.Value
            local model = hum and hum.Parent
            if hum and model and model.Parent == npcs and hum:GetAttribute('notNPC') == nil
                and model:GetAttribute('BossHPInactive') ~= true then
                out[ov] = { hum = hum, model = model, name = model.Name }
            end
        end
        return out
    end

    local seenBosses = {} -- [ObjectValue] = name
    local function stepBossAlerts()
        if not BossFolder then return end
        local now = {}
        local live = liveBosses()
        for ov, b in pairs(live) do if b.hum.Health > 0 then now[ov] = b.name end end
        local added, removed = Pure.diff(seenBosses, now)
        if on('BG_BossAlert') then
            for _, n in ipairs(added) do
                local b
                for ov, x in pairs(live) do if x.name == n and not seenBosses[ov] then b = x end end
                local p = b and posOf(b.model)
                notify(string.format('Boss up: %s (%s%s)', n, whereIs(p, b and b.model),
                    p and string.format(', %dm', math.floor((p - myPos()).Magnitude)) or ''), 7)
                if on('BG_BossSound') then
                    pcall(function()
                        local s = Instance.new('Sound')
                        s.SoundId, s.Volume = 'rbxassetid://4590657391', 0.6 -- UNCONFIRMED asset, any short ping works
                        s.Parent = workspace.CurrentCamera
                        s:Play()
                        game:GetService('Debris'):AddItem(s, 4)
                    end)
                end
            end
            for _, n in ipairs(removed) do notify('Boss gone: ' .. n, 4) end
        end
        seenBosses = now
    end

    local function respawnTimers()
        local out = {}
        local fx = workspace:FindFirstChild('Effects')
        local f = fx and fx:FindFirstChild('BossRespawnTimers')
        for _, g in ipairs(f and f:GetChildren() or {}) do
            local lbl = g:FindFirstChildWhichIsA('TextLabel', true)
            local txt = lbl and lbl.Text or ''
            if txt ~= '' then out[#out + 1] = string.format('%s  %s', g.Name, txt) end
        end
        table.sort(out)
        return out
    end

    -- ================================================================
    --  ESP STEP
    -- ================================================================
    local function bountyTargets()
        -- name -> bounty, from BountyCharacters and from posters I carry
        local out = {}
        local bc = workspace:FindFirstChild('BountyCharacters')
        for _, c in ipairs(bc and bc:GetChildren() or {}) do
            out[c.Name] = tonumber(c:GetAttribute('Bounty')) or out[c.Name] or 0
        end
        if on('BG_PosterTargets') then
            local function scan(holder)
                for _, t in ipairs(holder and holder:GetChildren() or {}) do
                    if t:IsA('Tool') then
                        local r = t:FindFirstChild('Render')
                        local who = (r and r:IsA('ObjectValue') and r.Value and r.Value.Name) or Pure.posterTarget(t.Name)
                        if who then out[who] = out[who] or (r and r.Value and tonumber(r.Value:GetAttribute('Bounty'))) or 0 end
                    end
                end
            end
            scan(LocalPlayer:FindFirstChildOfClass('Backpack'))
            scan(charOf(LocalPlayer))
        end
        return out
    end

    local function stepEsp()
        local me = myPos()
        local range = opt('BG_EspRange', 3000)
        local wanted = {}  -- [key] = { model, color, title, info, frac, prio, dist }
        local bounties = (on('BG_BountyEsp') or on('BG_PlayerEsp')) and bountyTargets() or {}

        if on('BG_BossEsp') then
            for ov, b in pairs(liveBosses()) do
                local p = posOf(b.model)
                if p and b.hum.Health > 0 then
                    local d = (p - me).Magnitude
                    local max = math.max(1, b.hum.MaxHealth)
                    wanted[ov] = { model = b.model, color = COL.boss, prio = 3, dist = d,
                        title = b.name .. (bounties[b.name] and '  [WANTED]' or ''),
                        info = string.format('%s / %s  |  %dm  |  %s', Pure.fmtNum(b.hum.Health), Pure.fmtNum(max), math.floor(d), whereIs(p)),
                        frac = b.hum.Health / max }
                end
            end
        end

        if on('BG_PlayerEsp') or on('BG_BountyEsp') then
            for _, p in ipairs(Players:GetPlayers()) do
                if p ~= LocalPlayer then
                    local c = charOf(p)
                    local h, pos = humOf(c), posOf(c)
                    local isTarget = bounties[p.Name] ~= nil
                    if h and pos and h.Health > 0 and (on('BG_PlayerEsp') or isTarget) then
                        local d = (pos - me).Magnitude
                        if (d <= range and d >= opt('BG_EspMinRange', 0)) or isTarget then
                            local fac, facCol = factionOf(p)
                            local b = bountyOf(p)
                            local streamer = on('BG_Streamer')
                            local name = streamer and 'player' or p.DisplayName
                            wanted[p] = { model = c, prio = isTarget and 2 or 1, dist = d,
                                color = isTarget and COL.bounty or (on('BG_FactionColor') and facCol) or COL.player,
                                title = (isTarget and 'WANTED ' or '') .. name .. (fac and (' [' .. fac .. ']') or ''),
                                info = string.format('%s%dm  |  %d hp', (b and not streamer) and ('B ' .. Pure.fmtNum(b) .. '  |  ') or '',
                                    math.floor(d), math.floor(h.Health)),
                                frac = h.Health / math.max(1, h.MaxHealth) }
                        end
                    end
                end
            end
        end

        -- bounty NPC targets (not players, not already tagged as bosses)
        if on('BG_BountyEsp') then
            local npcs = npcFolder()
            for name, bounty in pairs(bounties) do
                if not Players:FindFirstChild(name) then
                    local m = npcs and npcs:FindFirstChild(name)
                    local key = m and ('npc:' .. name)
                    local h, p = humOf(m), posOf(m)
                    if m and h and p and h.Health > 0 then
                        local dup = false
                        for _, w in pairs(wanted) do if w.model == m then dup = true; w.color = COL.bounty end end
                        if not dup then
                            local d = (p - me).Magnitude
                            wanted[key] = { model = m, color = COL.bounty, prio = 2, dist = d,
                                title = 'WANTED ' .. name,
                                info = string.format('B %s  |  %dm  |  %s', Pure.fmtNum(bounty), math.floor(d), whereIs(p)),
                                frac = h.Health / math.max(1, h.MaxHealth) }
                        end
                    end
                end
            end
        end

        -- highlights for the most important / nearest
        local items = {}
        for k, w in pairs(wanted) do items[#items + 1] = { key = k, dist = w.dist, prio = w.prio } end
        local hlKeep = on('BG_Highlight') and Pure.pickHighlights(items, 28) or {}

        for k, w in pairs(wanted) do
            local t = tags[k] or makeTag(k, w.color)
            local root = rootOf(w.model)
            t.gui.Adornee = root or w.model:FindFirstChildWhichIsA('BasePart')
            t.gui.Enabled = t.gui.Adornee ~= nil
            t.title.Text, t.title.TextColor3 = w.title, w.color
            t.info.Text = w.info
            local f = math.clamp(w.frac or 0, 0, 1)
            t.fill.Size, t.fill.BackgroundColor3 = UDim2.fromScale(f, 1), hpColor(f)
            setHighlight(t, w.model, w.color, hlKeep[k] == true)
        end
        for k in pairs(tags) do if not wanted[k] then dropTag(k) end end
    end

    -- ================================================================
    --  BOSS TRACKER PANEL (draggable list, no input capture)
    -- ================================================================
    local panel = {}
    local function buildPanel()
        local sg = Instance.new('ScreenGui')
        sg.Name, sg.ResetOnSpawn, sg.ZIndexBehavior = 'YazuBossPanel', false, Enum.ZIndexBehavior.Sibling
        local fr = Instance.new('Frame')
        fr.Position, fr.Size = UDim2.new(1, -330, 0, 140), UDim2.fromOffset(310, 40)
        fr.BackgroundColor3, fr.BackgroundTransparency, fr.BorderSizePixel = Color3.fromRGB(18, 18, 22), 0.2, 0
        fr.Active, fr.Draggable = true, true
        fr.Parent = sg
        Instance.new('UICorner', fr).CornerRadius = UDim.new(0, 6)
        local txt = Instance.new('TextLabel')
        txt.BackgroundTransparency, txt.Position, txt.Size = 1, UDim2.fromOffset(10, 6), UDim2.new(1, -20, 1, -12)
        txt.Font, txt.TextSize, txt.TextColor3 = Enum.Font.Code, 13, Color3.new(1, 1, 1)
        txt.TextXAlignment, txt.TextYAlignment, txt.RichText = Enum.TextXAlignment.Left, Enum.TextYAlignment.Top, true
        txt.Parent = fr
        sg.Parent = uiParent()
        panel = { gui = sg, frame = fr, text = txt }
    end
    local function stepPanel()
        if not on('BG_BossPanel') then
            if panel.gui then panel.gui.Enabled = false end
            return
        end
        if not panel.gui or panel.gui.Parent == nil then buildPanel() end
        panel.gui.Enabled = true
        local me = myPos()
        local rows = {}
        for _, b in pairs(liveBosses()) do
            local p = posOf(b.model)
            rows[#rows + 1] = { name = b.name, hp = b.hum.Health, max = b.hum.MaxHealth,
                dist = p and (p - me).Magnitude or nil, where = whereIs(p, b.model) }
        end
        local lines = { '<b>BOSSES</b> (' .. #rows .. ' up)' }
        for _, l in ipairs(Pure.bossLines(rows)) do lines[#lines + 1] = l end
        if #rows == 0 then lines[#lines + 1] = BossFolder and 'none loaded right now' or 'Replication.Bosses not found' end
        local timers = respawnTimers()
        if #timers > 0 then
            lines[#lines + 1] = '<b>RESPAWNS</b>'
            for _, l in ipairs(timers) do lines[#lines + 1] = l end
        end
        panel.text.Text = table.concat(lines, '\n')
        panel.frame.Size = UDim2.fromOffset(310, 14 + 16 * #lines)
    end
    onCleanup(function() if panel.gui then pcall(function() panel.gui:Destroy() end) end panel = {} end)

    -- ================================================================
    --  STREAMER MODE (local only: hides overhead names, crews, bounties)
    -- ================================================================
    local HIDE = { 'NameT', 'CrewName', 'CrewFlag', 'TotalBounty', 'Level' }
    local hidden = {} -- [GuiObject] = true
    local playerListWas
    local function stepStreamer()
        local pg = LocalPlayer:FindFirstChildOfClass('PlayerGui')
        local hb = pg and pg:FindFirstChild('HealthBars')
        if on('BG_Streamer') then
            for _, bb in ipairs(hb and hb:GetChildren() or {}) do
                if not on('BG_StreamerOnlyMe') or bb.Name == LocalPlayer.Name then
                    for _, n in ipairs(HIDE) do
                        local g = bb:FindFirstChild(n)
                        if g and g:IsA('GuiObject') and g.Visible then g.Visible = false; hidden[g] = true end
                    end
                end
            end
            if on('BG_StreamerList') and playerListWas == nil then
                playerListWas = StarterGui:GetCoreGuiEnabled(Enum.CoreGuiType.PlayerList)
                pcall(function() StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.PlayerList, false) end)
            end
        end
        if not on('BG_Streamer') or not on('BG_StreamerList') then
            if playerListWas ~= nil then
                pcall(function() StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.PlayerList, playerListWas) end)
                playerListWas = nil
            end
        end
        if not on('BG_Streamer') and next(hidden) then
            for g in pairs(hidden) do pcall(function() g.Visible = true end) end
            hidden = {}
        end
    end
    onCleanup(function()
        for g in pairs(hidden) do pcall(function() g.Visible = true end) end
        if playerListWas ~= nil then pcall(function() StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.PlayerList, playerListWas) end) end
    end)

    -- ================================================================
    --  AUTO BUSO (same checks as the game's J key)
    -- ================================================================
    local lastBuso
    local function busoActive(c)
        for _, v in ipairs(c:GetChildren()) do
            if v:IsA('NumberValue') and v.Name:match('Buso') then return true end
        end
        return false
    end
    local function gameCanUse()
        if type(getrenv) ~= 'function' then return nil end
        local ok, v = pcall(function() return getrenv()._G.canuse end)
        if ok and type(v) == 'boolean' then return v end
        return nil
    end
    -- BusoBar is a constrained value: MaxValue is a number property (Buso.lua: BusoBar.MaxValue * 0.1)
    local function barMax(bar)
        if not bar then return nil end
        local ok, v = pcall(function() return bar.MaxValue end)
        if ok and typeof(v) == 'Instance' then v = v.Value end
        return ok and tonumber(v) or nil
    end
    local function stepBuso()
        if not on('BG_AutoBuso') or not HakiRemote then return end
        local c = charOf(LocalPlayer)
        local h = humOf(c)
        if not c or not h or h.Health <= 0 then return end
        local st = RepStorage:FindFirstChild('Stats' .. LocalPlayer.Name)
        local inner = st and st:FindFirstChild('Stats')
        local mastery = inner and inner:FindFirstChild('BusoMastery')
        local bar = st and st:FindFirstChild('BusoBar')
        local ok = Pure.shouldBuso({
            tool = c:FindFirstChildWhichIsA('Tool') ~= nil,
            active = busoActive(c),
            mastery = mastery and mastery.Value,
            bar = bar and bar.Value,
            maxBar = barMax(bar),
            canuse = gameCanUse(),
            now = os.clock(), last = lastBuso, cooldown = opt('BG_BusoCooldown', 3),
        })
        if ok then
            lastBuso = os.clock()
            pcall(function() HakiRemote:FireServer('Buso') end)
        end
    end

    -- ================================================================
    --  PERFORMANCE
    -- ================================================================
    local function lowGfx()
        Lighting.GlobalShadows = false
        Lighting.FogEnd = 1e6
        for _, d in ipairs(workspace:GetDescendants()) do
            if d:IsA('ParticleEmitter') or d:IsA('Trail') or d:IsA('Smoke') or d:IsA('Fire') or d:IsA('Sparkles') or d:IsA('Beam') then
                d.Enabled = false
            elseif d:IsA('BasePart') and d.Material ~= Enum.Material.Air then
                d.CastShadow = false
            end
        end
        for _, e in ipairs(Lighting:GetChildren()) do
            if e:IsA('PostEffect') then e.Enabled = false end
        end
        pcall(function() workspace.Terrain.WaterWaveSize, workspace.Terrain.WaterReflectance = 0, 0 end)
        pcall(function() settings().Rendering.QualityLevel = Enum.QualityLevel.Level01 end)
        notify('Low GFX applied: shadows, particles and post effects off (rejoin to undo)', 5)
    end
    local function applyFpsCap()
        if type(setfpscap) ~= 'function' then notify('Your executor has no setfpscap', 4) return end
        local v = on('BG_FpsUnlock') and opt('BG_FpsCap', 240) or 60
        pcall(setfpscap, v >= 1000 and 0 or v)
    end

    -- ================================================================
    --  ANTI-AFK (no clicks, no mouse: just turns off the idle kick hook)
    -- ================================================================
    local afkDone = false
    local function applyAntiAfk()
        if not on('BG_AntiAfk') or afkDone then return end
        if type(getconnections) ~= 'function' then notify('Anti-AFK needs getconnections in your executor', 5) return end
        local ok = pcall(function()
            for _, c in ipairs(getconnections(LocalPlayer.Idled)) do
                if c.Disable then c:Disable() elseif c.Disconnect then c:Disconnect() end
            end
        end)
        afkDone = ok
        if ok then notify('Anti-AFK on (rejoin to turn it back off)', 4) end
    end

    -- ================================================================
    --  SERVERS
    -- ================================================================
    local serverList = {}
    local function fetchServers(pages)
        local list, cursor = {}, nil
        for _ = 1, pages or 3 do
            local url = string.format('https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=Asc&limit=100%s',
                game.PlaceId, cursor and ('&cursor=' .. cursor) or '')
            local ok, raw = pcall(function() return game:HttpGet(url) end)
            if not ok then return list, 'could not reach the server list' end
            local ok2, data = pcall(HttpService.JSONDecode, HttpService, raw)
            if not ok2 or type(data) ~= 'table' then return list, 'bad server list reply' end
            for _, sv in ipairs(data.data or {}) do list[#list + 1] = sv end
            cursor = data.nextPageCursor
            if not cursor then break end
        end
        return list
    end
    local function joinServer(sv)
        notify(string.format('Joining server with %d/%d players', sv.playing, sv.maxPlayers), 4)
        pcall(function() TeleportService:TeleportToPlaceInstance(game.PlaceId, sv.id, LocalPlayer) end)
    end
    local function findServers(join)
        task.spawn(function()
            notify('Looking for servers...', 3)
            local list, err = fetchServers(opt('BG_ServerPages', 3))
            serverList = Pure.smallServers(list, game.JobId, opt('BG_ServerMax', 5), 20)
            local names = {}
            for i, sv in ipairs(serverList) do
                names[i] = string.format('%d) %d/%d players%s', i, sv.playing, sv.maxPlayers,
                    tonumber(sv.ping) and string.format(', %dms', math.floor(sv.ping)) or '')
            end
            if Options.BG_ServerPick then
                Options.BG_ServerPick:SetValues(#names > 0 and names or { '(none found)' })
                Options.BG_ServerPick:SetValue(names[1] or '(none found)')
            end
            if #serverList == 0 then
                notify('No small server found' .. (err and (' (' .. err .. ')') or ''), 5)
            elseif join then
                joinServer(serverList[1])
            else
                notify(string.format('%d small servers, smallest has %d players', #serverList, serverList[1].playing), 5)
            end
        end)
    end

    -- ================================================================
    --  CAMERA FOV + ISLAND LABELS
    -- ================================================================
    local fovWas
    local function stepFov()
        local cam = workspace.CurrentCamera
        if not cam then return end
        if on('BG_Fov') then
            if fovWas == nil then fovWas = cam.FieldOfView end
            local want = opt('BG_FovValue', 90)
            if math.abs(cam.FieldOfView - want) > 0.5 then cam.FieldOfView = want end
        elseif fovWas ~= nil then
            cam.FieldOfView = fovWas
            fovWas = nil
        end
    end
    onCleanup(function() if fovWas and workspace.CurrentCamera then workspace.CurrentCamera.FieldOfView = fovWas end end)

    -- One label per island, from workspace.Islands islandPosition (same list the
    -- "where" text uses). Shows name + distance; far islands stay visible.
    local islandTags = {}
    local function clearIslandTags()
        for _, t in pairs(islandTags) do pcall(function() t.gui:Destroy(); t.anchor:Destroy() end) end
        islandTags = {}
    end
    onCleanup(clearIslandTags)
    local function stepIslands()
        if not on('BG_IslandEsp') then
            if next(islandTags) then clearIslandTags() end
            return
        end
        if not next(islandTags) then
            if #islands == 0 then pcall(loadIslands) end
            for _, isl in ipairs(islands) do
                local anchor = Instance.new('Part')
                anchor.Name, anchor.Anchored, anchor.CanCollide, anchor.CanQuery, anchor.CanTouch = 'YazuIsland', true, false, false, false
                anchor.Transparency, anchor.Size = 1, Vector3.new(1, 1, 1)
                anchor.Position = Vector3.new(isl.pos.x, isl.pos.y + isl.size.y / 2 + 20, isl.pos.z)
                anchor.Parent = workspace.CurrentCamera
                local gui = Instance.new('BillboardGui')
                gui.AlwaysOnTop, gui.LightInfluence, gui.MaxDistance = true, 0, 1e6
                gui.Size, gui.Adornee = UDim2.fromOffset(180, 30), anchor
                local lbl = Instance.new('TextLabel')
                lbl.BackgroundTransparency, lbl.Size = 1, UDim2.fromScale(1, 1)
                lbl.Font, lbl.TextSize, lbl.TextColor3, lbl.TextStrokeTransparency = Enum.Font.GothamBold, 13, Color3.fromRGB(120, 210, 255), 0.3
                lbl.Parent = gui
                gui.Parent = uiParent()
                islandTags[isl.name] = { gui = gui, anchor = anchor, lbl = lbl }
            end
        end
        local me = myPos()
        for name, t in pairs(islandTags) do
            t.lbl.Text = string.format('%s  %dm', name, math.floor((t.anchor.Position - me).Magnitude))
        end
    end

    -- ================================================================
    --  LOOP
    -- ================================================================
    local acc, accSlow, last = 0, 0, os.clock()
    connect(RunService.Heartbeat, function()
        local now = os.clock()
        local dt = now - last
        last = now
        acc, accSlow = acc + dt, accSlow + dt
        if acc < 0.15 then return end
        acc = 0
        pcall(stepEsp)
        pcall(stepBuso)
        pcall(stepStreamer)
        pcall(stepFov)
        if accSlow >= 0.5 then
            accSlow = 0
            pcall(stepBossAlerts)
            pcall(stepPanel)
            pcall(stepIslands)
        end
    end)
    -- the first scan only records what is already up, so joining doesn't spam alerts
    pcall(function()
        for ov, b in pairs(liveBosses()) do if b.hum.Health > 0 then seenBosses[ov] = b.name end end
    end)

    -- ================================================================
    --  UI
    -- ================================================================
    local EspG = Tab:AddLeftGroupbox('ESP')
    EspG:AddToggle('BG_BossEsp', { Text = 'Boss ESP', Default = false })
    EspG:AddToggle('BG_PlayerEsp', { Text = 'Player ESP', Default = false })
    EspG:AddToggle('BG_BountyEsp', { Text = 'Bounty Targets', Default = false })
    EspG:AddToggle('BG_PosterTargets', { Text = 'Include My Posters', Default = true })
    EspG:AddToggle('BG_FactionColor', { Text = 'Faction Colors', Default = true })
    EspG:AddToggle('BG_Highlight', { Text = 'Highlights', Default = true })
    EspG:AddSlider('BG_EspRange', { Text = 'Max Range', Default = 3000, Min = 100, Max = 20000, Rounding = 0 })
    EspG:AddSlider('BG_EspMinRange', { Text = 'Min Range', Default = 0, Min = 0, Max = 50, Rounding = 0, Tooltip = 'Hide players closer than this.' })
    EspG:AddToggle('BG_IslandEsp', { Text = 'Island Names', Default = false })

    local BossG = Tab:AddLeftGroupbox('Boss Tracker')
    BossG:AddToggle('BG_BossPanel', { Text = 'Boss List', Default = false })
    BossG:AddToggle('BG_BossAlert', { Text = 'Spawn Alerts', Default = false })
    BossG:AddToggle('BG_BossSound', { Text = 'Alert Sound', Default = true })
    BossG:AddButton({ Text = 'Who Is Up?', Func = function()
        local me, parts = myPos(), {}
        for _, b in pairs(liveBosses()) do
            local p = posOf(b.model)
            parts[#parts + 1] = string.format('%s (%s%s)', b.name, whereIs(p, b.model), p and string.format(', %dm', math.floor((p - me).Magnitude)) or '')
        end
        table.sort(parts)
        notify(#parts > 0 and table.concat(parts, '  |  ') or 'No bosses loaded right now', 8)
    end })
    if not BossFolder then BossG:AddLabel('!! Replication.Bosses not found: boss features idle', true) end

    local MeG = Tab:AddRightGroupbox(onGpoTab and 'Streamer' or 'Me')
    if not onGpoTab then -- gpo.lua already has Auto Buso in Utility
        MeG:AddToggle('BG_AutoBuso', { Text = 'Auto Buso Haki', Default = false })
        MeG:AddSlider('BG_BusoCooldown', { Text = 'Retry Every (s)', Default = 3, Min = 2, Max = 15, Rounding = 1 })
        if not HakiRemote then MeG:AddLabel('!! Events.Haki not found: auto Buso off', true) end
        MeG:AddDivider()
    end
    MeG:AddToggle('BG_Streamer', { Text = 'Streamer Mode', Default = false })
    MeG:AddToggle('BG_StreamerOnlyMe', { Text = 'Only My Tag', Default = false })
    MeG:AddToggle('BG_StreamerList', { Text = 'Hide Player List', Default = true })

    local PerfG = Tab:AddRightGroupbox('Performance')
    PerfG:AddButton({ Text = 'Low GFX', Func = lowGfx })
    PerfG:AddToggle('BG_Fov', { Text = 'FOV Changer', Default = false })
    PerfG:AddSlider('BG_FovValue', { Text = 'FOV', Default = 90, Min = 30, Max = 120, Rounding = 0 })
    PerfG:AddToggle('BG_FpsUnlock', { Text = 'FPS Unlock', Default = false, Callback = applyFpsCap })
    PerfG:AddSlider('BG_FpsCap', { Text = 'FPS Cap', Default = 240, Min = 30, Max = 1000, Rounding = 0,
        Callback = function() if on('BG_FpsUnlock') then applyFpsCap() end end })
    PerfG:AddToggle('BG_AntiAfk', { Text = 'Anti-AFK', Default = false, Callback = applyAntiAfk })

    local SrvG = Tab:AddRightGroupbox('Servers')
    SrvG:AddSlider('BG_ServerMax', { Text = 'Max Players', Default = 5, Min = 0, Max = 30, Rounding = 0 })
    SrvG:AddSlider('BG_ServerPages', { Text = 'Pages To Scan', Default = 3, Min = 1, Max = 10, Rounding = 0 })
    SrvG:AddButton({ Text = 'Join Smallest Server', Func = function() findServers(true) end })
    SrvG:AddButton({ Text = 'Find Small Servers', Func = function() findServers(false) end })
    SrvG:AddDropdown('BG_ServerPick', { Text = 'Small Servers', Values = { '(press Find)' }, Default = 1 })
    SrvG:AddButton({ Text = 'Join Selected', Func = function()
        local i = tonumber(tostring(Options.BG_ServerPick.Value or ''):match('^(%d+)%)'))
        if not i or not serverList[i] then notify('Press Find Small Servers first', 4) return end
        joinServer(serverList[i])
    end })
    SrvG:AddButton({ Text = 'Rejoin', Func = function()
        pcall(function() TeleportService:TeleportToPlaceInstance(game.PlaceId, game.JobId, LocalPlayer) end)
    end })

    -- A keybind on every main toggle (press to flip it). Obsidian/Linoria API.
    for _, id in ipairs({ 'BG_BossEsp', 'BG_PlayerEsp', 'BG_BountyEsp', 'BG_IslandEsp', 'BG_BossPanel', 'BG_BossAlert',
        'BG_AutoBuso', 'BG_Streamer', 'BG_Fov', 'BG_FpsUnlock' }) do
        local t = Toggles[id]
        if t and type(t.AddKeyPicker) == 'function' then
            pcall(function() t:AddKeyPicker(id .. 'Key', { Default = 'None', SyncToggleState = true, Mode = 'Toggle', Text = t.Text or id }) end)
        end
    end

    end -- return function

end)()

local GPO_PART_AUTO = (function()
    -- ================================================================
    --  Yazu | features/gpo_auto.lua   (Grand Piece Online, goes on the GPO tab)
    --  Loaded AFTER features/gpo.lua (it reuses Options.GPOWeapon / GPOMinHealth when present).
    --  Source of every path / remote below: universal dump, placeId 7465136166,
    --  gameId 648454481, placeVersion 1662, Potassium v2.7.0. Each runtime block says
    --  which dump script it comes from. Things the dump does not contain are listed in
    --  GATES (bottom of the tab) and do nothing. Nothing here has been run in the game.
    -- ================================================================

    -- >>> PURE  (no Roblox globals; tests/gpo_auto_test.py)
    local Pure = {}

    local function finite(n) return type(n) == 'number' and n == n and n > -1e9 and n < 1e9 end

    function Pure.validPos(p)
        return type(p) == 'table' and finite(p.x) and finite(p.y) and finite(p.z)
    end

    function Pure.dist(a, b)
        local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
        return math.sqrt(dx * dx + dy * dy + dz * dz)
    end

    -- lowercase, drop apostrophes (straight and curly), spaces, underscores, dots
    function Pure.norm(s)
        if type(s) ~= 'string' then return '' end
        s = s:lower():gsub("\226\128\152", ''):gsub("\226\128\153", ''):gsub("[%s_%.'`]", '')
        return s
    end

    -- patterns: array of strings; true when the normalised name contains any normalised pattern
    function Pure.matchesAny(name, patterns)
        local n = Pure.norm(name)
        if n == '' or type(patterns) ~= 'table' then return false end
        for _, p in ipairs(patterns) do
            local q = Pure.norm(p)
            if q ~= '' and n:find(q, 1, true) then return true end
        end
        return false
    end

    function Pure.splitList(text)
        local out = {}
        if type(text) ~= 'string' then return out end
        for piece in text:gmatch('[^,;\n]+') do
            local t = piece:match('^%s*(.-)%s*$')
            if t ~= '' then out[#out + 1] = t end
        end
        return out
    end

    -- "Enum.KeyCode.R" (the buttonKey attribute KeySetup writes) -> "R"
    function Pure.parseKeyAttr(attr)
        if type(attr) ~= 'string' then return nil end
        return attr:match('^Enum%.KeyCode%.(%w+)$')
    end

    function Pure.stepToward(cur, goal, speed, dt)
        local d = Pure.dist(cur, goal)
        local maxStep = speed * dt
        if d <= maxStep or d < 1e-6 then return { x = goal.x, y = goal.y, z = goal.z }, true end
        local k = maxStep / d
        return { x = cur.x + (goal.x - cur.x) * k, y = cur.y + (goal.y - cur.y) * k,
            z = cur.z + (goal.z - cur.z) * k }, false
    end

    function Pure.hoverPoint(target, height)
        return { x = target.x, y = target.y + height, z = target.z }
    end

    -- circle in the horizontal plane around target, y up, angle in radians
    function Pure.orbitPoint(target, radius, angle, height)
        return { x = target.x + math.cos(angle) * radius, y = target.y + height, z = target.z + math.sin(angle) * radius }
    end

    -- unit vector in the XZ plane (look = {x=, z=}); falls back to +Z when degenerate
    function Pure.horizontalUnit(look)
        local x, z = look and look.x or 0, look and look.z or 1
        local len = math.sqrt(x * x + z * z)
        if len < 1e-4 then return { x = 0, z = 1 } end
        return { x = x / len, z = z / len }
    end

    -- Roblox right vector for a look vector with y up is (-lz, 0, lx)
    function Pure.attachPoint(target, look, side, dist, hip)
        local u = Pure.horizontalUnit(look)
        local dx, dz = 0, 0
        if side == 'Front' then dx, dz = u.x, u.z
        elseif side == 'Left' then dx, dz = u.z, -u.x
        elseif side == 'Right' then dx, dz = -u.z, u.x
        else dx, dz = -u.x, -u.z end -- 'Behind' (default)
        return { x = target.x + dx * dist, y = target.y + hip, z = target.z + dz * dist }
    end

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

    -- first skill in order whose ready-time has passed (readyAt[name] = os.clock value)
    function Pure.nextReady(order, readyAt, now)
        for _, name in ipairs(order) do
            if (readyAt[name] or 0) <= now then return name end
        end
        return nil
    end

    function Pure.rejoinDue(startedAt, now, hours)
        if type(hours) ~= 'number' or hours <= 0 then return false end
        return now - startedAt >= hours * 3600
    end

    function Pure.counterText(label, n)
        return string.format('%s: %d', label or 'Loops', math.floor(n or 0))
    end

    function Pure.pct(h, maxH)
        if not finite(h) or not finite(maxH) or maxH <= 0 then return nil end
        return math.floor(math.max(0, math.min(1, h / maxH)) * 100 + 0.5)
    end

    function Pure.nextIndex(i, n)
        if n < 1 then return 0 end
        return (i % n) + 1
    end

    -- arrive above a compass point
    function Pure.arrivalPoint(p, lift) return { x = p.x, y = p.y + lift, z = p.z } end
    -- <<< PURE

    return function(State, Tabs, Services, Library)
        local Players = Services.Players
        local RunService = Services.RunService
        local ReplicatedStorage = Services.ReplicatedStorage
        local UserInputService = Services.UserInputService
        local LocalPlayer = Services.LocalPlayer
        local VirtualInputManager = game:GetService('VirtualInputManager')
        local TeleportService = game:GetService('TeleportService')
        local Options, Toggles = getgenv().Options, getgenv().Toggles

        if not Tabs.GPO then return end

        -- ============================================================
        --  CONFIG: every build-dependent value, with where it came from.
        --  kind: runtime path / attribute / remote name (not a memory address).
        -- ============================================================
        local CFG = {
            BUILD = { placeId = 7465136166, gameId = 648454481, placeVersion = 1662 },
            -- ReplicatedStorage.Replication.Bosses: ObjectValue.Value = boss Humanoid (gpo_plus.lua L177, dump tree).
            BOSS_FOLDER = { 'Replication', 'Bosses' },
            -- Boss MODEL names are UNCONFIRMED: the dump had no boss spawned. Defaults are substring
            -- patterns (case, apostrophes, spaces ignored). "Jozu" has no dump hits; "Juzo" appears
            -- in the dump as a Bounty Poster tool name, so both are tried.
            BAAL_PATTERNS = { "Ba'al", 'Baal' },
            JOZU_PATTERNS = { 'Jozu', 'Juzo', 'Diamondback' },
            -- Factory quests "Help Warren" / "Help Admiral Jackson": TargetNPC "Scientist" / "Law"
            -- (Scripts.Handles.QuestHandle L597-L608, QuestTracker L735-L765).
            FACTORY_PATTERNS = { 'Scientist', 'Law' },
            -- workspace.BountyCharacters: hunted characters (gpo_plus.lua L183). Boss names UNCONFIRMED.
            BOUNTY_BOSS_DEFAULT = 'Ghost Princess, Ryuma',
            -- Cyborg skills: names, cooldowns and charge keys from SkillCallbacks.FistStyles.Cyborg
            -- and Modules.Skills (live Skills.GetM(name).cd is preferred when the module requires).
            -- fallbackKey is the Enum.KeyCode the callback passes to ChargeSkill, used only when the
            -- Keys GUI has no button for the skill.
            SKILLS = {
                ['Machine Gun Blows'] = { cd = 20, hold = 0.06, method = 'MachineGunBlows' },
                ['Laser Pulsar'] = { cd = 14, hold = 1.2, fallbackKey = 'R', method = 'LaserPulsar' },
                ['Missle Shower'] = { cd = 19, hold = 1.2, fallbackKey = 'X', method = 'MissleShower' },
                ['Self Repair'] = { cd = 25, hold = 1.5, fallbackKey = 'Z', method = 'SelfRepair' },
            },
            STYLE = 'Cyborg', -- key in SkillCallbacks.Skills (module name under ReplicatedStorage.SkillCallbacks.FistStyles)
            SKILL_ORDER = { 'Machine Gun Blows', 'Laser Pulsar', 'Missle Shower', 'Self Repair' },
            -- PlayerGui.Keys.Frame.<skill>:GetAttribute('buttonKey') = "Enum.KeyCode.X" (ClientMain.KeySetup L274)
            KEYS_GUI = 'Keys',
            -- Events.FruitStorage:InvokeServer(true) with a Tool that has a "FruitEater" child (Guis.Core.StoreFruit L51-L90)
            FRUIT_REMOTE = 'FruitStorage',
            FRUIT_MARKER = 'FruitEater',
            -- ReplicatedStorage.CompassGuider Vector3Values (tree dump, 20 entries incl. Traveling Merchant, Colosseum of Arc)
            COMPASS = 'CompassGuider',
            MERCHANT_COMPASS = 'Traveling Merchant',
            MERCHANT_REMOTE = 'TravelingMerchentRemote', -- game's own spelling; InvokeServer('OpenShop')
            -- own queue_on_teleport reload: same repo the hub's main.lua loads from
            HUB_URL = 'https://raw.githubusercontent.com/yahzuu/Yazu/main/main.lua',
        }

        local status = 'idle'
        local conns = {}
        local created = {} -- toggle ids this file made (for keybinds)

        local function notify(msg) pcall(function() Library:Notify('[GPO+] ' .. msg, 4) end) end
        local function setStatus(s) status = s end
        local function toPos(v) return { x = v.X, y = v.Y, z = v.Z } end
        local function toV3(p) return Vector3.new(p.x, p.y, p.z) end

        -- ============================================================
        --  character / world helpers
        -- ============================================================
        local function character() return LocalPlayer.Character end
        local function root()
            local c = character()
            return c and c:FindFirstChild('HumanoidRootPart')
        end
        local function humanoid()
            local c = character()
            return c and c:FindFirstChildOfClass('Humanoid')
        end
        local function rootOf(m) return m and (m:FindFirstChild('HumanoidRootPart') or m.PrimaryPart) end
        local function npcFolder() return workspace:FindFirstChild('NPCs') end

        local function placeAt(pos, lookAt)
            local hrp = root()
            if not hrp or not Pure.validPos(pos) then return false end
            local p = toV3(pos)
            hrp.CFrame = (lookAt and Pure.validPos(lookAt)) and CFrame.lookAt(p, toV3(lookAt)) or CFrame.new(p)
            hrp.AssemblyLinearVelocity = Vector3.zero
            hrp.AssemblyAngularVelocity = Vector3.zero
            return true
        end

        local function glideTo(goal, alive, speed, timeout)
            local t0 = os.clock()
            while alive() do
                local hrp = root()
                if not hrp then return false end
                local dt = RunService.Heartbeat:Wait()
                local nextPos, arrived = GPOSafe.step(toPos(hrp.Position), goal, speed, dt)
                if not placeAt(nextPos, { x = goal.x, y = nextPos.y, z = goal.z }) then return false end
                if arrived then return true end
                if timeout and os.clock() - t0 > timeout then return false end
            end
            return false
        end

        local function pauseReason()
            local hum = humanoid()
            if not hum or hum.Health <= 0 then return 'dead / no character' end
            local minHp = Options.GPOMinHealth and Options.GPOMinHealth.Value or 0
            if hum.MaxHealth > 0 and hum.Health / hum.MaxHealth * 100 < minHp then return 'health below limit' end
            return nil
        end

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

        local function click() GPOInput.click() end

        local function aimAt(p)
            local cam = workspace.CurrentCamera
            if not cam or not Pure.validPos(p) then return end
            local v = toV3(p)
            cam.CFrame = CFrame.lookAt(cam.CFrame.Position, v)
            local sp, onScreen = cam:WorldToViewportPoint(v)
            if onScreen then GPOInput.warp(sp.X, sp.Y) end
        end

        local function pressKey(name, hold) return GPOInput.key(name, hold) end

        -- ============================================================
        --  bosses and mobs
        -- ============================================================
        local function bossFolder()
            local node = ReplicatedStorage
            for _, n in ipairs(CFG.BOSS_FOLDER) do
                node = node and node:FindFirstChild(n)
            end
            return node
        end

        -- same filter as gpo_plus.lua liveBosses (BossHPs L1135 in the game)
        local function liveBosses()
            local out, npcs = {}, npcFolder()
            local folder = bossFolder()
            for _, ov in ipairs(folder and folder:GetChildren() or {}) do
                local hum = ov:IsA('ObjectValue') and ov.Value
                local model = hum and hum.Parent
                if hum and model and model.Parent == npcs and hum:GetAttribute('notNPC') == nil
                    and model:GetAttribute('BossHPInactive') ~= true and hum.Health > 0 then
                    local r = rootOf(model)
                    if r then out[#out + 1] = { model = model, hum = hum, name = model.Name, pos = toPos(r.Position) } end
                end
            end
            return out
        end

        local function liveMobs(patterns)
            local out, folder = {}, npcFolder()
            if not folder then return out end
            for _, d in ipairs(folder:GetDescendants()) do
                if d:IsA('Humanoid') and d.Health > 0 then
                    local model = d.Parent
                    local r = model and rootOf(model)
                    if r and (not patterns or Pure.matchesAny(model.Name, patterns)) then
                        out[#out + 1] = { model = model, hum = d, name = model.Name, pos = toPos(r.Position) }
                    end
                end
            end
            return out
        end

        local function nearestOf(list)
            local hrp = root()
            if not hrp then return nil end
            return (Pure.nearest(list, toPos(hrp.Position)))
        end

        -- ============================================================
        --  loop counter (on-screen)
        -- ============================================================
        local counter = { n = 0, label = 'Loops', gui = nil, text = nil }
        local function counterParent()
            if type(gethui) == 'function' then
                local ok, h = pcall(gethui)
                if ok and h then return h end
            end
            return game:GetService('CoreGui')
        end
        local function refreshCounter()
            if counter.text then counter.text.Text = Pure.counterText(counter.label, counter.n) end
        end
        local function showCounter(on)
            if on and not counter.gui then
                local gui = Instance.new('ScreenGui')
                gui.Name = 'GALoopCounter'
                gui.ResetOnSpawn = false
                local t = Instance.new('TextLabel')
                t.Size = UDim2.new(0, 190, 0, 30)
                t.Position = UDim2.new(0.5, -95, 0, 8)
                t.BackgroundColor3 = Color3.fromRGB(25, 20, 35)
                t.BackgroundTransparency = 0.25
                t.TextColor3 = Color3.fromRGB(255, 160, 220)
                t.Font = Enum.Font.GothamBold
                t.TextSize = 16
                t.Parent = gui
                gui.Parent = counterParent()
                counter.gui, counter.text = gui, t
                refreshCounter()
            elseif not on and counter.gui then
                pcall(function() counter.gui:Destroy() end)
                counter.gui, counter.text = nil, nil
            end
        end
        local function bump(label)
            counter.n = counter.n + 1
            counter.label = label or counter.label
            refreshCounter()
        end

        -- ============================================================
        --  skills (Cyborg): presses the game's own bound key, so cooldown / stamina checks stay the game's
        -- ============================================================
        local SkillsModule
        pcall(function() SkillsModule = require(ReplicatedStorage.Modules.Skills) end)

        local function skillCooldown(name)
            local ok, m = pcall(function() return SkillsModule and SkillsModule.GetM(name) end)
            if ok and type(m) == 'table' and type(m.cd) == 'number' then return m.cd end
            return CFG.SKILLS[name] and CFG.SKILLS[name].cd or 15
        end

        local function skillKey(name)
            local gui = LocalPlayer:FindFirstChild('PlayerGui')
            gui = gui and gui:FindFirstChild(CFG.KEYS_GUI)
            local frame = gui and gui:FindFirstChild('Frame')
            local btn = frame and frame:FindFirstChild(name)
            local key = btn and Pure.parseKeyAttr(btn:GetAttribute('buttonKey'))
            return key or (CFG.SKILLS[name] and CFG.SKILLS[name].fallbackKey)
        end

        local readyAt = {}
        local function chosenSkills()
            local out = {}
            for _, n in ipairs(CFG.SKILL_ORDER) do
                if Options.GASkillPick and Options.GASkillPick.Value and Options.GASkillPick.Value[n] then out[#out + 1] = n end
            end
            return out
        end

        -- returns true when a key was pressed
        local function castNextSkill(targetPos)
            if type(GG.canuse) == 'boolean' and GG.canuse == false then return false end
            local order = chosenSkills()
            local now = os.clock()
            local name = Pure.nextReady(order, readyAt, now)
            if not name then return false end
            if type(GG.StamCheck) == 'function' then
                local ok, enough = pcall(GG.StamCheck, name)
                if ok and enough == false then return false end
            end
            if targetPos then aimAt(targetPos) end
            -- Direct path (no input needed): Backpack.SkillCallbacks.Skills.Cyborg is the live callbacks object the game
            -- builds for your style; Cyborg.lua defines :LaserPulsar / :MissleShower / ... on it. Charge skills end when
            -- Input:Fire(Key) runs (the game fires it on key release), so we fire it after the hold time.
            local SC = GPOInput.backpackModule('SkillCallbacks')
            local inst = SC and SC.Skills and SC.Skills[CFG.STYLE]
            local def = CFG.SKILLS[name]
            if inst and def.method and type(inst[def.method]) == 'function' then
                readyAt[name] = now + skillCooldown(name) + 0.5
                task.spawn(function() pcall(inst[def.method], inst, nil) end)
                if def.fallbackKey and type(inst.FireInput) == 'function' then
                    task.delay(def.hold, function() pcall(inst.FireInput, inst, Enum.KeyCode[def.fallbackKey]) end)
                end
                return true
            end
            local key = skillKey(name)
            if not key or not GPOInput.active() then
                readyAt[name] = now + 5 -- no callbacks object and no usable key; retry later
                return false
            end
            readyAt[name] = now + skillCooldown(name) + 0.5
            pressKey(key, def.hold)
            return true
        end

        -- ============================================================
        --  generic fight (hover / orbit / attach), shared by every farm
        -- ============================================================
        local function fightModel(target, alive, o)
            local fighting = true
            local function on() return fighting and alive() end
            local function tpos()
                local r = rootOf(target.model)
                return r and toPos(r.Position)
            end
            if o.m1 then
                task.spawn(function()
                    while on() do
                        local tp = tpos()
                        local hrp = root()
                        if tp and hrp and equipWeapon() and Pure.dist(tp, toPos(hrp.Position)) <= o.m1Range then
                            if o.aim then aimAt(tp) end
                            click()
                        end
                        task.wait(0.22 + math.random() * 0.1)
                    end
                end)
            end
            if o.skills then
                task.spawn(function()
                    while on() do
                        local tp = tpos()
                        if tp and equipWeapon() then castNextSkill(tp) end
                        task.wait(0.25)
                    end
                end)
            end
            local angle = 0
            local killed = false
            while alive() do
                if not target.model.Parent or target.hum.Health <= 0 then killed = true break end
                local reason = pauseReason()
                if reason then setStatus('paused: ' .. reason) task.wait(0.5) break end
                local hrp, tr = root(), rootOf(target.model)
                if not hrp or not tr then break end
                local dt = RunService.Heartbeat:Wait()
                local tp = toPos(tr.Position)
                local goal
                if o.mode == 'orbit' then
                    angle = angle + o.orbitSpeed * dt
                    goal = Pure.orbitPoint(tp, o.radius, angle, o.height)
                elseif o.mode == 'attach' then
                    goal = Pure.attachPoint(tp, { x = tr.CFrame.LookVector.X, z = tr.CFrame.LookVector.Z }, o.side, o.distance, o.hip)
                else
                    goal = Pure.hoverPoint(tp, o.height)
                end
                local nextPos = GPOSafe.step(toPos(hrp.Position), goal, o.speed, dt)
                placeAt(nextPos, { x = tp.x, y = nextPos.y, z = tp.z })
                local pct = Pure.pct(target.hum.Health, target.hum.MaxHealth)
                setStatus((o.label or 'fighting ') .. target.name .. (pct and (' ' .. pct .. '%') or ''))
            end
            fighting = false
            return killed
        end

        local function fightOptions(extra)
            local o = {
                speed = Options.GASpeed.Value,
                height = Options.GAHoverHeight.Value,
                radius = Options.GAOrbitRadius.Value,
                orbitSpeed = Options.GAOrbitSpeed.Value,
                mode = 'hover',
                m1 = Options.GAAttack.Value == 'M1' or Options.GAAttack.Value == 'M1 + Skills',
                skills = Options.GAAttack.Value == 'Skills' or Options.GAAttack.Value == 'M1 + Skills',
                m1Range = 14,
                aim = true,
            }
            for k, v in pairs(extra or {}) do o[k] = v end
            return o
        end

        -- ============================================================
        --  UI
        -- ============================================================
        local Tab = Tabs.GPO
        local Boss = Tab:AddLeftGroupbox('Bosses')
        local Farm = Tab:AddLeftGroupbox('Farms')
        local Skill = Tab:AddLeftGroupbox('Auto Skills')
        local Travel = Tab:AddRightGroupbox('Travel')
        local Move = Tab:AddRightGroupbox('Movement')
        local Cfg = Tab:AddRightGroupbox('Farm Settings')
        local Gates = Tab:AddRightGroupbox('Missing data')

        local function T(group, id, text, default)
            local t = group:AddToggle(id, { Text = text, Default = default or false })
            created[#created + 1] = id
            return t
        end

        -- settings first (read by the farms)
        Cfg:AddToggle('GASafeMove', { Text = 'Safe movement (stay under the alert limits)', Default = true,
            Tooltip = 'Caps vertical speed and height above floor and never steps into terrain. Observed trigger points: 17 studs/s up, 16.7 above floor.' })
        Cfg:AddSlider('GAMaxSpeed', { Text = 'Max move speed (studs/s)', Default = 44, Min = 20, Max = 120, Rounding = 0,
            Tooltip = 'Observed alert: TP Check 80 / 70 against a threshold of 48.' })
        Cfg:AddToggle('GAFlySafe', { Text = 'Apply the limits to Fly too', Default = false })
        Cfg:AddSlider('GAMaxVy', { Text = 'Max vertical speed', Default = 14, Min = 5, Max = 17, Rounding = 0 })
        Cfg:AddSlider('GAMaxHeight', { Text = 'Max height above floor', Default = 12, Min = 3, Max = 16, Rounding = 0 })
        Cfg:AddToggle('GAMoveCursor', { Text = 'Move cursor to target (can lock the mouse)', Default = false,
            Callback = function(v) GPOInput.cursorWarp = v end })
        Cfg:AddLabel('Panic key'):AddKeyPicker('GAPanicKey', { Default = 'RightControl', NoUI = true, Mode = 'Hold', Text = 'Panic key' })
        Cfg:AddDropdown('GAAttack', { Text = 'Attack mode', Values = { 'M1', 'Skills', 'M1 + Skills' }, Default = 3 })
        Cfg:AddSlider('GASpeed', { Text = 'Move speed', Default = 80, Min = 20, Max = 160, Rounding = 0 })
        Cfg:AddSlider('GAHoverHeight', { Text = 'Hover height', Default = 10, Min = 2, Max = 60, Rounding = 0,
            Tooltip = 'M1 only reaches about 14 studs; use Skills above that.' })
        Cfg:AddSlider('GAOrbitRadius', { Text = 'Orbit radius', Default = 14, Min = 4, Max = 60, Rounding = 0 })
        Cfg:AddSlider('GAOrbitSpeed', { Text = 'Orbit speed (rad/s)', Default = 1.2, Min = 0.2, Max = 6, Rounding = 1 })
        Cfg:AddToggle('GALoopCounter', { Text = 'Loop counter box', Default = true, Callback = function(v) showCounter(v) end })
        Cfg:AddButton({ Text = 'Reset counter', Func = function() counter.n = 0 refreshCounter() end })
        local statusLabel = Cfg:AddLabel('Status: idle', true)

        -- Auto skills
        Skill:AddDropdown('GASkillPick', { Text = 'Cyborg skills', Values = CFG.SKILL_ORDER, Multi = true,
            Default = { ['Laser Pulsar'] = true, ['Missle Shower'] = true } })
        T(Skill, 'GAAutoSkills', 'Auto Skills (loop)')
        Skill:AddToggle('GASkillAim', { Text = 'Aim camera at nearest target', Default = true })
        Skill:AddSlider('GASkillRange', { Text = 'Target range', Default = 120, Min = 20, Max = 400, Rounding = 0 })

        -- Bosses
        local bossNames = { '(press Scan)' }
        Boss:AddDropdown('GABossPick', { Text = 'Boss (Boss Loop)', Values = bossNames, Default = 1, AllowNull = true })
        Boss:AddButton({ Text = 'Scan live bosses', Func = function()
            local seen, names = {}, {}
            for _, b in ipairs(liveBosses()) do
                if not seen[b.name] then seen[b.name] = true names[#names + 1] = b.name end
            end
            table.sort(names)
            if #names == 0 then names = { '(none loaded)' } end
            Options.GABossPick:SetValues(names)
            notify(#names .. ' boss name(s): ' .. table.concat(names, ', '))
        end })
        T(Boss, 'GAAutoBaal', "Auto Ba'al family (hover)")
        Boss:AddDropdown('GABaalMode', { Text = "Ba'al movement", Values = { 'Hover above', 'Air Orbit' }, Default = 1 })
        Boss:AddInput('GABaalNames', { Text = "Ba'al name patterns", Default = table.concat(CFG.BAAL_PATTERNS, ', '),
            Placeholder = "Ba'al, Baal", Tooltip = 'Substring match on the boss model name. Unconfirmed names: Scan first.' })
        T(Boss, 'GAAutoJozu', 'Auto Jozu')
        Boss:AddInput('GAJozuNames', { Text = 'Jozu name patterns', Default = table.concat(CFG.JOZU_PATTERNS, ', '), Placeholder = 'Jozu, Juzo, Diamondback' })
        T(Boss, 'GABossLoop', 'Boss Loop (picked boss)')
        Boss:AddInput('GAWaitSpot', { Text = 'Wait spot x,y,z', Default = '', Placeholder = '12,34,56' })
        Boss:AddButton({ Text = 'Save my position as wait spot', Func = function()
            local hrp = root()
            if hrp then Options.GAWaitSpot:SetValue(string.format('%.1f,%.1f,%.1f', hrp.Position.X, hrp.Position.Y, hrp.Position.Z)) end
        end })
        T(Boss, 'GARotation', 'Rotation Boss Farm')
        Boss:AddInput('GARotationList', { Text = 'Rotation patterns', Default = "Ba'al, Juzo, Ryuma, Ghost Princess",
            Placeholder = 'comma separated', Tooltip = 'Tries each pattern in order; the first live boss that matches is fought.' })

        -- Farms
        T(Farm, 'GAFactory', 'Factory Autofarm (Scientist / Law)')
        T(Farm, 'GABounty', 'Auto Bounty')
        Farm:AddInput('GABountyBosses', { Text = 'Bounty boss names', Default = CFG.BOUNTY_BOSS_DEFAULT, Placeholder = 'comma separated' })
        T(Farm, 'GAMerchant', 'Auto Hunt Merchant')
        Farm:AddToggle('GAMerchantShop', { Text = 'Open shop on arrival', Default = false })
        T(Farm, 'GAStoreFruit', 'Auto Store Fruits')
        local mobNames = { '(press Refresh)' }
        Farm:AddDropdown('GAMobPick', { Text = 'Auto Mob NPC', Values = mobNames, Default = 1, AllowNull = true })
        Farm:AddButton({ Text = 'Refresh NPC list', Func = function()
            local seen, names = {}, {}
            for _, m in ipairs(liveMobs(nil)) do
                if not seen[m.name] then seen[m.name] = true names[#names + 1] = m.name end
            end
            table.sort(names)
            if #names == 0 then names = { '(none loaded)' } end
            Options.GAMobPick:SetValues(names)
        end })
        T(Farm, 'GAAutoMob', 'Auto Mob (chase + attach)')
        Farm:AddDropdown('GAAttachSide', { Text = 'Attach side', Values = { 'Behind', 'Front', 'Left', 'Right' }, Default = 1 })
        Farm:AddSlider('GAAttachDist', { Text = 'Distance', Default = 4, Min = 1, Max = 20, Rounding = 0 })
        Farm:AddSlider('GAAttachHip', { Text = 'Hip height', Default = 0, Min = -3, Max = 15, Rounding = 0 })
        Farm:AddSlider('GAChaseSpeed', { Text = 'Chase speed', Default = 70, Min = 20, Max = 200, Rounding = 0 })
        T(Farm, 'GAKillAuraMob', 'Kill Aura Mob')
        Farm:AddSlider('GAAuraRange', { Text = 'Aura range', Default = 25, Min = 5, Max = 120, Rounding = 0 })
        Farm:AddToggle('GATpBehind', { Text = 'TP Behind target', Default = false })
        Farm:AddSlider('GABehindDist', { Text = 'Behind distance', Default = 4, Min = 1, Max = 15, Rounding = 0 })
        Farm:AddSlider('GARetreatDist', { Text = 'Retreat distance', Default = 12, Min = 4, Max = 40, Rounding = 0 })
        Farm:AddButton({ Text = 'Print my level route', Func = function()
            local ok, mod = pcall(function()
                local node = ReplicatedStorage
                for _, n in ipairs({ 'Modules', 'Client', 'UIController', 'Guis', 'Core', 'QuestTracker', 'Recommended' }) do
                    node = node:WaitForChild(n, 5)
                end
                return require(node)
            end)
            local sf = ReplicatedStorage:FindFirstChild('Stats' .. LocalPlayer.Name)
            local lv = sf and sf:FindFirstChild('Stats') and sf.Stats:FindFirstChild('Level')
            if not ok or type(mod) ~= 'table' or not mod.Routes or not lv then return notify('Route table or Level not found.') end
            local sea = ReplicatedStorage:FindFirstChild('2ndSea') == nil and 'FirstSea' or 'SecondSea'
            for _, e in ipairs(mod.Routes[sea] or {}) do
                if type(e) == 'table' and type(e.LevelRequirement) == 'number' and lv.Value >= e.LevelRequirement
                    and (e.UntilLevel == nil or lv.Value < e.UntilLevel) then
                    print(string.format('[GPO+] %s | %s -> %s | lvl %d..%s', sea, tostring(e.QuestName), tostring(e.MobName),
                        e.LevelRequirement, tostring(e.UntilLevel)))
                end
            end
        end })

        -- Travel
        local compassNames = {}
        do
            local f = ReplicatedStorage:FindFirstChild(CFG.COMPASS)
            for _, v in ipairs(f and f:GetChildren() or {}) do
                if v:IsA('Vector3Value') and v.Name ~= CFG.MERCHANT_COMPASS then compassNames[#compassNames + 1] = v.Name end
            end
            table.sort(compassNames)
        end
        Travel:AddDropdown('GAIsland', { Text = 'Island', Values = compassNames, Default = nil, AllowNull = true })
        Travel:AddSlider('GAIslandLift', { Text = 'Arrive height above point', Default = 8, Min = 2, Max = 16, Rounding = 0 })
        Travel:AddSlider('GAIslandSpeed', { Text = 'Travel speed', Default = 120, Min = 20, Max = 300, Rounding = 0 })
        local travelGen = 0
        Travel:AddButton({ Text = 'Travel to island', Func = function()
            local f = ReplicatedStorage:FindFirstChild(CFG.COMPASS)
            local v = f and Options.GAIsland.Value and f:FindFirstChild(Options.GAIsland.Value)
            if not v then return notify('Pick an island first.') end
            travelGen = travelGen + 1
            local mine = travelGen
            task.spawn(function()
                setStatus('travelling to ' .. v.Name)
                local ok = glideTo(Pure.arrivalPoint(toPos(v.Value), Options.GAIslandLift.Value),
                    function() return travelGen == mine end, Options.GAIslandSpeed.Value, 300)
                setStatus(ok and ('arrived at ' .. v.Name) or 'travel stopped')
            end)
        end })
        Travel:AddButton({ Text = 'Cancel travel', Func = function() travelGen = travelGen + 1 setStatus('travel cancelled') end })
        T(Travel, 'GARejoin', 'Rejoin after timer')
        Travel:AddSlider('GARejoinHours', { Text = 'Hours (1 = one hour)', Default = 1, Min = 1, Max = 12, Rounding = 0 })
        Travel:AddToggle('GARejoinReload', { Text = 'Reload hub after rejoin', Default = true })

        -- Missing data (visible gates)
        for _, text in ipairs({
            "Auto Kraken (Shocker mode): no Kraken boss, shock remote or Shocker data in the dump. Needs a remote-spy log while you do it.",
            'Auto Candy / Auto Buy / Buy All: only Inventory.Halloween26Candy exists in the dump. No collect or shop remote.',
            'Kill Aura (gun) with Shot Delay / Auto Reload / Prediction: Events.GunManager argument layout is not in the dump.',
            'Sea Events: Mega Farm, BuyBaleia, Shark: zero hits in the dump.',
            'Stack Mega ACC Anchor / ACC Kill: needs the sea-event remotes above plus ship control.',
            'Boat speed / movement: ship physics are server-side (ShipEvents, shipSit); no client value to adjust.',
            'No Stun Dash: Dash only checks _G.check.inspect; covered by Anti-Stun below, not separately.',
        }) do Gates:AddLabel(text, true) end

        -- Movement
        T(Move, 'GAAntiStun', 'Anti-Stun')
        T(Move, 'GAInfJump', 'Infinite Jump')
        T(Move, 'GAFakeGeppo', 'Fake Geppo (air dash on jump)')
        Move:AddSlider('GAGeppoPower', { Text = 'Geppo power', Default = 60, Min = 20, Max = 150, Rounding = 0 })
        T(Move, 'GASpeedHack', 'Speed Hack')
        Move:AddSlider('GASpeedBoost', { Text = 'Speed Boost', Default = 30, Min = 15, Max = 100, Rounding = 0 })
        T(Move, 'GAFly', 'Fly')
        Move:AddSlider('GAFlySpeed', { Text = 'Fly speed', Default = 70, Min = 10, Max = 250, Rounding = 0 })
        T(Move, 'GAJesus', 'Jesus Mode (walk on water)')

        -- ============================================================
        --  job runner
        -- ============================================================
        local jobs = {}
        -- movement-owning farms: only one at a time (also switches off gpo.lua's own farms)
        local EXCLUSIVE = { 'GAAutoBaal', 'GAAutoJozu', 'GABossLoop', 'GARotation', 'GAFactory', 'GABounty',
            'GAMerchant', 'GAAutoMob', 'GAKillAuraMob', 'GPOAutoLevel', 'GPOTargetFarm' }

        local function job(id, body, exclusive)
            jobs[id] = 0
            Toggles[id]:OnChanged(function()
                jobs[id] = jobs[id] + 1
                local mine = jobs[id]
                if Toggles[id].Value then
                    if exclusive then
                        for _, other in ipairs(EXCLUSIVE) do
                            if other ~= id and Toggles[other] and Toggles[other].Value then Toggles[other]:SetValue(false) end
                        end
                    end
                    task.spawn(function()
                        body(function() return jobs[id] == mine and Toggles[id].Value end)
                        if jobs[id] == mine then setStatus('idle') end
                    end)
                end
            end)
        end

        local function waitSpot()
            local x, y, z = tostring(Options.GAWaitSpot.Value or ''):match('^%s*(-?[%d%.]+)%s*,%s*(-?[%d%.]+)%s*,%s*(-?[%d%.]+)%s*$')
            x, y, z = tonumber(x), tonumber(y), tonumber(z)
            if x and y and z then return { x = x, y = y, z = z } end
            return nil
        end

        -- ---------- bosses ----------
        local function bossLoop(alive, getPatterns, label, mode)
            while alive() do
                local reason = pauseReason()
                if reason then setStatus('paused: ' .. reason) task.wait(1)
                else
                    local patterns = getPatterns()
                    local matches = {}
                    for _, b in ipairs(liveBosses()) do
                        if Pure.matchesAny(b.name, patterns) then matches[#matches + 1] = b end
                    end
                    local target = nearestOf(matches)
                    if target then
                        local o = fightOptions({ mode = mode and mode() or 'hover', label = label .. ': ' })
                        if fightModel(target, alive, o) then bump(label) end
                    else
                        local spot = waitSpot()
                        if spot and Toggles.GABossLoop.Value then
                            setStatus('waiting at spot for ' .. label)
                            glideTo(spot, alive, Options.GASpeed.Value, 60)
                        else
                            setStatus('no live ' .. label .. ' (names unconfirmed: Scan live bosses)')
                        end
                        task.wait(1.5)
                    end
                end
            end
        end

        job('GAAutoBaal', function(alive)
            bossLoop(alive, function() return Pure.splitList(Options.GABaalNames.Value) end, "Ba'al",
                function() return Options.GABaalMode.Value == 'Air Orbit' and 'orbit' or 'hover' end)
        end, true)
        job('GAAutoJozu', function(alive)
            bossLoop(alive, function() return Pure.splitList(Options.GAJozuNames.Value) end, 'Jozu')
        end, true)
        job('GABossLoop', function(alive)
            bossLoop(alive, function()
                local v = Options.GABossPick.Value
                return (v and v:sub(1, 1) ~= '(') and { v } or {}
            end, 'Boss Loop')
        end, true)
        job('GARotation', function(alive)
            local idx = 0
            while alive() do
                local list = Pure.splitList(Options.GARotationList.Value)
                if #list == 0 then setStatus('rotation list is empty') task.wait(1)
                else
                    idx = Pure.nextIndex(idx, #list)
                    local target
                    for step = 0, #list - 1 do
                        local pat = list[((idx - 1 + step) % #list) + 1]
                        local matches = {}
                        for _, b in ipairs(liveBosses()) do
                            if Pure.matchesAny(b.name, { pat }) then matches[#matches + 1] = b end
                        end
                        target = nearestOf(matches)
                        if target then idx = ((idx - 1 + step) % #list) + 1 break end
                    end
                    if target then
                        if fightModel(target, alive, fightOptions({ label = 'Rotation: ' })) then bump('Rotation') end
                    else
                        setStatus('rotation: none of the listed bosses is live')
                        task.wait(2)
                    end
                end
            end
        end, true)

        -- ---------- factory ----------
        job('GAFactory', function(alive)
            while alive() do
                local reason = pauseReason()
                if reason then setStatus('paused: ' .. reason) task.wait(1)
                else
                    local target = nearestOf(liveMobs(CFG.FACTORY_PATTERNS))
                    if target then
                        -- melee farm: beside the target, M1 only
                        local o = fightOptions({ mode = 'attach', side = 'Behind', distance = 3, hip = 1, m1 = true, skills = false,
                            m1Range = 10, label = 'Factory: ' })
                        if fightModel(target, alive, o) then bump('Factory') end
                    else
                        setStatus('no Scientist / Law loaded (enter the Factory when it opens)')
                        task.wait(2)
                    end
                end
            end
        end, true)

        -- ---------- bounty ----------
        job('GABounty', function(alive)
            while alive() do
                local reason = pauseReason()
                if reason then setStatus('paused: ' .. reason) task.wait(1)
                else
                    local list = {}
                    local bc = workspace:FindFirstChild('BountyCharacters')
                    for _, m in ipairs(bc and bc:GetChildren() or {}) do
                        local h, r = m:FindFirstChildOfClass('Humanoid'), rootOf(m)
                        if h and r and h.Health > 0 and m ~= character() then
                            list[#list + 1] = { model = m, hum = h, name = m.Name, pos = toPos(r.Position) }
                        end
                    end
                    local named = Pure.splitList(Options.GABountyBosses.Value)
                    for _, b in ipairs(liveBosses()) do
                        if Pure.matchesAny(b.name, named) then list[#list + 1] = b end
                    end
                    local target = nearestOf(list)
                    if target then
                        local o = fightOptions({ label = 'Bounty: ' })
                        if fightModel(target, alive, o) then bump('Bounty') end
                    else
                        setStatus('bounty: no target loaded (BountyCharacters empty, no named boss live)')
                        task.wait(2)
                    end
                end
            end
        end, true)

        -- ---------- merchant ----------
        job('GAMerchant', function(alive)
            local opened = false
            while alive() do
                local f = ReplicatedStorage:FindFirstChild(CFG.COMPASS)
                local v = f and f:FindFirstChild(CFG.MERCHANT_COMPASS)
                if not v then
                    setStatus('merchant: CompassGuider entry missing') task.wait(2)
                else
                    local hrp = root()
                    local mp = toPos(v.Value)
                    if hrp and Pure.dist(toPos(hrp.Position), mp) > 18 then
                        opened = false
                        setStatus('chasing Traveling Merchant')
                        glideTo(Pure.arrivalPoint(mp, 4), function() return alive() end, Options.GASpeed.Value, 12)
                    else
                        setStatus('at the merchant')
                        if Toggles.GAMerchantShop.Value and not opened then
                            local ev = ReplicatedStorage:FindFirstChild('Events')
                            local r = ev and ev:FindFirstChild(CFG.MERCHANT_REMOTE)
                            if r then pcall(function() r:InvokeServer('OpenShop') end) opened = true end
                        end
                        task.wait(1)
                    end
                end
            end
        end, true)

        -- ---------- auto mob ----------
        job('GAAutoMob', function(alive)
            while alive() do
                local pick = Options.GAMobPick.Value
                if not pick or pick:sub(1, 1) == '(' then setStatus('pick an NPC first') task.wait(1)
                else
                    local target = nearestOf(liveMobs({ pick }))
                    if target then
                        local o = fightOptions({ mode = 'attach', side = Options.GAAttachSide.Value, distance = Options.GAAttachDist.Value,
                            hip = Options.GAAttachHip.Value, speed = Options.GAChaseSpeed.Value, m1 = true,
                            skills = Options.GAAttack.Value ~= 'M1', m1Range = 14, label = 'Mob: ' })
                        if fightModel(target, alive, o) then bump('Mobs') end
                    else
                        setStatus('no live ' .. pick .. ' loaded') task.wait(1.5)
                    end
                end
            end
        end, true)

        -- ---------- kill aura (mobs) ----------
        job('GAKillAuraMob', function(alive)
            local retreat = false
            while alive() do
                local reason = pauseReason()
                local hrp = root()
                if reason or not hrp then task.wait(0.5)
                else
                    local inRange = {}
                    for _, m in ipairs(liveMobs(nil)) do
                        if Pure.dist(m.pos, toPos(hrp.Position)) <= Options.GAAuraRange.Value then inRange[#inRange + 1] = m end
                    end
                    local target = nearestOf(inRange)
                    if target and equipWeapon() then
                        local tr = rootOf(target.model)
                        if tr then
                            if Toggles.GATpBehind.Value then
                                local look = { x = tr.CFrame.LookVector.X, z = tr.CFrame.LookVector.Z }
                                local d = retreat and Options.GARetreatDist.Value or Options.GABehindDist.Value
                                placeAt(Pure.attachPoint(toPos(tr.Position), look, 'Behind', d, 0), toPos(tr.Position))
                                retreat = not retreat
                            end
                            aimAt(toPos(tr.Position))
                            click()
                            setStatus('aura: ' .. target.name)
                        end
                    else
                        setStatus('aura: nothing in range')
                    end
                    task.wait(0.22 + math.random() * 0.1)
                end
            end
        end, true)

        -- ---------- auto skills (standalone loop) ----------
        job('GAAutoSkills', function(alive)
            while alive() do
                local hrp = root()
                if hrp and not pauseReason() and equipWeapon() then
                    local near = {}
                    for _, m in ipairs(liveMobs(nil)) do
                        if Pure.dist(m.pos, toPos(hrp.Position)) <= Options.GASkillRange.Value then near[#near + 1] = m end
                    end
                    local t = nearestOf(near)
                    castNextSkill(Toggles.GASkillAim.Value and t and t.pos or nil)
                end
                task.wait(0.3)
            end
        end, false)

        -- ---------- auto store fruits ----------
        job('GAStoreFruit', function(alive)
            while alive() do
                task.wait(1.5)
                local char, hum = character(), humanoid()
                local ev = ReplicatedStorage:FindFirstChild('Events')
                local remote = ev and ev:FindFirstChild(CFG.FRUIT_REMOTE)
                if char and hum and hum.Health > 0 and remote then
                    local fruit = nil
                    local bp = LocalPlayer:FindFirstChildOfClass('Backpack')
                    for _, c in ipairs({ char, bp }) do
                        for _, t in ipairs(c and c:GetChildren() or {}) do
                            if t:IsA('Tool') and t:FindFirstChild(CFG.FRUIT_MARKER) then fruit = t break end
                        end
                        if fruit then break end
                    end
                    if fruit then
                        if fruit.Parent ~= char then pcall(function() hum:EquipTool(fruit) end) task.wait(0.4) end
                        local marker = fruit:FindFirstChild(CFG.FRUIT_MARKER)
                        local busy = marker and marker:FindFirstChild('Busy')
                        if fruit.Parent == char and not (busy and busy.Value == true) then
                            setStatus('storing ' .. fruit.Name)
                            pcall(function() remote:InvokeServer(true) end)
                            task.wait(1)
                        end
                    end
                end
            end
        end, false)

        -- ---------- rejoin timer ----------
        job('GARejoin', function(alive)
            local started = os.clock()
            while alive() do
                task.wait(5)
                if Pure.rejoinDue(started, os.clock(), Options.GARejoinHours.Value) then
                    if Toggles.GARejoinReload.Value and type(queue_on_teleport) == 'function' then
                        pcall(queue_on_teleport, "loadstring(game:HttpGet('" .. CFG.HUB_URL .. "'))()")
                    end
                    setStatus('rejoining')
                    pcall(function() TeleportService:Teleport(game.PlaceId, LocalPlayer) end)
                    return
                end
            end
        end, false)

        -- ============================================================
        --  movement toggles
        -- ============================================================
        -- Anti-Stun: Modules.HumanoidChecks.inspect treats any ObjectValue child of the character
        -- (except playerOwner or one with attribute NoStun) as "stunned"; _G.allowJumpWhileStunned
        -- lets Movements jump through it. Client-side only: whether the SERVER also stuns is unconfirmed.
        local function antiStunTick()
            local char = character()
            if not char then return end
            GG.allowJumpWhileStunned = true
            for _, c in ipairs(char:GetChildren()) do
                if c:IsA('ObjectValue') and c.Name ~= 'playerOwner' and c:GetAttribute('NoStun') == nil then
                    pcall(function() c:Destroy() end)
                end
            end
        end

        local lastGeppo = 0
        conns[#conns + 1] = UserInputService.JumpRequest:Connect(function()
            local hum, hrp = humanoid(), root()
            if not hum or not hrp or hum.Health <= 0 then return end
            local airborne = hum.FloorMaterial == Enum.Material.Air
            if Toggles.GAInfJump.Value and airborne then
                hum:ChangeState(Enum.HumanoidStateType.Jumping)
            elseif Toggles.GAFakeGeppo.Value and airborne and os.clock() - lastGeppo > 0.45 then
                lastGeppo = os.clock()
                local cam = workspace.CurrentCamera
                local dir = hum.MoveDirection.Magnitude > 0.1 and hum.MoveDirection or (cam and cam.CFrame.LookVector * Vector3.new(1, 0, 1)) or Vector3.zero
                local p = Options.GAGeppoPower.Value
                local vy = GPOSafe.on() and math.min(p * 0.9, GPOSafe.maxVy()) or p * 0.9
                hrp.AssemblyLinearVelocity = Vector3.new(dir.X * p, vy, dir.Z * p)
            end
        end)

        -- Jesus Mode. The sea is not Terrain water: SwimClientV2 puts you in the water when
        -- HumanoidRootPart.Y + 1 < _G.getWavePosition(position). So: put an invisible platform exactly at the
        -- wave height under you and lift you to standing height (bounded vertical speed). Unconfirmed in game.
        local jesusPart
        local function jesusOff()
            if jesusPart then pcall(function() jesusPart:Destroy() end) jesusPart = nil end
        end
        local function jesusTick(dt)
            local hrp, hum = root(), humanoid()
            if not hrp or not hum then return end
            local pos = toPos(hrp.Position)
            local wave = GPOSafe.wave(pos)
            if not wave then return jesusOff() end
            local floorY, kind = GPOSafe.floorY(pos)
            if kind == 'ground' and floorY and floorY >= wave - 1.5 then return jesusOff() end -- on an island or ship
            local stand = hum.HipHeight + hrp.Size.Y / 2
            if pos.y > wave + stand + 8 then return jesusOff() end -- high in the air
            if not jesusPart then
                jesusPart = Instance.new('Part')
                jesusPart.Name = 'GAWaterWalk'
                jesusPart.Size = Vector3.new(18, 1, 18)
                jesusPart.Anchored = true
                jesusPart.Transparency = 1
                jesusPart.Parent = workspace
            end
            jesusPart.CanCollide = true
            jesusPart.CFrame = CFrame.new(pos.x, wave - 0.5, pos.z)
            local w = SharedPure.waterStand(wave, pos.y, stand)
            if w.swimming or w.lift > 0.3 then
                local step = math.min(w.lift, (GPOSafe.on() and GPOSafe.maxVy() or 40) * dt)
                hrp.CFrame = hrp.CFrame + Vector3.new(0, step, 0)
                local v = hrp.AssemblyLinearVelocity
                hrp.AssemblyLinearVelocity = Vector3.new(v.X, 0, v.Z)
            end
        end

        local function flyTick(dt)
            local hrp, hum = root(), humanoid()
            local cam = workspace.CurrentCamera
            if not hrp or not hum or not cam then return end
            local d = Vector3.zero
            local function down(k) return UserInputService:IsKeyDown(k) end
            if down(Enum.KeyCode.W) then d = d + cam.CFrame.LookVector end
            if down(Enum.KeyCode.S) then d = d - cam.CFrame.LookVector end
            if down(Enum.KeyCode.D) then d = d + cam.CFrame.RightVector end
            if down(Enum.KeyCode.A) then d = d - cam.CFrame.RightVector end
            if down(Enum.KeyCode.Space) then d = d + Vector3.yAxis end
            if down(Enum.KeyCode.LeftControl) then d = d - Vector3.yAxis end
            local v = d.Magnitude > 0 and d.Unit * Options.GAFlySpeed.Value or Vector3.zero
            if GPOSafe.on() and Toggles.GAFlySafe.Value then
                local vy = math.clamp(v.Y, -GPOSafe.maxVy() * 2.5, GPOSafe.maxVy())
                local floorY = GPOSafe.floorY({ x = hrp.Position.X, y = hrp.Position.Y, z = hrp.Position.Z })
                if floorY and hrp.Position.Y > floorY + GPOSafe.maxHeight() and vy > 0 then vy = 0 end
                v = Vector3.new(v.X, vy, v.Z)
            end
            hrp.AssemblyLinearVelocity = v
        end

        local shownStatus = ''
        conns[#conns + 1] = RunService.Heartbeat:Connect(function(dt)
            if Toggles.GAAntiStun.Value then antiStunTick() end
            if Toggles.GASpeedHack.Value and not Toggles.GAFly.Value then
                local hrp, hum = root(), humanoid()
                if hrp and hum and hum.MoveDirection.Magnitude > 0.1 then
                    hrp.CFrame = hrp.CFrame + hum.MoveDirection * (Options.GASpeedBoost.Value * dt)
                end
            end
            if Toggles.GAFly.Value then flyTick(dt) end
            if Toggles.GAJesus.Value then jesusTick(dt) else jesusOff() end
            if status ~= shownStatus then
                shownStatus = status
                statusLabel:SetText('Status: ' .. status)
            end
        end)

        -- panic: every GA toggle off, all glides cancelled, every synthetic key / mouse button released
        local function panicStop()
            travelGen = travelGen + 1
            for _, id in ipairs(created) do
                if Toggles[id] and Toggles[id].Value then Toggles[id]:SetValue(false) end
            end
            GPOInput.releaseAll()
            setStatus('stopped')
        end
        Cfg:AddButton({ Text = 'GPO+ panic stop', Func = panicStop })
        conns[#conns + 1] = UserInputService.InputBegan:Connect(function(input)
            local k = Options.GAPanicKey and Options.GAPanicKey.Value
            if type(k) == 'string' and k ~= 'None' and input.KeyCode.Name == k then panicStop() end
        end)

        -- keybind on every toggle made here (Linoria / Obsidian API, same as gpo_plus.lua)
        for _, id in ipairs(created) do
            local t = Toggles[id]
            if t and type(t.AddKeyPicker) == 'function' then
                pcall(function() t:AddKeyPicker(id .. 'Key', { Default = 'None', SyncToggleState = true, Mode = 'Toggle', Text = t.Text or id }) end)
            end
        end

        showCounter(Toggles.GALoopCounter.Value)

        Library:OnUnload(function()
            travelGen = travelGen + 1
            for k in pairs(jobs) do jobs[k] = jobs[k] + 1 end
            for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
            showCounter(false)
            jesusOff()
            GPOInput.releaseAll()
        end)

        if game.PlaceId ~= CFG.BUILD.placeId then
            notify('PlaceId differs from the dumped build (' .. CFG.BUILD.placeId .. '). Paths unverified here.')
        end
    end

end)()

return function(State, Tabs, Services, Library)
    for _, part in ipairs({
        { 'base', GPO_PART_BASE }, { 'plus', GPO_PART_PLUS }, { 'auto', GPO_PART_AUTO },
    }) do
        local ok, err = pcall(part[2], State, Tabs, Services, Library)
        if not ok then warn('[GPO] part ' .. part[1] .. ' failed: ' .. tostring(err)) end
    end
end
