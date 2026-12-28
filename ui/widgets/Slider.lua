-- ================================================================
--  Yazu UI | ui/widgets/Slider.lua
--  Depends on Theme, Util, Primitives, Glyph.
--
--  options:
--      text      string
--      min       number   default 0
--      max       number   default 100
--      default   number   default = min
--      step      number   default 1; 0 means continuous
--      suffix    string   ' ms', ' studs', '%' -- written as it should read
--      places    number   decimals shown, default 2 for fractional steps
--      flag      string|nil
--      callback  function(value, fromUser)
--      disabled  boolean
--
--  Dragging is bound to RenderStepped while held, so the knob tracks the
--  pointer even when the game is dropping frames. The value is committed on
--  every frame of the drag, not only on release: a farm that reads the value
--  each tick should see it move.
-- ================================================================

return function(Theme, Util, Primitives, Glyph)
    local Slider = {}
    Slider.__index = Slider

    local UserInputService = game:GetService('UserInputService')
    local RunService = game:GetService('RunService')

    function Slider.new(parent, options)
        options = options or {}
        local self = setmetatable({}, Slider)
        self._maid = Util.maid()
        self._min = tonumber(options.min) or 0
        self._max = tonumber(options.max) or 100
        if self._max <= self._min then
            self._max = self._min + 1
        end
        self._step = tonumber(options.step)
        if self._step == nil then
            self._step = 1
        end
        self._places = tonumber(options.places)
        if self._places == nil then
            self._places = (self._step > 0 and self._step < 1) and 2 or 0
        end
        self._suffix = options.suffix and tostring(options.suffix) or ''
        self._disabled = options.disabled and true or false
        self._callback = options.callback
        self._changed = Util.signal()
        self.flag = options.flag
        self.kind = 'slider'

        local start = tonumber(options.default)
        if start == nil then
            start = self._min
        end
        self._value = self:_clamp(start)

        self.frame = Util.new('Frame', {
            Size = UDim2.new(1, 0, 0, 38),
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            LayoutOrder = options.order or 0,
            Name = 'Slider',
            Parent = parent,
        })
        self._maid:give(self.frame)

        self._label = Primitives.label({
            Text = tostring(options.text or 'Slider'),
            TextSize = Theme.text.label,
            TextColor3 = Theme.color.textDim,
            Size = UDim2.new(1, -90, 0, 16),
            TextTruncate = Enum.TextTruncate.AtEnd,
            Parent = self.frame,
        })

        self._readout = Primitives.label({
            Text = '',
            TextSize = Theme.text.label,
            Font = Theme.font.medium,
            -- Zero Hub prints the value in the same dim grey as the label, not
            -- in the accent. The accent on every readout made a card of four
            -- sliders look like four alerts.
            TextColor3 = Theme.color.textDim,
            TextXAlignment = Enum.TextXAlignment.Right,
            Position = UDim2.new(1, 0, 0, 0),
            AnchorPoint = Vector2.new(1, 0),
            Size = UDim2.new(0, 90, 0, 16),
            Parent = self.frame,
        })

        self._track = Util.new('Frame', {
            Size = UDim2.new(1, 0, 0, Theme.size.sliderTrack),
            Position = UDim2.new(0, 0, 1, -Theme.size.sliderTrack - 2),
            BackgroundColor3 = Theme.color.sunken,
            BackgroundTransparency = 0,
            BorderSizePixel = 0,
            Parent = self.frame,
        })
        Util.corner(Theme.size.sliderTrack / 2, self._track)

        self._fill = Util.new('Frame', {
            Size = UDim2.fromScale(0, 1),
            BackgroundColor3 = Theme.color.accent,
            BorderSizePixel = 0,
            Parent = self._track,
        })
        Util.corner(Theme.size.sliderTrack / 2, self._fill)
        -- Flat, not a ramp. A two-stop gradient on a 4px bar reads as a
        -- smear at this size and is the kind of detail none of the reference
        -- libraries spend a draw call on.
        self._fillGradient = Util.gradient(Theme.color.accent, Theme.color.accent,
            self._fill, 0)

        self._knob = Util.new('Frame', {
            Size = UDim2.fromOffset(Theme.size.sliderKnob, Theme.size.sliderKnob),
            Position = UDim2.fromScale(0, 0.5),
            AnchorPoint = Vector2.new(0.5, 0.5),
            BackgroundColor3 = Theme.color.knob,
            BorderSizePixel = 0,
            ZIndex = 3,
            Parent = self._track,
        })
        Util.corner(Theme.size.sliderKnob / 2, self._knob)

        -- A generous invisible hit strip: a 6px track is not a click target.
        self._hit = Util.new('TextButton', {
            Size = UDim2.new(1, 0, 0, 22),
            Position = UDim2.new(0, 0, 1, -22),
            BackgroundTransparency = 1,
            Text = '',
            AutoButtonColor = false,
            ZIndex = 10,
            Parent = self.frame,
        })

        self._dragging = false

        self._maid:give(self._hit.InputBegan:Connect(function(input)
            if self._disabled then
                return
            end
            if input.UserInputType ~= Enum.UserInputType.MouseButton1
                and input.UserInputType ~= Enum.UserInputType.Touch then
                return
            end
            self._dragging = true
            self:_fromPointer()
        end))

        self._maid:give(UserInputService.InputEnded:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1
                or input.UserInputType == Enum.UserInputType.Touch then
                self._dragging = false
            end
        end))

        self._maid:give(RunService.RenderStepped:Connect(function()
            if self._dragging then
                if not self.frame.Parent then
                    self._dragging = false
                    return
                end
                self:_fromPointer()
            end
        end))

        self._maid:give(Util.hover(self._hit, function()
            if not self._disabled then
                Util.tween(self._knob, Theme.motion.fast, {
                    Size = UDim2.fromOffset(Theme.size.sliderKnob + 3, Theme.size.sliderKnob + 3),
                })
            end
        end, function()
            Util.tween(self._knob, Theme.motion.fast, {
                Size = UDim2.fromOffset(Theme.size.sliderKnob, Theme.size.sliderKnob),
            })
        end))

        self._maid:give(Theme.onRepaint(function()
            self:_paint(true)
        end))

        self:_paint(true)
        return self
    end

    function Slider:_clamp(value)
        -- Util.finite rather than tonumber: math.clamp passes a nan through
        -- unchanged, so one nan would stick in the value and print on the
        -- readout for the rest of the session.
        value = Util.finite(value, nil)
        if value == nil then
            return self._min
        end
        value = math.clamp(value, self._min, self._max)
        return Util.quantise(value, self._step, self._places)
    end

    function Slider:_alpha()
        return (self._value - self._min) / (self._max - self._min)
    end

    function Slider:_fromPointer()
        local mouse = UserInputService:GetMouseLocation()
        local left = self._track.AbsolutePosition.X
        local width = self._track.AbsoluteSize.X
        if width <= 0 then
            return
        end
        local alpha = math.clamp((mouse.X - left) / width, 0, 1)
        self:setValue(self._min + alpha * (self._max - self._min), true)
    end

    function Slider:_paint(instant)
        local alpha = self:_alpha()
        local duration = instant and 0 or Theme.motion.fast

        if duration <= 0 then
            self._fill.Size = UDim2.fromScale(alpha, 1)
            self._knob.Position = UDim2.fromScale(alpha, 0.5)
        else
            Util.tween(self._fill, duration, { Size = UDim2.fromScale(alpha, 1) })
            Util.tween(self._knob, duration, { Position = UDim2.fromScale(alpha, 0.5) })
        end

        self._readout.Text = Util.formatNumber(self._value) .. self._suffix
        self._readout.TextColor3 = self._disabled and Theme.color.textGhost or Theme.color.textDim
        self._label.TextColor3 = self._disabled and Theme.color.textGhost or Theme.color.textDim
        self._fill.BackgroundColor3 = Theme.color.accent
        self._fillGradient.Color = ColorSequence.new(Theme.color.accent, Theme.color.accent)
        self._knob.BackgroundColor3 = self._disabled and Theme.color.textGhost or Theme.color.knob
        self._track.BackgroundColor3 = Theme.color.stroke
    end

    function Slider:setValue(value, fromUser)
        local next = self:_clamp(value)
        if next == self._value then
            return
        end
        self._value = next
        self:_paint(false)
        Util.safeCall(self._callback, next, fromUser and true or false)
        self._changed:fire(next, fromUser and true or false)
    end

    function Slider:getValue()
        return self._value
    end

    function Slider:onChanged(fn)
        local disconnect = self._changed:connect(fn)
        Util.safeCall(fn, self._value, false)
        return disconnect
    end

    --- Move the bounds at runtime. The current value is re-clamped into the
    --- new range, and the change is reported if it actually moved.
    function Slider:setRange(min, max)
        min = tonumber(min) or self._min
        max = tonumber(max) or self._max
        if max <= min then
            return false, 'max must be greater than min'
        end
        self._min = min
        self._max = max
        local before = self._value
        self._value = self:_clamp(self._value)
        self:_paint(true)
        if self._value ~= before then
            Util.safeCall(self._callback, self._value, false)
            self._changed:fire(self._value, false)
        end
        return true
    end

    function Slider:setSuffix(suffix)
        self._suffix = tostring(suffix or '')
        self:_paint(true)
    end

    function Slider:setText(text)
        self._label.Text = tostring(text)
    end

    function Slider:setDisabled(disabled)
        self._disabled = disabled and true or false
        if self._disabled then
            self._dragging = false
        end
        self:_paint(true)
    end

    function Slider:setVisible(visible)
        self.frame.Visible = visible and true or false
    end

    function Slider:destroy()
        self._dragging = false
        self._changed:destroy()
        self._maid:destroy()
    end

    return Slider
end
