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
            ['Machine Gun Blows'] = { cd = 20, hold = 0.06 },
            ['Laser Pulsar'] = { cd = 14, hold = 1.2, fallbackKey = 'R' },
            ['Missle Shower'] = { cd = 19, hold = 1.2, fallbackKey = 'X' },
            ['Self Repair'] = { cd = 25, hold = 1.5, fallbackKey = 'Z' },
        },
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
            local nextPos, arrived = Pure.stepToward(toPos(hrp.Position), goal, speed, dt)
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

    local function aimAt(p)
        local cam = workspace.CurrentCamera
        if not cam or not Pure.validPos(p) then return end
        local v = toV3(p)
        cam.CFrame = CFrame.lookAt(cam.CFrame.Position, v)
        if type(mousemoveabs) == 'function' then
            local sp, onScreen = cam:WorldToViewportPoint(v)
            if onScreen then pcall(mousemoveabs, sp.X, sp.Y) end
        end
    end

    local function pressKey(name, hold)
        local code = Enum.KeyCode[name]
        if not code then return false end
        pcall(function()
            VirtualInputManager:SendKeyEvent(true, code, false, game)
            task.wait(hold)
            VirtualInputManager:SendKeyEvent(false, code, false, game)
        end)
        return true
    end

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
        if type(_G.canuse) == 'boolean' and _G.canuse == false then return false end
        local order = chosenSkills()
        local now = os.clock()
        local name = Pure.nextReady(order, readyAt, now)
        if not name then return false end
        if type(_G.StamCheck) == 'function' then
            local ok, enough = pcall(_G.StamCheck, name)
            if ok and enough == false then return false end
        end
        local key = skillKey(name)
        if not key then
            readyAt[name] = now + 5 -- no bound key found; retry later
            return false
        end
        if targetPos then aimAt(targetPos) end
        readyAt[name] = now + skillCooldown(name) + 0.5
        pressKey(key, CFG.SKILLS[name].hold)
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
            local nextPos = Pure.stepToward(toPos(hrp.Position), goal, o.speed, dt)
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
    Travel:AddSlider('GAIslandLift', { Text = 'Arrive height above point', Default = 60, Min = 5, Max = 300, Rounding = 0 })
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
        _G.allowJumpWhileStunned = true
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
            hrp.AssemblyLinearVelocity = Vector3.new(dir.X * p, p * 0.9, dir.Z * p)
        end
    end)

    local jesusPart
    local rayParams = RaycastParams.new()
    rayParams.IgnoreWater = false
    rayParams.FilterType = Enum.RaycastFilterType.Exclude
    local function jesusTick()
        local char, hrp = character(), root()
        if not char or not hrp then return end
        rayParams.FilterDescendantsInstances = { char, jesusPart }
        local hit = workspace:Raycast(hrp.Position + Vector3.new(0, 4, 0), Vector3.new(0, -60, 0), rayParams)
        if hit and hit.Material == Enum.Material.Water then
            if not jesusPart then
                jesusPart = Instance.new('Part')
                jesusPart.Name = 'GAWaterWalk'
                jesusPart.Size = Vector3.new(16, 1, 16)
                jesusPart.Anchored = true
                jesusPart.Transparency = 1
                jesusPart.Parent = workspace
            end
            jesusPart.CanCollide = true
            jesusPart.CFrame = CFrame.new(hrp.Position.X, hit.Position.Y - 0.5, hrp.Position.Z)
        elseif jesusPart then
            jesusPart.CanCollide = false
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
        hrp.AssemblyLinearVelocity = d.Magnitude > 0 and d.Unit * Options.GAFlySpeed.Value or Vector3.zero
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
        if Toggles.GAJesus.Value then jesusTick() elseif jesusPart then jesusPart.CanCollide = false end
        if status ~= shownStatus then
            shownStatus = status
            statusLabel:SetText('Status: ' .. status)
        end
    end)

    -- panic: every GA toggle off, all glides cancelled
    Cfg:AddButton({ Text = 'GPO+ panic stop', Func = function()
        travelGen = travelGen + 1
        for _, id in ipairs(created) do
            if Toggles[id] and Toggles[id].Value then Toggles[id]:SetValue(false) end
        end
        setStatus('stopped')
    end })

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
        if jesusPart then pcall(function() jesusPart:Destroy() end) end
    end)

    if game.PlaceId ~= CFG.BUILD.placeId then
        notify('PlaceId differs from the dumped build (' .. CFG.BUILD.placeId .. '). Paths unverified here.')
    end
end
