-- ================================================================
--  Yazu UI | ui/Util.lua
--  Instance building, tweening, lifetime, dragging. No dependencies.
--
--  Everything here is pure plumbing: nothing in this file knows what the
--  UI looks like. Keep it that way so it can be reasoned about without
--  the theme in hand.
-- ================================================================

local Util = {}

local TweenService      = game:GetService('TweenService')
local UserInputService  = game:GetService('UserInputService')
local RunService        = game:GetService('RunService')

-- ── executor capability lookup ────────────────────────────────
-- Wave and Potassium expose these through getgenv() rather than as plain
-- globals, so rawget(getfenv(), name) wrongly reports them missing. Always
-- come through here.

--- Look a global up the way executors actually expose it.
-- @param name string
-- @return any|nil
function Util.lookupGlobal(name)
    local found
    pcall(function()
        local genv = getgenv and getgenv()
        if type(genv) == 'table' and genv[name] ~= nil then
            found = genv[name]
            return
        end
        if type(_G) == 'table' and _G[name] ~= nil then
            found = _G[name]
            return
        end
        local env = getfenv and getfenv(0)
        if type(env) == 'table' and env[name] ~= nil then
            found = env[name]
        end
    end)
    return found
end

--- The ScreenGui parent an executor gives us, best first.
-- gethui() is the protected container; CoreGui survives most scanners;
-- PlayerGui is the last resort and is visible to the game's own scripts.
function Util.guiParent()
    local hui = Util.lookupGlobal('gethui')
    if type(hui) == 'function' then
        local ok, container = pcall(hui)
        if ok and typeof(container) == 'Instance' then
            return container, 'gethui'
        end
    end
    local ok, core = pcall(function()
        return game:GetService('CoreGui')
    end)
    if ok and typeof(core) == 'Instance' then
        local writable = pcall(function()
            local probe = Instance.new('Folder')
            probe.Parent = core
            probe:Destroy()
        end)
        if writable then
            return core, 'CoreGui'
        end
    end
    local players = game:GetService('Players')
    local me = players.LocalPlayer
    if me then
        local pg = me:FindFirstChildOfClass('PlayerGui')
        if pg then
            return pg, 'PlayerGui'
        end
    end
    return nil, 'none'
end

--- Hide an instance from the game's own GetChildren walks where we can.
function Util.protect(instance)
    local protect = Util.lookupGlobal('protect_gui')
    if type(protect) == 'function' then
        pcall(protect, instance)
    end
    local syn = Util.lookupGlobal('syn')
    if type(syn) == 'table' and type(syn.protect_gui) == 'function' then
        pcall(syn.protect_gui, instance)
    end
end

-- ── instance building ─────────────────────────────────────────

--- Create an instance, apply properties, parent children.
-- Children are given as the array part of the props table.
-- @param class string
-- @param props table|nil   -- named keys are properties, array part is children
-- @return Instance
function Util.new(class, props)
    local inst = Instance.new(class)
    if props then
        for key, value in pairs(props) do
            if type(key) == 'string' then
                if key ~= 'Parent' then
                    inst[key] = value
                end
            end
        end
        for index = 1, #props do
            local child = props[index]
            if typeof(child) == 'Instance' then
                child.Parent = inst
            end
        end
        if props.Parent then
            inst.Parent = props.Parent
        end
    end
    return inst
end

--- Rounded corners.
function Util.corner(radius, parent)
    return Util.new('UICorner', {
        CornerRadius = UDim.new(0, radius),
        Parent = parent,
    })
end

--- A one-pixel border. Returns the UIStroke so callers can repaint it.
function Util.stroke(colour, transparency, parent, thickness)
    return Util.new('UIStroke', {
        Color = colour,
        Transparency = transparency,
        Thickness = thickness or 1,
        ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
        Parent = parent,
    })
end

--- A vertical two-stop gradient.
function Util.gradient(top, bottom, parent, rotation)
    return Util.new('UIGradient', {
        Color = ColorSequence.new(top, bottom),
        Rotation = rotation or 90,
        Parent = parent,
    })
end

--- Vertical list layout with a uniform gap.
function Util.list(gap, parent, horizontal)
    return Util.new('UIListLayout', {
        Padding = UDim.new(0, gap),
        FillDirection = horizontal and Enum.FillDirection.Horizontal or Enum.FillDirection.Vertical,
        SortOrder = Enum.SortOrder.LayoutOrder,
        Parent = parent,
    })
end

--- Uniform or per-side padding.
function Util.padding(parent, top, right, bottom, left)
    right = right or top
    bottom = bottom or top
    left = left or right
    return Util.new('UIPadding', {
        PaddingTop = UDim.new(0, top),
        PaddingRight = UDim.new(0, right),
        PaddingBottom = UDim.new(0, bottom),
        PaddingLeft = UDim.new(0, left),
        Parent = parent,
    })
end

-- ── tweening ──────────────────────────────────────────────────

--- Tween properties on an instance. Returns the Tween so it can be cancelled.
function Util.tween(instance, duration, props, style, direction)
    local info = TweenInfo.new(
        duration,
        style or Enum.EasingStyle.Quint,
        direction or Enum.EasingDirection.Out
    )
    local tween = TweenService:Create(instance, info, props)
    tween:Play()
    return tween
end

-- ── lifetime ──────────────────────────────────────────────────

local Maid = {}
Maid.__index = Maid

--- A maid holds connections, instances and functions and cleans them all up
--- on :destroy(). Every widget owns one; the window owns the widgets'.
function Util.maid()
    return setmetatable({ _items = {}, _dead = false }, Maid)
end

--- Give the maid something to clean up. Accepts a connection, an instance or
--- a function. Returns what was given, so it can be used inline.
function Maid:give(item)
    if self._dead then
        -- The maid is already finished; clean this up at once rather than leak.
        Maid._dispose(item)
        return item
    end
    self._items[#self._items + 1] = item
    return item
end

function Maid._dispose(item)
    if item == nil then
        return
    end
    if typeof(item) == 'RBXScriptConnection' then
        pcall(function()
            item:Disconnect()
        end)
    elseif typeof(item) == 'Instance' then
        pcall(function()
            item:Destroy()
        end)
    elseif type(item) == 'function' then
        pcall(item)
    elseif type(item) == 'table' and type(item.destroy) == 'function' then
        pcall(item.destroy, item)
    end
end

--- Clean up everything, newest first, and mark the maid finished.
function Maid:destroy()
    if self._dead then
        return
    end
    self._dead = true
    for index = #self._items, 1, -1 do
        Maid._dispose(self._items[index])
        self._items[index] = nil
    end
end

Maid.Destroy = Maid.destroy

-- ── signals ───────────────────────────────────────────────────

local Signal = {}
Signal.__index = Signal

--- A minimal signal. Handlers run in connection order; one that throws is
--- reported and does not stop the others.
function Util.signal()
    return setmetatable({ _handlers = {} }, Signal)
end

function Signal:connect(fn)
    assert(type(fn) == 'function', 'signal:connect expects a function')
    self._handlers[#self._handlers + 1] = fn
    local handlers = self._handlers
    return function()
        for index = #handlers, 1, -1 do
            if handlers[index] == fn then
                table.remove(handlers, index)
                break
            end
        end
    end
end

function Signal:fire(...)
    local handlers = self._handlers
    for index = 1, #handlers do
        local ok, err = pcall(handlers[index], ...)
        if not ok then
            warn('[yazu-ui] handler error: ' .. tostring(err))
        end
    end
end

function Signal:destroy()
    self._handlers = {}
end

-- ── callbacks ─────────────────────────────────────────────────

--- Run a user callback without letting it take the UI down with it.
-- Returns the callback's first result, or nil if it threw.
function Util.safeCall(fn, ...)
    if type(fn) ~= 'function' then
        return nil
    end
    local results = table.pack(pcall(fn, ...))
    if not results[1] then
        warn('[yazu-ui] callback error: ' .. tostring(results[2]))
        return nil
    end
    return results[2]
end

-- ── dragging ──────────────────────────────────────────────────

--- Coerce to a finite number, or return the fallback.
--
-- tonumber alone is not enough: nan and inf are numbers, and math.clamp passes
-- a nan straight through, so a single nan reaching a slider sticks there and
-- prints "nan" on the readout for the rest of the session. nan ~= nan is the
-- only way to catch it in Lua.
function Util.finite(value, fallback)
    local number = tonumber(value)
    if number == nil then
        return fallback
    end
    if number ~= number then          -- nan
        return fallback
    end
    if number == math.huge or number == -math.huge then
        return fallback
    end
    return number
end

-- ── pointer geometry ──────────────────────────────────────────

--- How the pointer's coordinates relate to a GuiObject's own.
--
-- Returns a function giving (scale, inset):
--   scale  the product of every UIScale between the object and its ScreenGui,
--          so a pixel figure divided by it becomes the object's own units.
--   inset  the strip Roblox reserves at the top of the screen, which is zero
--          when the ScreenGui ignores it, as this library's do.
--
-- Everything that follows the pointer goes through this. Mixing coordinate
-- spaces, or forgetting the scale, is what made dragging land in the wrong
-- place, and resizing would have had exactly the same two bugs.
function Util.frameOfReference(target)
    return function()
        local scale = 1
        local node = target
        local screen = nil
        while node do
            local uiScale = node:FindFirstChildWhichIsA('UIScale')
            if uiScale then
                scale = scale * uiScale.Scale
            end
            if node:IsA('ScreenGui') then
                screen = node
                break
            end
            node = node.Parent
        end
        if scale <= 0 then
            scale = 1
        end
        local inset = 0
        if screen and screen.IgnoreGuiInset == false then
            local ok, guiInset = pcall(function()
                return game:GetService('GuiService'):GetGuiInset()
            end)
            if ok and guiInset then
                inset = guiInset.Y
            end
        end
        return scale, inset
    end
end

--- The pointer in screen pixels, or 0,0 when the client will not say.
function Util.pointer()
    local ok, position = pcall(function()
        return UserInputService:GetMouseLocation()
    end)
    if ok and position then
        return position.X, position.Y
    end
    return 0, 0
end

--- Make `handle` drag `target`. Returns a disconnect function.
--
-- Two things here are not obvious, and both of them were bugs.
--
-- First: never mix input.Position with UserInputService:GetMouseLocation().
-- GetMouseLocation includes the 36px top inset that Roblox reserves for its own
-- bar; input.Position does not. Taking the press from one and the move from the
-- other makes the window jump by the inset the instant you touch it, which is
-- exactly the "it's offsetted" people report. Obsidian uses input.Position for
-- both, Linoria uses Mouse.X/Y for both. Either is fine. Mixing them is not.
--
-- Second: a UIScale between the target and the screen means the target's offset
-- units are not screen pixels. At 125% the window would run away from the
-- cursor at a quarter again the speed. Every pixel figure here is divided by the
-- scale on the way in.
--
-- The approach is Linoria's: remember where inside the handle the grab landed
-- and keep that point under the pointer, rather than accumulating a delta. A
-- delta drifts whenever a frame is missed; a grab point cannot.
--- A top-left in parent space, as the offset Position wants: Position
--- places the anchor point, AbsolutePosition reports the top-left, and the
--- two differ by the anchor times the size. Pure, so it can be checked
--- without the game.
-- @return number, number
function Util.anchoredOffset(x, y, anchorX, anchorY, sizeX, sizeY)
    return math.floor(x + (anchorX or 0) * (sizeX or 0) + 0.5),
        math.floor(y + (anchorY or 0) * (sizeY or 0) + 0.5)
end

function Util.draggable(handle, target, onMove)
    local dragging = false
    local grabX, grabY = 0, 0
    local connections = {}

    local frameOfReference = Util.frameOfReference(target)

    connections[#connections + 1] = handle.InputBegan:Connect(function(input)
        if input.UserInputType ~= Enum.UserInputType.MouseButton1
            and input.UserInputType ~= Enum.UserInputType.Touch then
            return
        end
        if not target.Parent then
            return
        end
        -- Where in the window the grab landed, in screen pixels. AbsolutePosition
        -- is already scaled and already excludes the inset, so subtracting it
        -- from the inset-inclusive pointer needs the inset taken off first.
        local px, py = Util.pointer()
        local _, inset = frameOfReference()
        grabX = px - inset - target.AbsolutePosition.X
        grabY = py - inset - target.AbsolutePosition.Y
        dragging = true
    end)

    local function stop(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            dragging = false
        end
    end

    connections[#connections + 1] = UserInputService.InputEnded:Connect(stop)

    connections[#connections + 1] = RunService.RenderStepped:Connect(function()
        if not dragging then
            return
        end
        if not target.Parent then
            dragging = false
            return
        end

        local px, py = Util.pointer()
        local scale, inset = frameOfReference()

        local parent = target.Parent
        local originX, originY = 0, 0
        if parent and parent.AbsolutePosition then
            originX = parent.AbsolutePosition.X
            originY = parent.AbsolutePosition.Y
        end

        local wantX = (px - inset - grabX - originX) / scale
        local wantY = (py - inset - grabY - originY) / scale

        -- Keep a grabbable strip on screen. Obsidian clamps the same way; without
        -- it a window dragged off the top edge can never be brought back, because
        -- the only handle went with it.
        local viewX, viewY = 1920, 1080
        if parent and parent.AbsoluteSize and parent.AbsoluteSize.X > 0 then
            viewX = parent.AbsoluteSize.X / scale
            viewY = parent.AbsoluteSize.Y / scale
        end
        local sizeX = target.AbsoluteSize.X / scale
        local sizeY = target.AbsoluteSize.Y / scale
        local keep = 48
        wantX = math.clamp(wantX, keep - sizeX, viewX - keep)
        wantY = math.clamp(wantY, 0, math.max(0, viewY - keep))

        -- wantX/wantY are the target's top-left in parent space, because
        -- AbsolutePosition is a top-left. Position, though, places the
        -- anchor point. The watermark is anchored (0.5, 0) and every click
        -- on it moved its centre to where its left edge had been, which is
        -- the sideways nudge rin kept seeing. Put the anchor back.
        local anchor = target.AnchorPoint
        local anchorX, anchorY = 0, 0
        if anchor then anchorX, anchorY = anchor.X, anchor.Y end
        local nextX, nextY = Util.anchoredOffset(wantX, wantY, anchorX, anchorY, sizeX, sizeY)
        local next = UDim2.fromOffset(nextX, nextY)
        target.Position = next
        if onMove then
            Util.safeCall(onMove, next)
        end
    end)

    return function()
        for index = 1, #connections do
            pcall(function()
                connections[index]:Disconnect()
            end)
        end
    end
end

-- ── resizing ──────────────────────────────────────────────────

--- Make `handle` resize `target` from its bottom-right corner.
--
-- Same discipline as Util.draggable: one coordinate space throughout, the
-- scale divided out, and the result clamped. Obsidian clamps only the minimum
-- and lets a window grow past the screen; this clamps both ends, because a
-- window grown past the viewport takes its own resize grip off screen with it
-- and there is then no way back.
--
-- opts: { minWidth, minHeight, maxWidth, maxHeight, onResize }
-- Returns a disconnect function.
function Util.resizable(handle, target, opts)
    opts = opts or {}
    local minWidth = Util.finite(opts.minWidth, 420)
    local minHeight = Util.finite(opts.minHeight, 300)
    local resizing = false
    local startX, startY = 0, 0
    local startWidth, startHeight = 0, 0
    local connections = {}
    local reference = Util.frameOfReference(target)

    connections[#connections + 1] = handle.InputBegan:Connect(function(input)
        if input.UserInputType ~= Enum.UserInputType.MouseButton1
            and input.UserInputType ~= Enum.UserInputType.Touch then
            return
        end
        if not target.Parent then
            return
        end
        local scale = reference()
        startX, startY = Util.pointer()
        startWidth = target.AbsoluteSize.X / scale
        startHeight = target.AbsoluteSize.Y / scale
        resizing = true
    end)

    connections[#connections + 1] = UserInputService.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            resizing = false
        end
    end)

    connections[#connections + 1] = RunService.RenderStepped:Connect(function()
        if not resizing then
            return
        end
        if not target.Parent then
            resizing = false
            return
        end

        local scale = reference()
        local px, py = Util.pointer()
        local width = startWidth + (px - startX) / scale
        local height = startHeight + (py - startY) / scale

        local maxWidth = tonumber(opts.maxWidth)
        local maxHeight = tonumber(opts.maxHeight)
        local parent = target.Parent
        if parent and parent.AbsoluteSize and parent.AbsoluteSize.X > 0 then
            maxWidth = maxWidth or (parent.AbsoluteSize.X / scale)
            maxHeight = maxHeight or (parent.AbsoluteSize.Y / scale)
        end
        maxWidth = maxWidth or 3840
        maxHeight = maxHeight or 2160

        width = math.clamp(width, minWidth, math.max(minWidth, maxWidth))
        height = math.clamp(height, minHeight, math.max(minHeight, maxHeight))

        local next = UDim2.fromOffset(math.floor(width + 0.5), math.floor(height + 0.5))
        if target.Size ~= next then
            target.Size = next
            if opts.onResize then
                Util.safeCall(opts.onResize, next)
            end
        end
    end)

    return function()
        for index = 1, #connections do
            pcall(function()
                connections[index]:Disconnect()
            end)
        end
    end
end

-- ── hover ─────────────────────────────────────────────────────

--- Call onEnter / onLeave as the pointer crosses a GuiObject.
-- Returns a disconnect function.
function Util.hover(gui, onEnter, onLeave)
    local a = gui.MouseEnter:Connect(function()
        Util.safeCall(onEnter)
    end)
    local b = gui.MouseLeave:Connect(function()
        Util.safeCall(onLeave)
    end)
    return function()
        pcall(function()
            a:Disconnect()
        end)
        pcall(function()
            b:Disconnect()
        end)
    end
end

-- ── misc ──────────────────────────────────────────────────────

--- Round to a step, then to `places` decimals. Used by sliders so a value
--- never shows as 0.30000000000000004.
function Util.quantise(value, step, places)
    if step and step > 0 then
        value = math.floor(value / step + 0.5) * step
    end
    places = places or 2
    local factor = 10 ^ places
    return math.floor(value * factor + 0.5) / factor
end

--- Format a number the way a value pill should read: no trailing zeros.
function Util.formatNumber(value)
    if value == math.floor(value) then
        return tostring(math.floor(value))
    end
    return (string.format('%.2f', value):gsub('0+$', ''):gsub('%.$', ''))
end

--- Join a list for a multi-select dropdown's closed state, cutting it with an
--- ellipsis once it would overrun. Returns the text and whether it was cut.
function Util.joinTruncated(list, limit)
    limit = limit or 38
    if #list == 0 then
        return '--', false
    end
    local joined = table.concat(list, ', ')
    if #joined <= limit then
        return joined, false
    end
    return joined:sub(1, limit - 1) .. '...', true
end

--- Case-insensitive substring test, used by the searchable dropdown.
function Util.matches(haystack, needle)
    if needle == nil or needle == '' then
        return true
    end
    return string.find(string.lower(tostring(haystack)), string.lower(needle), 1, true) ~= nil
end

--- Shallow copy. Config save/load uses this so a caller's table is never
--- held by reference inside a widget.
function Util.copy(source)
    local out = {}
    if type(source) == 'table' then
        for key, value in pairs(source) do
            out[key] = value
        end
    end
    return out
end

--- Is this a non-empty array of strings? Guards dropdown value lists.
function Util.isStringList(value)
    if type(value) ~= 'table' then
        return false
    end
    for index = 1, #value do
        if type(value[index]) ~= 'string' then
            return false
        end
    end
    return true
end

return Util
