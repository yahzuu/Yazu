-- ================================================================
--  Yazu UI | ui/widgets/KeyPicker.lua
--  A bindable key or mouse button with a mode: Hold, Toggle or Always.
--  Depends on Theme, Util, Primitives, Glyph.
--
--  The state this exposes is what a feature polls every frame, so getState()
--  must be cheap and must never yield. It reads two booleans.
-- ================================================================

return function(Theme, Util, Primitives, Glyph)
    local UserInputService = game:GetService('UserInputService')

    local KeyPicker = {}
    KeyPicker.__index = KeyPicker

    local MODES = { 'Hold', 'Toggle', 'Always' }

    -- Mouse buttons are not KeyCodes. Linoria writes them as MB1/MB2, and the
    -- hub's saved configs already hold those strings, so they are kept.
    local MOUSE_NAMES = {
        MB1 = Enum.UserInputType.MouseButton1,
        MB2 = Enum.UserInputType.MouseButton2,
        MB3 = Enum.UserInputType.MouseButton3,
    }

    local function resolve(value)
        if value == nil then
            return 'None'
        end
        if type(value) == 'string' then
            return value
        end
        if typeof(value) == 'EnumItem' then
            return value.Name
        end
        return tostring(value)
    end

    --- @param options
    ---   .text, .tooltip
    ---   .default    'End' | 'MB2' | 'None' | Enum.KeyCode
    ---   .mode       'Hold' | 'Toggle' | 'Always'
    ---   .noUI       boolean   -- bound but drawn as a bare row (menu keybind)
    ---   .flag, .callback(state), .onClick()
    function KeyPicker.new(parent, options)
        options = options or {}
        local self = setmetatable({}, KeyPicker)
        self._maid = Util.maid()
        self._changed = Util.signal()
        self._clicked = Util.signal()
        self.kind = 'keypicker'
        self.flag = options.flag
        self._callback = options.callback
        self._onClick = options.onClick
        self._key = resolve(options.default)
        self._mode = options.mode or 'Hold'
        self._held = false
        self._toggled = false
        self._listening = false
        self._disabled = options.disabled and true or false

        self.frame = Util.new('Frame', {
            Size = UDim2.new(1, 0, 0, Theme.size.controlHeight),
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            LayoutOrder = options.order or 0,
            Name = 'KeyPicker',
            Parent = parent,
        })
        self._maid:give(self.frame)

        self._label = Primitives.label({
            Text = tostring(options.text or 'Keybind'),
            TextSize = Theme.text.body,
            TextColor3 = Theme.color.textDim,
            Size = UDim2.new(1, -150, 1, 0),
            TextTruncate = Enum.TextTruncate.AtEnd,
            Parent = self.frame,
        })

        -- key chip
        self._chip = Primitives.sunken({
            Size = UDim2.fromOffset(78, 26),
            Position = UDim2.new(1, -78, 0, 5),
            radius = Theme.radius.control,
            Parent = self.frame,
        })

        self._chipText = Primitives.label({
            Text = self._key,
            TextSize = Theme.text.small,
            Font = Theme.font.medium,
            TextXAlignment = Enum.TextXAlignment.Center,
            Size = UDim2.fromScale(1, 1),
            Parent = self._chip.frame,
        })

        self._chipHit = Primitives.hit(self._chip.frame)

        -- mode chip
        self._mode_chip = Primitives.sunken({
            Size = UDim2.fromOffset(62, 26),
            Position = UDim2.new(1, -146, 0, 5),
            radius = Theme.radius.control,
            Parent = self.frame,
        })

        self._modeText = Primitives.label({
            Text = self._mode,
            TextSize = Theme.text.tiny,
            TextColor3 = Theme.color.textFaint,
            TextXAlignment = Enum.TextXAlignment.Center,
            Size = UDim2.fromScale(1, 1),
            Parent = self._mode_chip.frame,
        })

        self._modeHit = Primitives.hit(self._mode_chip.frame)

        if options.noUI then
            self.frame.Visible = false
        end

        self._maid:give(self._chipHit.MouseButton1Down:Connect(function()
            if self._disabled then
                return
            end
            self:listen()
        end))

        self._maid:give(self._modeHit.MouseButton1Down:Connect(function()
            if self._disabled then
                return
            end
            self:cycleMode()
        end))

        self._maid:give(Util.hover(self._chipHit, function()
            if not self._listening then
                self._chip.setHover(true)
            end
        end, function()
            if not self._listening then
                self._chip.setHover(false)
            end
        end))

        -- input
        self._maid:give(UserInputService.InputBegan:Connect(function(input, processed)
            self:_began(input, processed)
        end))
        self._maid:give(UserInputService.InputEnded:Connect(function(input)
            self:_ended(input)
        end))

        self._maid:give(Theme.onRepaint(function()
            self:_paint()
        end))

        self:_paint()

        if self._mode == 'Always' then
            self._toggled = true
        end

        return self
    end

    function KeyPicker:_paint()
        self._label.TextColor3 = self._disabled and Theme.color.textGhost or Theme.color.textDim
        self._chip.repaint()
        self._mode_chip.repaint()
        self._chipText.Text = self._listening and '...' or self._key
        self._chipText.TextColor3 = self._listening and Theme.color.accent
            or (self._key == 'None' and Theme.color.textFaint or Theme.color.text)
        self._modeText.Text = self._mode
        self._modeText.TextColor3 = Theme.color.textFaint
        local active = self:getState()
        self._chip.setActive(active)
    end

    --- Arm the picker: the next key or mouse button becomes the bind.
    function KeyPicker:listen()
        self._listening = true
        self._chip.setActive(true)
        self:_paint()
    end

    function KeyPicker:cycleMode()
        local index = 1
        for i = 1, #MODES do
            if MODES[i] == self._mode then
                index = i
                break
            end
        end
        self:setMode(MODES[(index % #MODES) + 1])
    end

    function KeyPicker:setMode(mode)
        local valid = false
        for i = 1, #MODES do
            if MODES[i] == mode then
                valid = true
            end
        end
        if not valid then
            return false
        end
        self._mode = mode
        if mode == 'Always' then
            self._toggled = true
        elseif mode == 'Hold' then
            self._toggled = false
        end
        self:_paint()
        self:_report()
        return true
    end

    function KeyPicker:getMode()
        return self._mode
    end

    function KeyPicker:_matches(input)
        if self._key == 'None' then
            return false
        end
        local mouse = MOUSE_NAMES[self._key]
        if mouse then
            return input.UserInputType == mouse
        end
        return input.KeyCode and input.KeyCode.Name == self._key
    end

    function KeyPicker:_began(input, processed)
        if self._listening then
            -- Binding takes the key even when the game consumed it; that is the
            -- point of rebinding.
            local name = nil
            if input.UserInputType == Enum.UserInputType.MouseButton1 then
                name = 'MB1'
            elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
                name = 'MB2'
            elseif input.UserInputType == Enum.UserInputType.MouseButton3 then
                name = 'MB3'
            elseif input.KeyCode and input.KeyCode ~= Enum.KeyCode.Unknown then
                name = input.KeyCode.Name
            end
            if name then
                if name == 'Escape' then
                    name = 'None'
                end
                self._listening = false
                self._key = name
                self._held = false
                self._chip.setActive(false)
                self:_paint()
                self:_report()
            end
            return
        end

        if processed or self._disabled then
            return
        end
        if not self:_matches(input) then
            return
        end

        self._held = true
        if self._mode == 'Toggle' then
            self._toggled = not self._toggled
        end
        Util.safeCall(self._onClick)
        self._clicked:fire()
        self:_paint()
        self:_report()
    end

    function KeyPicker:_ended(input)
        if not self._held then
            return
        end
        if not self:_matches(input) then
            return
        end
        self._held = false
        self:_paint()
        self:_report()
    end

    --- True when the feature bound to this key should be running.
    function KeyPicker:getState()
        if self._mode == 'Always' then
            return true
        end
        if self._key == 'None' then
            return false
        end
        if self._mode == 'Toggle' then
            return self._toggled
        end
        return self._held
    end

    function KeyPicker:_report()
        local state = self:getState()
        Util.safeCall(self._callback, state)
        self._changed:fire(self._key, state)
    end

    --- The bound key's name, which is what a config stores.
    function KeyPicker:getValue()
        return self._key
    end

    function KeyPicker:setValue(value, silent)
        -- Accepts either the bare key name or { key, mode }, which is the shape
        -- an older Linoria config writes.
        local key, mode = value, nil
        if type(value) == 'table' then
            key = value.Key or value[1]
            mode = value.Mode or value[2]
        end
        self._key = resolve(key)
        if mode then
            self:setMode(mode)
        end
        self._held = false
        self:_paint()
        if not silent then
            self:_report()
        end
        return true
    end

    function KeyPicker:onChanged(fn)
        local disconnect = self._changed:connect(fn)
        Util.safeCall(fn, self._key, self:getState())
        return disconnect
    end

    function KeyPicker:onClick(fn)
        return self._clicked:connect(fn)
    end

    function KeyPicker:setText(text)
        self._label.Text = tostring(text)
    end

    function KeyPicker:setDisabled(disabled)
        self._disabled = disabled and true or false
        self:_paint()
    end

    function KeyPicker:setVisible(visible)
        self.frame.Visible = visible and true or false
    end

    function KeyPicker:destroy()
        self._changed:destroy()
        self._clicked:destroy()
        self._maid:destroy()
    end

    return KeyPicker
end
