-- Minimal Roblox stand-in with a real instance tree, enough to load a Yazu feature file.
local function class_isa(cls, want)
    if cls == want then return true end
    local parents = {
        Part = { 'BasePart', 'PVInstance' }, MeshPart = { 'BasePart', 'PVInstance' },
        UnionOperation = { 'BasePart', 'PVInstance' }, Model = { 'PVInstance' },
        BoolValue = { 'ValueBase' }, StringValue = { 'ValueBase' }, NumberValue = { 'ValueBase' },
        IntValue = { 'ValueBase' }, CFrameValue = { 'ValueBase' }, Vector3Value = { 'ValueBase' },
        Script = { 'BaseScript', 'LuaSourceContainer' }, LocalScript = { 'BaseScript', 'LuaSourceContainer' },
        Humanoid = {}, ClickDetector = {}, ProximityPrompt = {},
        RemoteEvent = {}, RemoteFunction = {}, UnreliableRemoteEvent = {},
        Folder = {}, Highlight = {}, BillboardGui = {}, TextLabel = {}, Frame = {},
    }
    for _, p in ipairs(parents[cls] or {}) do if p == want then return true end end
    return false
end

local function deadSignal0()
    return { Connect = function() return { Disconnect = function() end } end,
             Once = function() return { Disconnect = function() end } end,
             Wait = function() return nil end }
end
local Inst = {}
Inst.__index = function(self, k)
    local m = rawget(Inst, k)
    if m then return m end
    local props = rawget(self, '_props')
    if props and props[k] ~= nil then return props[k] end
    -- children are reachable by name, like the real thing
    for _, c in ipairs(rawget(self, '_children') or {}) do
        if c._props.Name == k then return c end
    end
    return nil
end
Inst.__newindex = function(self, k, v)
    if k == 'Parent' then
        local old = self._props.Parent
        if old then
            for i, c in ipairs(old._children) do if c == self then table.remove(old._children, i) break end end
        end
        self._props.Parent = v
        if v then table.insert(v._children, self) end
        return
    end
    self._props[k] = v
end

local function newInstance(cls, name, parent)
    local self = setmetatable({ __isInstance = true, _class = cls, _children = {}, _attrs = {}, _tags = {},
        ChildAdded = deadSignal0(), ChildRemoved = deadSignal0(), DescendantAdded = deadSignal0(),
        DescendantRemoving = deadSignal0(), AncestryChanged = deadSignal0(), Changed = deadSignal0(),
        Destroying = deadSignal0(), AttributeChanged = deadSignal0(), Touched = deadSignal0(),
        _props = { Name = name or cls, Parent = nil, Transparency = 0, Visible = true, Text = '',
                   Value = nil, CanCollide = true, CanTouch = true, MaxActivationDistance = 12 } }, Inst)
    if parent then self.Parent = parent end
    return self
end

function Inst:IsA(c) return class_isa(self._class, c) end
function Inst:Destroy() self.Parent = nil end
function Inst:Clone() return newInstance(self._class, self._props.Name) end
function Inst:GetChildren()
    local out = {}
    for i, c in ipairs(self._children) do out[i] = c end
    return out
end
function Inst:GetDescendants()
    local out = {}
    local function walk(n)
        for _, c in ipairs(n._children) do out[#out + 1] = c; walk(c) end
    end
    walk(self)
    return out
end
function Inst:FindFirstChild(name, deep)
    for _, c in ipairs(self._children) do if c._props.Name == name then return c end end
    if deep then
        for _, c in ipairs(self:GetDescendants()) do if c._props.Name == name then return c end end
    end
    return nil
end
function Inst:FindFirstChildOfClass(cls)
    for _, c in ipairs(self._children) do if c._class == cls then return c end end
    return nil
end
function Inst:FindFirstChildWhichIsA(cls, deep)
    local pool = deep and self:GetDescendants() or self._children
    for _, c in ipairs(pool) do if c:IsA(cls) then return c end end
    return nil
end
function Inst:WaitForChild(name) return self:FindFirstChild(name) end
function Inst:IsDescendantOf() return true end
function Inst:SetAttribute(k, v) self._attrs[k] = v end
function Inst:GetAttribute(k) return self._attrs[k] end
function Inst:GetAttributes()
    local out = {}
    for k, v in pairs(self._attrs) do out[k] = v end
    return out
end
function Inst:AddTag(t) self._tags[t] = true end
function Inst:HasTag(t) return self._tags[t] == true end
function Inst:GetPivot() return CFrame.new(self._props.Position or Vector3.new(0, 0, 0)) end
function Inst:PivotTo() end
local function deadSignal()
    return { Connect = function() return { Disconnect = function() end } end,
             Once = function() return { Disconnect = function() end } end,
             Wait = function() return nil end }
end
-- A live property signal, so a suite can set .Text and see the listener run.
-- Fire it by hand with inst:_firePropertyChanged('Text'); nothing in the stub
-- watches real property writes.
function Inst:GetPropertyChangedSignal(prop)
    self._propSignals = self._propSignals or {}
    local bucket = self._propSignals[prop]
    if not bucket then
        bucket = {}
        self._propSignals[prop] = bucket
        bucket.signal = {
            Connect = function(_, fn)
                bucket[#bucket + 1] = fn
                return { Disconnect = function()
                    for index = #bucket, 1, -1 do
                        if bucket[index] == fn then table.remove(bucket, index) end
                    end
                end }
            end,
            Once = function(_, fn) return bucket.signal:Connect(fn) end,
            Wait = function() return nil end,
        }
    end
    return bucket.signal
end

function Inst:_firePropertyChanged(prop)
    local bucket = self._propSignals and self._propSignals[prop]
    if not bucket then return end
    for index = 1, #bucket do
        bucket[index]()
    end
end
function Inst:GetAttributeChangedSignal() return deadSignal() end
function Inst:GetAttributeChangedSignals() return deadSignal() end
function Inst:FireServer(...) FIRED[#FIRED + 1] = { ... } end
function Inst:InvokeServer(...) INVOKED[#INVOKED + 1] = { ... } return INVOKE_RESULT end
Instance = { new = function(cls) return newInstance(cls) end }
MODULES = {}
local realRequire = require
require = function(node)
    if type(node) == 'table' and MODULES[node] then return MODULES[node] end
    error('stub require: nothing registered for ' .. tostring(node and node._props and node._props.Name), 0)
end

-- value types
local mtV3 = {}
mtV3.__index = mtV3
mtV3.__add = function(a, b) return Vector3.new(a.X + b.X, a.Y + b.Y, a.Z + b.Z) end
mtV3.__sub = function(a, b) return Vector3.new(a.X - b.X, a.Y - b.Y, a.Z - b.Z) end
mtV3.__mul = function(a, b)
    if type(b) == 'number' then return Vector3.new(a.X * b, a.Y * b, a.Z * b) end
    return Vector3.new(a.X * b.X, a.Y * b.Y, a.Z * b.Z)
end
mtV3.__div = function(a, b) return Vector3.new(a.X / b, a.Y / b, a.Z / b) end
mtV3.__unm = function(a) return Vector3.new(-a.X, -a.Y, -a.Z) end
mtV3.__eq = function(a, b) return a.X == b.X and a.Y == b.Y and a.Z == b.Z end
function mtV3:Dot(o) return self.X * o.X + self.Y * o.Y + self.Z * o.Z end
function mtV3:Cross(o) return Vector3.new(self.Y * o.Z - self.Z * o.Y, self.Z * o.X - self.X * o.Z, self.X * o.Y - self.Y * o.X) end
local function rawV3(x, y, z)
    local t = setmetatable({ X = x or 0, Y = y or 0, Z = z or 0 }, mtV3)
    t.Magnitude = math.sqrt(t.X ^ 2 + t.Y ^ 2 + t.Z ^ 2)
    return t
end
mtV3.__index = function(self, k)
    local m = rawget(mtV3, k)
    if m ~= nil then return m end
    if k == 'Unit' then
        local mag = rawget(self, 'Magnitude') or 0
        if mag > 0 then return rawV3(self.X / mag, self.Y / mag, self.Z / mag) end
        return self
    end
    return nil
end
Vector3 = { new = rawV3, zero = nil }
Vector3.zero = Vector3.new(0, 0, 0)
Vector2 = { new = function(x, y) return { X = x or 0, Y = y or 0, Magnitude = math.sqrt((x or 0) ^ 2 + (y or 0) ^ 2) } end }

-- a real JSON pair, so save/load round-trips are actually exercised
local function isArray(t)
    local n = 0
    for k in pairs(t) do
        if type(k) ~= 'number' then return false end
        if k > n then n = k end
    end
    return n == #t
end
function JSON_ENCODE(value)
    local ty = type(value)
    if value == nil then return 'null' end
    if ty == 'boolean' then return tostring(value) end
    if ty == 'number' then
        if value ~= value or value == math.huge or value == -math.huge then return 'null' end
        return string.format('%.14g', value)
    end
    if ty == 'string' then
        return '"' .. value:gsub('[%c"\\]', function(c)
            if c == '"' then return '\\"' end
            if c == '\\' then return '\\\\' end
            return string.format('\\u%04x', string.byte(c))
        end) .. '"'
    end
    if ty == 'table' then
        local parts = {}
        if isArray(value) then
            for _, v in ipairs(value) do parts[#parts + 1] = JSON_ENCODE(v) end
            return '[' .. table.concat(parts, ',') .. ']'
        end
        for k, v in pairs(value) do
            parts[#parts + 1] = JSON_ENCODE(tostring(k)) .. ':' .. JSON_ENCODE(v)
        end
        return '{' .. table.concat(parts, ',') .. '}'
    end
    return 'null'
end
local function skipSpace(text, i)
    while i <= #text and text:sub(i, i):match('%s') do i = i + 1 end
    return i
end
local parseValue
local function parseString(text, i)
    local out, j = {}, i + 1
    while j <= #text do
        local c = text:sub(j, j)
        if c == '"' then return table.concat(out), j + 1 end
        if c == '\\' then
            local e = text:sub(j + 1, j + 1)
            if e == 'u' then
                out[#out + 1] = string.char(tonumber(text:sub(j + 2, j + 5), 16) % 256)
                j = j + 6
            else
                out[#out + 1] = (e == 'n' and '\n') or (e == 't' and '\t') or e
                j = j + 2
            end
        else
            out[#out + 1] = c
            j = j + 1
        end
    end
    error('unterminated string in JSON', 0)
end
parseValue = function(text, i)
    i = skipSpace(text, i)
    local c = text:sub(i, i)
    if c == '{' then
        local obj = {}
        i = skipSpace(text, i + 1)
        if text:sub(i, i) == '}' then return obj, i + 1 end
        while true do
            local key
            key, i = parseString(text, skipSpace(text, i))
            i = skipSpace(text, i)
            i = i + 1 -- the colon
            local v
            v, i = parseValue(text, i)
            obj[key] = v
            i = skipSpace(text, i)
            local d = text:sub(i, i)
            if d == ',' then i = i + 1 elseif d == '}' then return obj, i + 1
            else error('bad object in JSON at ' .. i, 0) end
        end
    elseif c == '[' then
        local arr = {}
        i = skipSpace(text, i + 1)
        if text:sub(i, i) == ']' then return arr, i + 1 end
        while true do
            local v
            v, i = parseValue(text, i)
            arr[#arr + 1] = v
            i = skipSpace(text, i)
            local d = text:sub(i, i)
            if d == ',' then i = i + 1 elseif d == ']' then return arr, i + 1
            else error('bad array in JSON at ' .. i, 0) end
        end
    elseif c == '"' then
        return parseString(text, i)
    elseif text:sub(i, i + 3) == 'true' then return true, i + 4
    elseif text:sub(i, i + 4) == 'false' then return false, i + 5
    elseif text:sub(i, i + 3) == 'null' then return nil, i + 4
    else
        local numText = text:match('^%-?%d+%.?%d*[eE]?[%+%-]?%d*', i)
        if not numText then error('bad value in JSON at ' .. i, 0) end
        return tonumber(numText), i + #numText
    end
end
function JSON_DECODE(text)
    local v = parseValue(tostring(text), 1)
    return v
end

local mtCF = {}
mtCF.__index = mtCF
mtCF.__mul = function(a, b)
    if getmetatable(b) == mtCF then return CFrame.new(a.Position + b.Position) end
    return a.Position + b
end
mtCF.__add = function(a, b) return CFrame.new(a.Position + b) end
mtCF.__sub = function(a, b) return CFrame.new(a.Position - b) end
local function makeCF(pos, lookVec)
    pos = pos or Vector3.new(0, 0, 0)
    lookVec = lookVec or Vector3.new(0, 0, -1)
    if lookVec.Magnitude > 0 then lookVec = lookVec.Unit end
    return setmetatable({ Position = pos, p = pos, LookVector = lookVec,
        RightVector = Vector3.new(1, 0, 0), UpVector = Vector3.new(0, 1, 0) }, mtCF)
end
mtCF.Lerp = function(self, other, alpha)
    alpha = alpha or 0
    local function mix(a, b)
        return Vector3.new(a.X + (b.X - a.X) * alpha, a.Y + (b.Y - a.Y) * alpha, a.Z + (b.Z - a.Z) * alpha)
    end
    return makeCF(mix(self.Position, other.Position), mix(self.LookVector, other.LookVector))
end
mtCF.ToObjectSpace = function(self, other) return makeCF(other.Position - self.Position, self.LookVector) end
CFrame = { new = function(p, look, z)
    -- Three numbers is x, y, z. This used to read CFrame.new(x, y, z) as
    -- x, y and nothing, which silently dropped every Z a check ever built
    -- from numbers.
    if type(p) == 'number' then return makeCF(Vector3.new(p, look or 0, z or 0), nil) end
    if look ~= nil and getmetatable(look) ~= mtCF and type(look) ~= 'number' then
        return makeCF(p, look - p)
    end
    return makeCF(p, nil)
end, Angles = function() return makeCF(Vector3.new(0, 0, 0), nil) end,
   lookAt = function(eye, at) return makeCF(eye, at and (at - eye) or nil) end }
Color3 = { fromRGB = function(r, g, b) return { R = (r or 0) / 255, G = (g or 0) / 255, B = (b or 0) / 255 } end,
           new = function(r, g, b) return { R = r or 0, G = g or 0, B = b or 0 } end }
UDim2 = { new = function(...) return { ... } end, fromScale = function(...) return { ... } end, fromOffset = function(...) return { ... } end }
UDim = { new = function(...) return { ... } end }
Rect = { new = function(...) return { ... } end }
NumberRange = { new = function(...) return { ... } end }
Ray = { new = function(...) return { ... } end }

local function enumFamily(names)
    local t = {}
    for i, n in ipairs(names) do t[n] = { Name = n, Value = i - 1 } end
    return setmetatable(t, { __index = function(_, k) return { Name = k, Value = 0 } end })
end
Enum = setmetatable({
    KeyCode = enumFamily({ 'W', 'A', 'S', 'D', 'Space', 'LeftControl', 'C', 'E', 'Q', 'F' }),
    UserInputState = enumFamily({ 'Begin', 'Change', 'End', 'Cancel' }),
    UserInputType = enumFamily({ 'MouseButton1', 'MouseButton2', 'Keyboard' }),
    HumanoidStateType = enumFamily({ 'Swimming', 'Freefall', 'Running', 'Dead', 'GettingUp' }),
    AnimationPriority = enumFamily({ 'Idle', 'Movement', 'Action', 'Action2', 'Action3', 'Action4' }),
    RaycastFilterType = enumFamily({ 'Exclude', 'Include' }),
    NormalId = enumFamily({ 'Top', 'Bottom' }),
    HighlightDepthMode = enumFamily({ 'AlwaysOnTop', 'Occluded' }),
    EasingStyle = enumFamily({ 'Linear', 'Quad' }), EasingDirection = enumFamily({ 'In', 'Out' }),
    Font = enumFamily({ 'Code', 'SourceSans' }), TextXAlignment = enumFamily({ 'Left', 'Center' }),
    Material = enumFamily({ 'Plastic', 'Neon' }), PartType = enumFamily({ 'Block' }),
    RenderPriority = enumFamily({ 'Camera', 'Character', 'Last' }),
}, { __index = function(_, k) return enumFamily({}) end })

typeof = function(x)
    if type(x) == 'table' then
        if rawget(x, '__isInstance') then return 'Instance' end
        local mt = getmetatable(x)
        if mt == mtV3 then return 'Vector3' end
        if mt == mtCF then return 'CFrame' end
        if x.R and x.G and x.B then return 'Color3' end
    end
    return type(x)
end

-- services
local conns = { Heartbeat = {}, RenderStepped = {}, Stepped = {}, PreSimulation = {} }
local function signal(bucket)
    return { Connect = function(_, fn) table.insert(conns[bucket], fn); return { Disconnect = function() end } end,
             Once = function(_, fn) return { Disconnect = function() end } end,
             Wait = function() return nil end }
end
local RunService = { Heartbeat = signal('Heartbeat'), RenderStepped = signal('RenderStepped'),
    Stepped = signal('Stepped'), PreSimulation = signal('PreSimulation'),
    IsStudio = function() return false end }
local ReplicatedStorage = newInstance('ReplicatedStorage', 'ReplicatedStorage')
local LocalPlayer = newInstance('Player', 'yazu')
LocalPlayer._props.UserId = 1
LocalPlayer._props.DisplayName = 'yazu'
function LocalPlayer:IsFriendsWith() return false end
function LocalPlayer:GetMouse() return { Hit = CFrame.new(Vector3.new(0, 0, 0)), Target = nil } end
local Players = newInstance('Players', 'Players')
Players._props.LocalPlayer = LocalPlayer
LocalPlayer.Parent = Players
Players.PlayerAdded = deadSignal0()
Players.PlayerRemoving = deadSignal0()
Players._props.MaxPlayers = 20
function Players:GetPlayers()
    local out = {}
    for _, c in ipairs(self._children) do
        if c._class == 'Player' then out[#out + 1] = c end
    end
    return out
end
function Players:GetPlayerFromCharacter(c)
    for _, p in ipairs(self._children) do if p._props.Character == c then return p end end
    return nil
end
workspace = newInstance('Workspace', 'Workspace')
workspace.ChildAdded = deadSignal0()
-- a real, fireable signal: the item registry listens here
workspace.DescendantAdded = (function()
    local sig = { handlers = {} }
    function sig:Connect(fn)
        local n = #self.handlers + 1
        self.handlers[n] = fn
        return { Disconnect = function() self.handlers[n] = nil end }
    end
    function sig:Once(fn) return self:Connect(fn) end
    function sig:Wait() return nil end
    function sig:Fire(...)
        for _, fn in pairs(self.handlers) do
            local ok, err = pcall(fn, ...)
            if not ok then error('DescendantAdded handler: ' .. tostring(err), 0) end
        end
    end
    return sig
end)()
workspace.DescendantRemoving = deadSignal0()
function workspace:Raycast() return nil end
function workspace:GetServerTimeNow() return FAKE_T end
local camera = newInstance('Camera', 'Camera')
camera._props.CFrame = CFrame.new(Vector3.new(0, 10, 0))
camera._props.ViewportSize = Vector2.new(1920, 1080)
function camera:WorldToViewportPoint(p) return Vector3.new(960, 540, 100), true end
function camera:GetPartsObscuringTarget() return {} end
workspace._props.CurrentCamera = camera

local services = {
    RunService = RunService, Players = Players, ReplicatedStorage = ReplicatedStorage,
    ReplicatedFirst = newInstance('ReplicatedFirst', 'ReplicatedFirst'),
    Workspace = workspace, Lighting = newInstance('Lighting', 'Lighting'),
    CoreGui = newInstance('CoreGui', 'CoreGui'), TweenService = newInstance('TweenService', 'TweenService'),
    HttpService = setmetatable({ JSONEncode = function(_, t) return JSON_ENCODE(t) end, JSONDecode = function(_, t) return JSON_DECODE(t) end,
        GenerateGUID = function() return 'guid' end }, { __index = Inst }),
    CollectionService = setmetatable({ GetTagged = function() return {} end, GetInstanceAddedSignal = function() return deadSignal0() end },
        { __index = Inst }),
    UserInputService = setmetatable({ MouseEnabled = true, GetFocusedTextBox = function() return nil end,
        IsKeyDown = function() return false end, GetMouseLocation = function() return Vector2.new(960, 540) end,
        InputBegan = deadSignal0(), InputEnded = deadSignal0() }, { __index = Inst }),
    Debris = setmetatable({ AddItem = function() end }, { __index = Inst }),
    TeleportService = setmetatable({ Teleport = function() end,
        TeleportToPlaceInstance = function(_, placeId, jobId)
            TELEPORTS[#TELEPORTS + 1] = { place = placeId, job = jobId }
        end,
        TeleportInitFailed = deadSignal0(), GetLocalPlayerTeleportData = function() return nil end }, { __index = Inst }),
    MarketplaceService = newInstance('MarketplaceService', 'MarketplaceService'),
    StarterGui = setmetatable({ SetCore = function() end }, { __index = Inst }),
    GuiService = newInstance('GuiService', 'GuiService'),  -- GetGuiInset added below,
    ContextActionService = newInstance('ContextActionService', 'ContextActionService'),
    VirtualInputManager = setmetatable({
        SendKeyEvent = function(_, down, key, _, _)
            KEYS[#KEYS + 1] = { down = down, key = key and key.Name or tostring(key) }
            if KEY_SINK then KEY_SINK(down, key) end
        end,
    }, { __index = Inst }),
    Stats = setmetatable({
        Network = { ServerStatsItem = { ['Data Ping'] = { GetValue = function() return 80 end } } },
    }, { __index = Inst }),
}
KEYS = {}
KEY_SINK = nil
TELEPORTS = {}
game = setmetatable({ PlaceId = 10266164381, GameId = 1946714362, PlaceVersion = 1695,
    JobId = '00000000-0000-0000-0000-00000000here',
        Workspace = workspace },
    { __index = function(_, k)
        if k == 'GetService' then return function(_, n) return services[n] or newInstance(n, n) end end
        if services[k] then return services[k] end
        return nil
    end })

task = {
    spawn = function(f, ...) SPAWNED[#SPAWNED + 1] = f; return nil end,
    defer = function(f, ...) SPAWNED[#SPAWNED + 1] = f; return nil end,
    delay = function(_, f) SPAWNED[#SPAWNED + 1] = f; return nil end,
    wait = function() return 0 end,
    cancel = function() end,
}
wait = function() return 0 end
WARNS = {}
function warn(...)
    local parts = {}
    for i = 1, select('#', ...) do parts[#parts + 1] = tostring(select(i, ...)) end
    WARNS[#WARNS + 1] = table.concat(parts, ' ')
end
FAKE_T = 1000
os = { clock = function() return FAKE_T end, time = function() return 1798425997 end,
       date = function() return '2026-12-28' end, getenv = function() return nil end }
function tick() return FAKE_T end
FIRED, INVOKED, SPAWNED = {}, {}, {}
INVOKE_RESULT = false
GENV = {}
getgenv = function() return GENV end
hookmetamethod = function(_, _, fn) return function(self, ...) return nil end end
getnamecallmethod = function() return 'FireServer' end
setnamecallmethod = function() end
newcclosure = function(f) return f end
checkcaller = function() return false end
fireclickdetector = function(d) CLICKED[#CLICKED + 1] = d end
fireproximityprompt = function(p) PROMPTED[#PROMPTED + 1] = p end
CLICKED, PROMPTED = {}, {}
-- The HUD the life force guard reads, built to the path the client itself
-- uses at bl_source.txt:440946:
--   PlayerGui.ClientGui.Mainframe.Loadout.HUD.LifeForce.Value
-- Without it the guard answers 'no HUD', which it treats as a stop, so every
-- assertion about the guard biting would pass for the wrong reason.
local playerGui = newInstance('PlayerGui', 'PlayerGui')
playerGui.Parent = LocalPlayer
local clientGui = newInstance('ScreenGui', 'ClientGui')
clientGui.Parent = playerGui
local mainframe = newInstance('Frame', 'Mainframe')
mainframe.Parent = clientGui
local stubLoadout = newInstance('Frame', 'Loadout')
stubLoadout.Parent = mainframe
local stubHud = newInstance('Frame', 'HUD')
stubHud.Parent = stubLoadout
local lifeForceHolder = newInstance('Frame', 'LifeForce')
lifeForceHolder.Parent = stubHud
local lifeForceValue = newInstance('NumberValue', 'Value')
lifeForceValue.Value = 100
lifeForceValue.Parent = lifeForceHolder

STUB = { newInstance = newInstance, services = services, conns = conns, camera = camera,
         Players = Players, LocalPlayer = LocalPlayer, ReplicatedStorage = ReplicatedStorage,
         lifeForceValue = lifeForceValue, playerGui = playerGui, loadout = stubLoadout }


-- a filesystem in memory, so the save and load paths are exercised
FILES = {}
FOLDERS = { Yazu = true }
function writefile(path, body) FILES[path] = tostring(body) end
function appendfile(path, body) FILES[path] = (FILES[path] or '') .. tostring(body) end
function readfile(path)
    if FILES[path] == nil then error('readfile: no such file ' .. tostring(path), 0) end
    return FILES[path]
end
function isfile(path) return FILES[path] ~= nil end
function delfile(path) FILES[path] = nil end
function isfolder(path) return FOLDERS[path] == true end
function makefolder(path) FOLDERS[path] = true end
function listfiles(dir)
    local out = {}
    for path in pairs(FILES) do
        if path:sub(1, #dir) == dir then out[#out + 1] = path end
    end
    return out
end
function setclipboard(text) CLIPBOARD = tostring(text) end


-- an executor-style request function, so the HTTP ladder has something to use
HTTP_LOG = {}
SERVER_PAGE = '{"data":[],"nextPageCursor":null}'
local function executorRequest(options)
    HTTP_LOG[#HTTP_LOG + 1] = { url = options.Url, method = options.Method, body = options.Body }
    if options.Method == 'POST' then return { StatusCode = 204, Body = '' } end
    return { StatusCode = 200, Body = SERVER_PAGE }
end

-- Potassium and Wave hand their functions out through getgenv rather than
-- putting them in the script's own environment table, which is what made a
-- rawget check report "no request function". The stub does the same, so the
-- harness would catch that again: `request` is NOT a plain global here.
STUBCLOCK = nil
do
    local realClock = os.clock
    os.clock = function() return STUBCLOCK or realClock() end
end
getgenv().request = executorRequest
function getclipboard() return CLIPBOARD or '' end
