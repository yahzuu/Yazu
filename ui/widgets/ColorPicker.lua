-- ================================================================
--  Yazu UI | ui/widgets/ColorPicker.lua
--  A swatch that opens a saturation/value square with a hue strip and a hex
--  box. Depends on Theme, Util, Primitives, Glyph.
--
--  The square is one ImageLabel-free construction: a white-to-hue gradient
--  with a transparent-to-black gradient over it. Roblox has no HSV widget and
--  no radial picker, and a grid of frames would cost hundreds of instances.
--  Like the dropdown, the popup draws into the window overlay so a card's
--  clipping does not cut it in half.
-- ================================================================

return function(Theme, Util, Primitives, Glyph)
    local UserInputService = game:GetService('UserInputService')
    local RunService = game:GetService('RunService')

    local ColorPicker = {}
    ColorPicker.__index = ColorPicker

    local SQUARE = 150
    local HUE_WIDTH = 16
    local PAD = 8

    local function toHex(colour)
        return string.format('%02X%02X%02X',
            math.floor(colour.R * 255 + 0.5),
            math.floor(colour.G * 255 + 0.5),
            math.floor(colour.B * 255 + 0.5))
    end

    local function fromHex(text)
        if type(text) ~= 'string' then
            return nil
        end
        local clean = text:gsub('#', ''):gsub('%s', '')
        if #clean ~= 6 then
            return nil
        end
        local value = tonumber(clean, 16)
        if not value then
            return nil
        end
        return Color3.fromRGB(
            math.floor(value / 65536) % 256,
            math.floor(value / 256) % 256,
            value % 256)
    end

    --- @param options .text, .default (Color3), .flag, .callback(colour),
    ---               .overlay, .transparency (boolean, adds an alpha slider)
    function ColorPicker.new(parent, options)
        options = options or {}
        local self = setmetatable({}, ColorPicker)
        self._maid = Util.maid()
        self._popMaid = Util.maid()
        self._changed = Util.signal()
        self.kind = 'colorpicker'
        self.flag = options.flag
        self._callback = options.callback
        self._overlay = options.overlay
        self._open = false
        self._disabled = options.disabled and true or false

        local default = options.default
        if typeof(default) ~= 'Color3' then
            default = Theme.color.accent
        end
        self._colour = default
        self._hue, self._sat, self._val = Color3.toHSV(default)
        self._alpha = tonumber(options.transparency) or 0
        self._hasAlpha = options.transparency ~= nil

        self.frame = Util.new('Frame', {
            Size = UDim2.new(1, 0, 0, Theme.size.controlHeight),
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            LayoutOrder = options.order or 0,
            Name = 'ColorPicker',
            Parent = parent,
        })
        self._maid:give(self.frame)

        self._label = Primitives.label({
            Text = tostring(options.text or 'Colour'),
            TextSize = Theme.text.body,
            TextColor3 = Theme.color.textDim,
            Size = UDim2.new(1, -60, 1, 0),
            TextTruncate = Enum.TextTruncate.AtEnd,
            Parent = self.frame,
        })

        self._swatch = Util.new('Frame', {
            Size = UDim2.fromOffset(46, 24),
            Position = UDim2.new(1, -46, 0, 6),
            BackgroundColor3 = self._colour,
            BorderSizePixel = 0,
            Parent = self.frame,
        })
        Util.corner(8, self._swatch)
        self._swatchBorder = Util.stroke(Theme.color.stroke, 0.78, self._swatch)

        self._hit = Primitives.hit(self._swatch, 6)

        self._maid:give(self._hit.MouseButton1Down:Connect(function()
            if self._disabled then
                return
            end
            if self._open then
                self:close()
            else
                self:open()
            end
        end))

        self._maid:give(Theme.onRepaint(function()
            self:_paint()
        end))

        self:_paint()
        return self
    end

    function ColorPicker:_paint()
        self._label.TextColor3 = self._disabled and Theme.color.textGhost or Theme.color.textDim
        self._swatch.BackgroundColor3 = self._colour
        self._swatchBorder.Color = Theme.color.stroke
    end

    function ColorPicker:_recolour(fromUser)
        self._colour = Color3.fromHSV(self._hue, self._sat, self._val)
        self._swatch.BackgroundColor3 = self._colour
        if self._squareGradient then
            self._squareGradient.Color = ColorSequence.new(
                Color3.new(1, 1, 1), Color3.fromHSV(self._hue, 1, 1))
        end
        if self._cursor then
            self._cursor.Position = UDim2.new(self._sat, 0, 1 - self._val, 0)
        end
        if self._hueCursor then
            self._hueCursor.Position = UDim2.new(0, 0, self._hue, 0)
        end
        if self._hexBox then
            self._hexBox.Text = toHex(self._colour)
        end
        Util.safeCall(self._callback, self._colour, self._alpha)
        self._changed:fire(self._colour, self._alpha, fromUser and true or false)
    end

    function ColorPicker:_place()
        if not self._popup or not self._overlay then
            return
        end
        local origin = self._overlay.AbsolutePosition
        local anchor = self._swatch.AbsolutePosition
        local width = SQUARE + HUE_WIDTH + PAD * 3
        local height = SQUARE + PAD * 2 + 30 + (self._hasAlpha and 26 or 0)
        local x = anchor.X - origin.X + self._swatch.AbsoluteSize.X - width
        local y = anchor.Y - origin.Y + self._swatch.AbsoluteSize.Y + 6
        if x < 4 then
            x = 4
        end
        if (y + height) > self._overlay.AbsoluteSize.Y then
            y = anchor.Y - origin.Y - height - 6
        end
        self._popup.Size = UDim2.fromOffset(width, height)
        self._popup.Position = UDim2.fromOffset(x, y)
    end

    function ColorPicker:open()
        if self._open then
            return
        end
        if not self._overlay then
            warn('[yazu-ui] colour picker has no overlay to draw into; it would be clipped')
            return
        end
        self._open = true

        self._popup = Util.new('Frame', {
            Size = UDim2.fromOffset(SQUARE + HUE_WIDTH + PAD * 3, SQUARE + PAD * 2 + 30),
            BackgroundColor3 = Theme.color.panelDeep,
            BackgroundTransparency = 0.04,
            BorderSizePixel = 0,
            ZIndex = 260,
            Name = 'ColourPopup',
            Parent = self._overlay,
        })
        self._popMaid:give(self._popup)
        Util.corner(Theme.radius.control, self._popup)
        Util.stroke(Theme.color.accent, 0.72, self._popup)

        -- saturation / value square
        local square = Util.new('Frame', {
            Size = UDim2.fromOffset(SQUARE, SQUARE),
            Position = UDim2.fromOffset(PAD, PAD),
            BackgroundColor3 = Color3.new(1, 1, 1),
            BorderSizePixel = 0,
            ZIndex = 261,
            Parent = self._popup,
        })
        Util.corner(8, square)
        self._squareGradient = Util.new('UIGradient', {
            Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromHSV(self._hue, 1, 1)),
            Parent = square,
        })

        local shade = Util.new('Frame', {
            Size = UDim2.fromScale(1, 1),
            BackgroundColor3 = Color3.new(0, 0, 0),
            BorderSizePixel = 0,
            ZIndex = 262,
            Parent = square,
        })
        Util.corner(8, shade)
        Util.new('UIGradient', {
            Rotation = 90,
            Transparency = NumberSequence.new({
                NumberSequenceKeypoint.new(0, 1),
                NumberSequenceKeypoint.new(1, 0),
            }),
            Parent = shade,
        })

        self._cursor = Util.new('Frame', {
            Size = UDim2.fromOffset(9, 9),
            Position = UDim2.new(self._sat, 0, 1 - self._val, 0),
            AnchorPoint = Vector2.new(0.5, 0.5),
            BackgroundColor3 = Color3.new(1, 1, 1),
            BorderSizePixel = 0,
            ZIndex = 264,
            Parent = square,
        })
        Util.corner(Theme.radius.pill, self._cursor)
        Util.stroke(Color3.new(0, 0, 0), 0.4, self._cursor)

        local squareHit = Primitives.hit(square, 263)

        -- hue strip
        local hue = Util.new('Frame', {
            Size = UDim2.fromOffset(HUE_WIDTH, SQUARE),
            Position = UDim2.fromOffset(PAD * 2 + SQUARE, PAD),
            BackgroundColor3 = Color3.new(1, 1, 1),
            BorderSizePixel = 0,
            ZIndex = 261,
            Parent = self._popup,
        })
        Util.corner(8, hue)
        Util.new('UIGradient', {
            Rotation = 90,
            Color = ColorSequence.new({
                ColorSequenceKeypoint.new(0.00, Color3.fromHSV(0.00, 1, 1)),
                ColorSequenceKeypoint.new(0.17, Color3.fromHSV(0.17, 1, 1)),
                ColorSequenceKeypoint.new(0.33, Color3.fromHSV(0.33, 1, 1)),
                ColorSequenceKeypoint.new(0.50, Color3.fromHSV(0.50, 1, 1)),
                ColorSequenceKeypoint.new(0.67, Color3.fromHSV(0.67, 1, 1)),
                ColorSequenceKeypoint.new(0.83, Color3.fromHSV(0.83, 1, 1)),
                ColorSequenceKeypoint.new(1.00, Color3.fromHSV(1.00, 1, 1)),
            }),
            Parent = hue,
        })

        self._hueCursor = Util.new('Frame', {
            Size = UDim2.new(1, 4, 0, 3),
            Position = UDim2.new(0, 0, self._hue, 0),
            AnchorPoint = Vector2.new(0.5, 0.5),
            BackgroundColor3 = Color3.new(1, 1, 1),
            BorderSizePixel = 0,
            ZIndex = 264,
            Parent = hue,
        })
        self._hueCursor.Position = UDim2.new(0.5, 0, self._hue, 0)
        Util.corner(Theme.radius.pill, self._hueCursor)

        local hueHit = Primitives.hit(hue, 263)

        -- hex box
        local hexSurface = Primitives.sunken({
            Size = UDim2.new(1, -PAD * 2, 0, 24),
            Position = UDim2.fromOffset(PAD, PAD + SQUARE + 6),
            radius = 8,
            Parent = self._popup,
        })
        hexSurface.frame.ZIndex = 261

        self._hexBox = Util.new('TextBox', {
            Size = UDim2.fromScale(1, 1),
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            Text = toHex(self._colour),
            PlaceholderText = 'RRGGBB',
            Font = Theme.font.mono,
            TextSize = Theme.text.mono,
            TextColor3 = Theme.color.text,
            TextXAlignment = Enum.TextXAlignment.Center,
            ClearTextOnFocus = false,
            ZIndex = 262,
            Parent = hexSurface.frame,
        })

        self._popMaid:give(self._hexBox.FocusLost:Connect(function()
            local parsed = fromHex(self._hexBox.Text)
            if parsed then
                self:setValue(parsed, false)
            else
                self._hexBox.Text = toHex(self._colour)
            end
        end))

        -- dragging both fields
        local draggingSquare, draggingHue = false, false

        local function applySquare()
            local pos = UserInputService:GetMouseLocation()
            local origin = square.AbsolutePosition
            local size = square.AbsoluteSize
            local sat = math.clamp((pos.X - origin.X) / math.max(size.X, 1), 0, 1)
            local val = 1 - math.clamp((pos.Y - origin.Y) / math.max(size.Y, 1), 0, 1)
            self._sat, self._val = sat, val
            self:_recolour(true)
        end

        local function applyHue()
            local pos = UserInputService:GetMouseLocation()
            local origin = hue.AbsolutePosition
            local size = hue.AbsoluteSize
            self._hue = math.clamp((pos.Y - origin.Y) / math.max(size.Y, 1), 0, 1)
            self:_recolour(true)
        end

        self._popMaid:give(squareHit.InputBegan:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1
                or input.UserInputType == Enum.UserInputType.Touch then
                draggingSquare = true
                applySquare()
            end
        end))

        self._popMaid:give(hueHit.InputBegan:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1
                or input.UserInputType == Enum.UserInputType.Touch then
                draggingHue = true
                applyHue()
            end
        end))

        self._popMaid:give(UserInputService.InputEnded:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1
                or input.UserInputType == Enum.UserInputType.Touch then
                draggingSquare, draggingHue = false, false
            end
        end))

        self._popMaid:give(RunService.RenderStepped:Connect(function()
            if draggingSquare then
                applySquare()
            elseif draggingHue then
                applyHue()
            end
            self:_place()
        end))

        -- close on a click that lands outside
        self._popMaid:give(UserInputService.InputBegan:Connect(function(input)
            if input.UserInputType ~= Enum.UserInputType.MouseButton1
                and input.UserInputType ~= Enum.UserInputType.Touch then
                return
            end
            task.defer(function()
                if not self._open or not self._popup then
                    return
                end
                if draggingSquare or draggingHue then
                    return
                end
                local pos = UserInputService:GetMouseLocation()
                local function inside(frame)
                    if not frame or not frame.Parent then
                        return false
                    end
                    local origin, size = frame.AbsolutePosition, frame.AbsoluteSize
                    return pos.X >= origin.X and pos.X <= origin.X + size.X
                        and pos.Y >= origin.Y and pos.Y <= origin.Y + size.Y
                end
                if not inside(self._popup) and not inside(self._swatch) then
                    self:close()
                end
            end)
        end))

        self:_place()
    end

    function ColorPicker:close()
        if not self._open then
            return
        end
        self._open = false
        self._popMaid:destroy()
        self._popMaid = Util.maid()
        self._popup = nil
        self._cursor = nil
        self._hueCursor = nil
        self._hexBox = nil
        self._squareGradient = nil
    end

    function ColorPicker:isOpen()
        return self._open
    end

    --- Stored as a hex string so a config file stays readable and a Color3
    --- never has to be reconstructed field by field.
    function ColorPicker:getValue()
        return toHex(self._colour)
    end

    function ColorPicker:getColour()
        return self._colour
    end

    function ColorPicker:setValue(value, silent)
        local colour = value
        if type(value) == 'string' then
            colour = fromHex(value)
        elseif type(value) == 'table' and value.Hex then
            colour = fromHex(value.Hex)
        end
        if typeof(colour) ~= 'Color3' then
            return false
        end
        self._colour = colour
        self._hue, self._sat, self._val = Color3.toHSV(colour)
        self._swatch.BackgroundColor3 = colour
        if self._hexBox then
            self._hexBox.Text = toHex(colour)
        end
        if self._cursor then
            self._cursor.Position = UDim2.new(self._sat, 0, 1 - self._val, 0)
        end
        if self._hueCursor then
            self._hueCursor.Position = UDim2.new(0.5, 0, self._hue, 0)
        end
        if self._squareGradient then
            self._squareGradient.Color = ColorSequence.new(
                Color3.new(1, 1, 1), Color3.fromHSV(self._hue, 1, 1))
        end
        if not silent then
            Util.safeCall(self._callback, self._colour, self._alpha)
            self._changed:fire(self._colour, self._alpha, false)
        end
        return true
    end

    function ColorPicker:onChanged(fn)
        local disconnect = self._changed:connect(fn)
        Util.safeCall(fn, self._colour, self._alpha, false)
        return disconnect
    end

    function ColorPicker:setText(text)
        self._label.Text = tostring(text)
    end

    function ColorPicker:setDisabled(disabled)
        self._disabled = disabled and true or false
        if self._disabled then
            self:close()
        end
        self:_paint()
    end

    function ColorPicker:setVisible(visible)
        self.frame.Visible = visible and true or false
    end

    function ColorPicker:destroy()
        self:close()
        self._changed:destroy()
        self._maid:destroy()
    end

    return ColorPicker
end
