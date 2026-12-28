-- ================================================================
--  tests/ui_stub.luau
--  Appended after stub.luau. Adds the GUI surface the Aurora library
--  touches: live signals on every Instance, tweens that apply instantly,
--  TweenInfo, and a settable mouse position for drag and hit tests.
-- ================================================================

UI_MOUSE = Vector2.new(400, 300)

function liveSignal()
    local handlers = {}
    local sig = {}
    sig._handlers = handlers
    function sig:Connect(fn)
        handlers[#handlers + 1] = fn
        return {
            Disconnect = function()
                for i = #handlers, 1, -1 do
                    if handlers[i] == fn then table.remove(handlers, i) end
                end
            end,
        }
    end
    function sig:Once(fn) return sig:Connect(fn) end
    function sig:Wait() return nil end
    function sig:fire(...)
        local snapshot = table.clone(handlers)
        for i = 1, #snapshot do snapshot[i](...) end
    end
    return sig
end


-- Sequence value types the gradients need.
local function seqFromArgs(...)
    local args = { ... }
    if type(args[1]) == 'table' then return { Keypoints = args[1] } end
    return { Keypoints = args }
end
NumberSequence = { new = seqFromArgs }
ColorSequence = { new = seqFromArgs }
NumberSequenceKeypoint = { new = function(t, v, e) return { Time = t, Value = v, Envelope = e } end }
ColorSequenceKeypoint = { new = function(t, v) return { Time = t, Value = v } end }

-- Color3.toHSV / fromHSV, which the accent shift uses.
Color3.toHSV = function(c)
    local r, g, b = c.R or 0, c.G or 0, c.B or 0
    local max, min = math.max(r, g, b), math.min(r, g, b)
    local delta = max - min
    local h = 0
    if delta > 0 then
        if max == r then h = ((g - b) / delta) % 6
        elseif max == g then h = ((b - r) / delta) + 2
        else h = ((r - g) / delta) + 4 end
        h = h / 6
    end
    local s = max > 0 and (delta / max) or 0
    return h, s, max
end
Color3.fromHSV = function(h, s, v)
    local i = math.floor(h * 6)
    local f = h * 6 - i
    local p, q2, t2 = v * (1 - s), v * (1 - f * s), v * (1 - (1 - f) * s)
    local m = i % 6
    if m == 0 then return Color3.new(v, t2, p) end
    if m == 1 then return Color3.new(q2, v, p) end
    if m == 2 then return Color3.new(p, v, t2) end
    if m == 3 then return Color3.new(p, q2, v) end
    if m == 4 then return Color3.new(t2, p, v) end
    return Color3.new(v, p, q2)
end

-- A structured UDim2 with arithmetic. The stub's positional version has no
-- __add, which the toast slide-out needs.
local mtUDim2 = {}
mtUDim2.__index = mtUDim2
local function udim2(xs, xo, ys, yo)
    return setmetatable({
        X = { Scale = xs or 0, Offset = xo or 0 },
        Y = { Scale = ys or 0, Offset = yo or 0 },
    }, mtUDim2)
end
mtUDim2.__add = function(a, b)
    return udim2(a.X.Scale + b.X.Scale, a.X.Offset + b.X.Offset,
                 a.Y.Scale + b.Y.Scale, a.Y.Offset + b.Y.Offset)
end
mtUDim2.__sub = function(a, b)
    return udim2(a.X.Scale - b.X.Scale, a.X.Offset - b.X.Offset,
                 a.Y.Scale - b.Y.Scale, a.Y.Offset - b.Y.Offset)
end
UDim2 = {
    new = function(xs, xo, ys, yo) return udim2(xs, xo, ys, yo) end,
    fromScale = function(xs, ys) return udim2(xs, 0, ys, 0) end,
    fromOffset = function(xo, yo) return udim2(0, xo, 0, yo) end,
}
UDim = { new = function(s, o) return { Scale = s or 0, Offset = o or 0 } end }

-- stub.luau's Enum families mint a fresh table for every unknown member, so
-- Enum.KeyCode.End ~= Enum.KeyCode.End. Memoise them, which is how the real
-- EnumItem behaves.
local enumCache = {}
local function memoFamily(familyName, inner)
    return setmetatable({}, {
        __index = function(_, key)
            local store = enumCache[familyName]
            if not store then
                store = {}
                enumCache[familyName] = store
            end
            if store[key] == nil then
                local existing = inner and rawget(inner, key)
                store[key] = existing or { Name = key, Value = 0, EnumType = familyName }
            end
            return store[key]
        end,
    })
end
local rawEnum = Enum
Enum = setmetatable({}, {
    __index = function(_, family)
        local store = enumCache['__families'] or {}
        enumCache['__families'] = store
        if store[family] == nil then
            store[family] = memoFamily(family, rawEnum[family])
        end
        return store[family]
    end,
})

-- The stub's typeof reports 'table' for an enum member, so any code that
-- guards on typeof(x) == 'EnumItem' silently refuses it. Teach it the shape.
local baseTypeof = typeof
typeof = function(x)
    if type(x) == 'table' and rawget(x, 'Name') ~= nil and rawget(x, 'Value') ~= nil
        and rawget(x, '__isInstance') == nil then
        return 'EnumItem'
    end
    return baseTypeof(x)
end

TweenInfo = { new = function(time, style, dir) return { Time = time, Style = style, Direction = dir } end }

local baseNew = Instance.new
local GUI_SIGNALS = {
    'MouseEnter', 'MouseLeave', 'MouseButton1Click', 'MouseButton1Down', 'MouseButton1Up',
    'Activated', 'InputBegan', 'InputChanged', 'InputEnded', 'FocusLost', 'Focused',
}

ALL_INSTANCES = {}

Instance = {
    new = function(cls)
        local inst = baseNew(cls)
        for i = 1, #GUI_SIGNALS do
            inst[GUI_SIGNALS[i]] = liveSignal()
        end
        inst.AbsoluteSize = Vector2.new(240, 34)
        inst.AbsolutePosition = Vector2.new(0, 0)
        inst.AbsoluteCanvasSize = Vector2.new(240, 34)
        inst.TextBounds = Vector2.new(60, 14)
        ALL_INSTANCES[#ALL_INSTANCES + 1] = inst
        return inst
    end,
}

-- Tweens land immediately. The library never reads a tween back, it only
-- sets a target, so an instant apply is the honest simulation of the end
-- state and keeps the suite deterministic.
local tweenService = game:GetService('TweenService')
tweenService.Create = function(_, instance, info, props)
    return {
        Play = function()
            for key, value in pairs(props) do
                instance[key] = value
            end
        end,
        Cancel = function() end,
        Completed = liveSignal(),
    }
end

-- The 36px strip Roblox reserves at the top of the screen. A ScreenGui with
-- IgnoreGuiInset true sits above it; one without it starts below it. Mixing the
-- two coordinate spaces is the whole drag bug, so the suite can set it.
UI_INSET = 36
local guiService = game:GetService('GuiService')
function guiService:GetGuiInset()
    return Vector2.new(0, UI_INSET), Vector2.new(0, 0)
end

local uis = game:GetService('UserInputService')
uis.InputBegan = liveSignal()

-- The window asks what text box has focus instead of trusting the
-- gameProcessed flag, so the stub has to answer.
FOCUSED_TEXTBOX = nil
function uis:GetFocusedTextBox()
    return FOCUSED_TEXTBOX
end
uis.InputEnded = liveSignal()
uis.InputChanged = liveSignal()
uis.GetMouseLocation = function() return UI_MOUSE end

-- RenderStepped needs to be pumpable: dragging and dropdown placement both
-- hang off it.
local renderHandlers = {}
local runService = game:GetService('RunService')
runService.RenderStepped = {
    Connect = function(_, fn)
        renderHandlers[#renderHandlers + 1] = fn
        return {
            Disconnect = function()
                for i = #renderHandlers, 1, -1 do
                    if renderHandlers[i] == fn then table.remove(renderHandlers, i) end
                end
            end,
        }
    end,
    Once = function(_, fn) return { Disconnect = function() end } end,
    Wait = function() return nil end,
}

function pumpRender(times)
    for _ = 1, (times or 1) do
        local snapshot = table.clone(renderHandlers)
        for i = 1, #snapshot do
            snapshot[i](1 / 60)
        end
    end
end

--- Walk a subtree and return every instance whose Text matches.
function findText(root, text)
    local out = {}
    local function walk(node)
        if node._props and node._props.Text == text then
            out[#out + 1] = node
        end
        for _, child in ipairs(node:GetChildren()) do
            walk(child)
        end
    end
    walk(root)
    return out
end

--- Count instances of a class in a subtree.
function countClass(root, class)
    local total = 0
    local function walk(node)
        if node._class == class then total = total + 1 end
        for _, child in ipairs(node:GetChildren()) do walk(child) end
    end
    walk(root)
    return total
end
