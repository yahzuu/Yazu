-- ================================================================
--  Yazu | features/aot.lua   (titan / ODM-gear game)
--  Source of every path below: two universal dumps, gameId 4658598196
--    mission place 13379349730 (placeVersion 1676, 2026-12-01T02:17:33Z)
--    lobby   place 14916516914 (placeVersion 9379, 2026-12-01T02:16:09Z)
--    executor Potassium v2.7.0.
--  Titan layout (mission dump): Workspace.Titans.<guid>.{Humanoid, HumanoidRootPart,
--    Hitboxes.Hit.{Nape,Eyes,LeftArm,LeftLeg,RightArm,RightLeg}}.
--  Refill parts: Workspace.Climbable.Walls.Gate.GasTanks.Refill and
--    Workspace.Unclimbable.Props.HQ.GasTanks.Refill (found by name at runtime).
--  The game's own hit test (ReplicatedStorage.Modules.Utilities.Zones.Bounds) calls
--  GetTouchingParts on a client hitbox part, then sends Hitboxes/Register for the
--  Nape it touched. This file never sends game remotes itself; it only moves the
--  character, resizes client-side parts and presses real inputs.
--  Not run in-game by the author of this file.
-- ================================================================

-- >>> PURE  (plain Lua only; tests/aot_test.py)
local Pure = {}

local function finite(n) return type(n) == 'number' and n == n and n > -1e9 and n < 1e9 end
function Pure.validPos(p)
    return type(p) == 'table' and finite(p.x) and finite(p.y) and finite(p.z)
end
function Pure.dist(a, b)
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

-- items: { { pos = {x,y,z}, ... } }; returns nearest item and its distance.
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

-- A point `standoff` studs behind the nape (away from the titan's root, horizontally)
-- and `height` studs up. If root and nape line up vertically, fall back to the side
-- facing `from`.
function Pure.behindPoint(nape, root, from, standoff, height)
    local dx, dz = nape.x - root.x, nape.z - root.z
    local len = math.sqrt(dx * dx + dz * dz)
    if len < 0.25 then
        dx, dz = from.x - nape.x, from.z - nape.z
        len = math.sqrt(dx * dx + dz * dz)
        if len < 1e-3 then dx, dz, len = 0, 1, 1 end
    end
    return { x = nape.x + dx / len * standoff, y = nape.y + height, z = nape.z + dz / len * standoff }
end

function Pure.stepToward(cur, goal, speed, dt)
    local d = Pure.dist(cur, goal)
    local maxStep = speed * dt
    if d <= maxStep or d < 1e-6 then return { x = goal.x, y = goal.y, z = goal.z }, true end
    local k = maxStep / d
    return { x = cur.x + (goal.x - cur.x) * k, y = cur.y + (goal.y - cur.y) * k,
        z = cur.z + (goal.z - cur.z) * k }, false
end

function Pure.healthFraction(h, maxH)
    if not finite(h) or not finite(maxH) or maxH <= 0 then return nil end
    return math.max(0, math.min(1, h / maxH))
end

-- Clamp a requested cube size into [lo, hi]; non-numbers fall back to lo.
function Pure.clampSize(v, lo, hi)
    if not finite(v) then return lo end
    return math.max(lo, math.min(hi, v))
end

-- Text for the nape tag, e.g. "Titan 83m  HP 64%".
function Pure.tagText(distance, frac)
    local hp = frac and string.format('%d%%', math.floor(frac * 100 + 0.5)) or '?'
    return string.format('Titan %dm  HP %s', math.floor(distance + 0.5), hp)
end
-- Shape checks used to find the game's live tables in memory. They use rawget only and
-- accept nothing that is not clearly the right shape (numbers where numbers are expected).
function Pure.isLoadout(t)
    if type(t) ~= 'table' then return false end
    local st, sp = rawget(t, 'Stats'), rawget(t, 'Supply')
    return type(st) == 'table' and type(sp) == 'table'
        and type(rawget(st, 'Strike')) == 'number' and type(rawget(st, 'ODM_Speed')) == 'number'
        and type(rawget(st, 'ODM_Gas')) == 'number' and type(rawget(st, 'Maximum_ODM_Gas')) == 'number'
end
function Pure.isRuntime(t)
    if type(t) ~= 'table' then return false end
    local ex = rawget(t, 'Extra_Stats')
    return type(ex) == 'table' and type(rawget(ex, 'ODM_Speed')) == 'number'
        and type(rawget(ex, 'ODM_Range')) == 'number' and type(rawget(ex, 'ODM_Control')) == 'number'
end

-- Remembers the first value seen for (tbl, key) and returns a function that puts it back.
-- store: { [tbl] = { [key] = original } }
function Pure.remember(store, tbl, key)
    local per = store[tbl]
    if not per then per = {} store[tbl] = per end
    if per[key] == nil then per[key] = rawget(tbl, key) end
end
function Pure.restoreAll(store)
    for tbl, per in pairs(store) do
        for key, original in pairs(per) do rawset(tbl, key, original) end
        store[tbl] = nil
    end
end

-- Server -> client grab start: POST.OnClientEvent(module, func, ...) reaches
-- Titans.Grab_Event(host, first, ...); "Start" is the first extra argument.
function Pure.isGrabStart(module, func, first)
    return module == 'Titans' and func == 'Grab_Event' and first == 'Start'
end

-- Allows at most `limit` actions in any `window` seconds. times is an array of timestamps.
function Pure.rateAllow(times, now, window, limit)
    local keep = {}
    for _, t in ipairs(times) do if now - t < window then keep[#keep + 1] = t end end
    for i = #times, 1, -1 do times[i] = nil end
    for i, t in ipairs(keep) do times[i] = t end
    if #times >= limit then return false end
    times[#times + 1] = now
    return true
end
-- <<< PURE

return function(State, Tabs, Services, Library)
    local Players = Services.Players
    local RunService = Services.RunService
    local LocalPlayer = Services.LocalPlayer
    local Lighting = game:GetService('Lighting')
    local VirtualInputManager = game:GetService('VirtualInputManager')
    local VirtualUser = game:GetService('VirtualUser')
    local Options, Toggles = getgenv().Options, getgenv().Toggles

    local AOT = {
        BUILD = { gameId = 4658598196, mission = 13379349730, lobby = 14916516914 }, -- dump manifests
        -- Slash input: the game maps MouseButton1 to its "M1" action (Modules.Core.Input L67) but the
        -- Slash bind itself comes from the player's saved keybinds (Invoke Functions/Keybinds), so the
        -- default below is UNCONFIRMED. It is a dropdown for that reason.
        SLASH_INPUTS = { 'MouseButton1', 'MouseButton2', 'E', 'Q', 'R', 'F', 'Z', 'X', 'C' },
        UNKNOWN = {
            'Infinite blades: blade durability is rolled in Modules.Utilities.Blades.Check_Durability, which looks server-side; only auto reload is built',
            'Instant kill: needs forged Hitboxes/Register calls with an unread Time_Difference argument; not built',
            'Auto retry, waves items, blessings, rewards: Invoke argument shapes not read yet',
            'Skill usage: skill ids and payloads not mapped',
            'Anticheat handling: not built',
        },
    }

    local status = 'idle'
    local farmGen = 0
    local sideGen = { AOTModSpeed = 0, AOTAutoReload = 0, AOTAntiGrab = 0, AOTLogger = 0, AOTEsp = 0, AOTNape = 0, AOTRefillEsp = 0, AOTFullbright = 0, AOTFov = 0, AOTAntiAfk = 0 }
    local conns = {}
    local espObjs, refillObjs, extended = {}, {}, {}
    local savedLighting, savedFov

    local function notify(msg) pcall(function() Library:Notify('[AOT] ' .. msg, 4) end) end
    local function toPos(v) return { x = v.X, y = v.Y, z = v.Z } end
    local function toV3(p) return Vector3.new(p.x, p.y, p.z) end
    local function root()
        local c = LocalPlayer.Character
        return c and c:FindFirstChild('HumanoidRootPart')
    end
    local function myHumanoid()
        local c = LocalPlayer.Character
        return c and c:FindFirstChildOfClass('Humanoid')
    end

    -- ── Titans (Workspace.Titans.<guid>) ─────────────────────────────────
    local function collectTitans()
        local out = {}
        local folder = workspace:FindFirstChild('Titans')
        if not folder then return out end
        for _, m in ipairs(folder:GetChildren()) do
            if m:IsA('Model') then
                local hum = m:FindFirstChildOfClass('Humanoid')
                local hrp = m:FindFirstChild('HumanoidRootPart')
                local hb = m:FindFirstChild('Hitboxes')
                local hit = hb and hb:FindFirstChild('Hit')
                local nape = hit and hit:FindFirstChild('Nape')
                if hum and hrp and nape and nape:IsA('BasePart') and hum.Health > 0 then
                    out[#out + 1] = { model = m, hum = hum, root = hrp, nape = nape, pos = toPos(nape.Position) }
                end
            end
        end
        return out
    end

    -- ── Titan ESP: Highlight + nape marker + distance/HP tag ─────────────
    local function destroyAll(tbl)
        for k, objs in pairs(tbl) do
            for _, o in ipairs(objs) do pcall(function() o:Destroy() end) end
            tbl[k] = nil
        end
    end
    local function newEspFor(t)
        local hl = Instance.new('Highlight')
        hl.FillTransparency = 0.75
        hl.OutlineColor = Color3.fromRGB(255, 90, 90)
        hl.Adornee = t.model
        hl.Parent = t.model
        local box = Instance.new('BoxHandleAdornment')
        box.Adornee = t.nape
        box.AlwaysOnTop = true
        box.ZIndex = 5
        box.Size = t.nape.Size
        box.Color3 = Color3.fromRGB(255, 220, 60)
        box.Transparency = 0.35
        box.Parent = t.nape
        local gui = Instance.new('BillboardGui')
        gui.Adornee = t.nape
        gui.AlwaysOnTop = true
        gui.Size = UDim2.fromOffset(150, 18)
        gui.StudsOffset = Vector3.new(0, 3, 0)
        gui.Parent = t.nape
        local label = Instance.new('TextLabel')
        label.BackgroundTransparency = 1
        label.Size = UDim2.fromScale(1, 1)
        label.TextColor3 = Color3.new(1, 1, 1)
        label.TextStrokeTransparency = 0.4
        label.TextSize = 13
        label.Font = Enum.Font.GothamBold
        label.Parent = gui
        return { hl, box, gui, label = label }
    end
    local function sideEsp(alive)
        while alive() do
            local seen, count = {}, 0
            local me = root()
            for _, t in ipairs(collectTitans()) do
                if count >= 60 then break end
                count = count + 1
                seen[t.model] = true
                local objs = espObjs[t.model]
                if not objs then objs = newEspFor(t) espObjs[t.model] = objs end
                if me and objs.label then
                    objs.label.Text = Pure.tagText(Pure.dist(t.pos, toPos(me.Position)),
                        Pure.healthFraction(t.hum.Health, t.hum.MaxHealth))
                end
            end
            for m, objs in pairs(espObjs) do
                if not seen[m] then
                    for _, o in ipairs(objs) do pcall(function() o:Destroy() end) end
                    espObjs[m] = nil
                end
            end
            task.wait(0.25)
        end
        destroyAll(espObjs)
    end

    -- ── Nape extender (client side) ──────────────────────────────────────
    local function o_transparency(part, o) return o.transparency, o.color, o.material end
    local function restoreNapes()
        for part, o in pairs(extended) do
            if part.Parent then
                pcall(function()
                    part.Size, part.CanCollide, part.Massless = o.size, o.canCollide, o.massless
                    part.Transparency, part.Color, part.Material = o.transparency, o.color, o.material
                end)
            end
            extended[part] = nil
        end
    end
    local function sideNape(alive)
        while alive() do
            local size = Pure.clampSize(Options.AOTNapeSize.Value, 3, 60)
            for _, t in ipairs(collectTitans()) do
                local part = t.nape
                if not extended[part] then
                    extended[part] = { size = part.Size, canCollide = part.CanCollide, massless = part.Massless,
                        transparency = part.Transparency, color = part.Color, material = part.Material }
                end
                part.Size = Vector3.new(size, size, size)
                part.CanCollide = false
                part.Massless = true
                if Toggles.AOTNapeVisible.Value then   -- cosmetic, local only
                    part.Transparency, part.Color, part.Material = 0.5, Color3.fromRGB(255, 0, 0), Enum.Material.Neon
                else
                    part.Transparency, part.Color, part.Material = o_transparency(part, extended[part])
                end
            end
            for part in pairs(extended) do
                if not part.Parent then extended[part] = nil end
            end
            task.wait(0.4)
        end
        restoreNapes()
    end

    -- ── Movement and input ───────────────────────────────────────────────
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
        while gen == farmGen do
            local hrp = root()
            if not hrp then return false end
            local nextPos, arrived = Pure.stepToward(toPos(hrp.Position), goal, Options.AOTSpeed.Value,
                RunService.Heartbeat:Wait())
            if not placeAt(nextPos, lookAt) then return false end
            if arrived then return true end
            if os.clock() - t0 > timeout then return false end
        end
        return false
    end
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
    -- The game's slash is hold-then-release (Core.Input L536 sets Holding, L702 handles the release),
    -- so one slash is a press, a short hold and a release.
    local function slashOnce()
        local which = Options.AOTSlashInput.Value or 'MouseButton1'
        local hold = 0.12 + math.random() * 0.1
        pcall(function()
            if which:sub(1, 11) == 'MouseButton' then
                local cam = workspace.CurrentCamera
                local vp = cam and cam.ViewportSize or Vector2.new(800, 600)
                local btn = which == 'MouseButton2' and 1 or 0
                VirtualInputManager:SendMouseButtonEvent(vp.X / 2, vp.Y / 2, btn, true, game, 0)
                task.wait(hold)
                VirtualInputManager:SendMouseButtonEvent(vp.X / 2, vp.Y / 2, btn, false, game, 0)
            else
                local code = Enum.KeyCode[which]
                VirtualInputManager:SendKeyEvent(true, code, false, game)
                task.wait(hold)
                VirtualInputManager:SendKeyEvent(false, code, false, game)
            end
        end)
    end

    local function safetyPause()
        local hum = myHumanoid()
        if not hum or hum.Health <= 0 then return 'dead / no character' end
        local f = Pure.healthFraction(hum.Health, hum.MaxHealth)
        if f and f * 100 < Options.AOTMinHealth.Value then return 'health below limit' end
        if not workspace:FindFirstChild('Titans') then return 'no Titans folder (lobby?)' end
        return nil
    end

    -- ── Auto Slash: approach the nearest nape from behind and slash it ───
    local function setStatus(s) status = s end
    local function autoSlash(gen)
        while gen == farmGen do
            local reason = safetyPause()
            if reason then setStatus('paused: ' .. reason) task.wait(1)
            else
                local hrp = root()
                local target = hrp and Pure.nearest(collectTitans(), toPos(hrp.Position))
                if not target then setStatus('no living titan found') task.wait(1.5)
                else
                    setStatus('slashing a titan')
                    local lastSlash = 0
                    while gen == farmGen and target.model.Parent and target.hum.Health > 0 do
                        local r2 = safetyPause()
                        if r2 then setStatus('paused: ' .. r2) task.wait(0.5) break end
                        local me = root()
                        if not me or not target.nape.Parent then break end
                        local napePos = toPos(target.nape.Position)
                        local goal = Pure.behindPoint(napePos, toPos(target.root.Position), toPos(me.Position),
                            Options.AOTStandoff.Value, Options.AOTHeight.Value)
                        local nextPos = Pure.stepToward(toPos(me.Position), goal, Options.AOTSpeed.Value,
                            RunService.Heartbeat:Wait())
                        placeAt(nextPos, napePos)
                        aimAt(napePos)
                        if Pure.dist(toPos(me.Position), goal) < 5
                            and os.clock() - lastSlash > Options.AOTSlashInterval.Value + math.random() * 0.15 then
                            lastSlash = os.clock()
                            slashOnce()
                        end
                    end
                end
            end
        end
        setStatus('idle')
    end

    -- ── Refill stations (parts named "Refill" under the map folders) ─────
    local function collectRefills()
        local out = {}
        for _, folderName in ipairs({ 'Climbable', 'Unclimbable' }) do
            local f = workspace:FindFirstChild(folderName)
            if f then
                for _, d in ipairs(f:GetDescendants()) do
                    if d.Name == 'Refill' and d:IsA('BasePart') then
                        out[#out + 1] = { part = d, pos = toPos(d.Position) }
                        if #out >= 40 then return out end
                    end
                end
            end
        end
        return out
    end
    local function sideRefillEsp(alive)
        while alive() do
            local seen = {}
            for _, r in ipairs(collectRefills()) do
                seen[r.part] = true
                if not refillObjs[r.part] then
                    local box = Instance.new('BoxHandleAdornment')
                    box.Adornee = r.part
                    box.AlwaysOnTop = true
                    box.ZIndex = 5
                    box.Size = r.part.Size
                    box.Color3 = Color3.fromRGB(80, 220, 255)
                    box.Transparency = 0.4
                    box.Parent = r.part
                    refillObjs[r.part] = { box }
                end
            end
            for p, objs in pairs(refillObjs) do
                if not seen[p] then
                    for _, o in ipairs(objs) do pcall(function() o:Destroy() end) end
                    refillObjs[p] = nil
                end
            end
            task.wait(3)
        end
        destroyAll(refillObjs)
    end

    -- ── Client-only quality of life ──────────────────────────────────────
    local function sideFullbright(alive)
        savedLighting = savedLighting or { Brightness = Lighting.Brightness, ClockTime = Lighting.ClockTime,
            GlobalShadows = Lighting.GlobalShadows, FogEnd = Lighting.FogEnd, Ambient = Lighting.Ambient }
        while alive() do
            Lighting.Brightness = 2
            Lighting.ClockTime = 14
            Lighting.GlobalShadows = false
            Lighting.FogEnd = 1e5
            Lighting.Ambient = Color3.fromRGB(170, 170, 170)
            task.wait(0.5)
        end
        for k, v in pairs(savedLighting) do pcall(function() Lighting[k] = v end) end
        savedLighting = nil
    end
    local function sideFov(alive)
        local cam = workspace.CurrentCamera
        savedFov = savedFov or (cam and cam.FieldOfView)
        while alive() do
            cam = workspace.CurrentCamera
            if cam then cam.FieldOfView = Options.AOTFovValue.Value end
            RunService.RenderStepped:Wait()
        end
        cam = workspace.CurrentCamera
        if cam and savedFov then cam.FieldOfView = savedFov end
        savedFov = nil
    end
    local function sideAntiAfk(alive)
        local c = LocalPlayer.Idled:Connect(function()
            pcall(function()
                VirtualUser:CaptureController()
                VirtualUser:ClickButton2(Vector2.new())
            end)
        end)
        while alive() do task.wait(1) end
        c:Disconnect()
    end

    -- ── Live game tables (Loadout and Runtime live inside the character Actor) ──
    local liveLoadout, liveRuntime
    local modStore = {}          -- originals for every value this file overwrote
    local function findLiveTables()
        if type(getgc) ~= 'function' then return nil, nil, 'getgc is not available in this executor' end
        local loadout, runtime
        local ok, all = pcall(getgc, true)
        if not ok or type(all) ~= 'table' then return nil, nil, 'getgc failed' end
        for i = 1, math.min(#all, 700000) do
            local t = all[i]
            if type(t) == 'table' then
                if not loadout and Pure.isLoadout(t) then loadout = t end
                if not runtime and Pure.isRuntime(t) then runtime = t end
                if loadout and runtime then break end
            end
        end
        return loadout, runtime, nil
    end
    local function refreshTables(force)
        if not force and liveLoadout and liveRuntime then return true end
        local l, r, err = findLiveTables()
        if err then notify(err) return false end
        if l ~= liveLoadout or r ~= liveRuntime then
            Pure.restoreAll(modStore)          -- tables were replaced (respawn): old originals are stale
        end
        liveLoadout, liveRuntime = l, r
        return liveLoadout ~= nil and liveRuntime ~= nil
    end
    local function setMod(tbl, key, value)
        if type(tbl) ~= 'table' or type(value) ~= 'number' or value ~= value then return end
        Pure.remember(modStore, tbl, key)
        rawset(tbl, key, value)
    end
    local function restoreMod(tbl, key)
        local per = modStore[tbl]
        if per and per[key] ~= nil then rawset(tbl, key, per[key]) per[key] = nil end
    end

    -- Each entry: toggle id, how to reach the table, key, value source.
    local MODS = {
        { id = 'AOTModSpeed',   table = function() return liveRuntime and liveRuntime.Extra_Stats end, key = 'ODM_Speed',   val = function() return Options.AOTModSpeedV.Value end },
        { id = 'AOTModRange',   table = function() return liveRuntime and liveRuntime.Extra_Stats end, key = 'ODM_Range',   val = function() return Options.AOTModRangeV.Value end },
        { id = 'AOTModControl', table = function() return liveRuntime and liveRuntime.Extra_Stats end, key = 'ODM_Control', val = function() return Options.AOTModControlV.Value end },
        { id = 'AOTModSwing',   table = function() return liveLoadout and liveLoadout.Stats end,       key = 'Swing_Speed', val = function() return Options.AOTModSwingV.Value end },
        { id = 'AOTModStrike',  table = function() return liveLoadout and liveLoadout.Stats end,       key = 'Strike',      val = function() return Options.AOTModStrikeV.Value end },
        { id = 'AOTInfGas',     table = function() return liveLoadout and liveLoadout.Stats end,       key = 'ODM_Gas',     val = function() local st = liveLoadout and liveLoadout.Stats return st and st.Maximum_ODM_Gas end },
    }
    local function sideMods(alive)
        local lastFind = 0
        while alive() do
            local anyOn = false
            for _, m in ipairs(MODS) do if Toggles[m.id] and Toggles[m.id].Value then anyOn = true end end
            if anyOn then
                if (not liveLoadout or not liveRuntime) and os.clock() - lastFind > 5 then
                    lastFind = os.clock()
                    refreshTables(true)
                end
                for _, m in ipairs(MODS) do
                    local tbl = m.table()
                    if Toggles[m.id].Value then setMod(tbl, m.key, m.val())
                    elseif tbl then restoreMod(tbl, m.key) end
                end
            end
            task.wait(0.15)
        end
        for _, m in ipairs(MODS) do local tbl = m.table() if tbl then restoreMod(tbl, m.key) end end
    end

    -- ── Auto reload: presses the game's own reload bind when blade segments run low ──
    local function sideReload(alive)
        local last, lastFind = 0, 0
        while alive() do
            task.wait(0.4)
            if not liveLoadout and os.clock() - lastFind > 5 then
                lastFind = os.clock()
                refreshTables(true)
            end
            if liveLoadout then
                local sp = liveLoadout.Supply
                local seg, reloads = rawget(sp, 'Segments'), rawget(sp, 'Reloads')
                if type(seg) == 'number' and seg <= Options.AOTReloadAt.Value
                    and (reloads == nil or reloads > 0) and os.clock() - last > 3 then
                    last = os.clock()
                    local code = Enum.KeyCode[Options.AOTReloadKey.Value or 'R']
                    if code then
                        pcall(function()
                            VirtualInputManager:SendKeyEvent(true, code, false, game)
                            task.wait(0.06)
                            VirtualInputManager:SendKeyEvent(false, code, false, game)
                        end)
                    end
                end
            end
        end
    end

    -- ── Anti-grab: answers a grab with the same message the game sends after its key prompt ──
    local postRemote
    local function getPost()
        if postRemote and postRemote.Parent then return postRemote end
        local rs = game:GetService('ReplicatedStorage')
        local assets = rs:FindFirstChild('Assets')
        local remotes = assets and assets:FindFirstChild('Remotes')
        postRemote = remotes and remotes:FindFirstChild('POST')
        return postRemote
    end
    local escapeTimes = {}
    local function sideAntiGrab(alive)
        local post = getPost()
        if not post then notify('Assets.Remotes.POST not found; anti-grab off.') Toggles.AOTAntiGrab:SetValue(false) return end
        local conn = post.OnClientEvent:Connect(function(module, func, first)
            if not Pure.isGrabStart(module, func, first) then return end
            task.delay(Options.AOTGrabDelay.Value + math.random() * 0.25, function()
                if not alive() then return end
                local hum = myHumanoid()
                if not hum or hum.Health <= 0 then return end
                if not Pure.rateAllow(escapeTimes, os.clock(), 10, 6) then return end
                pcall(function() post:FireServer('Attacks', 'Slash_Escape') end)
            end)
        end)
        while alive() do task.wait(0.5) end
        conn:Disconnect()
    end

    -- ── Remote logger: prints what the game itself sends through POST (for calibration) ──
    local loggerOn, loggerHooked = false, false
    local function installLogger()
        if loggerHooked then return true end
        if type(hookmetamethod) ~= 'function' or type(getnamecallmethod) ~= 'function' then
            notify('hookmetamethod/getnamecallmethod missing; logger unavailable.')
            return false
        end
        local old
        old = hookmetamethod(game, '__namecall', (newcclosure or function(f) return f end)(function(self, ...)
            if loggerOn and getnamecallmethod() == 'FireServer' and self == postRemote then
                local parts = {}
                for _, a in ipairs({ ... }) do
                    parts[#parts + 1] = typeof(a) == 'string' and ('"' .. a .. '"') or (typeof(a) == 'Instance' and a:GetFullName() or tostring(a))
                end
                print('[AOT POST] ' .. table.concat(parts, ', '))
            end
            return old(self, ...)
        end))
        loggerHooked = true
        return true
    end
    local function sideLogger(alive)
        if not getPost() then notify('POST remote not found.') Toggles.AOTLogger:SetValue(false) return end
        if not installLogger() then Toggles.AOTLogger:SetValue(false) return end
        loggerOn = true
        while alive() do task.wait(0.5) end
        loggerOn = false      -- the hook stays installed (cannot be removed safely) but does nothing
    end

    -- ── UI ───────────────────────────────────────────────────────────────
    local Tab = Tabs.AOT
    local Left = Tab:AddLeftGroupbox('Titans')
    local Right = Tab:AddRightGroupbox('Visuals + utility')
    local Info = Tab:AddRightGroupbox('Safety + status')

    local statusLabel = Info:AddLabel('Status: idle', true)
    Info:AddSlider('AOTSpeed', { Text = 'Move speed (studs/s)', Default = 60, Min = 20, Max = 140, Rounding = 0 })
    Info:AddSlider('AOTStandoff', { Text = 'Distance behind nape', Default = 6, Min = 2, Max = 15, Rounding = 0 })
    Info:AddSlider('AOTHeight', { Text = 'Height above nape', Default = 1, Min = -2, Max = 10, Rounding = 0 })
    Info:AddSlider('AOTMinHealth', { Text = 'Pause below health %', Default = 35, Min = 5, Max = 90, Rounding = 0 })

    Left:AddToggle('AOTAutoSlash', { Text = 'Auto Slash nape (nearest titan)', Default = false })
    Left:AddDropdown('AOTSlashInput', { Text = 'Slash input (default unconfirmed)', Values = AOT.SLASH_INPUTS, Default = 1 })
    Left:AddSlider('AOTSlashInterval', { Text = 'Seconds between slashes', Default = 0.9, Min = 0.4, Max = 3, Rounding = 1 })
    Left:AddToggle('AOTNape', { Text = 'Nape extender (client side)', Default = false })
    Left:AddSlider('AOTNapeSize', { Text = 'Nape size (studs; bigger = easier to flag)', Default = 8, Min = 3, Max = 60, Rounding = 0 })
    Left:AddToggle('AOTNapeVisible', { Text = 'Show extended nape (red, local only)', Default = false })

    -- Eighteen controls, and two separate jobs: the five gear stats that
    -- each pair a toggle with its value, and everything else the gear does.
    local Gear = Tab:AddLeftGroupbox('Gear stats (client state)')
    local Gas  = Tab:AddLeftGroupbox('Gas, reload, grabs')
    Gear:AddLabel('Edits the game\'s own live tables on this client. Values restore when a toggle is turned off. Server-side checks are unknown.', true)
    Gear:AddButton({ Text = 'Find game tables now', Func = function()
        local ok = refreshTables(true)
        notify(ok and 'Loadout and Runtime tables found.' or 'Not found yet (join a mission and try again).')
    end })
    Gear:AddToggle('AOTModSpeed', { Text = 'ODM speed multiplier', Default = false })
    Gear:AddSlider('AOTModSpeedV', { Text = 'Speed x (game default 1.0)', Default = 1.3, Min = 0.5, Max = 4, Rounding = 2 })
    Gear:AddToggle('AOTModRange', { Text = 'Hook range multiplier', Default = false })
    Gear:AddSlider('AOTModRangeV', { Text = 'Range x (game default 1.0)', Default = 1.3, Min = 0.5, Max = 4, Rounding = 2 })
    Gear:AddToggle('AOTModControl', { Text = 'ODM control', Default = false })
    Gear:AddSlider('AOTModControlV', { Text = 'Control (game caps at 200, default 0)', Default = 40, Min = 0, Max = 200, Rounding = 0 })
    Gear:AddToggle('AOTModSwing', { Text = 'Swing speed stat', Default = false })
    Gear:AddSlider('AOTModSwingV', { Text = 'Swing_Speed (base unknown, lower = quicker recovery)', Default = 80, Min = 20, Max = 200, Rounding = 0 })
    Gear:AddToggle('AOTModStrike', { Text = 'Multi-hit (max napes per slash)', Default = false })
    Gear:AddSlider('AOTModStrikeV', { Text = 'Strike count', Default = 3, Min = 1, Max = 10, Rounding = 0 })
    Gas:AddToggle('AOTInfGas', { Text = 'Infinite gas (client value)', Default = false })
    Gas:AddToggle('AOTAutoReload', { Text = 'Auto reload blades (presses your reload key)', Default = false })
    Gas:AddSlider('AOTReloadAt', { Text = 'Reload when segments <=', Default = 1, Min = 0, Max = 6, Rounding = 0 })
    Gas:AddDropdown('AOTReloadKey', { Text = 'Reload key (default unconfirmed)', Values = { 'R', 'E', 'Q', 'F', 'T', 'G', 'X', 'C', 'V' }, Default = 1 })
    Gas:AddToggle('AOTAntiGrab', { Text = 'Anti-grab (auto escape)', Default = false })
    Gas:AddSlider('AOTGrabDelay', { Text = 'Escape delay (seconds)', Default = 0.6, Min = 0.2, Max = 2.5, Rounding = 1 })
    Gas:AddToggle('AOTLogger', { Text = 'Log game POST calls to console', Default = false })

    Right:AddToggle('AOTEsp', { Text = 'Titan ESP (nape marker + distance/HP)', Default = false })
    Right:AddToggle('AOTRefillEsp', { Text = 'Refill station ESP', Default = false })
    Right:AddButton({ Text = 'Go to nearest refill', Func = function()
        local me = root()
        local target = me and Pure.nearest(collectRefills(), toPos(me.Position))
        if not target then return notify('No Refill part found in this place.') end
        farmGen = farmGen + 1
        local gen = farmGen
        if Toggles.AOTAutoSlash.Value then Toggles.AOTAutoSlash:SetValue(false) end
        task.spawn(function()
            setStatus('going to refill')
            travel({ x = target.pos.x, y = target.pos.y + 3, z = target.pos.z }, nil, gen, 90)
            setStatus('idle')
        end)
    end })
    Right:AddToggle('AOTFullbright', { Text = 'Fullbright + no fog', Default = false })
    Right:AddToggle('AOTFov', { Text = 'Field of view override', Default = false })
    Right:AddSlider('AOTFovValue', { Text = 'FOV', Default = 90, Min = 50, Max = 120, Rounding = 0 })
    Right:AddToggle('AOTAntiAfk', { Text = 'Anti-AFK', Default = false })

    Info:AddButton({ Text = 'Panic stop (all off)', Func = function()
        farmGen = farmGen + 1
        for _, id in ipairs({ 'AOTAutoSlash', 'AOTNape', 'AOTEsp', 'AOTRefillEsp', 'AOTFullbright', 'AOTFov', 'AOTAntiAfk',
            'AOTModSpeed', 'AOTModRange', 'AOTModControl', 'AOTModSwing', 'AOTModStrike', 'AOTInfGas', 'AOTAutoReload', 'AOTAntiGrab', 'AOTLogger' }) do
            if Toggles[id] then Toggles[id]:SetValue(false) end
        end
        setStatus('stopped')
    end })

    Toggles.AOTAutoSlash:OnChanged(function()
        farmGen = farmGen + 1
        if Toggles.AOTAutoSlash.Value then
            local gen = farmGen
            task.spawn(autoSlash, gen)
        else
            setStatus('idle')
        end
    end)
    local function runSide(id, body)
        Toggles[id]:OnChanged(function()
            sideGen[id] = sideGen[id] + 1
            local mine = sideGen[id]
            if Toggles[id].Value then task.spawn(body, function() return sideGen[id] == mine end) end
        end)
    end
    -- every Mods toggle shares one loop; start it when any of them turns on
    for _, m in ipairs(MODS) do
        Toggles[m.id]:OnChanged(function()
            sideGen.AOTModSpeed = sideGen.AOTModSpeed + 1
            local mine = sideGen.AOTModSpeed
            task.spawn(sideMods, function() return sideGen.AOTModSpeed == mine end)
        end)
    end
    runSide('AOTAutoReload', sideReload)
    runSide('AOTAntiGrab', sideAntiGrab)
    runSide('AOTLogger', sideLogger)
    runSide('AOTEsp', sideEsp)
    runSide('AOTNape', sideNape)
    runSide('AOTRefillEsp', sideRefillEsp)
    runSide('AOTFullbright', sideFullbright)
    runSide('AOTFov', sideFov)
    runSide('AOTAntiAfk', sideAntiAfk)

    Info:AddLabel('Not built in this file:', true)
    for _, line in ipairs(AOT.UNKNOWN) do Info:AddLabel('- ' .. line, true) end

    conns[#conns + 1] = RunService.Heartbeat:Connect(function()
        if statusLabel then statusLabel:SetText('Status: ' .. status) end
    end)
    Library:OnUnload(function()
        farmGen = farmGen + 1
        for k in pairs(sideGen) do sideGen[k] = sideGen[k] + 1 end
        for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
        destroyAll(espObjs)
        destroyAll(refillObjs)
        restoreNapes()
        Pure.restoreAll(modStore)
        loggerOn = false
    end)

    if game.GameId ~= AOT.BUILD.gameId then
        notify('GameId differs from the dumped build (' .. AOT.BUILD.gameId .. '). Paths unverified here.')
    end
end
