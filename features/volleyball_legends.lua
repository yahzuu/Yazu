-- ================================================================
--  Yazu | features/volleyball_legends.lua
--  Volleyball Legends: PlaceId 73956553001240, GameId 6931042565,
--  PlaceVersion 4166 (dump 2026-12-25, Potassium v2.7.4, universal_dumper).
--  Every path and constant below is quoted from that dump. Anything the
--  dump did not show is marked UNCONFIRMED and sits behind a runtime gate.
-- ================================================================

-- >>> PURE  (no Roblox globals; plain Luau, testable without the game)
local Pure = {}

-- [confirmed | ReplicatedStorage.Configuration.Game.Physics | dump 2026-12-25]
-- Common.Physics.calculateBallPhysics integrates v = v - Vector3.new(0,1,0) * dt * Gravity.
Pure.GRAVITY        = 17
Pure.BOUNCINESS     = 0.9
Pure.FRICTION       = 0.7
Pure.BALL_RADIUS    = 1.2835

-- [confirmed | ReplicatedStorage.Common.Physics.canInteract | dump 2026-12-25]
-- The server runs the same canInteract: distance from character must be under
-- 20 studs (30 for Dive), or the Interact call is dropped. Expanding the client
-- hitbox past that buys nothing.
Pure.SERVER_REACH   = 20
Pure.DIVE_REACH     = 30

-- [confirmed | ReplicatedStorage.Configuration.Game.Ball | dump 2026-12-25]
Pure.DEBOUNCE       = 0.25   -- Ball.Debounce
Pure.DEBOUNCE_DIST  = 10     -- Ball.DebounceDistance
Pure.DEFAULT_HITBOX = 0.3    -- Ball.DefaultHitboxDuration

-- Ballistic position after t seconds, gravity only (no bounce, no net).
function Pure.predict(px, py, pz, vx, vy, vz, t, g)
    g = g or Pure.GRAVITY
    return px + vx * t, py + vy * t - 0.5 * g * t * t, pz + vz * t
end

-- Time at which a ball at (px,py,pz) with velocity (vx,vy,vz) crosses height gy
-- on the way down. Returns nil when it never gets there.
function Pure.timeToHeight(py, vy, gy, g)
    g = g or Pure.GRAVITY
    local a, b, c = -0.5 * g, vy, py - gy
    local disc = b * b - 4 * a * c
    if disc < 0 then return nil end
    local s = math.sqrt(disc)
    local t1, t2 = (-b - s) / (2 * a), (-b + s) / (2 * a)
    local t = math.max(t1, t2)
    if t < 0 then return nil end
    return t
end

-- Landing point on a floor at height gy. Returns x, z, t or nil.
function Pure.landing(px, py, pz, vx, vy, vz, gy, g)
    local t = Pure.timeToHeight(py, vy, gy, g)
    if not t then return nil end
    return px + vx * t, pz + vz * t, t
end

-- Earliest moment inside `horizon` seconds at which the ball comes within
-- `reach` studs of a point that is treated as fixed. Stepped, not solved:
-- the ball's own controller re-integrates every RenderStepped, so a closed
-- form would drift anyway. Returns t, dist, bx, by, bz or nil.
function Pure.closestApproach(px, py, pz, vx, vy, vz, tx, ty, tz, reach, horizon, step, g)
    step = step or (1 / 60)
    horizon = horizon or 3
    local bestT, bestD, bx, by, bz
    local t = 0
    while t <= horizon do
        local x, y, z = Pure.predict(px, py, pz, vx, vy, vz, t, g)
        local dx, dy, dz = x - tx, y - ty, z - tz
        local d = math.sqrt(dx * dx + dy * dy + dz * dz)
        if not bestD or d < bestD then bestT, bestD, bx, by, bz = t, d, x, y, z end
        if d <= reach then return t, d, x, y, z end
        t = t + step
    end
    if bestD and bestD <= reach then return bestT, bestD, bx, by, bz end
    return nil
end

-- Which move the game would accept for this ball, given where it is relative to
-- the character. Names are the ActionName keys of ReplicatedStorage.Configuration.Actions:
-- Spike / Block / JumpSet are IsAerial = true, Bump / Set / Dive are IsAerial = false.
-- Returns move, isAerial.
function Pure.chooseMove(opts)
    local dy          = opts.dy or 0            -- ball Y minus root Y at contact
    local flat        = opts.flat or 0          -- horizontal distance at contact
    local jumping     = opts.jumping == true
    local onMySide    = opts.onMySide ~= false  -- ball is on my half at contact
    local nearNet     = opts.nearNet == true
    local allowDive   = opts.allowDive ~= false
    local reach       = opts.reach or Pure.SERVER_REACH

    if jumping then
        if nearNet and not onMySide then return 'Block', true end
        if dy > 1.5 then return 'Spike', true end
        return 'JumpSet', true
    end
    if allowDive and flat > reach * 0.75 and flat <= Pure.DIVE_REACH then
        return 'Dive', false
    end
    if dy > 4.5 then return 'Set', false end
    return 'Bump', false
end

-- Tilt vector the client hands to BallService:Interact. Values.TiltDirection is a
-- Vector3 and TiltController.CharTilter rounds each component, so a unit vector in
-- world space is what the game itself produces. Returns x, y, z.
function Pure.tiltToward(fromX, fromZ, toX, toZ)
    local dx, dz = toX - fromX, toZ - fromZ
    local m = math.sqrt(dx * dx + dz * dz)
    if m < 1e-4 then return 0, 0, 0 end
    return dx / m, 0, dz / m
end

-- Of the four corners of the opponent half, the one furthest from every opponent.
-- corners = { {x=, z=} }, foes = { {x=, z=} }. Returns the corner table or nil.
function Pure.openestCorner(corners, foes)
    local best, bestScore
    for _, c in ipairs(corners) do
        local nearest
        for _, f in ipairs(foes) do
            local dx, dz = c.x - f.x, c.z - f.z
            local d = math.sqrt(dx * dx + dz * dz)
            if not nearest or d < nearest then nearest = d end
        end
        local score = nearest or math.huge
        if not bestScore or score > bestScore then best, bestScore = c, score end
    end
    return best, bestScore
end
-- <<< PURE

return function(State, Tabs, Services, Library)

local Tab = Tabs.Volleyball
if not Tab then return end

local RunService  = Services.RunService
local Players     = Services.Players
local LocalPlayer = Services.LocalPlayer
local RepStorage  = game:GetService('ReplicatedStorage')
local RepFirst    = game:GetService('ReplicatedFirst')
local Collection  = game:GetService('CollectionService')
local UIS         = game:GetService('UserInputService')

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
--  GAME MODULES (dump paths, each one optional at runtime)
-- ================================================================
-- ReplicatedStorage.Packages.Knit                       Knit.GetController / GetService
-- ReplicatedStorage.Tools.Hitbox                        get({Special, MoveId}) -> {Offset, Size, DebugColor, Custom}
-- ReplicatedStorage.Common.Physics                      isPositionInCourt, canInteract, calculateFloorHeight
-- ReplicatedStorage.Configuration.Game                  Physics.Gravity, Ball.*
-- ReplicatedFirst.Controllers.GameController.Handlers   States (cells) and Values (TiltDirection, MovementDirection)
-- ...GameController.Actions.Binding.Registry.Jump       onJumpRequest(InputState)
-- ...GameController.Actions.Binding.Registry.Toss       onTossRequest(InputState)  -- two presses = serve
local function tryRequire(path)
    local node = game
    for part in string.gmatch(path, '[^%.]+') do
        if node == game then
            local ok, svc = pcall(function() return game:GetService(part) end)
            node = ok and svc or nil
        else
            node = node and node:FindFirstChild(part) or nil
        end
        if not node then return nil end
    end
    local ok, mod = pcall(require, node)
    if ok then return mod end
    return nil
end

local Knit     = tryRequire('ReplicatedStorage.Packages.Knit')
local HitboxMod= tryRequire('ReplicatedStorage.Tools.Hitbox')
local PhysicsM = tryRequire('ReplicatedStorage.Common.Physics')
local GameCfg  = tryRequire('ReplicatedStorage.Configuration.Game')
local Handlers = tryRequire('ReplicatedFirst.Controllers.GameController.Handlers')
local JumpBind = tryRequire('ReplicatedFirst.Controllers.GameController.Actions.Binding.Registry.Jump')
local TossBind = tryRequire('ReplicatedFirst.Controllers.GameController.Actions.Binding.Registry.Toss')

local has_knit    = Knit ~= nil
local has_hitbox  = type(HitboxMod) == 'table' and type(HitboxMod.get) == 'function'
local has_physics = type(PhysicsM) == 'table' and type(PhysicsM.isPositionInCourt) == 'function'
local has_state   = type(Handlers) == 'table' and type(Handlers.States) == 'table' and type(Handlers.Values) == 'table'
local has_jump    = type(JumpBind) == 'table' and type(JumpBind.onJumpRequest) == 'function'
local has_toss    = type(TossBind) == 'table' and type(TossBind.onTossRequest) == 'function'

-- Gravity straight from the live config when it is readable; the dump value otherwise.
local GRAVITY = Pure.GRAVITY
if GameCfg and GameCfg.Physics and type(GameCfg.Physics.Gravity) == 'number' then
    GRAVITY = GameCfg.Physics.Gravity
end

local GameCtrl, BallCtrl
local function controllers()
    if not has_knit then return nil, nil end
    if not GameCtrl then pcall(function() GameCtrl = Knit.GetController('GameController') end) end
    if not BallCtrl then pcall(function() BallCtrl = Knit.GetController('BallController') end) end
    return GameCtrl, BallCtrl
end
task.spawn(function()
    if not has_knit then return end
    pcall(function() Knit.OnStart():await() end)
    controllers()
end)

-- States are Cell objects: calling them reads the value.
local function readState(name, default)
    if not has_state then return default end
    local cell = Handlers.States[name]
    if cell == nil then return default end
    local ok, value = pcall(cell)
    if ok then return value end
    return default
end

-- ================================================================
--  WORLD LOOKUPS
-- ================================================================
local function myChar() return LocalPlayer.Character end
local function myRoot()
    local c = myChar()
    return c and c:FindFirstChild('HumanoidRootPart') or nil
end
local function netPart()
    local tagged = Collection:GetTagged('Net')[1]
    if tagged and tagged:IsA('BasePart') then return tagged end
    local map = workspace:FindFirstChild('Map')
    local col = map and map:FindFirstChild('BallCollideOnly')
    local net = col and col:FindFirstChild('Net')
    if net and net:IsA('BasePart') then return net end
    return nil
end
local function courtPart()
    for _, v in ipairs(Collection:GetTagged('Courtlines')) do
        if v:IsA('BasePart') and v:IsDescendantOf(workspace) then return v end
    end
    return nil
end
-- Team index 1 plays the +Z half, index 2 the -Z half: Physics.isPointOnTeamSide
-- treats "point.Z < net.Z" as team 2's ground.
local function myTeamIndex()
    local team = LocalPlayer.Team
    if not team then return nil end
    local ok, idx = pcall(function() return team:GetAttribute('Index') end)
    return ok and idx or nil
end
local function onMySide(z)
    local net = netPart()
    local idx = myTeamIndex()
    if not (net and idx) then return true end
    local negative = z < net.Position.Z
    if idx == 2 then return negative end
    return not negative
end
local function balls()
    local out = {}
    for _, m in ipairs(Collection:GetTagged('Ball')) do
        local pp = m:IsA('Model') and m.PrimaryPart or (m:IsA('BasePart') and m or nil)
        if pp and m:IsDescendantOf(workspace) then out[#out + 1] = { model = m, part = pp } end
    end
    return out
end

-- Velocity: BallController.ActiveBalls[ServerId].Velocity is the number the game
-- itself integrates. Measurement is the fallback when the controller is not up.
local measured = setmetatable({}, { __mode = 'k' })
local function trackVel(part, now)
    local t = measured[part]
    local p = part.Position
    if not t or now - t.t > 0.4 then measured[part] = { p = p, t = now, v = Vector3.zero } return end
    local dt = now - t.t
    if dt < 1 / 120 then return end
    local raw = (p - t.p) / dt
    if raw.Magnitude < 500 then t.v = t.v + (raw - t.v) * (1 - math.exp(-dt / 0.05)) end
    t.p, t.t = p, now
end
local function ballVelocity(entry)
    local _, bc = controllers()
    if bc and type(bc.ActiveBalls) == 'table' then
        local id = entry.model:GetAttribute('ServerId')
        local rec = id ~= nil and bc.ActiveBalls[id] or nil
        if rec and typeof(rec.Velocity) == 'Vector3' and rec.Velocity.Magnitude > 0.01 then
            return rec.Velocity
        end
    end
    local t = measured[entry.part]
    return t and t.v or Vector3.zero
end

local function floorHeight(pos, fallback)
    if has_physics and type(PhysicsM.calculateFloorHeight) == 'function' then
        local ok, y = pcall(PhysicsM.calculateFloorHeight, pos, true)
        if ok and type(y) == 'number' then return y end
    end
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    local ex = {}
    for _, p in ipairs(Players:GetPlayers()) do if p.Character then ex[#ex + 1] = p.Character end end
    for _, b in ipairs(balls()) do ex[#ex + 1] = b.model end
    params.FilterDescendantsInstances = ex
    local hit = workspace:Raycast(pos + Vector3.new(0, 5, 0), Vector3.new(0, -200, 0), params)
    return hit and hit.Position.Y or (fallback or 0)
end

local function inCourt(pos)
    if not has_physics then return nil end
    local ok, v = pcall(PhysicsM.isPositionInCourt, pos)
    if ok then return v end
    return nil
end

-- ================================================================
--  UI
-- ================================================================
local AutoGrp   = Tab:AddLeftGroupbox('Auto')
local ServeGrp  = Tab:AddLeftGroupbox('Serve')
local AimGrp    = Tab:AddLeftGroupbox('Aim / Tilt')
local HitGrp    = Tab:AddRightGroupbox('Hitbox')
local BallGrp   = Tab:AddRightGroupbox('Ball')
local EspGrp    = Tab:AddRightGroupbox('ESP')

AutoGrp:AddToggle('VB_AutoHit', { Text = 'Auto hit', Default = false,
    Tooltip = "Plays the move the game would accept for the incoming ball (Bump / Set / Spike / Block / JumpSet / Dive) through GameController:DoMove, the same call the keybinds make." })
AutoGrp:AddSlider('VB_HitLead', { Text = 'Fire this early (ms)', Default = 60, Min = 0, Max = 250, Rounding = 0 })
AutoGrp:AddSlider('VB_HitReach', { Text = 'Contact reach (studs)', Default = 12, Min = 4, Max = 20, Rounding = 0,
    Tooltip = 'The server drops any Interact over 20 studs from your character (Physics.canInteract), so 20 is the ceiling.' })
AutoGrp:AddToggle('VB_AutoDive', { Text = 'Allow dive for far balls', Default = true })
AutoGrp:AddToggle('VB_AutoBlock', { Text = 'Block balls coming over the net', Default = false })
AutoGrp:AddToggle('VB_AutoJump', { Text = 'Auto jump to meet a high ball', Default = false,
    Tooltip = 'Spike, Block and JumpSet are aerial moves: the client refuses them unless you are already jumping.' })
AutoGrp:AddSlider('VB_JumpLead', { Text = 'Jump this early (ms)', Default = 420, Min = 100, Max = 900, Rounding = 0,
    Tooltip = 'Time from jump to spike height is not in the dump — tune it on the court. UNCONFIRMED.' })

ServeGrp:AddToggle('VB_AutoServe', { Text = 'Auto serve', Default = false,
    Tooltip = 'Runs the two-press toss the game uses: one press raises the power ball, the next sends GameService:Serve with whatever the charge bar has reached.' })
ServeGrp:AddSlider('VB_ServeCharge', { Text = 'Hold charge (ms)', Default = 900, Min = 100, Max = 2000, Rounding = 0,
    Tooltip = 'Charge rises at Game.Ball.PowerBarSpeed = 8. The charge for a given hold is UNCONFIRMED — read the bar once and set it here.' })

AimGrp:AddToggle('VB_AutoTilt', { Text = 'Auto tilt (aim the hit)', Default = false,
    Tooltip = 'Writes Handlers.Values.TiltDirection, which the client sends to BallService:Interact as TiltDirection.' })
AimGrp:AddDropdown('VB_TiltMode', { Text = 'Aim at', Default = 1, Values = { 'Open corner', 'Deepest corner', 'Cursor' } })
AimGrp:AddToggle('VB_TiltShow', { Text = 'Show the aim point', Default = true })

HitGrp:AddToggle('VB_HitboxExpand', { Text = 'Hitbox expander', Default = false,
    Tooltip = 'Scales the Size that Tools.Hitbox.get hands to the client hitbox. The server still runs canInteract, so reach past 20 studs is dropped whatever this says.' })
HitGrp:AddSlider('VB_HitboxMult', { Text = 'Size multiplier', Default = 1.6, Min = 1, Max = 3, Rounding = 2 })
HitGrp:AddSlider('VB_HitboxForward', { Text = 'Push forward (studs)', Default = 0, Min = -5, Max = 10, Rounding = 1 })
HitGrp:AddToggle('VB_DrawHitbox', { Text = 'Draw the hitbox', Default = false })

BallGrp:AddToggle('VB_Landing', { Text = 'Landing marker + in / out', Default = true })
BallGrp:AddToggle('VB_Trajectory', { Text = 'Trajectory line', Default = false })
BallGrp:AddToggle('VB_BallESP', { Text = 'Ball ESP', Default = true })

EspGrp:AddToggle('VB_PlayerESP', { Text = 'Player ESP', Default = false })
EspGrp:AddToggle('VB_ShowTeam', { Text = 'Include teammates', Default = true })

-- ================================================================
--  GUI
-- ================================================================
local guiParent
do
    local ok, h = pcall(function() return gethui and gethui() end)
    if ok and h then guiParent = h else
        local ok2, cg = pcall(function() return game:GetService('CoreGui') end)
        guiParent = ok2 and cg or LocalPlayer:WaitForChild('PlayerGui')
    end
end
local screen = Instance.new('ScreenGui')
screen.Name = 'YazuVBL'
screen.ResetOnSpawn = false
screen.Parent = guiParent
onCleanup(function() screen:Destroy() end)

local worldFolder = Instance.new('Folder')
worldFolder.Name = 'YazuVBLMarks'
worldFolder.Parent = workspace
onCleanup(function() worldFolder:Destroy() end)

local function newMark(color)
    local p = Instance.new('Part')
    p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.CastShadow = true, false, false, false, false
    p.Shape = Enum.PartType.Cylinder
    p.Size = Vector3.new(0.2, 5, 5)
    p.Material = Enum.Material.Neon
    p.Color = color
    p.Transparency = 1
    p.Parent = worldFolder
    local bb = Instance.new('BillboardGui')
    bb.AlwaysOnTop = true
    bb.Size = UDim2.fromOffset(200, 38)
    bb.StudsOffset = Vector3.new(0, 3, 0)
    bb.Adornee = p
    bb.Enabled = false
    local l = Instance.new('TextLabel')
    l.BackgroundTransparency = 1
    l.Size = UDim2.fromScale(1, 1)
    l.Font = Enum.Font.GothamBold
    l.TextSize = 13
    l.TextColor3 = color
    l.TextStrokeTransparency = 0.25
    l.Parent = bb
    bb.Parent = screen
    return { part = p, bb = bb, label = l }
end
local landMark = newMark(Color3.fromRGB(255, 215, 60))
local aimMark  = newMark(Color3.fromRGB(90, 255, 160))
local function showMark(m, pos, text, color)
    m.part.CFrame = CFrame.new(pos) * CFrame.Angles(0, 0, math.rad(90))
    m.part.Transparency = 0.35
    if color then m.part.Color = color; m.label.TextColor3 = color end
    m.bb.Enabled = text ~= nil
    if text then m.label.Text = text end
end
local function hideMark(m) m.part.Transparency = 1; m.bb.Enabled = false end

local traj = {}
local function trajSegment(i)
    local p = traj[i]
    if not p then
        p = Instance.new('Part')
        p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.CastShadow = true, false, false, false, false
        p.Material = Enum.Material.Neon
        p.Color = Color3.fromRGB(120, 200, 255)
        p.Size = Vector3.new(0.18, 0.18, 1)
        p.Parent = worldFolder
        traj[i] = p
    end
    return p
end
local function hideTrajectoryFrom(i)
    for k = i, #traj do traj[k].Transparency = 1 end
end

local hitboxDraw = Instance.new('Part')
hitboxDraw.Anchored, hitboxDraw.CanCollide, hitboxDraw.CanQuery, hitboxDraw.CanTouch, hitboxDraw.CastShadow = true, false, false, false, false
hitboxDraw.Material = Enum.Material.Neon
hitboxDraw.Color = Color3.fromRGB(255, 120, 200)
hitboxDraw.Transparency = 1
hitboxDraw.Parent = worldFolder

local esp = {}
local function setEsp(key, model, part, color, text, highlight)
    local e = esp[key]
    if not e then
        e = {}
        local bb = Instance.new('BillboardGui')
        bb.AlwaysOnTop = true
        bb.Size = UDim2.fromOffset(180, 34)
        bb.StudsOffset = Vector3.new(0, 3.2, 0)
        local l = Instance.new('TextLabel')
        l.BackgroundTransparency = 1
        l.Size = UDim2.fromScale(1, 1)
        l.Font = Enum.Font.GothamBold
        l.TextSize = 13
        l.TextStrokeTransparency = 0.3
        l.Parent = bb
        bb.Parent = screen
        e.bb, e.label = bb, l
        esp[key] = e
    end
    e.bb.Adornee = part
    e.label.Text = text
    e.label.TextColor3 = color
    if highlight then
        if not e.hl then
            e.hl = Instance.new('Highlight')
            e.hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
            e.hl.FillTransparency = 0.72
            e.hl.Parent = screen
        end
        e.hl.Adornee = model
        e.hl.FillColor, e.hl.OutlineColor = color, color
    elseif e.hl then
        e.hl:Destroy(); e.hl = nil
    end
    e.touched = true
end
local function sweepEsp()
    for k, e in pairs(esp) do
        if e.touched then e.touched = false else
            pcall(function() e.bb:Destroy() end)
            if e.hl then pcall(function() e.hl:Destroy() end) end
            esp[k] = nil
        end
    end
end

-- ================================================================
--  HITBOX EXPANDER
--  Tools.Hitbox.get({Special, MoveId}) is called once per move by
--  DoMove.Orchestrator and handed straight to ClientHitbox.new as Hitbox.
--  Style specials pass their own HitboxSize, which overrides this one.
-- ================================================================
if has_hitbox then
    local realGet = HitboxMod.get
    HitboxMod.get = function(...)
        local hb = realGet(...)
        if type(hb) ~= 'table' or not on('VB_HitboxExpand') then return hb end
        local mult = opt('VB_HitboxMult', 1.6)
        local push = opt('VB_HitboxForward', 0)
        local size = typeof(hb.Size) == 'Vector3' and hb.Size * mult or hb.Size
        local offset = hb.Offset
        if typeof(offset) == 'CFrame' and push ~= 0 then
            offset = offset * CFrame.new(0, 0, -push)
        end
        return {
            Offset     = offset,
            Size       = size,
            DebugColor = hb.DebugColor,
            Custom     = hb.Custom,
        }
    end
    onCleanup(function() HitboxMod.get = realGet end)
else
    notify('Hitbox expander off: ReplicatedStorage.Tools.Hitbox did not load', 6)
end

-- ================================================================
--  AIM TARGETS
-- ================================================================
local function opponentCorners()
    local court = courtPart()
    local net = netPart()
    if not (court and net) then return nil end
    local half = court.Size * 0.5
    local cx, cz = court.Position.X, court.Position.Z
    local idx = myTeamIndex()
    -- Opponent half sits on the far side of the net from my own.
    local mySideNegative
    if idx == 2 then mySideNegative = true elseif idx == 1 then mySideNegative = false else
        local root = myRoot()
        mySideNegative = root ~= nil and root.Position.Z < net.Position.Z
    end
    local nearZ = net.Position.Z + (mySideNegative and 3 or -3)
    local farZ  = mySideNegative and (cz + half.Z - 3) or (cz - half.Z + 3)
    local leftX, rightX = cx - half.X + 3, cx + half.X - 3
    return {
        { x = leftX,  z = farZ },
        { x = rightX, z = farZ },
        { x = leftX,  z = nearZ },
        { x = rightX, z = nearZ },
    }, court.Position.Y
end

local function opponentPositions()
    local out = {}
    local idx = myTeamIndex()
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= LocalPlayer then
            local r = p.Character and p.Character:FindFirstChild('HumanoidRootPart')
            local pidx
            if p.Team then local ok, v = pcall(function() return p.Team:GetAttribute('Index') end); pidx = ok and v or nil end
            if r and (idx == nil or pidx == nil or pidx ~= idx) then
                out[#out + 1] = { x = r.Position.X, z = r.Position.Z }
            end
        end
    end
    return out
end

local function cursorPoint()
    local cam = workspace.CurrentCamera
    if not cam then return nil end
    local loc = UIS.MouseEnabled and UIS:GetMouseLocation() or (cam.ViewportSize / 2)
    local ray = cam:ViewportPointToRay(loc.X, loc.Y)
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    local ex = { worldFolder }
    for _, p in ipairs(Players:GetPlayers()) do if p.Character then ex[#ex + 1] = p.Character end end
    for _, b in ipairs(balls()) do ex[#ex + 1] = b.model end
    params.FilterDescendantsInstances = ex
    local hit = workspace:Raycast(ray.Origin, ray.Direction * 600, params)
    return hit and hit.Position or nil
end

local function aimPoint()
    local mode = opt('VB_TiltMode', 'Open corner')
    if mode == 'Cursor' then return cursorPoint() end
    local corners, courtY = opponentCorners()
    if not corners then return nil end
    local y = courtY or 0
    if mode == 'Deepest corner' then
        local foes = opponentPositions()
        local deep = { corners[1], corners[2] }
        local best = Pure.openestCorner(deep, foes) or deep[1]
        return Vector3.new(best.x, y, best.z)
    end
    local best = Pure.openestCorner(corners, opponentPositions()) or corners[1]
    return Vector3.new(best.x, y, best.z)
end

local function applyTilt(point)
    if not (has_state and point) then return end
    local root = myRoot()
    if not root then return end
    local tx, ty, tz = Pure.tiltToward(root.Position.X, root.Position.Z, point.X, point.Z)
    Handlers.Values.TiltDirection = Vector3.new(tx, ty, tz)
end

-- ================================================================
--  AUTO MOVES
-- ================================================================
local lastMove, lastJump, lastServe = 0, 0, 0

local function doMove(move, isAerial)
    local gc = select(1, controllers())
    if not gc or type(gc.DoMove) ~= 'function' then return false end
    local payload = {
        ActionName = move,
        IsAerial   = isAerial,
        InputState = Enum.UserInputState.Begin,
        Input      = nil,
        Metadata   = {},
    }
    task.spawn(function() pcall(function() gc:DoMove(payload) end) end)
    return true
end

local function doJump()
    if not has_jump then return false end
    task.spawn(function() pcall(JumpBind.onJumpRequest, Enum.UserInputState.Begin) end)
    return true
end

-- The serve is two presses of the Toss action: the first raises the power ball,
-- the second calls GameService:Serve with the charge the bar has reached.
local serveRunning = false
local function doServe()
    if not has_toss or serveRunning then return false end
    serveRunning = true
    task.spawn(function()
        local ok = pcall(function()
            TossBind.onTossRequest(Enum.UserInputState.Begin)
            task.wait(math.max(0.1, opt('VB_ServeCharge', 900) / 1000))
            TossBind.onTossRequest(Enum.UserInputState.Begin)
        end)
        if not ok then notify('Auto serve: the toss binding rejected the call', 4) end
        task.wait(1.0)
        serveRunning = false
    end)
    return true
end
onCleanup(function() serveRunning = false end)

-- ================================================================
--  MAIN LOOP
-- ================================================================
local espAcc = 0
local TEAM_MINE, TEAM_FOE = Color3.fromRGB(90, 160, 255), Color3.fromRGB(255, 90, 90)

connect(RunService.Heartbeat, function(dt)
    local now = os.clock()
    local list = balls()
    for _, b in ipairs(list) do trackVel(b.part, now) end

    local root = myRoot()
    local playing = readState('IsPlaying', true)
    local jumping = readState('IsJumping', false) == true
    local busy    = readState('IsBusy', false) == true
    local serving = readState('IsServing', false) == true

    -- pick the live ball: the one that is moving and will reach us soonest
    local target, targetVel, targetT, targetPos
    if root then
        for _, b in ipairs(list) do
            local v = ballVelocity(b)
            local p = b.part.Position
            local t, _, bx, by, bz = Pure.closestApproach(
                p.X, p.Y, p.Z, v.X, v.Y, v.Z,
                root.Position.X, root.Position.Y, root.Position.Z,
                opt('VB_HitReach', 12), 3, 1 / 60, GRAVITY)
            if t and (not targetT or t < targetT) then
                target, targetVel, targetT = b, v, t
                targetPos = Vector3.new(bx, by, bz)
            end
        end
    end

    -- aim
    local aim
    if on('VB_AutoTilt') then
        aim = aimPoint()
        if aim then applyTilt(aim) end
    end
    if aim and on('VB_TiltShow') then
        showMark(aimMark, Vector3.new(aim.X, floorHeight(aim, aim.Y) + 0.2, aim.Z), 'AIM', Color3.fromRGB(90, 255, 160))
    else
        hideMark(aimMark)
    end

    -- auto serve
    if on('VB_AutoServe') and serving and playing and not busy and now - lastServe > 2.0 then
        if doServe() then lastServe = now end
    end

    -- auto jump, ahead of the contact so the aerial moves are legal
    if on('VB_AutoJump') and root and target and targetT and playing and not jumping and not serving then
        local lead = opt('VB_JumpLead', 420) / 1000
        local dy = targetPos.Y - root.Position.Y
        if dy > 3 and targetT <= lead and now - lastJump > 0.6 then
            if doJump() then lastJump = now end
        end
    end

    -- auto hit
    if on('VB_AutoHit') and root and target and targetT and playing and not busy and not serving then
        local lead = opt('VB_HitLead', 60) / 1000
        if targetT <= lead then
            local flat = (Vector3.new(targetPos.X, 0, targetPos.Z) - Vector3.new(root.Position.X, 0, root.Position.Z)).Magnitude
            local net = netPart()
            local nearNet = net ~= nil and math.abs(targetPos.Z - net.Position.Z) < 12
            local move, aerial = Pure.chooseMove({
                dy        = targetPos.Y - root.Position.Y,
                flat      = flat,
                jumping   = jumping,
                onMySide  = onMySide(targetPos.Z),
                nearNet   = nearNet and on('VB_AutoBlock'),
                allowDive = on('VB_AutoDive'),
                reach     = opt('VB_HitReach', 12),
            })
            if now - lastMove > Pure.DEBOUNCE then
                if doMove(move, aerial) then lastMove = now end
            end
        end
    end

    -- hitbox drawing follows the character the way ClientHitbox builds it
    if on('VB_DrawHitbox') and root and has_hitbox then
        local okHb, hb = pcall(HitboxMod.get, { Special = nil, MoveId = jumping and 'Spike' or 'Bump' })
        if okHb and type(hb) == 'table' and typeof(hb.Size) == 'Vector3' and typeof(hb.Offset) == 'CFrame' then
            hitboxDraw.Size = hb.Size
            hitboxDraw.CFrame = root.CFrame * hb.Offset
            hitboxDraw.Transparency = 0.75
        else
            hitboxDraw.Transparency = 1
        end
    else
        hitboxDraw.Transparency = 1
    end

    espAcc = espAcc + dt
    if espAcc < 1 / 20 then return end
    espAcc = 0

    -- landing marker, in / out call, trajectory
    local shown = 0
    local flying
    for _, b in ipairs(list) do
        local v = ballVelocity(b)
        if v.Magnitude > 3 then flying = flying or { entry = b, vel = v } end
        if on('VB_BallESP') then
            local txt = 'BALL'
            if root then txt = txt .. string.format(' [%d]', math.floor((b.part.Position - root.Position).Magnitude + 0.5)) end
            setEsp(b.model, b.model, b.part, Color3.fromRGB(255, 215, 60), txt, true)
        end
    end

    if flying and (on('VB_Landing') or on('VB_Trajectory')) then
        local p = flying.entry.part.Position
        local v = flying.vel
        local gy = floorHeight(p, p.Y - 5)
        local x, z, t = Pure.landing(p.X, p.Y, p.Z, v.X, v.Y, v.Z, gy + Pure.BALL_RADIUS, GRAVITY)
        if on('VB_Trajectory') then
            local steps = 24
            local horizon = math.min(t or 2, 3)
            local prev = p
            for i = 1, steps do
                local tt = horizon * (i / steps)
                local px, py, pz = Pure.predict(p.X, p.Y, p.Z, v.X, v.Y, v.Z, tt, GRAVITY)
                local cur = Vector3.new(px, py, pz)
                local seg = trajSegment(i)
                local mid = (prev + cur) * 0.5
                local len = (cur - prev).Magnitude
                if len > 0.01 then
                    seg.Size = Vector3.new(0.18, 0.18, len)
                    seg.CFrame = CFrame.lookAt(mid, cur)
                    seg.Transparency = 0.25
                else
                    seg.Transparency = 1
                end
                prev = cur
                shown = i
            end
        end
        hideTrajectoryFrom(shown + 1)
        if x and on('VB_Landing') then
            local pos = Vector3.new(x, gy + 0.2, z)
            local call = inCourt(Vector3.new(x, gy + Pure.BALL_RADIUS, z))
            local label
            local colour = Color3.fromRGB(255, 215, 60)
            if call == true then label = string.format('IN  %.2fs', t); colour = Color3.fromRGB(90, 255, 140)
            elseif call == false then label = string.format('OUT  %.2fs', t); colour = Color3.fromRGB(255, 100, 100)
            else label = string.format('LANDS %.2fs', t) end
            if root then
                local reachMe = (Vector3.new(x, 0, z) - Vector3.new(root.Position.X, 0, root.Position.Z)).Magnitude
                label = label .. string.format('\n%.0f studs from you', reachMe)
            end
            showMark(landMark, pos, label, colour)
        else
            hideMark(landMark)
        end
    else
        hideMark(landMark)
        hideTrajectoryFrom(1)
    end

    -- player ESP
    if on('VB_PlayerESP') then
        local idx = myTeamIndex()
        for _, p in ipairs(Players:GetPlayers()) do
            local c = p.Character
            local r = c and c:FindFirstChild('HumanoidRootPart')
            if r and p ~= LocalPlayer then
                local pidx
                if p.Team then local ok, v = pcall(function() return p.Team:GetAttribute('Index') end); pidx = ok and v or nil end
                local mate = idx ~= nil and pidx ~= nil and pidx == idx
                if not mate or on('VB_ShowTeam') then
                    local txt = p.DisplayName
                    if root then txt = txt .. string.format(' [%d]', math.floor((r.Position - root.Position).Magnitude + 0.5)) end
                    setEsp(p, c, r, mate and TEAM_MINE or TEAM_FOE, txt, true)
                end
            end
        end
    end

    sweepEsp()
end)

if not has_state then notify('Auto tilt off: GameController.Handlers did not load', 6) end
if not has_knit then notify('Auto hit off: Knit did not load, DoMove is unreachable', 6) end
if not has_toss then notify('Auto serve off: the Toss binding did not load', 6) end
notify('Yazu Volleyball Legends loaded', 3)

end
