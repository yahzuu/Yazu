-- ================================================================
--  Yazu | features/ultimate_football.lua
--  Ultimate Football: PlaceId 4940687511 (dump PlaceVersion 20804), also 2338325648,
--  GameId 184199275. Paths below come from that dump. Unknowns are marked UNCONFIRMED.
-- ================================================================

-- >>> PURE  (no Roblox globals; tests/ultimate_test.luau)
local Pure = {}

-- Assets.Modules.Shared.Services.FootballMath: gravity -28 studs/s^2, TimeScale 1.
Pure.GRAVITY = 28

-- Landing spot for a ball at (px,py,pz) moving (vx,vy,vz) under gravity g, ground at gy.
function Pure.landing(px, py, pz, vx, vy, vz, g, gy)
    local a, b, c = -0.5 * g, vy, py - gy
    if c <= 0 then return px, pz, 0 end
    if g <= 0 then return nil end
    local disc = b * b - 4 * a * c
    if disc < 0 then return nil end
    local s = math.sqrt(disc)
    local t1, t2 = (-b - s) / (2 * a), (-b + s) / (2 * a)
    local t = math.max(t1, t2)
    if t < 0 then return nil end
    return px + vx * t, pz + vz * t, t
end

-- Initial velocity of a pass from the replicated GameStatus.BallInfo
-- (Origin, Target, Power): FootballMath.GetSpotAtTime moves the ball along
-- unit(Target - Origin) * Power. Returns vx, vy, vz.
function Pure.ballInfoVelocity(ox, oy, oz, tx, ty, tz, power)
    local dx, dy, dz = tx - ox, ty - oy, tz - oz
    local m = math.sqrt(dx * dx + dy * dy + dz * dz)
    if m < 1e-6 then return 0, 0, 0 end
    return dx / m * power, dy / m * power, dz / m * power
end

-- The game's own mobile auto-catch rule (MECH_ControlsCatchHikeThrow L131-L133):
-- catch when you are not holding a ball, not already catching, the ball is
-- moving (LinearVelocity enabled) and it is closer than 15 studs.
Pure.GAME_CATCH_RANGE = 15
function Pure.shouldCatch(holding, alreadyCatching, ballMoving, dist, range)
    range = math.min(range or Pure.GAME_CATCH_RANGE, Pure.GAME_CATCH_RANGE)
    return not holding and not alreadyCatching and ballMoving and dist < range
end

-- Pick the receiver nearest the cursor on screen.
-- cands = { {id=, sx=, sy=, onScreen=} }, cursor sx/sy, max pixels.
function Pure.nearestOnScreen(cands, cx, cy, maxPx)
    local best, bestD
    for _, c in ipairs(cands) do
        if c.onScreen then
            local dx, dy = c.sx - cx, c.sy - cy
            local d = math.sqrt(dx * dx + dy * dy)
            if d <= maxPx and (not bestD or d < bestD) then best, bestD = c, d end
        end
    end
    return best, bestD
end
-- <<< PURE

return function(State, Tabs, Services, Library)

local Tab = Tabs.UltimateFootball
if not Tab then return end

local RunService  = Services.RunService
local Players     = Services.Players
local LocalPlayer = Services.LocalPlayer
local RepStorage  = game:GetService('ReplicatedStorage')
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
--  GAME OBJECTS (dump)
-- ================================================================
-- ReplicatedStorage.Games.<gameId>     settings folder: ReEvent (RemoteEvent), GameStatus
--                                      (Hiked, BallInAir, Offense, BallInfo{Origin,Target,Power},
--                                      WindSpeed, WindDegree), GameInstance (ObjectValue -> workspace game)
-- <GameInstance>.Replicated.Hitboxes.<playerName>   throw target boxes (MECH_ControlsQuarterback L537)
-- Player.Replicated.GameID / TeamID    StringValues
-- Footballs: BaseParts named "Football" (held ones sit inside the character)
-- ReEvent:FireServer("Mechanics", "ThrowBall", { AutoThrow, Target, Power, PlayerTarget })  (L313-L329)
-- ReEvent:FireServer("Mechanics", "Catching", true)                                        (L72)
local function replicatedOf(p) return p:FindFirstChild('Replicated') end
local function valueOf(parent, name)
    local v = parent and parent:FindFirstChild(name)
    return v and v:IsA('ValueBase') and v.Value or nil
end
local function gameIdOf(p) return valueOf(replicatedOf(p), 'GameID') end
local function teamIdOf(p) return valueOf(replicatedOf(p), 'TeamID') end

local function settingsFolder()
    local gid = gameIdOf(LocalPlayer)
    local games = RepStorage:FindFirstChild('Games')
    if not (games and gid and gid ~= '') then return nil end
    return games:FindFirstChild(tostring(gid))
end
local function gameInstance(settings)
    local gi = settings and settings:FindFirstChild('GameInstance')
    return gi and gi.Value or nil
end
local function status(settings) return settings and settings:FindFirstChild('GameStatus') end

-- footballs, tracked as they appear
local footballs = setmetatable({}, { __mode = 'k' })
local function trackBall(d) if d:IsA('BasePart') and d.Name == 'Football' then footballs[d] = true end end
task.spawn(function() for _, d in ipairs(workspace:GetDescendants()) do trackBall(d) end end)
connect(workspace.DescendantAdded, trackBall)

local function ballMoving(b)
    local lv = b:FindFirstChildOfClass('LinearVelocity') or b:FindFirstChild('LinearVelocity')
    if lv and lv:IsA('LinearVelocity') then return lv.Enabled end
    return b.AssemblyLinearVelocity.Magnitude > 5
end
local function holder(b)
    local m = b.Parent
    while m and m ~= workspace do
        local p = Players:GetPlayerFromCharacter(m)
        if p then return p end
        m = m.Parent
    end
    return nil
end
local function myChar() return LocalPlayer.Character end
local function myRoot() local c = myChar(); return c and c:FindFirstChild('HumanoidRootPart') end
local function iHold()
    local c = myChar()
    return c ~= nil and c:FindFirstChild('Football', true) ~= nil
end

-- velocity from movement
local vel = setmetatable({}, { __mode = 'k' })
local function trackVel(part, now)
    local t = vel[part]
    local p = part.Position
    if not t or now - t.t > 0.5 then vel[part] = { p = p, t = now, v = Vector3.zero } return end
    local dt = now - t.t
    if dt < 1 / 90 then return end
    local raw = (p - t.p) / dt
    if raw.Magnitude < 250 then t.v = t.v + (raw - t.v) * (1 - math.exp(-dt / 0.06)) end
    t.p, t.t = p, now
end
local function velOf(part) local t = vel[part]; return t and t.v or Vector3.zero end

-- ================================================================
--  UI
-- ================================================================
local QBGrp    = Tab:AddLeftGroupbox('Quarterback')
local CatchGrp = Tab:AddLeftGroupbox('Catching')
local BallGrp  = Tab:AddRightGroupbox('Ball')
local EspGrp   = Tab:AddRightGroupbox('ESP')

QBGrp:AddToggle('UF_AutoThrow', { Text = 'Auto throw to receiver near cursor', Default = true,
    Tooltip = "Turns your throw into the game's own auto-throw (what mobile / controller players get) aimed at the teammate nearest your cursor. Whether the server allows it from PC is UNCONFIRMED." })
QBGrp:AddSlider('UF_AutoThrowPx', { Text = 'Cursor snap (pixels)', Default = 160, Min = 40, Max = 500, Rounding = 0 })
QBGrp:AddToggle('UF_TargetMarker', { Text = 'Show target while holding ball', Default = true })
QBGrp:AddToggle('UF_OpenLabels', { Text = 'Show how open each receiver is', Default = true })

CatchGrp:AddToggle('UF_AutoCatch', { Text = 'Auto catch (game\'s mobile rule)', Default = true,
    Tooltip = 'Presses catch for you when a moving ball is within range. The game does exactly this for mobile players at 15 studs, so the range cannot go higher.' })
CatchGrp:AddSlider('UF_CatchRange', { Text = 'Catch range (studs, max 15)', Default = 12, Min = 4, Max = 15, Rounding = 0 })

BallGrp:AddToggle('UF_BallESP', { Text = 'Ball ESP', Default = true })
BallGrp:AddToggle('UF_Landing', { Text = 'Landing spot + who gets there first', Default = true })
BallGrp:AddToggle('UF_Wind', { Text = 'Show wind', Default = true })

EspGrp:AddToggle('UF_PlayerESP', { Text = 'Player ESP', Default = true })
EspGrp:AddToggle('UF_ShowTeam', { Text = 'Include teammates', Default = true })
EspGrp:AddToggle('UF_CarrierESP', { Text = 'Highlight ball carrier', Default = true })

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
screen.Name = 'YazuUF'
screen.ResetOnSpawn = false
screen.Parent = guiParent
onCleanup(function() screen:Destroy() end)
local espFolder = Instance.new('Folder'); espFolder.Parent = screen
local worldFolder = Instance.new('Folder'); worldFolder.Name = 'YazuUFMarks'; worldFolder.Parent = workspace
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
    bb.Size = UDim2.fromOffset(190, 36)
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
    for _, p in ipairs(Players:GetPlayers()) do if p.Character then ex[#ex + 1] = p.Character end end
    for b in pairs(footballs) do ex[#ex + 1] = b end
    params.FilterDescendantsInstances = ex
    local hit = workspace:Raycast(Vector3.new(x, (fallback or 0) + 100, z), Vector3.new(0, -400, 0), params)
    return hit and hit.Position.Y or (fallback or 0)
end

local esp = {}
local function setEsp(key, model, part, color, text, hl)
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
    if hl then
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

local windLabel = Instance.new('TextLabel')
windLabel.AnchorPoint = Vector2.new(1, 0)
windLabel.Position = UDim2.new(1, -16, 0, 60)
windLabel.Size = UDim2.fromOffset(170, 26)
windLabel.BackgroundColor3 = Color3.fromRGB(14, 14, 20)
windLabel.BackgroundTransparency = 0.3
windLabel.Font = Enum.Font.GothamBold
windLabel.TextSize = 14
windLabel.TextColor3 = Color3.new(1, 1, 1)
windLabel.Visible = false
windLabel.Parent = screen
do local c = Instance.new('UICorner'); c.CornerRadius = UDim.new(0, 6); c.Parent = windLabel end

-- ================================================================
--  AUTO THROW (rewrites the game's own ThrowBall payload)
-- ================================================================
local function teammateBoxes()
    local s = settingsFolder()
    local gi = gameInstance(s)
    local rep = gi and gi:FindFirstChild('Replicated')
    local boxes = rep and rep:FindFirstChild('Hitboxes')
    if not boxes then return {} end
    local mine, myGame = teamIdOf(LocalPlayer), gameIdOf(LocalPlayer)
    local out = {}
    for _, box in ipairs(boxes:GetChildren()) do
        local p = Players:FindFirstChild(box.Name)
        if p and p ~= LocalPlayer and gameIdOf(p) == myGame and teamIdOf(p) == mine and box:IsA('BasePart') then
            out[#out + 1] = box
        end
    end
    return out
end

local function cursorPos()
    local cam = workspace.CurrentCamera
    if UIS.MouseEnabled then return UIS:GetMouseLocation() end
    return cam.ViewportSize / 2
end

local function boxNearCursor()
    local cam = workspace.CurrentCamera
    local c = cursorPos()
    local cands = {}
    for _, box in ipairs(teammateBoxes()) do
        local sp, onScreen = cam:WorldToViewportPoint(box.Position)
        cands[#cands + 1] = { id = box, sx = sp.X, sy = sp.Y, onScreen = onScreen and sp.Z > 0 }
    end
    local best = Pure.nearestOnScreen(cands, c.X, c.Y, opt('UF_AutoThrowPx', 160))
    return best and best.id or nil
end

if type(hookmetamethod) == 'function' and type(getnamecallmethod) == 'function' then
    local old
    old = hookmetamethod(game, '__namecall', function(self, ...)
        if getnamecallmethod() == 'FireServer' and not (checkcaller and checkcaller()) and on('UF_AutoThrow') then
            local a1, a2, a3 = ...
            if a1 == 'Mechanics' and a2 == 'ThrowBall' and type(a3) == 'table' and typeof(self) == 'Instance' and self.Name == 'ReEvent' then
                local ok, box = pcall(boxNearCursor)
                if ok and box then
                    local payload = table.clone(a3)
                    payload.AutoThrow = true
                    payload.PlayerTarget = box
                    payload.Target = box.Position
                    return old(self, a1, a2, payload)
                end
            end
        end
        return old(self, ...)
    end)
    onCleanup(function() pcall(hookmetamethod, game, '__namecall', old) end)
else
    notify('Auto throw needs hookmetamethod (your executor lacks it)', 6)
end

-- ================================================================
--  MAIN LOOP
-- ================================================================
local lastCatch = 0
local acc = 0
local TEAM_A, TEAM_B = Color3.fromRGB(80, 150, 255), Color3.fromRGB(255, 80, 80)

connect(RunService.Heartbeat, function(dt)
    local now = os.clock()
    for b in pairs(footballs) do if b.Parent then trackVel(b, now) end end
    for _, p in ipairs(Players:GetPlayers()) do
        local r = p.Character and p.Character:FindFirstChild('HumanoidRootPart')
        if r then trackVel(r, now) end
    end

    local s = settingsFolder()
    local st = status(s)
    local me = myRoot()

    -- auto catch, every frame (throttled)
    if on('UF_AutoCatch') and s and me and valueOf(st, 'Hiked') == true and now - lastCatch > 0.15 then
        local holding = iHold()
        local catching = valueOf(me, 'LocalCatchTracker')
        for b in pairs(footballs) do
            if b.Parent and not holder(b) then
                local d = (b.Position - me.Position).Magnitude
                if Pure.shouldCatch(holding, catching ~= nil and catching ~= 0, ballMoving(b), d, opt('UF_CatchRange', 12)) then
                    local re = s:FindFirstChild('ReEvent')
                    if re then
                        lastCatch = now
                        pcall(function() re:FireServer('Mechanics', 'Catching', true) end)
                    end
                    break
                end
            end
        end
    end

    acc = acc + dt
    if acc < 1 / 20 then return end
    acc = 0

    local mine, myGame = teamIdOf(LocalPlayer), gameIdOf(LocalPlayer)
    local holdingNow = iHold()

    -- players
    local enemies = {}
    for _, p in ipairs(Players:GetPlayers()) do
        local r = p.Character and p.Character:FindFirstChild('HumanoidRootPart')
        if r and p ~= LocalPlayer and gameIdOf(p) == myGame and teamIdOf(p) ~= mine then enemies[#enemies + 1] = r end
    end
    local targetBox = holdingNow and on('UF_TargetMarker') and on('UF_AutoThrow') and boxNearCursor() or nil
    for _, p in ipairs(Players:GetPlayers()) do
        local c = p.Character
        local r = c and c:FindFirstChild('HumanoidRootPart')
        if r and p ~= LocalPlayer and (myGame == nil or gameIdOf(p) == myGame) then
            local mate = mine ~= nil and teamIdOf(p) == mine
            local carrier = c:FindFirstChild('Football', true) ~= nil
            if (on('UF_PlayerESP') and (not mate or on('UF_ShowTeam'))) or (carrier and on('UF_CarrierESP')) then
                local col = carrier and Color3.fromRGB(255, 220, 60) or (mate and TEAM_A or TEAM_B)
                local txt = p.DisplayName
                if me then txt = txt .. string.format(' [%d]', math.floor((r.Position - me.Position).Magnitude + 0.5)) end
                if carrier then txt = 'BALL  ' .. txt end
                if mate and holdingNow and on('UF_OpenLabels') then
                    local sep
                    for _, e in ipairs(enemies) do
                        local d = (e.Position - r.Position).Magnitude
                        if not sep or d < sep then sep = d end
                    end
                    if sep then txt = txt .. string.format('\n%s %.0f', sep >= 8 and 'OPEN' or 'covered', sep) end
                end
                if targetBox and targetBox.Name == p.Name then txt = '>> TARGET <<\n' .. txt end
                setEsp(p, c, r, col, txt, true)
            end
        end
    end

    -- ball(s)
    local flying
    for b in pairs(footballs) do
        if b.Parent and not holder(b) then
            if on('UF_BallESP') then
                setEsp(b, b, b, Color3.fromRGB(255, 220, 60),
                    'BALL' .. (me and string.format(' [%d]', math.floor((b.Position - me.Position).Magnitude + 0.5)) or ''), true)
            end
            if ballMoving(b) then flying = b end
        end
    end

    if flying and on('UF_Landing') then
        local v = velOf(flying)
        if v.Magnitude < 1 and st then
            local info = st:FindFirstChild('BallInfo')
            local o, t, pw = valueOf(info, 'Origin'), valueOf(info, 'Target'), valueOf(info, 'Power')
            if typeof(o) == 'Vector3' and typeof(t) == 'Vector3' and type(pw) == 'number' then
                local vx, vy, vz = Pure.ballInfoVelocity(o.X, o.Y, o.Z, t.X, t.Y, t.Z, pw)
                v = Vector3.new(vx, vy, vz)
            end
        end
        local gy = groundY(flying.Position.X, flying.Position.Z, flying.Position.Y - 5)
        local x, z, t = Pure.landing(flying.Position.X, flying.Position.Y, flying.Position.Z, v.X, v.Y, v.Z, Pure.GRAVITY, gy + 1.5)
        if x then
            local bestMate, bestFoe
            for _, p in ipairs(Players:GetPlayers()) do
                local r = p.Character and p.Character:FindFirstChild('HumanoidRootPart')
                if r and (myGame == nil or gameIdOf(p) == myGame) then
                    local d = Vector3.new(x - r.Position.X, 0, z - r.Position.Z).Magnitude
                    local at = d / math.max(velOf(r).Magnitude, 16)
                    local mate = teamIdOf(p) == mine
                    if mate and (not bestMate or at < bestMate[2]) then bestMate = { p.DisplayName, at } end
                    if not mate and (not bestFoe or at < bestFoe[2]) then bestFoe = { p.DisplayName, at } end
                end
            end
            local txt = string.format('LANDS %.1fs', t)
            if bestMate then txt = txt .. string.format('\nUs: %s %.1fs', bestMate[1], bestMate[2]) end
            if bestFoe then txt = txt .. string.format('  Them: %s %.1fs', bestFoe[1], bestFoe[2]) end
            showMark(landMark, x, groundY(x, z, gy), z, txt)
        else hideMark(landMark) end
    else hideMark(landMark) end

    sweep()

    -- wind (GameStatus.WindSpeed / WindDegree, used by kicking)
    windLabel.Visible = on('UF_Wind') and st ~= nil and valueOf(st, 'WindSpeed') ~= nil
    if windLabel.Visible then
        windLabel.Text = string.format('Wind %s mph  %s°', tostring(valueOf(st, 'WindSpeed')), tostring(valueOf(st, 'WindDegree')))
    end
end)

notify('Yazu Ultimate Football loaded', 3)

end
