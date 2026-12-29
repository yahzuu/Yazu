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

    -- A toast is a glance, not a panel. This was 232 wide with three of them
    -- allowed on screen, and rin said three separate times that it still took
    -- up a chunk of the screen. Guessing a smaller number a fourth time is not
    -- a fix, so the width and the stack cap are now runtime settings with a
    -- much smaller default, and UI Settings carries a slider for each.
    -- 150, not 178. rin called the toast huge twice; this is the narrowest
    -- step of the type ladder below, and the slider in UI Settings still
    -- reaches 120 on one side and 300 on the other.
    --
    -- 190, not 150. What actually made the toast cover the screen was the
    -- Y-axis loop in the card, fixed structurally further down, and 150 was
    -- a guess made while that was still happening. With the loop gone rin
    -- says it now reads too small, so this is a step up the ladder below
    -- rather than back to a number that was never the problem.
    local WIDTH = 190
    local GAP = 5
    local MARGIN = 12
    local MAX_LIVE = 2

    -- Hard bounds. A toast below MIN_WIDTH cannot hold a two-word title at any
    -- text size, and above MAX_WIDTH it is a second window again.
    local MIN_WIDTH, MAX_WIDTH = 120, 300

    -- How far the text starts clear of the accent stripe, on top of the
    -- ordinary left padding. The stripe occupies x 3 to 5.
    local STRIPE_CLEAR = 8

    -- How many wrapped lines a body may take before it is cut. rin:
    -- "the text is too long so it gets clipped out ... can you scale
    -- notifications based on however long the text is." So it wraps and
    -- the card grows, up to here. The cap is what keeps a toast a toast:
    -- a runaway body still cannot become a second window.
    local MAX_LINES = 4
    local MIN_LIVE, MAX_STACK = 1, 6

    -- Exposed so tests/ui_checks.luau can pin them. These are the defaults a
    -- fresh profile opens with, not a ceiling: the stack reads its own width.
    Notify.metrics = {
        width = WIDTH, gap = GAP, margin = MARGIN, maxLive = MAX_LIVE,
        minWidth = MIN_WIDTH, maxWidth = MAX_WIDTH,
        minLive = MIN_LIVE, maxStack = MAX_STACK,
        maxLines = MAX_LINES, stripeClear = STRIPE_CLEAR,
    }

    --- Clamp a requested toast width to something that can hold text.
    -- Pure. Non-numbers and nan fall back to the default rather than erroring,
    -- because this value arrives from a saved config file.
    function Notify.clampWidth(value)
        local n = tonumber(value)
        if n == nil or n ~= n then
            return WIDTH
        end
        return math.clamp(math.floor(n + 0.5), MIN_WIDTH, MAX_WIDTH)
    end

    --- Clamp how many toasts may be on screen at once. Pure.
    function Notify.clampMax(value)
        local n = tonumber(value)
        if n == nil or n ~= n then
            return MAX_LIVE
        end
        return math.clamp(math.floor(n + 0.5), MIN_LIVE, MAX_STACK)
    end

    -- How many characters of body fit on one line at a given width. The
    -- monospace-ish average for Gotham at 11px is about 5.6px a character;
    -- this is deliberately conservative so a cap never produces two lines.
    local CHARS_PER_PX = 1 / 6.2

    --- Cut a toast body down to MAX_LINES worth of text. Pure.
    -- rin sent a screenshot of a toast reading "Saved config has movement
    -- toggles ON: BL_AutoSafety (Bloodlines > Safety > Turn Off Movement
    -- Toggles)" wrapped over three lines. The width was not the problem --
    -- eighteen words of flag ids and a breadcrumb was.
    --
    -- That became one line, truncated, and rin then found the other edge
    -- of it: a message long enough to say something useful lost its end to
    -- an ellipsis. The card's height has been one-directional since the
    -- stripe left the layout flow, so wrapping is safe again. The body may
    -- take MAX_LINES lines and only what exceeds that is cut.
    -- @param text string|nil
    -- @param width number
    -- @return string|nil
    function Notify.trimBody(text, width)
        if text == nil then
            return nil
        end
        local body = tostring(text)
        -- Newlines still go: the wrap decides where lines break, and a
        -- body that brings its own breaks fights it.
        body = string.gsub(body, '%s+', ' ')
        body = string.gsub(body, '^%s*(.-)%s*$', '%1')
        if body == '' then
            return nil
        end
        local w = Notify.clampWidth(width)
        local type_ = Notify.textFor(w)
        -- The leading edge also gives up STRIPE_CLEAR to the accent stripe,
        -- so the line that fits is that much shorter. Leaving it out here
        -- would let a body through that wraps, which is the whole thing
        -- this function exists to stop.
        local perLine = math.max(8, math.floor(
            (w - type_.padX * 2 - STRIPE_CLEAR) * CHARS_PER_PX * (11 / type_.body)))
        local room = perLine * MAX_LINES
        if #body <= room then
            return body
        end
        return string.sub(body, 1, math.max(1, room - 1)) .. '\u{2026}'
    end

    --- Text sizes and padding for a given toast width. Pure.
    -- A 140px toast with 13px text and 10px padding has room for about four
    -- characters, so the type ladder has to move with the box.
    -- @return table { title, body, padY, padX, radius }
    function Notify.textFor(width)
        local w = Notify.clampWidth(width)
        -- Every step is a point larger than it was. The ladder was set while
        -- the card could still run away down the screen, so it was pitched
        -- to make that failure smaller rather than to be read.
        if w <= 160 then
            return { title = 12, body = 11, padY = 7, padX = 9,  radius = 7 }
        elseif w <= 200 then
            return { title = 13, body = 12, padY = 8, padX = 10, radius = 8 }
        elseif w <= 240 then
            return { title = 14, body = 13, padY = 9, padX = 11, radius = 9 }
        end
        return { title = 15, body = 14, padY = 10, padX = 12, radius = 10 }
    end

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
        self._width = WIDTH
        self._maxLive = MAX_LIVE

        self._holder = Util.new('Frame', {
            Size = UDim2.new(0, self._width, 1, -MARGIN * 2),
            Position = self._side == 'left'
                and UDim2.new(0, MARGIN, 0, MARGIN)
                or UDim2.new(1, -(self._width + MARGIN), 0, MARGIN),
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
            or UDim2.new(1, -(self._width + MARGIN), 0, MARGIN)
        self._layout.HorizontalAlignment = self._side == 'left'
            and Enum.HorizontalAlignment.Left
            or Enum.HorizontalAlignment.Right
    end

    --- Resize every future toast, and the holder, at runtime.
    -- Toasts already on screen keep the width they were built at; they are
    -- gone in a few seconds anyway, and resizing a tweening frame mid-slide
    -- leaves it parked off its own edge.
    -- @param px number  clamped to 120..300
    -- @return number    the width actually applied
    function Notify:setWidth(px)
        self._width = Notify.clampWidth(px)
        self._holder.Size = UDim2.new(0, self._width, 1, -MARGIN * 2)
        self._holder.Position = self._side == 'left'
            and UDim2.new(0, MARGIN, 0, MARGIN)
            or UDim2.new(1, -(self._width + MARGIN), 0, MARGIN)
        return self._width
    end

    --- How many toasts may sit on screen at once.
    -- Lowering it drops the oldest immediately rather than waiting for the
    -- next post, so dragging the slider down clears the screen as you drag.
    -- @param n number  clamped to 1..6
    -- @return number   the cap actually applied
    function Notify:setMaxLive(n)
        self._maxLive = Notify.clampMax(n)
        while #self._live > self._maxLive do
            local oldest = self._live[1]
            if not oldest or type(oldest.dismiss) ~= 'function' then
                table.remove(self._live, 1)
            else
                oldest.dismiss()
            end
        end
        return self._maxLive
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

        local width = self._width
        local type_ = Notify.textFor(width)
        body = Notify.trimBody(body, width)

        local card = Primitives.panel({
            Size = UDim2.new(0, width, 0, 0),
            AutomaticSize = Enum.AutomaticSize.Y,
            LayoutOrder = self._order,
            Name = 'Toast',
            radius = type_.radius,
            Parent = self._holder,
        })
        card.frame.ZIndex = 401
        card.frame.BackgroundTransparency = 0.06
        maid:give(card.frame)

        -- The rows live in their own frame, and the card holds nothing else
        -- that the layout can see.
        --
        -- This is what made the toast grow down the screen. The card carried
        -- the UIListLayout itself, so every child was in the flow, the accent
        -- stripe included -- and the stripe is sized (1, -(padY*2-2)) in Y. A
        -- child whose height is a fraction of its parent, inside a parent
        -- whose height is the sum of its children, is a loop: the card grew to
        -- fit the stripe, the stripe grew to match the card. rin: "you got the
        -- X axis good but not the Y axis, it's just so stretchy, it covers the
        -- entire screen." The width was never the problem, twice over.
        local content = Util.new('Frame', {
            Size = UDim2.new(1, 0, 0, 0),
            AutomaticSize = Enum.AutomaticSize.Y,
            BackgroundTransparency = 1,
            ZIndex = 402,
            Name = 'Rows',
            Parent = card.frame,
        })
        -- The stripe sits at x=3 and is 2 wide, so it ends at x=5. With a
        -- flat padX of 8 the text began three pixels off it. rin: "the
        -- purple line on the notification isn't too close to the main
        -- text." STRIPE_CLEAR is the gap it is owed, on the leading edge
        -- only, so the trailing edge keeps its ordinary padding.
        Util.padding(content, type_.padY, type_.padX, type_.padY,
            type_.padX + STRIPE_CLEAR)
        Util.list(3, content)

        -- Accent stripe down the leading edge, tinted by kind. Outside the
        -- flow now, so its scale height measures the card and nothing
        -- measures it back.
        local stripeColour = Theme.color[KINDS[kindKey]]
        local stripe = Util.new('Frame', {
            Size = UDim2.new(0, 2, 1, -(type_.padY * 2 - 2)),
            Position = UDim2.new(0, 3, 0, type_.padY - 1),
            BackgroundColor3 = stripeColour,
            BorderSizePixel = 0,
            ZIndex = 403,
            Parent = card.frame,
        })
        Util.corner(2, stripe)

        local head = Util.new('Frame', {
            Size = UDim2.new(1, 0, 0, type_.title + 3),
            BackgroundTransparency = 1,
            LayoutOrder = 1,
            ZIndex = 402,
            Parent = content,
        })

        Primitives.label({
            Text = title,
            TextSize = type_.title,
            Font = Theme.font.medium,
            TextColor3 = Theme.color.text,
            Size = UDim2.new(1, -16, 1, 0),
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
                TextSize = type_.body,
                TextColor3 = Theme.color.textDim,
                -- Wrapped, and the label measures its own text. Nothing
                -- here reads the card's height, so the growth only ever
                -- travels one way: text sets the label, the label sets the
                -- rows, the rows set the card. trimBody holds the ceiling.
                TextWrapped = true,
                TextTruncate = Enum.TextTruncate.None,
                AutomaticSize = Enum.AutomaticSize.Y,
                Size = UDim2.new(1, 0, 0, 0),
                TextYAlignment = Enum.TextYAlignment.Top,
                LayoutOrder = 2,
                ZIndex = 402,
                Parent = content,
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
                Parent = content,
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
            local slide = self._side == 'left' and -width or width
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
        local from = self._side == 'left' and -width or width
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

        -- Hard cap on the stack. Startup messages plus a drop feed will
        -- otherwise walk up the whole right edge of the screen; the oldest
        -- goes as soon as one over the cap arrives.
        while #self._live > self._maxLive do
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
