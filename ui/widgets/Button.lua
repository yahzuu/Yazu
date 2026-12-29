-- ================================================================
--  Yazu UI | ui/widgets/Button.lua
--  Depends on Theme, Util, Primitives, Glyph.
--
--  options:
--      text      string              label on the button
--      tooltip   string|nil
--      variant   'normal'|'accent'|'danger'   default 'normal'
--      confirm   boolean             require a second click within 2.5 s
--      callback  function            run on activation
--      disabled  boolean
-- ================================================================

return function(Theme, Util, Primitives, Glyph)
    local Button = {}
    Button.__index = Button

    local CONFIRM_WINDOW = 2.5

    function Button.new(parent, options)
        options = options or {}
        local self = setmetatable({}, Button)
        self._maid = Util.maid()
        self._callback = options.callback
        self._confirm = options.confirm and true or false
        self._armed = false
        self._disabled = options.disabled and true or false
        self._variant = options.variant or 'normal'
        self._text = tostring(options.text or 'Button')
        self.kind = 'button'

        self._surface = Primitives.sunken({
            Size = UDim2.new(1, 0, 0, Theme.size.controlHeight),
            Name = 'Button',
            LayoutOrder = options.order or 0,
            Parent = parent,
        })
        self.frame = self._surface.frame
        self._maid:give(self._surface.frame)

        self._label = Primitives.label({
            Text = self._text,
            TextSize = Theme.text.label,
            Font = Theme.font.medium,
            TextXAlignment = Enum.TextXAlignment.Center,
            Size = UDim2.fromScale(1, 1),
            Parent = self._surface.frame,
        })

        self._hit = Primitives.hit(self._surface.frame)

        self:_paint()

        self._maid:give(Util.hover(self._hit, function()
            if not self._disabled then
                self._surface.setHover(true)
            end
        end, function()
            self._surface.setHover(false)
        end))

        self._maid:give(self._hit.MouseButton1Down:Connect(function()
            self:_activate()
        end))

        if options.tooltip and parent and parent:FindFirstAncestorWhichIsA('ScreenGui') then
            self._tooltip = options.tooltip
        end

        self._maid:give(Theme.onRepaint(function()
            self:_paint()
        end))

        return self
    end

    function Button:_colours()
        if self._disabled then
            return Theme.color.textGhost, Theme.color.stroke, Theme.alpha.stroke
        end
        if self._armed then
            return Theme.color.bad, Theme.color.bad, 0.5
        end
        if self._variant == 'danger' then
            return Theme.color.bad, Theme.color.bad, 0.74
        end
        if self._variant == 'accent' then
            return Theme.color.accent, Theme.color.accent, 0.62
        end
        return Theme.color.text, Theme.color.stroke, Theme.alpha.stroke
    end

    function Button:_paint()
        local textColour = select(1, self:_colours())
        self._label.TextColor3 = textColour
        self._label.Text = self._armed and 'Click again to confirm' or self._text
        self._surface.repaint()
        -- repaint() restores the neutral border, so re-apply a variant border
        -- after it rather than before.
        local _, strokeColour, strokeAlpha = self:_colours()
        local border = self._surface.frame:FindFirstChildOfClass('UIStroke')
        if border then
            border.Color = strokeColour
            border.Transparency = strokeAlpha
        end
    end

    function Button:_activate()
        if self._disabled then
            return
        end
        if self._confirm and not self._armed then
            self._armed = true
            self:_paint()
            task.delay(CONFIRM_WINDOW, function()
                if self._armed then
                    self._armed = false
                    self:_paint()
                end
            end)
            return
        end
        self._armed = false
        self:_paint()
        Util.safeCall(self._callback)
    end

    function Button:setText(text)
        self._text = tostring(text)
        if not self._armed then
            self._label.Text = self._text
        end
    end

    function Button:setCallback(fn)
        self._callback = fn
    end

    function Button:setDisabled(disabled)
        self._disabled = disabled and true or false
        self._armed = false
        self:_paint()
    end

    function Button:setVisible(visible)
        self._surface.frame.Visible = visible and true or false
    end

    function Button:destroy()
        self._maid:destroy()
    end

    return Button
end
