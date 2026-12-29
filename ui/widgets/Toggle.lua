-- ================================================================
--  Yazu UI | ui/widgets/Toggle.lua
--  Depends on Theme, Util, Primitives, Glyph.
--
--  options:
--      text      string
--      tooltip   string|nil
--      default   boolean
--      flag      string|nil     config key; nil means it is not saved
--      style     'switch'|'check'   default 'switch'
--      gear      function|nil   draws a settings mark; called on click
--      callback  function(value)
--      disabled  boolean
--
--  :onChanged(fn) fires immediately with the current value, which is how
--  Linoria behaved and what every feature file already expects.
-- ================================================================

return function(Theme, Util, Primitives, Glyph)
    local Toggle = {}
    Toggle.__index = Toggle

    function Toggle.new(parent, options)
        options = options or {}
        local self = setmetatable({}, Toggle)
        self._maid = Util.maid()
        self._value = options.default and true or false
        self._disabled = options.disabled and true or false
        -- A checkbox on the leading edge is the default, not the pill. Zero
        -- Hub, Obsidian and Linoria all draw a toggle this way, and a column
        -- of them scans as a list: the eye runs down one line of boxes instead
        -- of crossing to a pill on the right for every row. Pass
        -- style = 'switch' for the pill where one row genuinely wants it.
        self._style = options.style == 'switch' and 'switch' or 'check'
        self._changed = Util.signal()
        self._callback = options.callback
        self.flag = options.flag
        self.kind = 'toggle'

        self.frame = Util.new('Frame', {
            Size = UDim2.new(1, 0, 0, Theme.size.rowHeight),
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            LayoutOrder = options.order or 0,
            Name = 'Toggle',
            Parent = parent,
        })
        self._maid:give(self.frame)

        local rightInset = 0
        if self._style == 'switch' then
            rightInset = Theme.size.toggleWidth + 10
        else
            rightInset = 0
        end
        if options.gear then
            rightInset = rightInset + 22
        end

        if self._style == 'check' then
            -- The box leads the label.
            self._box = Util.new('Frame', {
                Size = UDim2.fromOffset(Theme.size.checkBox, Theme.size.checkBox),
                Position = UDim2.new(0, 0, 0.5, 0),
                AnchorPoint = Vector2.new(0, 0.5),
                BackgroundTransparency = 1,
                BorderSizePixel = 0,
                Parent = self.frame,
            })
            Util.corner(Theme.radius.check, self._box)
            self._box.BackgroundColor3 = Theme.color.sunken
            self._box.BackgroundTransparency = 0
            self._boxStroke = Util.stroke(Theme.color.stroke, 0, self._box, 1)
            self._tick = Glyph.check(9, Theme.color.ground)
            self._tick.frame.Position = UDim2.fromScale(0.5, 0.5)
            self._tick.frame.AnchorPoint = Vector2.new(0.5, 0.5)
            self._tick.frame.Visible = false
            self._tick.frame.Parent = self._box

            self._label = Primitives.label({
                Text = tostring(options.text or 'Toggle'),
                TextSize = Theme.text.label,
                Position = UDim2.new(0, Theme.size.checkBox + 9, 0, 0),
                Size = UDim2.new(1, -(Theme.size.checkBox + 9 + rightInset), 1, 0),
                TextTruncate = Enum.TextTruncate.AtEnd,
                Parent = self.frame,
            })
        else
            self._label = Primitives.label({
                Text = tostring(options.text or 'Toggle'),
                TextSize = Theme.text.label,
                Size = UDim2.new(1, -rightInset, 1, 0),
                TextTruncate = Enum.TextTruncate.AtEnd,
                Parent = self.frame,
            })

            self._track = Util.new('Frame', {
                Size = UDim2.fromOffset(Theme.size.toggleWidth, Theme.size.toggleHeight),
                Position = UDim2.new(1, options.gear and -22 or 0, 0.5, 0),
                AnchorPoint = Vector2.new(1, 0.5),
                BackgroundColor3 = Theme.color.stroke,
                BackgroundTransparency = Theme.alpha.trackOff,
                BorderSizePixel = 0,
                Parent = self.frame,
            })
            Util.corner(Theme.size.toggleHeight / 2, self._track)

            self._knob = Util.new('Frame', {
                Size = UDim2.fromOffset(Theme.size.knob, Theme.size.knob),
                Position = UDim2.new(0, 2, 0.5, 0),
                AnchorPoint = Vector2.new(0, 0.5),
                BackgroundColor3 = Theme.color.knob,
                BorderSizePixel = 0,
                ZIndex = 2,
                Parent = self._track,
            })
            Util.corner(Theme.size.knob / 2, self._knob)

            -- A soft halo under the track reads as the accent glowing when on.
            self._glow = Util.new('Frame', {
                Size = UDim2.new(1, 10, 1, 10),
                Position = UDim2.fromScale(0.5, 0.5),
                AnchorPoint = Vector2.new(0.5, 0.5),
                BackgroundColor3 = Theme.color.accent,
                BackgroundTransparency = 1,
                BorderSizePixel = 0,
                ZIndex = 0,
                Parent = self._track,
            })
            Util.corner((Theme.size.toggleHeight + 10) / 2, self._glow)
        end

        if options.gear then
            self._gear = Glyph.gear(13, Theme.color.textGhost)
            self._gear.frame.Position = UDim2.new(1, -6, 0.5, 0)
            self._gear.frame.AnchorPoint = Vector2.new(1, 0.5)
            self._gear.frame.ZIndex = 12
            self._gear.frame.Parent = self.frame
            local gearHit = Util.new('TextButton', {
                Size = UDim2.fromOffset(20, 20),
                Position = UDim2.new(1, -2, 0.5, 0),
                AnchorPoint = Vector2.new(1, 0.5),
                BackgroundTransparency = 1,
                Text = '',
                AutoButtonColor = false,
                ZIndex = 13,
                Parent = self.frame,
            })
            self._maid:give(gearHit.MouseButton1Down:Connect(function()
                Util.safeCall(options.gear, self)
            end))
            self._maid:give(Util.hover(gearHit, function()
                self._gear.repaint(Theme.color.text)
            end, function()
                self._gear.repaint(Theme.color.textGhost)
            end))
        end

        self._hit = Primitives.hit(self.frame, 10)
        if options.gear then
            -- Leave the gear its own hit area on the right.
            self._hit.Size = UDim2.new(1, -24, 1, 0)
        end

        self._maid:give(self._hit.MouseButton1Down:Connect(function()
            self:setValue(not self._value, true)
        end))

        self._maid:give(Util.hover(self._hit, function()
            if not self._disabled then
                self._label.TextColor3 = Theme.color.text
            end
        end, function()
            self:_paint(true)
        end))

        self._maid:give(Theme.onRepaint(function()
            self:_paint(true)
        end))

        self:_paint(true)
        return self
    end

    function Toggle:_paint(instant)
        local on = self._value
        local duration = instant and 0 or Theme.motion.normal

        if self._disabled then
            self._label.TextColor3 = Theme.color.textGhost
        else
            self._label.TextColor3 = on and Theme.color.text or Theme.color.textDim
        end

        if self._style == 'check' then
            -- Off is a sunken square with a hairline; on is a filled accent
            -- square with the ground colour punched through it as the tick.
            -- Both states are opaque, so neither depends on what the game is
            -- drawing behind the menu.
            self._boxStroke.Color = on and Theme.color.accent or Theme.color.stroke
            self._box.BackgroundTransparency = 0
            if duration <= 0 then
                self._box.BackgroundColor3 = on and Theme.color.accent or Theme.color.sunken
            else
                Util.tween(self._box, duration, {
                    BackgroundColor3 = on and Theme.color.accent or Theme.color.sunken,
                })
            end
            self._tick.frame.Visible = on
            self._tick.repaint(Theme.color.ground)
            return
        end

        local knobX = on and (Theme.size.toggleWidth - Theme.size.knob - 2) or 2
        if duration <= 0 then
            self._knob.Position = UDim2.new(0, knobX, 0.5, 0)
            self._track.BackgroundTransparency = on and 0 or Theme.alpha.trackOff
            self._glow.BackgroundTransparency = on and 0.72 or 1
        else
            Util.tween(self._knob, duration, { Position = UDim2.new(0, knobX, 0.5, 0) })
            Util.tween(self._track, duration, {
                BackgroundTransparency = on and 0 or Theme.alpha.trackOff,
            })
            Util.tween(self._glow, duration, {
                BackgroundTransparency = on and 0.72 or 1,
            })
        end
        self._track.BackgroundColor3 = on and Theme.color.accent or Theme.color.stroke
        self._glow.BackgroundColor3 = Theme.color.accent
        self._knob.BackgroundColor3 = self._disabled and Theme.color.textGhost or Theme.color.knob
    end

    --- Set the value. `fromUser` is true when a click caused it; config loads
    --- pass false so a load does not look like a user action to analytics or
    --- to a callback that wants to tell the two apart.
    function Toggle:setValue(value, fromUser)
        value = value and true or false
        if self._disabled and fromUser then
            return
        end
        if value == self._value then
            return
        end
        self._value = value
        self:_paint(false)
        Util.safeCall(self._callback, value, fromUser and true or false)
        self._changed:fire(value, fromUser and true or false)
    end

    function Toggle:getValue()
        return self._value
    end

    --- Connect a handler. Fires once immediately with the current value.
    function Toggle:onChanged(fn)
        local disconnect = self._changed:connect(fn)
        Util.safeCall(fn, self._value, false)
        return disconnect
    end

    function Toggle:setText(text)
        self._label.Text = tostring(text)
    end

    function Toggle:setDisabled(disabled)
        self._disabled = disabled and true or false
        self:_paint(true)
    end

    function Toggle:setVisible(visible)
        self.frame.Visible = visible and true or false
    end

    function Toggle:destroy()
        self._changed:destroy()
        self._maid:destroy()
    end

    return Toggle
end
