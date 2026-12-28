-- ================================================================
--  Yazu UI | ui/widgets/Input.lua
--  Depends on Theme, Util, Primitives, Glyph.
--
--  options:
--      text        string|nil   label above the field; nil draws the field alone
--      placeholder string
--      default     string|number
--      numeric     boolean      reject anything that is not a number
--      min, max    number|nil   clamp, numeric only
--      maxLength   number|nil
--      clearOnEnter boolean     empty the field after Enter (job-id boxes)
--      flag        string|nil
--      callback    function(text, enterPressed)
--      disabled    boolean
--
--  Callbacks fire on focus-lost AND on Enter, with a flag telling them apart,
--  because "paste a job ID, press Enter" and "type a webhook, click away" are
--  both real patterns and they want different handling.
-- ================================================================

return function(Theme, Util, Primitives, Glyph)
    local Input = {}
    Input.__index = Input

    function Input.new(parent, options)
        options = options or {}
        local self = setmetatable({}, Input)
        self._maid = Util.maid()
        self._numeric = options.numeric and true or false
        self._min = tonumber(options.min)
        self._max = tonumber(options.max)
        self._maxLength = tonumber(options.maxLength)
        self._clearOnEnter = options.clearOnEnter and true or false
        self._disabled = options.disabled and true or false
        self._callback = options.callback
        self._changed = Util.signal()
        self.flag = options.flag
        self.kind = 'input'
        self._value = tostring(options.default or '')

        local hasLabel = options.text ~= nil
        local height = hasLabel
            and (18 + Theme.pad.gapLabel + Theme.size.controlHeight)
            or Theme.size.controlHeight

        self.frame = Util.new('Frame', {
            Size = UDim2.new(1, 0, 0, height),
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            LayoutOrder = options.order or 0,
            Name = 'Input',
            Parent = parent,
        })
        self._maid:give(self.frame)

        if hasLabel then
            self._label = Primitives.label({
                Text = tostring(options.text),
                TextSize = Theme.text.label,
                TextColor3 = Theme.color.textDim,
                Size = UDim2.new(1, 0, 0, 18),
                TextTruncate = Enum.TextTruncate.AtEnd,
                Parent = self.frame,
            })
        end

        self._surface = Primitives.sunken({
            Size = UDim2.new(1, 0, 0, Theme.size.controlHeight),
            Position = UDim2.new(0, 0, 1, 0),
            Parent = self.frame,
        })
        self._surface.frame.AnchorPoint = Vector2.new(0, 1)

        self._box = Util.new('TextBox', {
            Size = UDim2.new(1, -24, 1, 0),
            Position = UDim2.new(0, 13, 0, 0),
            BackgroundTransparency = 1,
            Text = self._value,
            PlaceholderText = tostring(options.placeholder or ''),
            PlaceholderColor3 = Theme.color.textGhost,
            TextColor3 = Theme.color.text,
            TextSize = Theme.text.label,
            Font = Theme.font.regular,
            TextXAlignment = Enum.TextXAlignment.Left,
            TextTruncate = Enum.TextTruncate.AtEnd,
            ClearTextOnFocus = false,
            ClipsDescendants = true,
            ZIndex = 5,
            Parent = self._surface.frame,
        })

        self._maid:give(self._box.Focused:Connect(function()
            if self._disabled then
                self._box:ReleaseFocus()
                return
            end
            self._surface.setActive(true)
        end))

        self._maid:give(self._box.FocusLost:Connect(function(enterPressed)
            self._surface.setActive(false)
            self:_commit(self._box.Text, enterPressed)
        end))

        -- Enforce numeric and length as the user types rather than only on
        -- commit, so the field never shows a value it will refuse to keep.
        self._maid:give(self._box:GetPropertyChangedSignal('Text'):Connect(function()
            local text = self._box.Text
            if self._maxLength and #text > self._maxLength then
                self._box.Text = text:sub(1, self._maxLength)
                return
            end
            if self._numeric and text ~= '' and text ~= '-' and text ~= '.' and text ~= '-.' then
                if tonumber(text) == nil then
                    local cleaned = text:gsub('[^%d%.%-]', '')
                    if cleaned ~= text then
                        self._box.Text = cleaned
                    end
                end
            end
        end))

        self._maid:give(Util.hover(self._surface.frame, function()
            if not self._disabled then
                self._surface.setHover(true)
            end
        end, function()
            self._surface.setHover(false)
        end))

        self._maid:give(Theme.onRepaint(function()
            self:_paint()
        end))

        self:_paint()
        return self
    end

    function Input:_paint()
        self._surface.repaint()
        self._box.TextColor3 = self._disabled and Theme.color.textGhost or Theme.color.text
        self._box.PlaceholderColor3 = Theme.color.textGhost
        if self._label then
            self._label.TextColor3 = self._disabled and Theme.color.textGhost or Theme.color.textDim
        end
    end

    function Input:_commit(text, enterPressed)
        text = tostring(text or '')

        if self._numeric then
            local number = tonumber(text)
            if number == nil then
                if text ~= '' then
                    -- Not a number and not empty: put the last good value back
                    -- rather than silently handing a feature a nil.
                    self._box.Text = self._value
                    return
                end
            else
                if self._min then
                    number = math.max(number, self._min)
                end
                if self._max then
                    number = math.min(number, self._max)
                end
                text = Util.formatNumber(number)
            end
        end

        local changed = text ~= self._value
        self._value = text

        if self._clearOnEnter and enterPressed then
            self._box.Text = ''
        else
            self._box.Text = text
        end

        if changed or enterPressed then
            Util.safeCall(self._callback, text, enterPressed and true or false)
            self._changed:fire(text, enterPressed and true or false)
        end
    end

    function Input:setValue(value, silent)
        local text = tostring(value or '')
        self._value = text
        self._box.Text = text
        if not silent then
            Util.safeCall(self._callback, text, false)
            self._changed:fire(text, false)
        end
    end

    function Input:getValue()
        return self._value
    end

    --- The value as a number, or nil. Saves every caller a tonumber().
    function Input:getNumber()
        return tonumber(self._value)
    end

    function Input:onChanged(fn)
        local disconnect = self._changed:connect(fn)
        Util.safeCall(fn, self._value, false)
        return disconnect
    end

    function Input:setPlaceholder(text)
        self._box.PlaceholderText = tostring(text or '')
    end

    function Input:setText(text)
        if self._label then
            self._label.Text = tostring(text)
        end
    end

    function Input:setDisabled(disabled)
        self._disabled = disabled and true or false
        self._box.TextEditable = not self._disabled
        if self._disabled then
            self._box:ReleaseFocus()
        end
        self:_paint()
    end

    function Input:setVisible(visible)
        self.frame.Visible = visible and true or false
    end

    function Input:destroy()
        pcall(function()
            self._box:ReleaseFocus()
        end)
        self._changed:destroy()
        self._maid:destroy()
    end

    return Input
end
