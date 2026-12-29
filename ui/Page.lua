-- ================================================================
--  Yazu UI | ui/Page.lua
--  One screen: a header, an optional strip of state tiles, then two
--  columns of cards. Depends on Theme, Util, Primitives, Glyph, Card.
--
--  The two-column grid is what the references use everywhere and it is the
--  right call: at 1100px a single column wastes half the window and three
--  columns make a card too narrow for a slider plus its readout.
-- ================================================================

return function(Theme, Util, Primitives, Glyph, Card)
    local Page = {}
    Page.__index = Page

    local STAT_GAP = 26

    function Page.new(parent, options)
        options = options or {}
        local self = setmetatable({}, Page)
        self._maid = Util.maid()
        self._overlay = options.overlay
        self._index = options.index   -- the window's search registry
        self._cards = {}
        self._tiles = {}
        self._stats = {}
        self._leftOrder = 0
        self._rightOrder = 0
        self.title = tostring(options.title or 'Page')
        self.section = tostring(options.section or '')
        self.kind = 'page'

        self.frame = Util.new('Frame', {
            Size = UDim2.fromScale(1, 1),
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            Visible = false,
            Name = 'Page_' .. self.title,
            Parent = parent,
        })
        self._maid:give(self.frame)

        -- ── header ────────────────────────────────────────────
        -- The page used to open with its own eyebrow and 22px title. The
        -- window's breadcrumb now says the same thing in the chrome strip that
        -- was already there, so this row collapses to nothing unless the page
        -- has stat tiles, and every page gets 62px of its height back.
        self._headerHeight = 0
        self._header = Util.new('Frame', {
            Size = UDim2.new(1, 0, 0, 0),
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            Parent = self.frame,
        })

        -- Kept, hidden, because Compat and the feature files call setTitle and
        -- setSection on a page and a nil here would be a crash rather than a
        -- no-op. They cost nothing while Visible is false.
        self._eyebrow = Primitives.label({
            Text = self.section,
            TextSize = Theme.text.small,
            TextColor3 = Theme.color.textDim,
            Size = UDim2.new(1, -340, 0, 15),
            Visible = false,
            Parent = self._header,
        })

        self._title = Primitives.label({
            Text = self.title,
            TextSize = Theme.text.heading,
            Font = Theme.font.medium,
            Size = UDim2.new(1, -340, 0, 17),
            TextTruncate = Enum.TextTruncate.AtEnd,
            Visible = false,
            Parent = self._header,
        })

        self._statHolder = Util.new('Frame', {
            Size = UDim2.new(0, 330, 1, 0),
            Position = UDim2.new(1, 0, 0, 0),
            AnchorPoint = Vector2.new(1, 0),
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            Parent = self._header,
        })
        Util.new('UIListLayout', {
            Padding = UDim.new(0, STAT_GAP),
            FillDirection = Enum.FillDirection.Horizontal,
            HorizontalAlignment = Enum.HorizontalAlignment.Right,
            VerticalAlignment = Enum.VerticalAlignment.Bottom,
            SortOrder = Enum.SortOrder.LayoutOrder,
            Parent = self._statHolder,
        })

        -- ── body ──────────────────────────────────────────────
        self._scroll = Primitives.scroller({
            Size = UDim2.new(1, 0, 1, 0),
            Position = UDim2.fromOffset(0, 0),
            gap = Theme.pad.gap,
            Parent = self.frame,
        })
        self._maid:give(Theme.onRepaint(function()
            self:_paint()
        end))

        -- Tile strip (built lazily: a page with no tiles gets no empty row)
        self._tileStrip = nil

        -- Two columns
        self._grid = Util.new('Frame', {
            Size = UDim2.new(1, 0, 0, 0),
            AutomaticSize = Enum.AutomaticSize.Y,
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            LayoutOrder = 2,
            Name = 'Grid',
            Parent = self._scroll.frame,
        })
        Util.new('UIListLayout', {
            Padding = UDim.new(0, Theme.pad.gap),
            FillDirection = Enum.FillDirection.Horizontal,
            SortOrder = Enum.SortOrder.LayoutOrder,
            Parent = self._grid,
        })

        local function column(order)
            local col = Util.new('Frame', {
                Size = UDim2.new(0.5, -Theme.pad.gap / 2, 0, 0),
                AutomaticSize = Enum.AutomaticSize.Y,
                BackgroundTransparency = 1,
                BorderSizePixel = 0,
                LayoutOrder = order,
                Name = 'Column' .. order,
                Parent = self._grid,
            })
            Util.list(Theme.pad.gap, col)
            return col
        end

        self._left = column(1)
        self._right = column(2)

        self:_paint()
        return self
    end

    function Page:_paint()
        self._title.TextColor3 = Theme.color.text
        self._eyebrow.TextColor3 = Theme.color.textDim
        self._scroll.repaint()
    end

    -- ── stats ─────────────────────────────────────────────────

    --- A big right-aligned figure in the header. Returns a handle with
    --- :set(value) so a loop can keep it current without rebuilding.
    --- Height the header needs right now, and the body's offset with it.
    function Page:_relayout()
        local height = #self._stats > 0 and 56 or 0
        self._headerHeight = height
        self._header.Size = UDim2.new(1, 0, 0, height)
        local gap = height > 0 and (height + 10) or 0
        self._scroll.frame.Size = UDim2.new(1, 0, 1, -gap)
        self._scroll.frame.Position = UDim2.fromOffset(0, gap)
    end

    function Page:addStat(options)
        options = options or {}
        local holder = Util.new('Frame', {
            Size = UDim2.new(0, 78, 0, 50),
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            LayoutOrder = #self._stats + 1,
            Parent = self._statHolder,
        })

        local value = Primitives.label({
            Text = tostring(options.value or '0'),
            TextSize = Theme.text.stat,
            Font = Theme.font.medium,
            TextColor3 = options.accent and Theme.color.accent or Theme.color.text,
            TextXAlignment = Enum.TextXAlignment.Right,
            Size = UDim2.new(1, 0, 0, 27),
            Parent = holder,
        })

        local unit
        if options.unit then
            unit = Primitives.label({
                Text = tostring(options.unit),
                TextSize = Theme.text.small,
                TextColor3 = Theme.color.textDim,
                TextXAlignment = Enum.TextXAlignment.Right,
                Position = UDim2.fromOffset(0, 27),
                Size = UDim2.new(1, 0, 0, 13),
                Parent = holder,
            })
        end

        local caption = Primitives.label({
            Text = tostring(options.label or ''),
            TextSize = Theme.text.tiny,
            TextColor3 = Theme.color.textFaint,
            TextXAlignment = Enum.TextXAlignment.Right,
            Position = UDim2.fromOffset(0, unit and 41 or 31),
            Size = UDim2.new(1, 0, 0, 12),
            Parent = holder,
        })

        local handle = {
            kind = 'stat',
            frame = holder,
            set = function(_, next)
                value.Text = tostring(next)
            end,
            setCaption = function(_, next)
                caption.Text = tostring(next)
            end,
            setAccent = function(_, on)
                value.TextColor3 = on and Theme.color.accent or Theme.color.text
            end,
            destroy = function()
                pcall(function()
                    holder:Destroy()
                end)
            end,
        }
        self._stats[#self._stats + 1] = handle
        self:_relayout()
        return handle
    end

    -- ── tiles ─────────────────────────────────────────────────

    function Page:_ensureStrip()
        if self._tileStrip then
            return self._tileStrip
        end
        local strip = Util.new('Frame', {
            Size = UDim2.new(1, 0, 0, Theme.size.tileHeight),
            AutomaticSize = Enum.AutomaticSize.Y,
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            LayoutOrder = 1,
            Name = 'Tiles',
            Parent = self._scroll.frame,
        })
        Util.new('UIListLayout', {
            Padding = UDim.new(0, 9),
            FillDirection = Enum.FillDirection.Horizontal,
            Wraps = true,
            SortOrder = Enum.SortOrder.LayoutOrder,
            Parent = strip,
        })
        self._tileStrip = strip
        return strip
    end

    --- A pill that shows and toggles one feature's state.
    -- @param options .text, .default, .callback(value, fromUser), .flag
    function Page:addTile(options)
        options = options or {}
        local strip = self:_ensureStrip()
        local state = options.default and true or false
        local changed = Util.signal()
        local maid = Util.maid()

        local pill = Util.new('Frame', {
            Size = UDim2.fromOffset(10, Theme.size.tileHeight),
            AutomaticSize = Enum.AutomaticSize.X,
            BackgroundColor3 = Theme.color.stroke,
            BackgroundTransparency = Theme.alpha.tileIdle,
            BorderSizePixel = 0,
            LayoutOrder = #self._tiles + 1,
            Name = 'Tile',
            Parent = strip,
        })
        maid:give(pill)
        Util.corner(Theme.radius.pill, pill)
        local border = Util.stroke(Theme.color.stroke, Theme.alpha.stroke, pill)
        Util.padding(pill, 0, 14, 0, 14)

        local row = Util.new('Frame', {
            Size = UDim2.fromOffset(10, Theme.size.tileHeight),
            AutomaticSize = Enum.AutomaticSize.X,
            BackgroundTransparency = 1,
            Parent = pill,
        })
        Util.new('UIListLayout', {
            Padding = UDim.new(0, 9),
            FillDirection = Enum.FillDirection.Horizontal,
            VerticalAlignment = Enum.VerticalAlignment.Center,
            SortOrder = Enum.SortOrder.LayoutOrder,
            Parent = row,
        })

        local dot = Glyph.dot(7, Theme.color.textGhost, true)
        dot.frame.LayoutOrder = 1
        dot.frame.Parent = row

        local label = Primitives.label({
            Text = tostring(options.text or 'Tile'),
            TextSize = Theme.text.label,
            AutomaticSize = Enum.AutomaticSize.X,
            Size = UDim2.fromOffset(0, Theme.size.tileHeight),
            LayoutOrder = 2,
            Parent = row,
        })

        local hit = Primitives.hit(pill, 12)

        local handle

        local function paint(instant)
            local duration = instant and 0 or Theme.motion.fast
            dot.repaint(state and Theme.color.accent or Theme.color.textGhost)
            dot.setGlow(state)
            label.TextColor3 = state and Theme.color.text or Theme.color.textDim
            label.Font = state and Theme.font.medium or Theme.font.regular
            border.Color = state and Theme.color.accent or Theme.color.stroke
            border.Transparency = state and 0 or Theme.alpha.stroke
            -- Selected fills with the sunken colour and takes an accent
            -- border; unselected paints nothing. Filling with the accent
            -- itself, which is what this did, made every selected chip a
            -- bright green lozenge.
            local target = state and 0 or Theme.alpha.tileIdle
            if duration <= 0 then
                pill.BackgroundTransparency = target
            else
                Util.tween(pill, duration, { BackgroundTransparency = target })
            end
            pill.BackgroundColor3 = Theme.color.sunken
        end

        maid:give(hit.MouseButton1Down:Connect(function()
            state = not state
            paint(false)
            Util.safeCall(options.callback, state, true)
            changed:fire(state, true)
        end))

        maid:give(Theme.onRepaint(function()
            paint(true)
        end))

        paint(true)

        handle = {
            kind = 'tile',
            flag = options.flag,
            frame = pill,
            getValue = function()
                return state
            end,
            setValue = function(_, value, silent)
                value = value and true or false
                if value == state then
                    return
                end
                state = value
                paint(false)
                if not silent then
                    Util.safeCall(options.callback, state, false)
                    changed:fire(state, false)
                end
            end,
            onChanged = function(_, fn)
                local disconnect = changed:connect(fn)
                Util.safeCall(fn, state, false)
                return disconnect
            end,
            setText = function(_, text)
                label.Text = tostring(text)
            end,
            setVisible = function(_, visible)
                pill.Visible = visible and true or false
            end,
            destroy = function()
                changed:destroy()
                maid:destroy()
            end,
        }
        self._tiles[#self._tiles + 1] = handle
        return handle
    end

    -- ── cards ─────────────────────────────────────────────────

    --- @param side 'left'|'right'
    function Page:cards()
        return self._cards
    end

    function Page:addCard(side, options)
        options = Util.copy(options)
        options.overlay = options.overlay or self._overlay
        options.index = options.index or self._index
        local column, order
        if side == 'right' then
            self._rightOrder = self._rightOrder + 1
            column, order = self._right, self._rightOrder
        else
            self._leftOrder = self._leftOrder + 1
            column, order = self._left, self._leftOrder
        end
        options.order = order
        local card = Card.new(column, options)
        self._cards[#self._cards + 1] = card
        return card
    end

    function Page:setTitle(title)
        self.title = tostring(title)
        self._title.Text = self.title
    end

    function Page:setSection(section)
        self.section = tostring(section)
        self._eyebrow.Text = self.section
    end

    function Page:setVisible(visible)
        self.frame.Visible = visible and true or false
    end

    function Page:destroy()
        for index = #self._cards, 1, -1 do
            pcall(function()
                self._cards[index]:destroy()
            end)
        end
        for index = #self._tiles, 1, -1 do
            pcall(function()
                self._tiles[index].destroy()
            end)
        end
        for index = #self._stats, 1, -1 do
            pcall(function()
                self._stats[index].destroy()
            end)
        end
        self._cards, self._tiles, self._stats = {}, {}, {}
        self._maid:destroy()
    end

    return Page
end
