-- ================================================================
--  Yazu UI | ui/Notify.lua
--  The toast stack. Depends on Theme, Util, Primitives, Glyph.
--
--  Toasts live in their own ScreenGui, not inside the window, so they are
--  still visible when the menu is hidden -- which is the only time they
--  actually matter.
-- ================================================================

return function(Theme, Util, Primitives, Glyph)
    local Notify = {}
    Notify.__index = Notify

    -- A toast is a glance, not a panel. Obsidian's notifications sit at 230
    -- wide with 8px padding and a 10px title; Fluent's are narrower still.
    -- Anything wider reads as a second window in the corner of the screen.
    local WIDTH = 232
    local GAP = 6
    local MARGIN = 14
    local MAX_LIVE = 3

    -- Exposed so tests/ui_checks.luau can pin them. rin has asked twice for the
    -- toasts to stay small; a comment does not stop the next change, an
    -- assertion does.
    Notify.metrics = { width = WIDTH, gap = GAP, margin = MARGIN, maxLive = MAX_LIVE }

    local KINDS = {
        info = 'accent',
        good = 'good',
        warn = 'warn',
        bad  = 'bad',
    }

    --- Create a toast stack.
    -- @param parent Instance  the ScreenGui to draw into
    -- @param side string      'right' (default) or 'left'
    function Notify.new(parent, side)
        local self = setmetatable({}, Notify)
        self._maid = Util.maid()
        self._side = side == 'left' and 'left' or 'right'
        self._live = {}

        self._holder = Util.new('Frame', {
            Size = UDim2.new(0, WIDTH, 1, -MARGIN * 2),
            Position = self._side == 'left'
                and UDim2.new(0, MARGIN, 0, MARGIN)
                or UDim2.new(1, -(WIDTH + MARGIN), 0, MARGIN),
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            ZIndex = 400,
            Name = 'Toasts',
            Parent = parent,
        })
        self._maid:give(self._holder)

        self._layout = Util.new('UIListLayout', {
            Padding = UDim.new(0, GAP),
            SortOrder = Enum.SortOrder.LayoutOrder,
            VerticalAlignment = Enum.VerticalAlignment.Bottom,
            HorizontalAlignment = self._side == 'left'
                and Enum.HorizontalAlignment.Left
                or Enum.HorizontalAlignment.Right,
            Parent = self._holder,
        })

        self._order = 0
        return self
    end

    --- Move the stack to the other side at runtime.
    function Notify:setSide(side)
        self._side = side == 'left' and 'left' or 'right'
        self._holder.Position = self._side == 'left'
            and UDim2.new(0, MARGIN, 0, MARGIN)
            or UDim2.new(1, -(WIDTH + MARGIN), 0, MARGIN)
        self._layout.HorizontalAlignment = self._side == 'left'
            and Enum.HorizontalAlignment.Left
            or Enum.HorizontalAlignment.Right
    end

    --- Post a toast.
    -- @param options table
    --        .title    string
    --        .body     string|nil
    --        .kind     'info'|'good'|'warn'|'bad'   (default 'info')
    --        .duration number seconds, 0 or less means it stays until dismissed
    -- @return table with :dismiss()
    function Notify:post(options)
        options = options or {}
        local title = tostring(options.title or 'Yazu')
        local body = options.body and tostring(options.body) or nil
        local kindKey = KINDS[options.kind] and options.kind or 'info'
        local duration = tonumber(options.duration)
        if duration == nil then
            duration = 4
        end

        local maid = Util.maid()
        self._order = self._order + 1

        local card = Primitives.panel({
            Size = UDim2.new(0, WIDTH, 0, 0),
            AutomaticSize = Enum.AutomaticSize.Y,
            LayoutOrder = self._order,
            Name = 'Toast',
            radius = 10,
            Parent = self._holder,
        })
        card.frame.ZIndex = 401
        card.frame.BackgroundTransparency = 0.06
        maid:give(card.frame)

        Util.padding(card.frame, 8, 10, 10, 10)
        Util.list(4, card.frame)

        -- Accent stripe down the leading edge, tinted by kind.
        local stripeColour = Theme.color[KINDS[kindKey]]
        local stripe = Util.new('Frame', {
            Size = UDim2.new(0, 2, 1, -10),
            Position = UDim2.new(0, -7, 0, 5),
            BackgroundColor3 = stripeColour,
            BorderSizePixel = 0,
            ZIndex = 403,
            Parent = card.frame,
        })
        Util.corner(2, stripe)

        local head = Util.new('Frame', {
            Size = UDim2.new(1, 0, 0, 15),
            BackgroundTransparency = 1,
            LayoutOrder = 1,
            ZIndex = 402,
            Parent = card.frame,
        })

        Primitives.label({
            Text = title,
            TextSize = Theme.text.small,
            Font = Theme.font.medium,
            TextColor3 = Theme.color.text,
            Size = UDim2.new(1, -18, 1, 0),
            TextTruncate = Enum.TextTruncate.AtEnd,
            ZIndex = 402,
            Parent = head,
        })

        local closeMark = Glyph.close(8, Theme.color.textGhost)
        closeMark.frame.Position = UDim2.new(1, -8, 0.5, 0)
        closeMark.frame.AnchorPoint = Vector2.new(0.5, 0.5)
        closeMark.frame.ZIndex = 403
        closeMark.frame.Parent = head

        if body then
            Primitives.label({
                Text = body,
                TextSize = Theme.text.tiny,
                TextColor3 = Theme.color.textDim,
                TextWrapped = true,
                AutomaticSize = Enum.AutomaticSize.Y,
                Size = UDim2.new(1, 0, 0, 0),
                TextYAlignment = Enum.TextYAlignment.Top,
                LayoutOrder = 2,
                ZIndex = 402,
                Parent = card.frame,
            })
        end

        -- Countdown rule. Only drawn when the toast expires on its own.
        local bar
        if duration > 0 then
            local track = Util.new('Frame', {
                Size = UDim2.new(1, 0, 0, 1),
                BackgroundColor3 = Theme.color.stroke,
                BackgroundTransparency = 0.88,
                BorderSizePixel = 0,
                LayoutOrder = 3,
                -- the countdown rule, 1px: a toast does not need a progress bar
                ZIndex = 402,
                Parent = card.frame,
            })
            Util.corner(1, track)
            bar = Util.new('Frame', {
                Size = UDim2.fromScale(1, 1),
                BackgroundColor3 = stripeColour,
                BorderSizePixel = 0,
                ZIndex = 403,
                Parent = track,
            })
            Util.corner(1, bar)
        end

        local dismissed = false
        local entry = {}

        local function dismiss()
            if dismissed then
                return
            end
            dismissed = true
            for index = #self._live, 1, -1 do
                if self._live[index] == entry then
                    table.remove(self._live, index)
                    break
                end
            end
            local slide = self._side == 'left' and -WIDTH or WIDTH
            Util.tween(card.frame, Theme.motion.normal, {
                BackgroundTransparency = 1,
                Position = card.frame.Position + UDim2.fromOffset(slide, 0),
            })
            task.delay(Theme.motion.normal + 0.03, function()
                maid:destroy()
            end)
        end

        entry.dismiss = dismiss

        local hit = Primitives.hit(card.frame, 404)
        maid:give(hit.Activated:Connect(dismiss))

        -- Slide in from the stack's own side.
        local from = self._side == 'left' and -WIDTH or WIDTH
        card.frame.Position = UDim2.fromOffset(from, 0)
        Util.tween(card.frame, Theme.motion.slow, { Position = UDim2.fromOffset(0, 0) })

        if duration > 0 then
            if bar then
                Util.tween(bar, duration, { Size = UDim2.fromScale(0, 1) },
                    Enum.EasingStyle.Linear, Enum.EasingDirection.InOut)
            end
            task.delay(duration, dismiss)
        end

        self._live[#self._live + 1] = entry

        -- Hard cap on the stack. Three startup messages plus a drop feed will
        -- otherwise walk up the whole right edge of the screen; the oldest
        -- goes as soon as a fourth arrives.
        while #self._live > MAX_LIVE do
            local oldest = self._live[1]
            if not oldest or type(oldest.dismiss) ~= 'function' then
                table.remove(self._live, 1)
            else
                oldest.dismiss()
            end
        end

        return entry
    end

    --- Dismiss every live toast at once.
    function Notify:clear()
        for index = #self._live, 1, -1 do
            local entry = self._live[index]
            if entry and entry.dismiss then
                entry.dismiss()
            end
        end
        self._live = {}
    end

    function Notify:destroy()
        self:clear()
        self._maid:destroy()
    end

    return Notify
end
