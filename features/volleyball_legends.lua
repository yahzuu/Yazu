-- ================================================================
--  Yazu | features/volleyball_legends.lua
--  Volleyball Legends: PlaceId 73956553001240, GameId 6931042565,
--  PlaceVersion 4166 (dump 2026-12-25, Potassium v2.7.4, universal_dumper).
--
--  v4 — ranked pass: never bump (Set or Dive on every standing receive),
--  dive first on anything at or above Game.Ball.HardHitVelocity, the move's
--  own Duration passed through the payload so a dive hitbox lives its full
--  1.2 s, firing early so the box is already open when the ball arrives,
--  charged moves through Registry.DoMove.onMoveRequest, and serve types.
--
--  v3.2 — stops swinging at a dead ball (the IsBallInPlay attribute is what
--  is false during the point celebration), dives only at balls that are
--  genuinely out of standing range, refuses a spike under the top of the net
--  so the game stops calling TOO LOW, and holds every aim point further
--  inside the lines.
--
--  v3.1 — cursor aim was taking the first surface the camera ray touched,
--  which with the mouse locked is your own floor a few studs ahead; it now
--  crosses the ray with the court plane and clamps into the opponent half,
--  which also means corners and cursor share one definition of the half.
--  Plus the status panel shows the raw round states, and a switch to ignore
--  them when one of them is what is holding auto hit back.
--
--  v3 — the loop is three guarded steps instead of one body. In v2 a single
--  throw anywhere in that body killed every feature below the throwing line
--  for the rest of the session, silently: auto hit, the ESP, the markers and
--  the panel could all go dark while the aim hook, which lives outside the
--  loop, kept working. Each step now reports its own error in the panel and
--  the other two carry on. Also: a guard against a second hub execute
--  leaving the first instance's GUI behind.
--
--  v2.2 — a status panel that says what the script sees and why a hit did or
--  did not fire; anti-out now off by default and only trusted when a
--  Courtlines part exists; the trajectory no longer needs the landing solve
--  to succeed; jump serve added.
--
--  v2.1 — court sides were inverted in v2: Physics.isPointOnTeamSide
--  gives team 1 the half below the net on Z, so every aim point, the
--  block choice, anti-out and the walk-to-landing were using the wrong
--  half. Pure.sideIsBelowNet now owns that rule in one place.
--
--  v2 — three fixes and five additions over the first cut:
--    * tilt is written into the BallService:Interact payload, not into
--      Handlers.Values on a timer. Jump.Physics._handleTilt overwrites
--      Values.TiltDirection every Heartbeat while you are airborne, so the
--      old per-frame write was in a race it usually lost.
--    * tilt now has the shape the game sends: MoveDirection + (0,1,0),
--      i.e. a horizontal unit vector with Y = 1, not a flat Y = 0 vector.
--    * the drawn hitbox is anchored the way ClientHitbox anchors the real
--      one: Character.PrimaryPart.CFrame * tiltRotation * Offset. Using the
--      root CFrame alone is what made it look detached while leaning.
--    * auto serve is driven off IsPowerBallVisible and the charge bar, and
--      auto hit is locked out for a moment after a serve so the script
--      stops eating its own toss.
-- ================================================================

-- >>> PURE  (no Roblox globals; plain Luau, testable without the game)
local Pure = {}

-- [confirmed | ReplicatedStorage.Configuration.Game.Physics | dump 2026-12-25]
Pure.GRAVITY        = 17
Pure.BOUNCINESS     = 0.9
Pure.FRICTION       = 0.7
Pure.BALL_RADIUS    = 1.2835

-- [confirmed | ReplicatedStorage.Common.Physics.canInteract | dump 2026-12-25]
-- The server runs the same canInteract: over 20 studs from the character
-- (30 for Dive) the Interact is dropped.
Pure.SERVER_REACH   = 20
Pure.DIVE_REACH     = 30

-- [confirmed | ReplicatedStorage.Configuration.Game.Ball | dump 2026-12-25]
Pure.DEBOUNCE       = 0.25
Pure.DEBOUNCE_DIST  = 10
Pure.DEFAULT_HITBOX = 0.3
Pure.HARD_HIT       = 49    -- Game.Ball.HardHitVelocity
-- Game.Ball.<Move>.Duration, where the move declares one
Pure.MOVE_DURATION  = { Dive = 1.2, Block = 3, JumpSet = 0.5 }
-- Actions entries carrying CanBeAdvanced = true
Pure.ADVANCED       = { Bump = true, Set = true, JumpSet = true }

-- [confirmed | Actions.Move.Jump.Physics._handleTilt | dump 2026-12-25]
-- Values.TiltDirection = Humanoid.MoveDirection + Vector3.new(0, 1, 0)
Pure.TILT_Y         = 1

function Pure.predict(px, py, pz, vx, vy, vz, t, g)
    g = g or Pure.GRAVITY
    return px + vx * t, py + vy * t - 0.5 * g * t * t, pz + vz * t
end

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

function Pure.landing(px, py, pz, vx, vy, vz, gy, g)
    local t = Pure.timeToHeight(py, vy, gy, g)
    if not t then return nil end
    return px + vx * t, pz + vz * t, t
end

-- Earliest moment inside `horizon` at which the ball comes within `reach` of a
-- point treated as fixed. Stepped, because the ball controller re-integrates
-- every RenderStepped and a closed form drifts off it.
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

-- ActionName keys of ReplicatedStorage.Configuration.Actions. Spike / Block /
-- JumpSet are IsAerial = true; Bump / Set / Dive are IsAerial = false.
-- opts.contactY and opts.spikeFloorY are world heights: a spike is only
-- chosen when the ball is met above the top of the net plus a margin. The
-- game's own TOO LOW rule is server side and its exact threshold is
-- UNCONFIRMED, so the net top is used as the stand-in and the margin is
-- exposed. Below that line an airborne contact becomes a JumpSet, which is
-- the move the game accepts at that height.
function Pure.chooseMove(opts)
    local dy          = opts.dy or 0
    local flat        = opts.flat or 0
    local jumping     = opts.jumping == true
    local onMySide    = opts.onMySide ~= false
    local nearNet     = opts.nearNet == true
    local allowDive   = opts.allowDive ~= false
    local diveFrom    = opts.diveFrom or 16
    local contactY    = opts.contactY
    local spikeFloorY = opts.spikeFloorY
    local neverBump   = opts.neverBump == true
    local ballSpeed   = opts.ballSpeed or 0
    local hardHit     = opts.hardHit or Pure.HARD_HIT

    local highEnough = true
    if contactY ~= nil and spikeFloorY ~= nil then
        highEnough = contactY >= spikeFloorY
    end

    if jumping then
        if nearNet and not onMySide then return 'Block', true end
        if dy > 1.5 and highEnough then return 'Spike', true end
        return 'JumpSet', true
    end

    -- Receiving a hard ball: Dive carries the larger hitbox and, with its own
    -- Duration passed through, the longer-lived one. Game.Ball.HardHitVelocity
    -- is the game's own name for "this one was hit hard".
    local incomingHard = ballSpeed >= hardHit
    local diveRange = incomingHard and diveFrom * 0.5 or diveFrom
    -- A hard ball is worth diving at up to shoulder height, since that is
    -- where a spike arrives; an ordinary ball has to be low, which is what
    -- keeps the dive off balls you could simply walk to.
    local diveMaxDy = incomingHard and 4.5 or 2.5
    if allowDive and dy < diveMaxDy and flat > diveRange and flat <= Pure.DIVE_REACH then
        return 'Dive', false
    end

    if dy > 4.5 then return 'Set', false end
    -- Bump is the move that reads worst and controls least; Set is the
    -- standing alternative the game accepts at the same heights.
    if neverBump then return 'Set', false end
    return 'Bump', false
end

-- How long the client hitbox for a move stays alive, from the game's own
-- config: ClientHitbox passes context.Duration to Debris, falling back to
-- Game.Ball.DefaultHitboxDuration. Passing the move's own Duration in the
-- DoMove payload is what keeps a dive hitbox open for its full life.
-- [confirmed | ReplicatedStorage.Configuration.Game.Ball | dump 2026-12-25]
function Pure.moveDuration(move, cfg)
    cfg = cfg or Pure.MOVE_DURATION
    return cfg[move] or Pure.DEFAULT_HITBOX
end

-- Fire early enough that the hitbox is already open when the ball arrives,
-- but never so early that it has died by then. Returns the lead in seconds.
function Pure.earlyLead(duration, baseLead, safety)
    safety = safety or 0.06
    local usable = math.max(0, duration - safety)
    return math.max(baseLead, usable)
end

-- The vector the client puts in the Interact payload as TiltDirection:
-- a horizontal unit vector toward the target with Y = 1. Returns x, y, z.
function Pure.tiltToward(fromX, fromZ, toX, toZ, yComponent)
    local y = yComponent or Pure.TILT_Y
    local dx, dz = toX - fromX, toZ - fromZ
    local m = math.sqrt(dx * dx + dz * dz)
    if m < 1e-4 then return 0, y, 0 end
    return dx / m, y, dz / m
end

-- Horizontal unit vector, for LookVector rewrites. Returns x, y, z.
function Pure.lookToward(fromX, fromZ, toX, toZ)
    local dx, dz = toX - fromX, toZ - fromZ
    local m = math.sqrt(dx * dx + dz * dz)
    if m < 1e-4 then return 0, 0, 1 end
    return dx / m, 0, dz / m
end

-- Which half of the court a team owns, read out of Physics.isPointOnTeamSide:
--   allowed = (not belowNet or Index ~= 2) and (belowNet or Index ~= 1)
-- so team 1 may only touch the ball where Z < net.Z, and team 2 only where
-- Z > net.Z. Team 1's own half is therefore the one below the net on Z.
-- [confirmed | ReplicatedStorage.Common.Physics.isPointOnTeamSide | dump 2026-12-25]
function Pure.sideIsBelowNet(teamIndex)
    return teamIndex == 1
end

-- True when a point is on the half belonging to teamIndex.
function Pure.pointIsOwnSide(teamIndex, pointZ, netZ)
    local belowNet = pointZ < netZ
    if Pure.sideIsBelowNet(teamIndex) then return belowNet end
    return not belowNet
end

-- Where a camera ray crosses a horizontal plane. Returns x, z, t or nil when
-- the ray is parallel to the plane or crosses it behind the camera.
function Pure.rayPlaneY(ox, oy, oz, dx, dy, dz, planeY)
    if math.abs(dy) < 1e-6 then return nil end
    local t = (planeY - oy) / dy
    if t <= 0 then return nil end
    return ox + dx * t, oz + dz * t, t
end

function Pure.clampToRect(x, z, minX, maxX, minZ, maxZ)
    return math.clamp(x, minX, maxX), math.clamp(z, minZ, maxZ)
end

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

-- Grow a hitbox forward instead of around its own centre, so the extra depth
-- lands in front of the character rather than behind it. Returns newSize,
-- forwardShift (studs to push the offset along -Z, the look direction).
function Pure.expandForward(sizeX, sizeY, sizeZ, mult, push)
    mult = mult or 1
    push = push or 0
    local nx, ny, nz = sizeX * mult, sizeY * mult, sizeZ * mult
    local shift = (nz - sizeZ) * 0.5 + push
    return nx, ny, nz, shift
end

-- Rolling mean, used to learn the jump-to-apex time from live jumps.
function Pure.rollingMean(current, sample, count)
    if not current or count <= 1 then return sample end
    local n = math.min(count, 12)
    return current + (sample - current) / n
end
-- <<< PURE

return function(State, Tabs, Services, Library)

local Tab = Tabs.Volleyball
if not Tab then return end

local RunService  = Services.RunService
local Players     = Services.Players
local LocalPlayer = Services.LocalPlayer
local RepStorage  = game:GetService('ReplicatedStorage')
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
local function tryRequire(path)
    local node = game
    local first = true
    for part in string.gmatch(path, '[^%.]+') do
        if first then
            local ok, svc = pcall(function() return game:GetService(part) end)
            node = ok and svc or nil
            first = false
        else
            node = node and node:FindFirstChild(part) or nil
        end
        if not node then return nil end
    end
    local ok, mod = pcall(require, node)
    if ok then return mod end
    return nil
end

local GC_ACTIONS = 'ReplicatedFirst.Controllers.GameController.Actions'
local Knit      = tryRequire('ReplicatedStorage.Packages.Knit')
local HitboxMod = tryRequire('ReplicatedStorage.Tools.Hitbox')
local TiltJoint = tryRequire('ReplicatedStorage.Tools.TiltJoint')
local PhysicsM  = tryRequire('ReplicatedStorage.Common.Physics')
local GameCfg   = tryRequire('ReplicatedStorage.Configuration.Game')
local Handlers  = tryRequire('ReplicatedFirst.Controllers.GameController.Handlers')
local Components= tryRequire('ReplicatedFirst.Controllers.GameController.Components')
local MoveGame  = tryRequire(GC_ACTIONS .. '.Move.DoMove.Game')
local MoveBind  = tryRequire(GC_ACTIONS .. '.Binding.Registry.DoMove')
local JumpBind  = tryRequire(GC_ACTIONS .. '.Binding.Registry.Jump')
local TossBind  = tryRequire(GC_ACTIONS .. '.Binding.Registry.Toss')

local has_knit   = Knit ~= nil
local has_hitbox = type(HitboxMod) == 'table' and type(HitboxMod.get) == 'function'
local has_tilt   = type(TiltJoint) == 'table' and type(TiltJoint.get) == 'function'
local has_phys   = type(PhysicsM) == 'table' and type(PhysicsM.isPositionInCourt) == 'function'
local has_state  = type(Handlers) == 'table' and type(Handlers.States) == 'table' and type(Handlers.Values) == 'table'
local has_power  = type(Components) == 'table' and type(Components.Power) == 'table'
local has_skip   = type(MoveGame) == 'table' and type(MoveGame.isHitboxSkipped) == 'function'
local has_bind   = type(MoveBind) == 'table' and type(MoveBind.onMoveRequest) == 'function'
local has_jump   = type(JumpBind) == 'table' and type(JumpBind.onJumpRequest) == 'function'
local has_toss   = type(TossBind) == 'table' and type(TossBind.onTossRequest) == 'function'

local GRAVITY = Pure.GRAVITY
if GameCfg and GameCfg.Physics and type(GameCfg.Physics.Gravity) == 'number' then
    GRAVITY = GameCfg.Physics.Gravity
end

local GameCtrl, BallCtrl, BallSvc, GameSvc
local function controllers()
    if not has_knit then return nil, nil end
    if not GameCtrl then pcall(function() GameCtrl = Knit.GetController('GameController') end) end
    if not BallCtrl then pcall(function() BallCtrl = Knit.GetController('BallController') end) end
    return GameCtrl, BallCtrl
end

local function readState(name, default)
    if not has_state then return default end
    local cell = Handlers.States[name]
    if cell == nil then return default end
    local ok, value = pcall(cell)
    if ok then return value end
    return default
end

local function powerCharge()
    if not has_power then return nil end
    local ok, v = pcall(function() return Components.Power:get() end)
    if ok and type(v) == 'number' then return v end
    local ok2, v2 = pcall(function() return Components.Power:getCharge() end)
    if ok2 and type(v2) == 'number' then return v2 end
    return nil
end

-- ================================================================
--  WORLD LOOKUPS
-- ================================================================
local function myChar() return LocalPlayer.Character end
local function myRoot()
    local c = myChar()
    return c and c:FindFirstChild('HumanoidRootPart') or nil
end
local function myHumanoid()
    local c = myChar()
    return c and c:FindFirstChildOfClass('Humanoid') or nil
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
local function myTeamIndex()
    local team = LocalPlayer.Team
    if not team then return nil end
    local ok, idx = pcall(function() return team:GetAttribute('Index') end)
    return ok and idx or nil
end
-- Physics.isPointOnTeamSide reads "point.Z < net.Z" as team 2's ground.
local function onMySide(z)
    local net = netPart()
    local idx = myTeamIndex()
    if not (net and idx) then return true end
    return Pure.pointIsOwnSide(idx, z, net.Position.Z)
end
-- [confirmed | ReplicatedStorage attribute IsBallInPlay | dump 2026-12-25]
-- Read the same way the game reads it in SpecialLib.Action and the IceFishing
-- court: Training is always live, otherwise the attribute decides. This is
-- what is false during the point celebration.
local function ballInPlay()
    local ok, gm = pcall(function() return RepStorage:GetAttribute('Gamemode') end)
    if ok and gm ~= nil and tostring(gm):find('Training') then return true end
    local ok2, v = pcall(function() return RepStorage:GetAttribute('IsBallInPlay') end)
    if not ok2 then return nil end
    return v
end

local function netTopY()
    local net = netPart()
    if not net then return nil end
    return net.Position.Y + net.Size.Y * 0.5
end

local function balls()
    local out = {}
    for _, m in ipairs(Collection:GetTagged('Ball')) do
        local pp = m:IsA('Model') and m.PrimaryPart or (m:IsA('BasePart') and m or nil)
        if pp and m:IsDescendantOf(workspace) then out[#out + 1] = { model = m, part = pp } end
    end
    return out
end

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
    if has_phys and type(PhysicsM.calculateFloorHeight) == 'function' then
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
    if not has_phys then return nil end
    local ok, v = pcall(PhysicsM.isPositionInCourt, pos)
    if ok then return v end
    return nil
end

-- ================================================================
--  UI
-- ================================================================
-- Twenty controls in one card, doing three jobs: hitting the ball,
-- diving for it, and everything that decides when not to touch it.
local AutoGrp  = Tab:AddLeftGroupbox('Auto Hit')
local DiveGrp  = Tab:AddLeftGroupbox('Dive / Jump')
local HoldGrp  = Tab:AddLeftGroupbox('Hold Fire')
local ServeGrp = Tab:AddLeftGroupbox('Serve')
local MoveGrp  = Tab:AddLeftGroupbox('Movement')
local AimGrp   = Tab:AddRightGroupbox('Aim / Tilt')
local HitGrp   = Tab:AddRightGroupbox('Hitbox')
local BallGrp  = Tab:AddRightGroupbox('Ball')
local EspGrp   = Tab:AddRightGroupbox('ESP')

AutoGrp:AddToggle('VB_AutoHit', { Text = 'Auto hit', Default = false,
    Tooltip = 'Plays the move the game would accept for the incoming ball through GameController:DoMove, the same call the keybinds make.' })
AutoGrp:AddSlider('VB_HitLead', { Text = 'Fire this early (ms)', Default = 60, Min = 0, Max = 250, Rounding = 0 })
AutoGrp:AddSlider('VB_Humanize', { Text = 'Reaction jitter (ms)', Default = 60, Min = 0, Max = 250, Rounding = 0,
    Tooltip = 'Takes a random slice off the lead each contact, so hits are not frame-perfect and not identical. Costs nothing but the odd late touch.' })
AutoGrp:AddSlider('VB_HitReach', { Text = 'Contact reach (studs)', Default = 12, Min = 4, Max = 20, Rounding = 0,
    Tooltip = 'The server drops any Interact over 20 studs from your character (Physics.canInteract), so 20 is the ceiling.' })
HoldGrp:AddToggle('VB_NeverBump', { Text = 'Never bump (set or dive instead)', Default = true,
    Tooltip = 'Bump is the move that controls least. With this on the standing receive is a Set, or a Dive when the ball is wide or hit hard.' })
DiveGrp:AddToggle('VB_AutoDive', { Text = 'Allow dive for far balls', Default = true })
DiveGrp:AddToggle('VB_DiveOnSpikes', { Text = 'Dive on hard-hit balls', Default = true,
    Tooltip = 'At or above Game.Ball.HardHitVelocity (49 studs/s) the dive threshold is halved, because the dive hitbox is the bigger one and it survives longer.' })
AutoGrp:AddToggle('VB_FireEarly', { Text = 'Fire early, let the hitbox wait', Default = true,
    Tooltip = 'The client hitbox polls the ball every frame until it expires, so starting the move early is how you receive a spike. Lead comes from the move\'s own Duration: 1.2 s for Dive, 0.5 s for JumpSet, 0.3 s for the rest.' })
AutoGrp:AddToggle('VB_HoldHitbox', { Text = 'Hold the hitbox for its full life', Default = true,
    Tooltip = 'Passes the move\'s Duration in the DoMove payload. ClientHitbox hands that straight to Debris, so a dive box lives 1.2 s instead of the 0.3 s default. It also lengthens the move cooldown by the same amount.' })
AutoGrp:AddToggle('VB_Charged', { Text = 'Charge moves for power', Default = false,
    Tooltip = 'Drives Registry.DoMove.onMoveRequest with a press and a release instead of calling the controller directly, which is the only path that charges. Only Bump, Set and JumpSet carry CanBeAdvanced.' })
AutoGrp:AddSlider('VB_ChargeHold', { Text = 'Charge hold (ms)', Default = 350, Min = 50, Max = 1200, Rounding = 0 })
DiveGrp:AddSlider('VB_DiveFrom', { Text = 'Only dive past (studs)', Default = 16, Min = 8, Max = 28, Rounding = 0,
    Tooltip = 'Below this the script plays it standing. The server allows a dive out to 30 studs, so anything under that is a choice, not a limit.' })
HoldGrp:AddSlider('VB_SpikeMargin', { Text = 'Spike only this far above the net (studs)', Default = 0, Min = -4, Max = 8, Rounding = 1,
    Tooltip = 'Contact under the net top is what the game calls TOO LOW. The exact server threshold is UNCONFIRMED, so the net top is the stand-in: raise this if you still see TOO LOW, lower it if it refuses spikes you would have made.' })
AutoGrp:AddToggle('VB_AutoBlock', { Text = 'Block balls coming over the net', Default = false })
HoldGrp:AddToggle('VB_SkipDead', { Text = 'Skip hits the game would ignore', Default = true,
    Tooltip = 'Asks DoMove.Game.isHitboxSkipped first, so the script does not burn a move while you are still the last hitter.' })
HoldGrp:AddToggle('VB_AntiOut', { Text = 'Let out balls land', Default = false,
    Tooltip = 'Uses the game\'s own Physics.isPositionInCourt on the predicted landing point and holds the hit when the ball is going out on your side. Off by default: on a map with no Courtlines part that call answers false for everything, which would hold every hit.' })
HoldGrp:AddToggle('VB_IgnoreGates', { Text = 'Ignore round-state checks', Default = false,
    Tooltip = 'Drops the IsPlaying / IsServing / power-ball checks and keeps only IsBusy and the debounce. Turn this on if the status panel shows a state stuck in a value that is holding auto hit back.' })
DiveGrp:AddToggle('VB_AutoJump', { Text = 'Auto jump to meet a high ball', Default = false,
    Tooltip = 'Spike, Block and JumpSet are aerial moves: the client refuses them unless you are already airborne.' })
DiveGrp:AddToggle('VB_LearnJump', { Text = 'Learn my jump timing', Default = true,
    Tooltip = 'Times your own jumps to apex and uses the measured value as the jump lead. Falls back to the slider until it has a sample.' })
DiveGrp:AddSlider('VB_JumpLead', { Text = 'Jump this early (ms)', Default = 420, Min = 100, Max = 900, Rounding = 0 })

ServeGrp:AddToggle('VB_AutoServe', { Text = 'Auto serve', Default = false,
    Tooltip = 'Runs the game\'s two-press toss: the first press raises the power ball, the second sends GameService:Serve.' })
ServeGrp:AddSlider('VB_ServePower', { Text = 'Release at charge', Default = 0.9, Min = 0.1, Max = 1, Rounding = 2,
    Tooltip = 'Polls Components.Power:get() and releases at this charge. Falls back to the hold time below when the component is unreadable.' })
ServeGrp:AddSlider('VB_ServeHold', { Text = 'Fallback hold (ms)', Default = 900, Min = 550, Max = 2000, Rounding = 0,
    Tooltip = 'The toss has a 0.5 s debounce between presses, so anything under 550 ms is thrown away.' })
ServeGrp:AddSlider('VB_ServeLock', { Text = 'Hold auto hit after serve (ms)', Default = 1200, Min = 0, Max = 3000, Rounding = 0,
    Tooltip = 'Stops auto hit from bumping the ball you just served. Ignored while jump serve is on, which needs auto hit free to spike.' })
ServeGrp:AddDropdown('VB_ServeMode', { Text = 'Serve type', Default = 1,
    Values = { 'Standing', 'Jump serve', 'Jump spike serve' } })
ServeGrp:AddToggle('VB_JumpServe', { Text = 'Jump serve', Default = false,
    Tooltip = 'Kept for saved configs: the serve type above wins when it is set to anything but Standing.' })
ServeGrp:AddSlider('VB_JumpServeDelay', { Text = 'Jump this long after the toss (ms)', Default = 120, Min = 0, Max = 800, Rounding = 0,
    Tooltip = 'Measured from the moment IsServing clears. Tune it so you meet the ball at the top. UNCONFIRMED against your own jump height.' })
ServeGrp:AddToggle('VB_ServeSpike', { Text = 'Spike the serve', Default = false,
    Tooltip = 'Lets auto hit take the tossed ball while you are airborne. Needs auto hit and jump serve both on.' })

MoveGrp:AddToggle('VB_AutoPosition', { Text = 'Walk to the landing spot', Default = false,
    Tooltip = 'Humanoid:MoveTo toward the predicted landing point, and only while you are not steering yourself.' })
MoveGrp:AddSlider('VB_PositionStop', { Text = 'Stop within (studs)', Default = 4, Min = 1, Max = 12, Rounding = 0 })

AimGrp:AddToggle('VB_AutoTilt', { Text = 'Auto tilt (aim the hit)', Default = false,
    Tooltip = 'Rewrites TiltDirection inside the BallService:Interact payload at the moment it is sent.' })
AimGrp:AddDropdown('VB_TiltMode', { Text = 'Aim at', Default = 1, Values = { 'Open corner', 'Deepest corner', 'Cursor' } })
AimGrp:AddToggle('VB_AimLook', { Text = 'Also rewrite LookVector', Default = false,
    Tooltip = 'Sends the facing vector toward the same point. How the server weighs LookVector against TiltDirection is UNCONFIRMED.' })
AimGrp:AddToggle('VB_AimServe', { Text = 'Aim the serve too', Default = false,
    Tooltip = 'Rewrites the direction argument of GameService:Serve. The units of that argument are UNCONFIRMED.' })
AimGrp:AddSlider('VB_AimInset', { Text = 'Keep inside the lines by (studs)', Default = 6, Min = 1, Max = 15, Rounding = 0,
    Tooltip = 'How far every aim point, corners and cursor alike, is held back from the court edge so the shot lands in rather than long.' })
AimGrp:AddToggle('VB_TiltShow', { Text = 'Show the aim point', Default = true })

HitGrp:AddToggle('VB_HitboxExpand', { Text = 'Hitbox expander', Default = false,
    Tooltip = 'Scales the Size that Tools.Hitbox.get hands to the client hitbox and pushes it forward so the extra depth lands in front of you.' })
HitGrp:AddSlider('VB_HitboxMult', { Text = 'Size multiplier', Default = 1, Min = 1, Max = 3, Rounding = 2 })
HitGrp:AddSlider('VB_HitboxForward', { Text = 'Extra push forward (studs)', Default = 0, Min = -5, Max = 10, Rounding = 1 })
HitGrp:AddToggle('VB_DrawHitbox', { Text = 'Draw the hitbox', Default = false })

BallGrp:AddToggle('VB_Landing', { Text = 'Landing marker + in / out', Default = true })
BallGrp:AddToggle('VB_Trajectory', { Text = 'Trajectory line', Default = false })
BallGrp:AddToggle('VB_BallESP', { Text = 'Ball ESP', Default = true })

EspGrp:AddToggle('VB_PlayerESP', { Text = 'Player ESP', Default = false })
EspGrp:AddToggle('VB_ShowTeam', { Text = 'Include teammates', Default = true })
EspGrp:AddToggle('VB_Debug', { Text = 'Status panel', Default = true,
    Tooltip = 'Live read of what the script can see and why a hit did or did not fire. The fastest way to tell a broken feature from a feature the game refused.' })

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
-- A second execute of the hub would otherwise leave the first instance's GUI
-- and world parts behind, and both would fight over Tools.Hitbox.get.
for _, old in ipairs({ guiParent:FindFirstChild('YazuVBL'), workspace:FindFirstChild('YazuVBLMarks') }) do
    if old then pcall(function() old:Destroy() end) end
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
    bb.Size = UDim2.fromOffset(210, 40)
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

-- Live diagnostics. Everything the auto logic decides writes a word in here,
-- so a feature that looks dead can be told apart from a feature the game
-- refused, without guessing from outside the process.
local status = {
    balls = 0, velSource = '-', reach = '-', hit = 'idle', serve = 'idle',
    hitbox = 'untouched', land = '-', side = '-', err = nil, states = '-', lastMove = nil,
}
local statusLabel = Instance.new('TextLabel')
statusLabel.AnchorPoint = Vector2.new(1, 0)
statusLabel.Position = UDim2.new(1, -16, 0, 60)
statusLabel.Size = UDim2.fromOffset(330, 150)
statusLabel.BackgroundColor3 = Color3.fromRGB(12, 12, 18)
statusLabel.BackgroundTransparency = 0.25
statusLabel.Font = Enum.Font.Code
statusLabel.TextSize = 13
statusLabel.TextXAlignment = Enum.TextXAlignment.Left
statusLabel.TextYAlignment = Enum.TextYAlignment.Top
statusLabel.TextColor3 = Color3.fromRGB(230, 230, 240)
statusLabel.Visible = false
statusLabel.Parent = screen
do local c = Instance.new('UICorner'); c.CornerRadius = UDim.new(0, 6); c.Parent = statusLabel end
do local pad = Instance.new('UIPadding')
   pad.PaddingLeft = UDim.new(0, 8); pad.PaddingTop = UDim.new(0, 6); pad.Parent = statusLabel end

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
--  AIM TARGETS
-- ================================================================
-- The rectangle of the half I do NOT own. Every aim mode goes through this,
-- so the corners and the cursor can never disagree about which half is which.
-- Returns minX, maxX, minZ, maxZ, y, nearZ, farZ.
local function opponentRect()
    local court = courtPart()
    local net = netPart()
    if not (court and net) then return nil end
    local half = court.Size * 0.5
    local cx, cz = court.Position.X, court.Position.Z
    local idx = myTeamIndex()
    -- Team 1 below the net on Z, team 2 above it. With no team yet, fall back
    -- to the side I am standing on.
    local mySideBelowNet
    if idx == 1 or idx == 2 then
        mySideBelowNet = Pure.sideIsBelowNet(idx)
    else
        local root = myRoot()
        mySideBelowNet = root ~= nil and root.Position.Z < net.Position.Z
    end
    local inset = opt('VB_AimInset', 6)
    local nearZ = net.Position.Z + (mySideBelowNet and inset or -inset)
    local farZ  = mySideBelowNet and (cz + half.Z - inset) or (cz - half.Z + inset)
    local minZ, maxZ = math.min(nearZ, farZ), math.max(nearZ, farZ)
    return cx - half.X + inset, cx + half.X - inset, minZ, maxZ, court.Position.Y, nearZ, farZ
end

local function opponentCorners()
    local minX, maxX, _, _, y, nearZ, farZ = opponentRect()
    if not minX then return nil end
    return {
        { x = minX, z = farZ },
        { x = maxX, z = farZ },
        { x = minX, z = nearZ },
        { x = maxX, z = nearZ },
    }, y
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

-- Cursor aim. The old version took the first thing the camera ray touched,
-- which in a third person game with the mouse locked is your own floor a few
-- studs ahead -- that is why it sat on the home court. Now the ray is crossed
-- with the court plane and the result is clamped into the opponent half, so
-- the cursor steers where the ball goes inside the far court instead of
-- picking whatever surface happens to be nearest.
local function cursorPoint()
    local cam = workspace.CurrentCamera
    if not cam then return nil end
    local minX, maxX, minZ, maxZ, planeY = opponentRect()
    local loc = UIS.MouseEnabled and UIS:GetMouseLocation() or (cam.ViewportSize / 2)
    local ray = cam:ViewportPointToRay(loc.X, loc.Y)

    if minX and planeY then
        local x, z = Pure.rayPlaneY(ray.Origin.X, ray.Origin.Y, ray.Origin.Z,
            ray.Direction.X, ray.Direction.Y, ray.Direction.Z, planeY)
        if x then
            local cx, cz = Pure.clampToRect(x, z, minX, maxX, minZ, maxZ)
            return Vector3.new(cx, planeY, cz)
        end
    end

    -- no court part to plane against: fall back to the surface under the
    -- cursor, and still push it into the far half if the geometry is known
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    local ex = { worldFolder }
    for _, p in ipairs(Players:GetPlayers()) do if p.Character then ex[#ex + 1] = p.Character end end
    for _, b in ipairs(balls()) do ex[#ex + 1] = b.model end
    params.FilterDescendantsInstances = ex
    local hit = workspace:Raycast(ray.Origin, ray.Direction * 600, params)
    if not hit then return nil end
    if minX then
        local cx, cz = Pure.clampToRect(hit.Position.X, hit.Position.Z, minX, maxX, minZ, maxZ)
        return Vector3.new(cx, hit.Position.Y, cz)
    end
    return hit.Position
end

local function aimPoint()
    local mode = opt('VB_TiltMode', 'Open corner')
    if mode == 'Cursor' then return cursorPoint() end
    local corners, courtY = opponentCorners()
    if not corners then return nil end
    local y = courtY or 0
    if mode == 'Deepest corner' then
        local deep = { corners[1], corners[2] }
        local best = Pure.openestCorner(deep, opponentPositions()) or deep[1]
        return Vector3.new(best.x, y, best.z)
    end
    local best = Pure.openestCorner(corners, opponentPositions()) or corners[1]
    return Vector3.new(best.x, y, best.z)
end

-- The live aim point, refreshed by the main loop so the send-time rewrite has
-- something current to work with without raycasting inside the hook.
local currentAim = nil

-- ================================================================
--  SEND-TIME AIM
--  DoMove.Orchestrator sends BallService:Interact{ Move, BallId, LookVector,
--  MoveDirection, TiltDirection, Key, Charge, ... } at the instant the client
--  hitbox touches the ball. Jump.Physics._handleTilt rewrites
--  Values.TiltDirection every Heartbeat while airborne, so the payload is the
--  only place an aim can be written without racing the game.
-- ================================================================
local function rewriteInteract(payload)
    if type(payload) ~= 'table' or not on('VB_AutoTilt') then return payload end
    local aim = currentAim
    local root = myRoot()
    if not (aim and root) then return payload end
    local tx, ty, tz = Pure.tiltToward(root.Position.X, root.Position.Z, aim.X, aim.Z)
    payload.TiltDirection = Vector3.new(tx, ty, tz)
    if on('VB_AimLook') then
        local lx, ly, lz = Pure.lookToward(root.Position.X, root.Position.Z, aim.X, aim.Z)
        payload.LookVector = Vector3.new(lx, ly, lz)
    end
    return payload
end

local aimHooked = false
task.spawn(function()
    if not has_knit then return end
    pcall(function() Knit.OnStart():await() end)
    controllers()
    pcall(function() BallSvc = Knit.GetService('BallService') end)
    pcall(function() GameSvc = Knit.GetService('GameService') end)

    if BallSvc and type(BallSvc.Interact) == 'function' then
        local realInteract = BallSvc.Interact
        local ok = pcall(function()
            BallSvc.Interact = function(self, payload, ...)
                return realInteract(self, rewriteInteract(payload), ...)
            end
        end)
        if ok then
            aimHooked = true
            onCleanup(function() pcall(function() BallSvc.Interact = realInteract end) end)
        end
    end

    if GameSvc and type(GameSvc.Serve) == 'function' then
        local realServe = GameSvc.Serve
        pcall(function()
            GameSvc.Serve = function(self, direction, charge, ...)
                if on('VB_AutoTilt') and on('VB_AimServe') and currentAim then
                    local root = myRoot()
                    if root and typeof(direction) == 'Vector3' then
                        local lx, ly, lz = Pure.lookToward(root.Position.X, root.Position.Z, currentAim.X, currentAim.Z)
                        direction = Vector3.new(lx, ly, lz) * direction.Magnitude
                    end
                end
                return realServe(self, direction, charge, ...)
            end
        end)
        onCleanup(function() pcall(function() GameSvc.Serve = realServe end) end)
    end

    -- Fallback for executors where the Knit service table refuses assignment:
    -- catch the payload on its way to the remote instead.
    if not aimHooked and type(hookmetamethod) == 'function' and type(getnamecallmethod) == 'function' then
        local old
        old = hookmetamethod(game, '__namecall', function(self, ...)
            local method = getnamecallmethod()
            if (method == 'FireServer' or method == 'InvokeServer') and not (checkcaller and checkcaller()) then
                local args = { ... }
                for i = 1, #args do
                    local a = args[i]
                    if type(a) == 'table' and a.Move ~= nil and a.BallId ~= nil and a.TiltDirection ~= nil then
                        args[i] = rewriteInteract(a)
                        return old(self, table.unpack(args))
                    end
                end
            end
            return old(self, ...)
        end)
        aimHooked = true
        onCleanup(function() pcall(hookmetamethod, game, '__namecall', old) end)
    end

    if not aimHooked then notify('Auto tilt off: neither the Knit table nor a namecall hook was writable', 6) end
end)

-- ================================================================
--  HITBOX EXPANDER
--  Tools.Hitbox.get({Special, MoveId}) is called once per move by
--  DoMove.Orchestrator and handed straight to ClientHitbox.new as Hitbox.
--  Style specials pass their own HitboxSize, which overrides this one.
-- ================================================================
local function expandedHitbox(hb)
    if type(hb) ~= 'table' then return hb end
    local mult = opt('VB_HitboxMult', 1.6)
    local push = opt('VB_HitboxForward', 0)
    local size, offset = hb.Size, hb.Offset
    if typeof(size) == 'Vector3' then
        local nx, ny, nz, shift = Pure.expandForward(size.X, size.Y, size.Z, mult, push)
        size = Vector3.new(nx, ny, nz)
        if typeof(offset) == 'CFrame' and shift ~= 0 then
            offset = offset * CFrame.new(0, 0, -shift)
        end
    end
    return { Offset = offset, Size = size, DebugColor = hb.DebugColor, Custom = hb.Custom }
end

if has_hitbox then
    local realGet = HitboxMod.get
    HitboxMod.get = function(...)
        local hb = realGet(...)
        if not on('VB_HitboxExpand') then
            if type(hb) == 'table' and typeof(hb.Size) == 'Vector3' then
                status.hitbox = string.format('game %.1fx%.1fx%.1f', hb.Size.X, hb.Size.Y, hb.Size.Z)
            end
            return hb
        end
        local grown = expandedHitbox(hb)
        if type(grown) == 'table' and typeof(grown.Size) == 'Vector3' then
            status.hitbox = string.format('grown %.1fx%.1fx%.1f', grown.Size.X, grown.Size.Y, grown.Size.Z)
        end
        return grown
    end
    onCleanup(function() HitboxMod.get = realGet end)
else
    notify('Hitbox expander off: ReplicatedStorage.Tools.Hitbox did not load', 6)
end

-- ================================================================
--  MOVES
-- ================================================================
local lastMove, lastJump, lastServe, serveLockUntil = 0, 0, 0, 0

-- Durations come from the live config when it is readable, the dump values
-- otherwise.
local function moveDuration(move)
    if GameCfg and GameCfg.Ball then
        local entry = GameCfg.Ball[move]
        if type(entry) == 'table' and type(entry.Duration) == 'number' then return entry.Duration end
        if type(GameCfg.Ball.DefaultHitboxDuration) == 'number' and type(entry) == 'table' then
            return GameCfg.Ball.DefaultHitboxDuration
        end
    end
    return Pure.moveDuration(move)
end

local function doMove(move, isAerial)
    local gc = select(1, controllers())
    if not gc or type(gc.DoMove) ~= 'function' then return false end
    if on('VB_SkipDead') and has_skip then
        local ok, skipped = pcall(MoveGame.isHitboxSkipped, move)
        if ok and skipped == true then return false end
    end

    local payload = {
        ActionName = move,
        IsAerial   = isAerial,
        InputState = Enum.UserInputState.Begin,
        Input      = nil,
        Metadata   = {},
    }
    -- DoMove.Orchestrator.buildContext copies Duration into the context and
    -- ClientHitbox hands it to Debris, so this is what keeps the box alive.
    if on('VB_HoldHitbox') then payload.Duration = moveDuration(move) end

    -- Charging lives in the binding, not the controller: onMoveRequest calls
    -- processAdvancedMove on the press and releases on the matching End.
    local charged = on('VB_Charged') and has_bind and Pure.ADVANCED[move] == true
    task.spawn(function()
        if charged then
            local ok = pcall(MoveBind.onMoveRequest, payload)
            if ok then
                task.wait(opt('VB_ChargeHold', 350) / 1000)
                local release = table.clone(payload)
                release.InputState = Enum.UserInputState.End
                pcall(MoveBind.onMoveRequest, release)
                return
            end
        end
        pcall(function() gc:DoMove(payload) end)
    end)
    status.lastMove = move .. (charged and ' (charged)' or '')
        .. (payload.Duration and string.format(' %.1fs box', payload.Duration) or '')
    return true
end

local function doJump()
    if not has_jump then return false end
    task.spawn(function() pcall(JumpBind.onJumpRequest, Enum.UserInputState.Begin) end)
    return true
end

-- Jump timing, learned from your own jumps: time from the jump starting to the
-- root reaching its highest point.
local learnedLead, leadSamples = nil, 0
local jumpWatch = nil
connect(RunService.Heartbeat, function()
    local jumping = readState('IsJumping', false) == true
    local root = myRoot()
    if jumping and root then
        if not jumpWatch then
            jumpWatch = { start = os.clock(), peak = root.Position.Y, peakAt = os.clock() }
        elseif root.Position.Y > jumpWatch.peak then
            jumpWatch.peak, jumpWatch.peakAt = root.Position.Y, os.clock()
        end
    elseif jumpWatch then
        local span = jumpWatch.peakAt - jumpWatch.start
        if span > 0.05 and span < 2 then
            leadSamples = leadSamples + 1
            learnedLead = Pure.rollingMean(learnedLead, span, leadSamples)
        end
        jumpWatch = nil
    end
end)
local function jumpLead()
    if on('VB_LearnJump') and learnedLead then return learnedLead end
    return opt('VB_JumpLead', 420) / 1000
end

-- ================================================================
--  AUTO SERVE
--  Registry.Toss.onTossRequest(Begin): first call raises the power ball
--  (showPowerBall), the next call runs executeToss -> GameService:Serve with
--  whatever Components.Power holds. canToss already rejects while busy, so the
--  only gate here is the toss debounce of 0.5 s.
-- ================================================================
local serveRunning = false
local function doServe()
    if not has_toss or serveRunning then return false end
    serveRunning = true
    task.spawn(function()
        local ok = pcall(function()
            -- press one, retried: the power ball sometimes does not come up on
            -- the first call while the round is still settling.
            local raised = false
            for _ = 1, 3 do
                TossBind.onTossRequest(Enum.UserInputState.Begin)
                local deadline = os.clock() + 0.6
                while os.clock() < deadline do
                    if readState('IsPowerBallVisible', false) == true then raised = true; break end
                    task.wait()
                end
                if raised then break end
                task.wait(0.55) -- the toss debounce, or the retry is swallowed
            end
            if not raised then status.serve = 'power ball never came up'; return end

            -- charge: poll the real bar when it is readable, else hold by time.
            local target = opt('VB_ServePower', 0.9)
            local hold = math.max(0.55, opt('VB_ServeHold', 900) / 1000)
            local deadline = os.clock() + hold
            local haveBar = powerCharge() ~= nil
            if haveBar then deadline = os.clock() + 3 end
            while os.clock() < deadline do
                if readState('IsPowerBallVisible', false) ~= true then break end
                local charge = powerCharge()
                if charge and charge >= target then break end
                if not haveBar and os.clock() >= deadline then break end
                task.wait()
            end
            if os.clock() - lastServe < 0.55 then task.wait(0.55) end

            local reached = powerCharge()
            TossBind.onTossRequest(Enum.UserInputState.Begin)
            lastServe = os.clock()
            status.serve = string.format('tossed at charge %s', reached and string.format('%.2f', reached) or '?')

            local mode = opt('VB_ServeMode', 'Standing')
            local wantJump = mode ~= 'Standing' or on('VB_JumpServe')
            local wantSpike = mode == 'Jump spike serve' or on('VB_ServeSpike')
            if wantJump then
                -- Registry.Jump.canJump refuses while States.IsServing() is true,
                -- and executeToss clears that flag as its second statement. Wait
                -- for the clear, then jump.
                local waitUntil = os.clock() + 1.5
                while os.clock() < waitUntil and readState('IsServing', false) == true do task.wait() end
                task.wait(opt('VB_JumpServeDelay', 120) / 1000)
                if doJump() then
                    lastJump = os.clock()
                    status.serve = status.serve .. ' + jump'
                end
                -- a jump serve needs auto hit free to spike, so only a short lock
                serveLockUntil = os.clock() + (wantSpike and 0.15 or 0.6)
            else
                serveLockUntil = os.clock() + opt('VB_ServeLock', 1200) / 1000
            end
        end)
        if not ok then
            status.serve = 'toss call errored'
            notify('Auto serve: the toss binding rejected the call', 4)
        end
        task.wait(0.6)
        serveRunning = false
    end)
    return true
end
onCleanup(function() serveRunning = false end)

-- ================================================================
--  FRAME WORK
--  Three independent steps, each behind its own error guard. In v2 this was
--  one Heartbeat body: a single throw anywhere in it killed everything below
--  that line for the rest of the session, which is why the ESP, the markers
--  and the status panel could all go dark while the aim hook kept working.
--  Now a step that throws reports itself in the panel and the other steps
--  carry on.
-- ================================================================
local VERSION = 'v4'
local reported = {}
local function guarded(name, fn)
    return function(...)
        local ok, err = pcall(fn, ...)
        if ok then return end
        local text = tostring(err)
        status.err = name .. ': ' .. text
        if not reported[text] then
            reported[text] = true
            -- not every executor ships warn, and the reporter must never be
            -- the thing that throws
            pcall(function() warn('[Yazu VBL] ' .. status.err) end)
            pcall(function() Library:Notify('VBL error in ' .. name .. ' - see the status panel', 8) end)
        end
    end
end

-- what one frame observed, written by sense, read by logic and visuals
local frame = {
    list = {}, root = nil, playing = true, jumping = false, busy = false,
    serving = false, powerBall = false,
    target = nil, targetT = nil, targetPos = nil,
    landX = nil, landZ = nil, landT = nil, landY = nil,
    landingIsOut = nil, haveCourt = false,
}

local function stepSense()
    local now = os.clock()
    local list = balls()
    for _, b in ipairs(list) do trackVel(b.part, now) end
    frame.list = list

    local root = myRoot()
    frame.root      = root
    frame.playing   = readState('IsPlaying', true)
    frame.jumping   = readState('IsJumping', false) == true
    frame.busy      = readState('IsBusy', false) == true
    frame.serving   = readState('IsServing', false) == true
    frame.powerBall = readState('IsPowerBallVisible', false) == true
    frame.inPlay = ballInPlay()
    frame.netTop = netTopY()
    local function flag(v) return v == true and '1' or (v == false and '0' or '?') end
    status.states = string.format('play=%s rally=%s jump=%s busy=%s serve=%s pball=%s',
        flag(frame.playing), flag(frame.inPlay), flag(frame.jumping), flag(frame.busy),
        flag(frame.serving), flag(frame.powerBall))

    -- the ball that reaches us soonest
    local target, targetT, targetPos
    if root then
        for _, b in ipairs(list) do
            local v = ballVelocity(b)
            local p = b.part.Position
            local t, _, bx, by, bz = Pure.closestApproach(
                p.X, p.Y, p.Z, v.X, v.Y, v.Z,
                root.Position.X, root.Position.Y, root.Position.Z,
                opt('VB_HitReach', 12), 3, 1 / 60, GRAVITY)
            if t and (not targetT or t < targetT) then
                target, targetT = b, t
                targetPos = Vector3.new(bx, by, bz)
            end
        end
        local _, bc = controllers()
        status.velSource = (bc and type(bc.ActiveBalls) == 'table') and 'BallController' or 'measured'
        status.reach = targetT and string.format('%.2fs away', targetT)
            or (#list > 0 and 'never inside reach' or 'no ball')
    else
        status.reach = 'no character'
    end
    frame.target, frame.targetT, frame.targetPos = target, targetT, targetPos

    -- landing point of the live ball
    local landX, landZ, landT, landY
    local flying
    for _, b in ipairs(list) do
        local v = ballVelocity(b)
        if v.Magnitude > 3 and not flying then flying = { entry = b, vel = v } end
    end
    if flying then
        local p = flying.entry.part.Position
        local v = flying.vel
        landY = floorHeight(p, p.Y - 5)
        landX, landZ, landT = Pure.landing(p.X, p.Y, p.Z, v.X, v.Y, v.Z, landY + Pure.BALL_RADIUS, GRAVITY)
    end
    frame.flying = flying
    frame.ballSpeed = flying and flying.vel.Magnitude or 0
    frame.landX, frame.landZ, frame.landT, frame.landY = landX, landZ, landT, landY

    -- isPositionInCourt falls back to a tag test and answers false for
    -- everything when no Courtlines part exists, so only trust it when one does
    frame.haveCourt = courtPart() ~= nil
    frame.landingIsOut = nil
    if landX and has_phys and frame.haveCourt then
        frame.landingIsOut = inCourt(Vector3.new(landX, (landY or 0) + Pure.BALL_RADIUS, landZ)) == false
    end

    status.balls = #list
    status.land = landX and string.format('%.2fs %s', landT,
        frame.landingIsOut == true and 'OUT' or (frame.landingIsOut == false and 'IN' or 'no court part'))
        or 'no moving ball'
    status.side = string.format('team %s, %s', tostring(myTeamIndex() or '?'),
        netPart() and 'net ok' or 'NO NET')

    -- aim point, kept current so the send-time hook never has to raycast
    if on('VB_AutoTilt') then currentAim = aimPoint() else currentAim = nil end
end

local lastMoveReason = 'idle'
local function stepLogic()
    local now = os.clock()
    local root, targetT, targetPos = frame.root, frame.targetT, frame.targetPos

    -- auto serve: no IsBusy gate, Registry.Toss.canToss already owns that check
    if on('VB_AutoServe') and frame.serving and frame.playing and now - lastServe > 1.5 then
        doServe()
    elseif not on('VB_AutoServe') then
        status.serve = 'off'
    elseif not frame.serving then
        status.serve = 'not my serve'
    end

    local loose = on('VB_IgnoreGates')
    local serveLocked = now < serveLockUntil or ((frame.serving or frame.powerBall) and not loose)

    if on('VB_AutoJump') and root and targetT and (frame.playing or loose)
        and (frame.inPlay ~= false or loose) and not frame.jumping and not serveLocked then
        local lead = jumpLead()
        if targetPos.Y - root.Position.Y > 3 and targetT <= lead and now - lastJump > 0.6 then
            if doJump() then lastJump = now end
        end
    end

    -- auto hit, with the reason it did or did not fire
    if not on('VB_AutoHit') then
        status.hit = 'off'
    elseif not root then status.hit = 'no character'
    elseif not frame.playing and not loose then status.hit = 'round not playing'
    elseif frame.inPlay == false and not loose then status.hit = 'point over, ball dead'
    elseif frame.busy then status.hit = 'busy (move in progress)'
    elseif serveLocked then status.hit = 'serve lockout'
    elseif not targetT then status.hit = 'no ball in reach'
    else
        local jitter = opt('VB_Humanize', 60)
        local lead = opt('VB_HitLead', 60) / 1000
        if jitter > 0 then lead = math.max(0, lead - math.random() * jitter / 1000) end
        -- Fire early for a receive: the client hitbox polls the ball every
        -- frame until it expires, so an early start is what catches a spike.
        if on('VB_FireEarly') and not frame.jumping then
            local likely = 'Set'
            if on('VB_AutoDive') then
                local hard = on('VB_DiveOnSpikes') and frame.ballSpeed >= Pure.HARD_HIT
                if hard or (targetT and targetT < 0.5) then likely = 'Dive' end
            end
            lead = Pure.earlyLead(moveDuration(likely), lead)
        end
        local letItGo = on('VB_AntiOut') and frame.landingIsOut == true
            and frame.landX ~= nil and onMySide(frame.landZ)
        if letItGo then
            status.hit = 'held: landing out'
        elseif targetT > lead then
            status.hit = string.format('waiting %.2fs', targetT - lead)
        elseif now - lastMove <= Pure.DEBOUNCE then
            status.hit = 'debounce'
        else
            local flat = (Vector3.new(targetPos.X, 0, targetPos.Z)
                - Vector3.new(root.Position.X, 0, root.Position.Z)).Magnitude
            local net = netPart()
            local nearNet = net ~= nil and math.abs(targetPos.Z - net.Position.Z) < 12
            local spikeFloor = frame.netTop and (frame.netTop + opt('VB_SpikeMargin', 0)) or nil
            local move, aerial = Pure.chooseMove({
                dy          = targetPos.Y - root.Position.Y,
                flat        = flat,
                jumping     = frame.jumping,
                onMySide    = onMySide(targetPos.Z),
                nearNet     = nearNet and on('VB_AutoBlock'),
                allowDive   = on('VB_AutoDive'),
                diveFrom    = opt('VB_DiveFrom', 16),
                contactY    = targetPos.Y,
                spikeFloorY = spikeFloor,
                neverBump   = on('VB_NeverBump'),
                ballSpeed   = on('VB_DiveOnSpikes') and frame.ballSpeed or 0,
            })
            if doMove(move, aerial) then
                lastMove = now
                lastMoveReason = 'sent ' .. move
            else
                lastMoveReason = 'skipped ' .. move .. ' (game would ignore it)'
            end
            status.hit = lastMoveReason
        end
    end

    -- walk to the landing spot, never fighting your own input
    if on('VB_AutoPosition') and root and frame.landX and frame.playing
        and not frame.jumping and not serveLocked then
        local hum = myHumanoid()
        local steering = hum ~= nil and hum.MoveDirection.Magnitude > 0.1
        if hum and not steering and onMySide(frame.landZ) then
            local here = Vector3.new(root.Position.X, 0, root.Position.Z)
            local there = Vector3.new(frame.landX, 0, frame.landZ)
            if (there - here).Magnitude > opt('VB_PositionStop', 4) then
                pcall(function() hum:MoveTo(Vector3.new(frame.landX, root.Position.Y, frame.landZ)) end)
            end
        end
    end
end

-- Visuals run on their own connection: nothing the auto logic does can stop
-- the ESP, the markers or the panel from drawing.
local espAcc = 0
local TEAM_MINE, TEAM_FOE = Color3.fromRGB(90, 160, 255), Color3.fromRGB(255, 90, 90)

local function drawHitbox()
    if not (on('VB_DrawHitbox') and has_hitbox) then hitboxDraw.Transparency = 1; return end
    local char = myChar()
    local prim = char and char.PrimaryPart
    if not prim then hitboxDraw.Transparency = 1; return end
    local okHb, hb = pcall(HitboxMod.get, { Special = nil, MoveId = frame.jumping and 'Spike' or 'Bump' })
    if okHb and on('VB_HitboxExpand') then hb = expandedHitbox(hb) end
    if not (okHb and type(hb) == 'table' and typeof(hb.Size) == 'Vector3' and typeof(hb.Offset) == 'CFrame') then
        hitboxDraw.Transparency = 1
        status.hitbox = 'Hitbox.get gave nothing for this move'
        return
    end
    -- anchored the way ClientHitbox anchors the real one:
    -- PrimaryPart.CFrame * tiltJointRotation * Offset
    local rot = CFrame.new()
    if has_tilt then
        local okJ, joint = pcall(TiltJoint.get, char)
        if okJ and joint and type(joint.GetC0) == 'function' then
            local okC, c0 = pcall(function() return joint:GetC0() end)
            if okC and typeof(c0) == 'CFrame' then rot = CFrame.new() * c0 - c0.Position end
        end
    end
    hitboxDraw.Size = hb.Size
    hitboxDraw.CFrame = prim.CFrame * rot * hb.Offset
    hitboxDraw.Transparency = 0.75
end

local function drawTrajectory()
    local shown = 0
    if on('VB_Trajectory') and frame.flying then
        local p = frame.flying.entry.part.Position
        local v = frame.flying.vel
        local steps = 24
        local horizon = math.clamp(frame.landT or 2, 0.35, 3)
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
end

local function drawMarkers()
    local root = frame.root
    if currentAim and on('VB_TiltShow') then
        showMark(aimMark, Vector3.new(currentAim.X, floorHeight(currentAim, currentAim.Y) + 0.2, currentAim.Z),
            'AIM', Color3.fromRGB(90, 255, 160))
    else
        hideMark(aimMark)
    end

    if frame.landX and on('VB_Landing') then
        local label, colour
        if frame.landingIsOut == true then
            label, colour = string.format('OUT  %.2fs', frame.landT), Color3.fromRGB(255, 100, 100)
        elseif frame.landingIsOut == false then
            label, colour = string.format('IN  %.2fs', frame.landT), Color3.fromRGB(90, 255, 140)
        else
            label, colour = string.format('LANDS %.2fs', frame.landT), Color3.fromRGB(255, 215, 60)
        end
        if root then
            local d = (Vector3.new(frame.landX, 0, frame.landZ)
                - Vector3.new(root.Position.X, 0, root.Position.Z)).Magnitude
            label = label .. string.format('\n%.0f studs from you', d)
        end
        showMark(landMark, Vector3.new(frame.landX, (frame.landY or 0) + 0.2, frame.landZ), label, colour)
    else
        hideMark(landMark)
    end
end

local function drawEsp()
    local root = frame.root
    if on('VB_BallESP') then
        for _, b in ipairs(frame.list) do
            local txt = 'BALL'
            if root then txt = txt .. string.format(' [%d]', math.floor((b.part.Position - root.Position).Magnitude + 0.5)) end
            setEsp(b.model, b.model, b.part, Color3.fromRGB(255, 215, 60), txt, true)
        end
    end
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
end

local function drawPanel()
    statusLabel.Visible = on('VB_Debug')
    if not statusLabel.Visible then return end
    statusLabel.Text = table.concat({
        'YAZU VBL ' .. VERSION .. '  ' .. (aimHooked and 'aim hook ok' or 'aim hook MISSING'),
        'balls    ' .. tostring(status.balls) .. '  vel ' .. status.velSource,
        'court    ' .. status.side .. (frame.haveCourt and ', lines ok' or ', NO LINES'),
        'landing  ' .. status.land,
        'ball in  ' .. status.reach .. string.format('  speed %.0f', frame.ballSpeed or 0),
        'move     ' .. (status.lastMove or '-'),
        'states   ' .. status.states,
        'hit      ' .. status.hit,
        'serve    ' .. status.serve,
        'spike    ' .. (frame.netTop
            and string.format('net top %.1f, floor %.1f', frame.netTop, frame.netTop + opt('VB_SpikeMargin', 0))
            or 'no net found'),
        'hitbox   ' .. status.hitbox,
        'jump     ' .. (learnedLead and string.format('%.0f ms learned', learnedLead * 1000) or 'not measured'),
        status.err and ('ERROR    ' .. status.err:sub(1, 90)) or 'error    none',
    }, '\n')
end

connect(RunService.Heartbeat, guarded('sense', stepSense))
connect(RunService.Heartbeat, guarded('logic', stepLogic))
connect(RunService.Heartbeat, guarded('visuals', function(dt)
    drawHitbox()
    espAcc = espAcc + dt
    if espAcc < 1 / 20 then return end
    espAcc = 0
    drawTrajectory()
    drawMarkers()
    drawEsp()
    drawPanel()
end))

if not has_state then notify('State reads off: GameController.Handlers did not load', 6) end
if not has_knit then notify('Auto hit off: Knit did not load, DoMove is unreachable', 6) end
if not has_toss then notify('Auto serve off: the Toss binding did not load', 6) end
print('[Yazu VBL] ' .. VERSION .. ' loaded')
notify('Yazu Volleyball Legends ' .. VERSION .. ' loaded', 3)

end
