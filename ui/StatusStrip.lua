-- ================================================================
--  Yazu UI | ui/StatusStrip.lua
--  One row of live state, under the chrome strip and above every page.
--  Depends on Theme, Util, Primitives.
--
--  Zero Hub answers "what is the hub doing right now" at the top of the
--  window instead of inside whichever card happens to own the loop, so the
--  answer is the same on every page and you do not have to go back to the
--  farm page to find out whether the farm is running. This is that row.
--
--  The strip owns no state of its own. A segment is a label, a value and a
--  tone, and the value comes from a poll function the caller supplies. The
--  UI layer never reads the game: whoever registers the segment does, and a
--  poll that errors or returns nil hides that one segment and leaves the
--  rest of the row standing.
-- ================================================================

return function(Theme, Util, Primitives)
    local StatusStrip = {}
    StatusStrip.__index = StatusStrip

    local RunService = game:GetService('RunService')

    -- Height of the row itself, and the gap between it and the first card.
    local ROW_HEIGHT = 26
    local ROW_GAP = 6
    local PILL_GAP = 6
    local DOT = 5
    -- A farm line can be "Name (1200 / 4000 HP) [held: Isobu]". Past this it
    -- is truncated rather than allowed to push the fps readout off the row.
    local VALUE_MAX = 230

    --- Every tone the strip can paint, resolved at paint time so a theme
    --- change moves them with everything else.
    local function toneColour(tone)
        if tone == 'good' then return Theme.color.good end
        if tone == 'warn' then return Theme.color.warn end
        if tone == 'bad' then return Theme.color.bad end
        if tone == 'dim' then return Theme.color.textDim end
        return Theme.color.accent
    end

    --- Pixel height a page has to leave clear for the strip, gap included.
    function StatusStrip.reserved()
        return ROW_HEIGHT + ROW_GAP
    end

    --- @param parent GuiObject  the window frame; the strip is not a child of
    ---        the content frame, which is padded out of its way instead
    --- @param options table|nil
    ---        .interval number   seconds between polls (default 1)
    ---        .height number     row height override
    ---        .pad number        left and right inset (default Theme.pad.page)
    function StatusStrip.new(parent, options)
        options = options or {}
        local self = setmetatable({}, StatusStrip)
        self._maid = Util.maid()
        self._segments = {}
        self._byId = {}
        self._interval = tonumber(options.interval) or 1
        self._height = tonumber(options.height) or ROW_HEIGHT
        self._since = 0
        self._frames = 0
        self._fps = 0
        self._shown = 0
        self._page = ''
        self._section = ''
        self.kind = 'statusstrip'

        -- Fires with the number of visible segments whenever that number
        -- changes. The window listens, because a row with nothing in it
        -- should not cost every page 32px of height.
        self.changed = Util.signal()

        self.frame = Util.new('Frame', {
            Size = UDim2.new(1, 0, 0, self._height),
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            ClipsDescendants = true,
            ZIndex = 39,
            Name = 'StatusStrip',
            Parent = parent,
        })
        self._maid:give(self.frame)

        local pad = tonumber(options.pad) or Theme.pad.page

        self._left = Util.new('Frame', {
            Size = UDim2.new(1, -pad * 2, 1, 0),
            Position = UDim2.fromOffset(pad, 0),
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            ZIndex = 39,
            Name = 'Left',
            Parent = self.frame,
        })
        self._leftList = Util.list(PILL_GAP, self._left, true)
        self._leftList.VerticalAlignment = Enum.VerticalAlignment.Center

        -- The right-hand group is anchored to the right edge and lays out
        -- backwards from it, so fps and ping keep their corner however many
        -- state segments the left side has grown.
        self._right = Util.new('Frame', {
            Size = UDim2.new(0, 0, 1, 0),
            Position = UDim2.new(1, -pad, 0, 0),
            AnchorPoint = Vector2.new(1, 0),
            AutomaticSize = Enum.AutomaticSize.X,
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            ZIndex = 39,
            Name = 'Right',
            Parent = self.frame,
        })
        self._rightList = Util.list(PILL_GAP, self._right, true)
        self._rightList.VerticalAlignment = Enum.VerticalAlignment.Center
        self._rightList.HorizontalAlignment = Enum.HorizontalAlignment.Right

        -- The row rides RenderStepped rather than Heartbeat because the frame
        -- counter needs the render tick to mean anything, and one connection
        -- is cheaper than two. The poll itself runs once a second.
        self._maid:give(RunService.RenderStepped:Connect(function(delta)
            self._frames = self._frames + 1
            self._since = self._since + (tonumber(delta) or 0)
            if self._since >= self._interval then
                self._fps = math.floor(self._frames / self._since + 0.5)
                self._frames = 0
                self._since = 0
                self:refresh()
            end
        end))

        return self
    end

    --- Frames per second, measured on the strip's own tick. Zero until the
    --- first interval has passed.
    function StatusStrip:fps()
        return self._fps
    end

    --- Build one pill. Kept private: callers get the handle from :segment.
    function StatusStrip:_build(entry)
        local holder = Primitives.sunken({
            Size = UDim2.new(0, 0, 0, self._height - 4),
            AutomaticSize = Enum.AutomaticSize.X,
            LayoutOrder = entry.order,
            Name = 'Status_' .. entry.id,
            radius = Theme.radius.control,
            Parent = entry.align == 'right' and self._right or self._left,
        })
        holder.frame.ZIndex = 40
        holder.frame.Visible = false
        Util.padding(holder.frame, 0, 9, 0, 9)

        local row = Util.new('Frame', {
            Size = UDim2.new(0, 0, 1, 0),
            AutomaticSize = Enum.AutomaticSize.X,
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            ZIndex = 40,
            Name = 'Row',
            Parent = holder.frame,
        })
        local rowList = Util.list(6, row, true)
        rowList.VerticalAlignment = Enum.VerticalAlignment.Center

        local dot = Util.new('Frame', {
            Size = UDim2.fromOffset(DOT, DOT),
            BackgroundColor3 = toneColour(entry.tone),
            BorderSizePixel = 0,
            LayoutOrder = 1,
            ZIndex = 41,
            Name = 'Dot',
            Parent = row,
        })
        Util.corner(Theme.radius.pill, dot)

        local label = Primitives.label({
            Text = entry.label,
            TextSize = Theme.text.tiny,
            TextColor3 = Theme.color.textGhost,
            Font = Theme.font.medium,
            AutomaticSize = Enum.AutomaticSize.X,
            Size = UDim2.new(0, 0, 1, 0),
            TextXAlignment = Enum.TextXAlignment.Left,
            LayoutOrder = 2,
            ZIndex = 41,
            Name = 'Label',
            Parent = row,
        })

        local value = Primitives.label({
            Text = '',
            TextSize = Theme.text.small,
            TextColor3 = Theme.color.text,
            Font = Theme.font.regular,
            AutomaticSize = Enum.AutomaticSize.X,
            Size = UDim2.new(0, 0, 1, 0),
            TextXAlignment = Enum.TextXAlignment.Left,
            TextTruncate = Enum.TextTruncate.AtEnd,
            LayoutOrder = 3,
            ZIndex = 41,
            Name = 'Value',
            Parent = row,
        })

        entry.holder = holder
        entry.dot = dot
        entry.labelGui = label
        entry.valueGui = value
    end

    --- True when this segment belongs on the page that is open now. A segment
    --- with no page or section filter belongs on all of them.
    function StatusStrip:_onPage(entry)
        if entry.pages then
            return entry.pages[self._page] == true
        end
        if entry.sections then
            return entry.sections[self._section] == true
        end
        return true
    end

    local function nameSet(list)
        if type(list) ~= 'table' then return nil end
        local set = {}
        for index = 1, #list do
            set[tostring(list[index])] = true
        end
        if next(set) == nil then return nil end
        return set
    end

    --- Register a segment.
    --- @param id string  unique; registering the same id twice replaces it
    --- @param options table
    ---        .label string     the dim word in front of the value
    ---        .order number     sort order inside its group (default 50)
    ---        .tone string      accent|good|warn|bad|dim, the dot's colour
    ---        .align string     'right' to sit in the fps corner
    ---        .text string      a fixed value, when there is nothing to poll
    ---        .poll function    returns value[, tone]; nil hides the segment
    ---        .pages table      page titles this segment appears on
    ---        .sections table   rail sections this segment appears on
    --- @return table handle  :set, :setLabel, :setTone, :setVisible, :remove
    function StatusStrip:segment(id, options)
        options = options or {}
        id = tostring(id or ('segment' .. (#self._segments + 1)))
        if self._byId[id] then
            self:remove(id)
        end

        local entry = {
            id = id,
            label = tostring(options.label or ''),
            order = tonumber(options.order) or 50,
            tone = options.tone or 'accent',
            align = options.align == 'right' and 'right' or 'left',
            poll = type(options.poll) == 'function' and options.poll or nil,
            pages = nameSet(options.pages),
            sections = nameSet(options.sections),
            text = options.text ~= nil and tostring(options.text) or nil,
            wanted = true,
        }
        self:_build(entry)

        self._segments[#self._segments + 1] = entry
        self._byId[id] = entry

        local handle
        handle = {
            kind = 'status',
            id = id,
            frame = entry.holder.frame,
            set = function(_, text, tone)
                entry.text = text ~= nil and tostring(text) or nil
                if tone ~= nil then entry.tone = tone end
                self:_apply(entry)
                self:_tally()
                return handle
            end,
            setLabel = function(_, text)
                entry.label = tostring(text or '')
                entry.labelGui.Text = entry.label
                return handle
            end,
            setTone = function(_, tone)
                entry.tone = tone or 'accent'
                entry.dot.BackgroundColor3 = toneColour(entry.tone)
                return handle
            end,
            setVisible = function(_, on)
                entry.wanted = on and true or false
                self:_apply(entry)
                self:_tally()
                return handle
            end,
            remove = function()
                self:remove(id)
            end,
        }
        entry.handle = handle

        self:_apply(entry)
        self:_tally()
        return handle
    end

    --- Drop a segment and its pill.
    function StatusStrip:remove(id)
        local entry = self._byId[tostring(id)]
        if not entry then return false end
        self._byId[tostring(id)] = nil
        for index = #self._segments, 1, -1 do
            if self._segments[index] == entry then
                table.remove(self._segments, index)
            end
        end
        if entry.holder and entry.holder.frame then
            entry.holder.frame:Destroy()
        end
        self:_tally()
        return true
    end

    --- Read one segment's current value. Returns nil when it is hidden.
    function StatusStrip:value(id)
        local entry = self._byId[tostring(id)]
        if not entry or not entry.holder.frame.Visible then return nil end
        return entry.valueGui.Text
    end

    --- Number of segments on screen right now.
    function StatusStrip:shown()
        return self._shown
    end

    --- Push a segment's own state onto its pill.
    function StatusStrip:_apply(entry)
        local text = entry.text
        local visible = entry.wanted and text ~= nil and text ~= '' and self:_onPage(entry)
        entry.holder.frame.Visible = visible and true or false
        if not visible then
            return
        end
        entry.valueGui.Text = text
        -- AutomaticSize grows the label to whatever the text needs, so the cap
        -- has to be put back as a maximum width or one long farm line pushes
        -- the rest of the row out of the clipped frame.
        if entry.valueGui.TextBounds and entry.valueGui.TextBounds.X > VALUE_MAX then
            entry.valueGui.AutomaticSize = Enum.AutomaticSize.None
            entry.valueGui.Size = UDim2.new(0, VALUE_MAX, 1, 0)
        else
            entry.valueGui.AutomaticSize = Enum.AutomaticSize.X
        end
        entry.dot.BackgroundColor3 = toneColour(entry.tone)
    end

    --- Recount what is on screen and tell the window if the count moved.
    function StatusStrip:_tally()
        local count = 0
        for index = 1, #self._segments do
            if self._segments[index].holder.frame.Visible then
                count = count + 1
            end
        end
        if count ~= self._shown then
            self._shown = count
            self.changed:fire(count)
        end
        return count
    end

    --- Poll every segment that has a poll function and repaint the row. Safe
    --- to call by hand; the tick calls it once a second.
    function StatusStrip:refresh()
        for index = 1, #self._segments do
            local entry = self._segments[index]
            if entry.poll then
                -- A feature getter that throws is a hidden segment, not a
                -- dead strip and not a dead render loop.
                local ok, text, tone = pcall(entry.poll)
                if ok then
                    entry.text = text ~= nil and tostring(text) or nil
                    if tone ~= nil then entry.tone = tone end
                else
                    entry.text = nil
                end
            end
            self:_apply(entry)
        end
        return self:_tally()
    end

    --- Told by the window which page is open, so page-scoped segments can
    --- come and go with it.
    function StatusStrip:setPage(title, section)
        self._page = tostring(title or '')
        self._section = tostring(section or '')
        for index = 1, #self._segments do
            self:_apply(self._segments[index])
        end
        return self:_tally()
    end

    function StatusStrip:setVisible(on)
        self.frame.Visible = on and true or false
        return self.frame.Visible
    end

    function StatusStrip:isVisible()
        return self.frame.Visible == true
    end

    --- Row height in pixels, gap excluded.
    function StatusStrip:height()
        return self._height
    end

    function StatusStrip:_paint()
        for index = 1, #self._segments do
            local entry = self._segments[index]
            entry.holder.repaint()
            entry.labelGui.TextColor3 = Theme.color.textGhost
            entry.valueGui.TextColor3 = Theme.color.text
            entry.dot.BackgroundColor3 = toneColour(entry.tone)
        end
    end

    function StatusStrip:destroy()
        self._segments = {}
        self._byId = {}
        self.changed:destroy()
        self._maid:destroy()
    end

    return StatusStrip
end
