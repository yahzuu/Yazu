-- ================================================================
--  Yazu | features/ragdoll_football.lua
--  PlaceId 81469298413354, GameId 10766921988 (dump PlaceVersion 202)
--  Every path / attribute below comes from that dump. Unknowns are marked UNCONFIRMED.
-- ================================================================

-- >>> PURE  (no Roblox globals; tests/ragdoll_test.luau)
local Pure = {}

-- ReplicatedStorage.BallThrowConfig (dump): flight time = base + horizontal
-- distance * k, clamped; the ball falls at Gravity * GravityScale.
Pure.CFG = {
    InitialChargeDistance = 4, ChargeDistancePerSecond = 280, MaxDistance = 226.875,
    GravityScale = 0.18, MaxFlightTime = 4,
    Lob = { base = 0.75, k = 0.013888888888888888 },
    Bullet = { base = 0.3763440860215053, k = 0.009600614439324116 },
}

function Pure.flightTime(horizDist, passType)
    local p = Pure.CFG[passType == 'Bullet' and 'Bullet' or 'Lob']
    local t = p.base + horizDist * p.k
    if t < p.base then t = p.base end
    if t > Pure.CFG.MaxFlightTime then t = Pure.CFG.MaxFlightTime end
    return t
end

-- Where a receiver will be when the ball gets there.
-- from = throw origin, pos/vel = receiver position / velocity (x,z only),
-- extraLead = seconds added for reaction / ping. Returns x, z, flight time.
function Pure.leadTarget(fx, fz, px, pz, vx, vz, passType, extraLead)
    local tx, tz = px, pz
    local t = 0
    for _ = 1, 4 do
        local dx, dz = tx - fx, tz - fz
        t = Pure.flightTime(math.sqrt(dx * dx + dz * dz), passType)
        local lead = t + (extraLead or 0)
        tx, tz = px + vx * lead, pz + vz * lead
    end
    return tx, tz, t
end

-- Seconds of charge the game needs to reach a distance (TargetForCharge).
function Pure.chargeFor(dist)
    local need = (dist - Pure.CFG.InitialChargeDistance) / Pure.CFG.ChargeDistancePerSecond
    return need > 0 and need or 0
end

-- Ball landing point under constant downward acceleration g (no drag).
-- Returns x, z, t or nil when the ball is not going to reach groundY.
function Pure.landing(px, py, pz, vx, vy, vz, g, groundY)
    local a, b, c = -0.5 * g, vy, py - groundY
    if c <= 0 then return px, pz, 0 end
    local disc = b * b - 4 * a * c
    if disc < 0 or g <= 0 then return nil end
    local t = (-b - math.sqrt(disc)) / (2 * a)
    if t < 0 then t = (-b + math.sqrt(disc)) / (2 * a) end
    if t < 0 then return nil end
    return px + vx * t, pz + vz * t, t
end

-- Seconds for a runner at speed s to cover a flat distance (simple race estimate).
function Pure.arrival(dist, speed)
    if speed <= 0 then return math.huge end
    return dist / speed
end

function Pure.clock(sec)
    sec = math.max(0, math.floor((sec or 0) + 0.5))
    return string.format('%d:%02d', sec // 60, sec % 60)
end
-- <<< PURE

return function(State, Tabs, Services, Library)

local Tab = Tabs.Ragdoll
if not Tab then return end

local RunService  = Services.RunService
local Players     = Services.Players
local LocalPlayer = Services.LocalPlayer
local RepStorage  = game:GetService('ReplicatedStorage')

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
-- workspace.Rugball          ball; attrs CarrierUserId, InFlight, Thrown, Loose, Fumbled,
--                            PreSnap, HikeReadyAt, LandedAt, OffenseTeam
-- workspace.Rigs.Rig_<UserId> player rigs; attrs RigType, JerseyName, JerseyNumber, CanThrow;
--                            Pelvis attrs HasBall, Down
-- Player attribute Team      1 / 2
-- ReplicatedStorage.GameState attrs BlueScore, RedScore, Quarter, GameClock, PlayClock,
--                            Down, Distance, Spot, Possession, Phase, PatState, Kicker
-- Remotes: RugballThrow:FireServer(target: Vector3, chargeSeconds, passType)  (BallThrowClient L649)
--          PATKick:FireServer(aim -1..1, power 0.05..1)                   (KickClient L275-L294)
--          GameHike:FireServer()                                         (BallThrowClient L719)
local RugballThrow = RepStorage:FindFirstChild('RugballThrow')
local PATKick      = RepStorage:FindFirstChild('PATKick')
local GameHike     = RepStorage:FindFirstChild('GameHike')
local GameState    = RepStorage:FindFirstChild('GameState')
local ThrowCfg
pcall(function() ThrowCfg = require(RepStorage:WaitForChild('BallThrowConfig', 5)) end)

local function ball() local b = workspace:FindFirstChild('Rugball'); return b and b:IsA('BasePart') and b or nil end
local function rigsFolder() return workspace:FindFirstChild('Rigs') end
local function userIdOfRig(rig) return tonumber(string.match(rig.Name, '^Rig_(%d+)$')) end
local function rigRoot(rig) return rig.PrimaryPart or rig:FindFirstChild('Pelvis') or rig:FindFirstChild('Torso') end
local function teamOf(userId)
    local p = userId and Players:GetPlayerByUserId(userId)
    return p and p:GetAttribute('Team') or nil
end
local function myTeam() return LocalPlayer:GetAttribute('Team') end
local function myRig()
    local c = LocalPlayer.Character
    if c and c:IsA('Model') then return c end
    local f = rigsFolder()
    return f and f:FindFirstChild('Rig_' .. LocalPlayer.UserId)
end
local function myRoot() local r = myRig(); return r and rigRoot(r) end
local function hasBall(rig)
    local pel = rig:FindFirstChild('Pelvis') or rigRoot(rig)
    return pel ~= nil and pel:GetAttribute('HasBall') == true
end

local TEAM_COL = { [1] = Color3.fromRGB(80, 140, 240), [2] = Color3.fromRGB(230, 60, 60) }

-- velocity from movement (rigs are simulated, their physics velocity may lie)
local vel = setmetatable({}, { __mode = 'k' })
local function trackVel(part, now)
    local t = vel[part]
    local p = part.Position
    if not t or now - t.t > 0.5 then vel[part] = { p = p, t = now, v = Vector3.zero } return end
    local dt = now - t.t
    if dt < 1 / 90 then return end
    local raw = (p - t.p) / dt
    if raw.Magnitude < 150 then
        local a = 1 - math.exp(-dt / 0.08)
        t.v = t.v + (raw - t.v) * a
    end
    t.p, t.t = p, now
end
local function velOf(part) local t = vel[part]; return t and t.v or Vector3.zero end

-- ================================================================
--  UI
-- ================================================================
local QBGrp   = Tab:AddLeftGroupbox('Quarterback')
local BallGrp = Tab:AddLeftGroupbox('Ball')
local EspGrp  = Tab:AddRightGroupbox('ESP')
local KickGrp = Tab:AddRightGroupbox('Kicking')
local HudGrp  = Tab:AddRightGroupbox('Game info')

QBGrp:AddToggle('RF_ThrowAssist', { Text = 'Throw assist (lead your receiver)', Default = true,
    Tooltip = 'When you release a throw, the aim moves to where the teammate nearest your cursor will be when the ball arrives.' })
QBGrp:AddSlider('RF_SnapRange', { Text = 'Snap range to cursor (studs)', Default = 25, Min = 5, Max = 80, Rounding = 0 })
QBGrp:AddSlider('RF_ExtraLeadMs', { Text = 'Extra lead (ms)', Default = 60, Min = 0, Max = 400, Rounding = 0 })
QBGrp:AddToggle('RF_TopUpCharge', { Text = 'Top up charge to reach target', Default = false,
    Tooltip = 'Raises the charge time sent with the throw to what the distance needs. Whether the server re-checks it is UNCONFIRMED.' })
QBGrp:AddToggle('RF_AutoPassType', { Text = 'Auto pass type (bullet short / lob long)', Default = false })
QBGrp:AddSlider('RF_BulletMax', { Text = 'Bullet up to (studs)', Default = 45, Min = 10, Max = 120, Rounding = 0 })
QBGrp:AddToggle('RF_LeadMarker', { Text = 'Show lead spot while aiming', Default = true })
QBGrp:AddToggle('RF_OpenLabels', { Text = 'Show how open each receiver is', Default = true })
QBGrp:AddToggle('RF_AutoHike', { Text = 'Auto hike when ready', Default = false })

BallGrp:AddToggle('RF_BallESP', { Text = 'Ball ESP', Default = true })
BallGrp:AddToggle('RF_Landing', { Text = 'Landing spot + who gets there first', Default = true })
BallGrp:AddToggle('RF_CarrierESP', { Text = 'Highlight ball carrier', Default = true })

EspGrp:AddToggle('RF_PlayerESP', { Text = 'Player ESP', Default = true })
EspGrp:AddToggle('RF_ShowTeam', { Text = 'Include teammates', Default = true })
EspGrp:AddToggle('RF_ShowInfo', { Text = 'Show position + jersey', Default = true })

KickGrp:AddToggle('RF_PerfectPAT', { Text = 'Perfect PAT aim (dead center)', Default = true })
KickGrp:AddSlider('RF_PATPower', { Text = 'PAT power', Default = 100, Min = 5, Max = 100, Rounding = 0, Suffix = '%',
    Tooltip = 'Best power is UNCONFIRMED. Turn it down if full power misses long.' })

HudGrp:AddToggle('RF_HUD', { Text = 'Scoreboard panel (drag to move)', Default = true })

-- ================================================================
--  GUI pieces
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
screen.Name = 'YazuRagdoll'
screen.ResetOnSpawn = false
screen.Parent = guiParent
onCleanup(function() screen:Destroy() end)
local espFolder = Instance.new('Folder'); espFolder.Parent = screen

local worldFolder = Instance.new('Folder')
worldFolder.Name = 'YazuRagdollMarks'
worldFolder.Parent = workspace
onCleanup(function() worldFolder:Destroy() end)

local function marker(color)
    local p = Instance.new('Part')
    p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.CastShadow = true, false, false, false, false
    p.Shape = Enum.PartType.Cylinder
    p.Size = Vector3.new(0.2, 6, 6)
    p.Material = Enum.Material.Neon
    p.Color = color
    p.Transparency = 1
    p.Parent = worldFolder
    local bb = Instance.new('BillboardGui')
    bb.AlwaysOnTop = true
    bb.Size = UDim2.fromOffset(170, 34)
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
    bb.Parent = espFolder
    return { part = p, bb = bb, label = l }
end
local landMark = marker(Color3.fromRGB(255, 220, 60))
local leadMark = marker(Color3.fromRGB(120, 255, 160))
local function showMark(m, x, y, z, text)
    m.part.CFrame = CFrame.new(x, y + 0.15, z) * CFrame.Angles(0, 0, math.rad(90))
    m.part.Transparency = 0.35
    m.bb.Enabled = text ~= nil
    if text then m.label.Text = text end
end
local function hideMark(m) m.part.Transparency = 1; m.bb.Enabled = false end

local function groundY(x, z, fallback)
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    local ex = { worldFolder }
    local rf = rigsFolder(); if rf then ex[#ex + 1] = rf end
    local b = ball(); if b then ex[#ex + 1] = b end
    params.FilterDescendantsInstances = ex
    local hit = workspace:Raycast(Vector3.new(x, (fallback or 0) + 80, z), Vector3.new(0, -300, 0), params)
    return hit and hit.Position.Y or (fallback or 0)
end

-- ESP
local esp = {}
local function setEsp(key, model, part, color, text, highlight)
    local e = esp[key]
    if not e then
        e = {}
        local bb = Instance.new('BillboardGui')
        bb.AlwaysOnTop = true
        bb.Size = UDim2.fromOffset(170, 34)
        bb.StudsOffset = Vector3.new(0, 3.5, 0)
        local l = Instance.new('TextLabel')
        l.BackgroundTransparency = 1
        l.Size = UDim2.fromScale(1, 1)
        l.Font = Enum.Font.GothamBold
        l.TextSize = 13
        l.TextStrokeTransparency = 0.3
        l.Parent = bb
        bb.Parent = espFolder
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
            e.hl.FillTransparency = 0.7
            e.hl.Parent = espFolder
        end
        e.hl.Adornee = model
        e.hl.FillColor, e.hl.OutlineColor = color, color
    elseif e.hl then e.hl:Destroy(); e.hl = nil end
    e.touched = true
end
local function sweep()
    for k, e in pairs(esp) do
        if e.touched then e.touched = false else
            pcall(function() e.bb:Destroy() end)
            if e.hl then pcall(function() e.hl:Destroy() end) end
            esp[k] = nil
        end
    end
end

-- HUD
local hud = Instance.new('TextLabel')
hud.Position = UDim2.new(0.5, -170, 0, 8)
hud.Size = UDim2.fromOffset(340, 10)
hud.AutomaticSize = Enum.AutomaticSize.Y
hud.BackgroundColor3 = Color3.fromRGB(14, 14, 20)
hud.BackgroundTransparency = 0.25
hud.Font = Enum.Font.Code
hud.TextSize = 14
hud.RichText = true
hud.TextWrapped = true
hud.TextColor3 = Color3.new(1, 1, 1)
hud.Active, hud.Draggable = true, true
hud.Parent = screen
do local c = Instance.new('UICorner'); c.CornerRadius = UDim.new(0, 8); c.Parent = hud end

-- ================================================================
--  THROW ASSIST (rewrites the game's own RugballThrow call)
-- ================================================================
local function throwOrigin()
    local r = myRoot()
    return r and (r.Position + Vector3.new(0, 2.2, 0)) or nil
end

-- Best teammate for a cursor point. Returns lead point (Vector3), receiver rig, flight time.
local function pickReceiver(cursor, passType)
    local from = throwOrigin()
    local rf = rigsFolder()
    if not (from and rf) then return nil end
    local mine = myTeam()
    local best, bestRig, bestT, bestD
    for _, rig in ipairs(rf:GetChildren()) do
        local uid = userIdOfRig(rig)
        local root = rigRoot(rig)
        if root and uid ~= LocalPlayer.UserId and (mine == nil or teamOf(uid) == mine) then
            local v = velOf(root)
            local x, z, t = Pure.leadTarget(from.X, from.Z, root.Position.X, root.Position.Z, v.X, v.Z,
                passType, opt('RF_ExtraLeadMs', 60) / 1000)
            local d = cursor and (Vector3.new(x, cursor.Y, z) - cursor).Magnitude or 0
            local dNow = cursor and (Vector3.new(root.Position.X, cursor.Y, root.Position.Z) - cursor).Magnitude or 0
            local dd = math.min(d, dNow)
            if dd <= opt('RF_SnapRange', 25) and (not bestD or dd < bestD) then
                best, bestRig, bestT, bestD = Vector3.new(x, root.Position.Y, z), rig, t, dd
            end
        end
    end
    if not best then return nil end
    local aim = best
    if ThrowCfg and ThrowCfg.ChestAimPoint then
        local ok, p = pcall(ThrowCfg.ChestAimPoint, from, best, { worldFolder, myRig() })
        if ok and typeof(p) == 'Vector3' then aim = p end
    else
        aim = Vector3.new(best.X, groundY(best.X, best.Z, best.Y) + 5.8, best.Z)
    end
    return aim, bestRig, bestT
end

local function choosePassType(target, given)
    if not on('RF_AutoPassType') then return given end
    local from = throwOrigin()
    if not from then return given end
    local d = Vector3.new(target.X - from.X, 0, target.Z - from.Z).Magnitude
    return d <= opt('RF_BulletMax', 45) and 'Bullet' or 'Lob'
end

if type(hookmetamethod) == 'function' and type(getnamecallmethod) == 'function' then
    local old
    old = hookmetamethod(game, '__namecall', function(self, ...)
        local method = getnamecallmethod()
        if method == 'FireServer' and not (checkcaller and checkcaller()) then
            if self == RugballThrow and on('RF_ThrowAssist') then
                local args = { ... }
                if typeof(args[1]) == 'Vector3' then
                    local passType = type(args[3]) == 'string' and args[3] or 'Lob'
                    local ok, aim = pcall(pickReceiver, args[1], passType)
                    if ok and aim then
                        args[1] = aim
                        args[3] = choosePassType(aim, passType)
                        if on('RF_TopUpCharge') and type(args[2]) == 'number' then
                            local from = throwOrigin()
                            if from then args[2] = math.max(args[2], Pure.chargeFor((aim - from).Magnitude) + 0.03) end
                        end
                        return old(self, table.unpack(args, 1, math.max(#args, 3)))
                    end
                end
            elseif self == PATKick and on('RF_PerfectPAT') then
                return old(self, 0, math.clamp(opt('RF_PATPower', 100) / 100, 0.05, 1))
            end
        end
        return old(self, ...)
    end)
    onCleanup(function() pcall(hookmetamethod, game, '__namecall', old) end)
else
    notify('Throw assist / perfect PAT need hookmetamethod (your executor lacks it)', 6)
end

-- ================================================================
--  MAIN LOOP
-- ================================================================
local hikedAt = 0
local acc = 0
connect(RunService.Heartbeat, function(dt)
    local now = os.clock()
    local rf = rigsFolder()
    local b = ball()
    if rf then for _, rig in ipairs(rf:GetChildren()) do local r = rigRoot(rig); if r then trackVel(r, now) end end end
    if b then trackVel(b, now) end

    -- auto hike (same condition the game uses: ball pre-snap, you hold it, HikeReadyAt passed)
    if on('RF_AutoHike') and GameHike and b and b:GetAttribute('PreSnap') == true then
        local mr = myRig()
        local ready = b:GetAttribute('HikeReadyAt')
        if mr and hasBall(mr) and typeof(ready) == 'number' and ready <= workspace:GetServerTimeNow() and now - hikedAt > 1 then
            hikedAt = now
            pcall(function() GameHike:FireServer() end)
        end
    end

    acc = acc + dt
    if acc < 1 / 20 then return end
    acc = 0

    local me = myRoot()
    local mine = myTeam()

    -- players
    local defenders = {}
    if rf then
        for _, rig in ipairs(rf:GetChildren()) do
            local uid = userIdOfRig(rig)
            local root = rigRoot(rig)
            local team = teamOf(uid)
            if root and uid ~= LocalPlayer.UserId and team ~= mine then defenders[#defenders + 1] = root end
        end
    end
    local iHaveBall = myRig() and hasBall(myRig())
    if rf then
        for _, rig in ipairs(rf:GetChildren()) do
            local uid = userIdOfRig(rig)
            local root = rigRoot(rig)
            local team = teamOf(uid)
            local isMate = mine ~= nil and team == mine
            local carrier = hasBall(rig)
            local show = root and uid ~= LocalPlayer.UserId and on('RF_PlayerESP') and (not isMate or on('RF_ShowTeam'))
            if show or (root and carrier and on('RF_CarrierESP') and uid ~= LocalPlayer.UserId) then
                local col = carrier and Color3.fromRGB(255, 220, 60) or TEAM_COL[team] or Color3.fromRGB(200, 200, 200)
                local parts = { rig:GetAttribute('JerseyName') or rig.Name }
                if on('RF_ShowInfo') then
                    parts[#parts + 1] = string.format('%s #%s', tostring(rig:GetAttribute('RigType') or '?'), tostring(rig:GetAttribute('JerseyNumber') or '?'))
                end
                if me then parts[#parts + 1] = string.format('[%d]', math.floor((root.Position - me.Position).Magnitude + 0.5)) end
                local text = table.concat(parts, ' ')
                if carrier then text = 'BALL  ' .. text end
                if isMate and iHaveBall and on('RF_OpenLabels') then
                    local sep
                    for _, d in ipairs(defenders) do
                        local dd = (d.Position - root.Position).Magnitude
                        if not sep or dd < sep then sep = dd end
                    end
                    if sep then text = text .. string.format('\n%s %.0f', sep >= 8 and 'OPEN' or 'covered', sep) end
                end
                setEsp(rig, rig, root, col, text, true)
            end
        end
    end

    -- ball
    local carried = b and (tonumber(b:GetAttribute('CarrierUserId')) or 0) ~= 0
    if b and on('RF_BallESP') and not carried then
        setEsp('ball', b, b, Color3.fromRGB(255, 220, 60), 'BALL' .. (me and string.format(' [%d]', math.floor((b.Position - me.Position).Magnitude + 0.5)) or ''), true)
    end

    -- landing spot
    local flying = b and (b:GetAttribute('InFlight') == true or b:GetAttribute('Thrown') == true or b:GetAttribute('Kicked') == true)
        and (b:GetAttribute('CarrierUserId') == 0 or b:GetAttribute('CarrierUserId') == nil)
    if flying and on('RF_Landing') then
        local v = b.Anchored and velOf(b) or b.AssemblyLinearVelocity
        local gy = groundY(b.Position.X, b.Position.Z, b.Position.Y - 4)
        local x, z, t = Pure.landing(b.Position.X, b.Position.Y, b.Position.Z, v.X, v.Y, v.Z,
            workspace.Gravity * Pure.CFG.GravityScale, gy + 1)
        if x then
            -- who arrives first, by current speed (min 16 studs/s so standing players still count)
            local bestBlue, bestRed
            if rf then
                for _, rig in ipairs(rf:GetChildren()) do
                    local root = rigRoot(rig)
                    local team = teamOf(userIdOfRig(rig))
                    if root and team then
                        local d = Vector3.new(x - root.Position.X, 0, z - root.Position.Z).Magnitude
                        local s = math.max(velOf(root).Magnitude, 16)
                        local at = Pure.arrival(d, s)
                        local name = rig:GetAttribute('JerseyName') or rig.Name
                        if team == 1 and (not bestBlue or at < bestBlue[2]) then bestBlue = { name, at } end
                        if team == 2 and (not bestRed or at < bestRed[2]) then bestRed = { name, at } end
                    end
                end
            end
            local txt = string.format('LANDS %.1fs', t)
            if bestBlue then txt = txt .. string.format('\nBlue %s %.1fs', bestBlue[1], bestBlue[2]) end
            if bestRed then txt = txt .. string.format('  Red %s %.1fs', bestRed[1], bestRed[2]) end
            showMark(landMark, x, groundY(x, z, gy), z, txt)
        else hideMark(landMark) end
    else hideMark(landMark) end

    -- lead spot while aiming
    if on('RF_LeadMarker') and on('RF_ThrowAssist') and LocalPlayer:GetAttribute('ThrowAimingLocal') == true then
        local cam = workspace.CurrentCamera
        local cursor
        local uis = game:GetService('UserInputService')
        local loc = uis.MouseEnabled and uis:GetMouseLocation() or cam.ViewportSize / 2
        local ray = cam:ViewportPointToRay(loc.X, loc.Y)
        local params = RaycastParams.new()
        params.FilterType = Enum.RaycastFilterType.Exclude
        params.FilterDescendantsInstances = { worldFolder, myRig() }
        local hit = workspace:Raycast(ray.Origin, ray.Direction * 2000, params)
        cursor = hit and hit.Position
        local aim, rig, t = pickReceiver(cursor, 'Lob')
        if aim then
            showMark(leadMark, aim.X, groundY(aim.X, aim.Z, aim.Y - 6), aim.Z,
                string.format('LEAD %s  %.1fs', rig:GetAttribute('JerseyName') or rig.Name, t or 0))
        else hideMark(leadMark) end
    else hideMark(leadMark) end

    sweep()

    -- scoreboard
    hud.Visible = on('RF_HUD') and GameState ~= nil
    if hud.Visible then
        local g = function(k) return GameState:GetAttribute(k) end
        local poss = g('Possession')
        local lines = {
            string.format('<font color="#508cf0">BLUE %s</font>  -  <font color="#e63c3c">%s RED</font>   Q%s  %s',
                tostring(g('BlueScore') or 0), tostring(g('RedScore') or 0), tostring(g('Quarter') or '?'), Pure.clock(g('GameClock'))),
            string.format('%s & %s at %s   play clock %s   ball: %s',
                tostring(g('Down') or '?'), tostring(g('Distance') or '?'), tostring(g('Spot') or '?'),
                tostring(math.floor(tonumber(g('PlayClock')) or 0)), poss == 1 and 'Blue' or poss == 2 and 'Red' or '?'),
        }
        if g('Phase') then lines[#lines + 1] = 'Phase: ' .. tostring(g('Phase')) end
        hud.Text = table.concat(lines, '\n')
    end
end)

notify('Yazu Ragdoll Football loaded', 3)

end
