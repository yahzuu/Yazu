-- ================================================================
--  Yazu UI | ui/Card.lua
--  A titled panel that holds widgets. Depends on Theme, Util, Primitives,
--  Glyph and the Widgets table.
--
--  Cards grow with their contents (AutomaticSize.Y) and collapse to their
--  header. Every widget constructor is exposed as an add* method so a
--  feature file never has to know which module a widget came from.
-- ================================================================

return function(Theme, Util, Primitives, Glyph, Widgets)
    local Card = {}
    Card.__index = Card

    local HEADER = 34

    --- @param parent Instance   the column frame
    --- @param options table
    ---        .title    string
    ---        .note     string|nil   right-aligned subtext in the header
    ---        .collapsed boolean
    ---        .gear     function|nil
    ---        .overlay  Frame        passed on to dropdowns
    function Card.new(parent, options)
        options = options or {}
        local self = setmetatable({}, Card)
        self._maid = Util.maid()
        self._overlay = options.overlay
        self._index = options.index   -- the window's search registry, when there is one
        self._collapsed = options.collapsed and true or false
        self._children = {}
        self._order = 0
        self.kind = 'card'

        self._panel = Primitives.panel({
            Size = UDim2.new(1, 0, 0, 0),
            AutomaticSize = Enum.AutomaticSize.Y,
            LayoutOrder = options.order or 0,
            Name = 'Card',
            ClipsDescendants = true,
            Parent = parent,
        })
        self.frame = self._panel.frame
        self._maid:give(self.frame)
        self._maid:give(Theme.onRepaint(function()
            self:_paint()
        end))

        -- Header
        self._header = Util.new('Frame', {
            Size = UDim2.new(1, 0, 0, HEADER),
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            ZIndex = 3,
            Name = 'Header',
            Parent = self.frame,
        })

        -- A tinted tile ahead of the title. Zero Hub puts one on every card
        -- and it does more than decorate: at a glance down a column the tiles
        -- are what tell one card from the next before you have read a word.
        -- options.tint picks the colour; the accent is the default.
        local TILE = 20
        local tint = options.tint or Theme.color.accent
        self._tile = Util.new('Frame', {
            Size = UDim2.fromOffset(TILE, TILE),
            Position = UDim2.new(0, Theme.pad.card, 0.5, 0),
            AnchorPoint = Vector2.new(0, 0.5),
            BackgroundColor3 = tint,
            BackgroundTransparency = 0.86,
            BorderSizePixel = 0,
            ZIndex = 4,
            Name = 'Tile',
            Parent = self._header,
        })
        Util.corner(6, self._tile)
        self._tileDot = Util.new('Frame', {
            Size = UDim2.fromOffset(6, 6),
            Position = UDim2.fromScale(0.5, 0.5),
            AnchorPoint = Vector2.new(0.5, 0.5),
            BackgroundColor3 = tint,
            BorderSizePixel = 0,
            ZIndex = 5,
            Parent = self._tile,
        })
        Util.corner(2, self._tileDot)
        self._tint = tint

        self._title = Primitives.label({
            Text = tostring(options.title or 'Card'),
            TextSize = Theme.text.heading,
            Font = Theme.font.medium,
            Position = UDim2.new(0, Theme.pad.card + TILE + 9, 0, 0),
            Size = UDim2.new(1, -(Theme.pad.card * 2 + TILE + 9 + 90), 1, 0),
            TextTruncate = Enum.TextTruncate.AtEnd,
            ZIndex = 4,
            Parent = self._header,
        })

        self._note = Primitives.label({
            Text = tostring(options.note or ''),
            TextSize = Theme.text.small,
            TextColor3 = Theme.color.textFaint,
            TextXAlignment = Enum.TextXAlignment.Right,
            Position = UDim2.new(1, -(Theme.pad.card + (options.gear and 22 or 0)), 0, 0),
            AnchorPoint = Vector2.new(1, 0),
            Size = UDim2.new(0, 120, 1, 0),
            TextTruncate = Enum.TextTruncate.AtEnd,
            ZIndex = 4,
            Parent = self._header,
        })

        if options.gear then
            self._gear = Glyph.gear(13, Theme.color.textGhost)
            self._gear.frame.Position = UDim2.new(1, -Theme.pad.card, 0.5, 0)
            self._gear.frame.AnchorPoint = Vector2.new(1, 0.5)
            self._gear.frame.ZIndex = 5
            self._gear.frame.Parent = self._header
            local gearHit = Util.new('TextButton', {
                Size = UDim2.fromOffset(22, 22),
                Position = UDim2.new(1, -(Theme.pad.card - 4), 0.5, 0),
                AnchorPoint = Vector2.new(1, 0.5),
                BackgroundTransparency = 1,
                Text = '',
                AutoButtonColor = false,
                ZIndex = 6,
                Parent = self._header,
            })
            self._maid:give(gearHit.Activated:Connect(function()
                Util.safeCall(options.gear, self)
            end))
        end

        -- The whole header is the collapse target, minus the gear's corner.
        self._headerHit = Util.new('TextButton', {
            Size = UDim2.new(1, options.gear and -28 or 0, 1, 0),
            BackgroundTransparency = 1,
            Text = '',
            AutoButtonColor = false,
            ZIndex = 4,
            Parent = self._header,
        })
        self._maid:give(self._headerHit.Activated:Connect(function()
            self:setCollapsed(not self._collapsed)
        end))

        -- Body
        self._body = Util.new('Frame', {
            Size = UDim2.new(1, 0, 0, 0),
            Position = UDim2.fromOffset(0, HEADER),
            AutomaticSize = Enum.AutomaticSize.Y,
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            ZIndex = 2,
            Name = 'Body',
            Parent = self.frame,
        })
        Util.padding(self._body, 1, Theme.pad.card, Theme.pad.card, Theme.pad.card)
        self._layout = Util.list(Theme.pad.gapRow, self._body)

        self:_paint()
        if self._collapsed then
            self:setCollapsed(true, true)
        end
        return self
    end

    function Card:_paint()
        self._panel.repaint()
        self._title.TextColor3 = Theme.color.text
        if self._tile then
            local tint = self._tint or Theme.color.accent
            self._tile.BackgroundColor3 = tint
            self._tileDot.BackgroundColor3 = tint
        end
        self._note.TextColor3 = Theme.color.textFaint
        if self._gear then
            self._gear.repaint(Theme.color.textGhost)
        end
    end

    function Card:_next()
        self._order = self._order + 1
        return self._order
    end

    -- ── contents ──────────────────────────────────────────────

    local function track(self, widget, options)
        self._children[#self._children + 1] = widget
        -- Hand the control to the window's search index. Every widget passes
        -- through here, so one line covers all of them and a new widget type
        -- is indexed the day it is added rather than the day someone
        -- remembers to add it.
        if self._index then
            self._index({
                widget = widget,
                card = self,
                text = (options and (options.text or options.Text)) or '',
                flag = options and options.flag or nil,
                tooltip = options and options.tooltip or nil,
            })
        end
        return widget
    end

    function Card:addToggle(options)
        options = Util.copy(options)
        options.order = self:_next()
        return track(self, Widgets.Toggle.new(self._body, options), options)
    end

    function Card:addSlider(options)
        options = Util.copy(options)
        options.order = self:_next()
        return track(self, Widgets.Slider.new(self._body, options), options)
    end

    function Card:addDropdown(options)
        options = Util.copy(options)
        options.order = self:_next()
        options.overlay = options.overlay or self._overlay
        return track(self, Widgets.Dropdown.new(self._body, options), options)
    end

    function Card:addInput(options)
        options = Util.copy(options)
        options.order = self:_next()
        return track(self, Widgets.Input.new(self._body, options), options)
    end

    function Card:addButton(options)
        options = Util.copy(options)
        options.order = self:_next()
        return track(self, Widgets.Button.new(self._body, options), options)
    end

    function Card:addKeyPicker(options)
        options = Util.copy(options)
        options.order = self:_next()
        return track(self, Widgets.KeyPicker.new(self._body, options), options)
    end

    function Card:addColorPicker(options)
        options = Util.copy(options)
        options.order = self:_next()
        options.overlay = options.overlay or self._overlay
        return track(self, Widgets.ColorPicker.new(self._body, options), options)
    end

    --- A block of prose. `wrap` defaults to true, because the long labels
    --- that overflowed in the old menu were all unwrapped ones.
    function Card:addLabel(text, options)
        options = Util.copy(options)
        local wrap = options.wrap
        if wrap == nil then
            wrap = true
        end
        local label = Primitives.label({
            Text = tostring(text or ''),
            TextSize = options.size or Theme.text.small,
            TextColor3 = options.colour or Theme.color.textFaint,
            TextWrapped = wrap,
            AutomaticSize = wrap and Enum.AutomaticSize.Y or Enum.AutomaticSize.None,
            Size = UDim2.new(1, 0, 0, wrap and 0 or Theme.size.rowHeight),
            TextYAlignment = Enum.TextYAlignment.Top,
            LayoutOrder = self:_next(),
            Parent = self._body,
        })
        local handle = {
            kind = 'label',
            frame = label,
            setText = function(_, next)
                label.Text = tostring(next)
            end,
            setColour = function(_, colour)
                label.TextColor3 = colour
            end,
            setVisible = function(_, visible)
                label.Visible = visible and true or false
            end,
            destroy = function()
                pcall(function()
                    label:Destroy()
                end)
            end,
        }
        return track(self, handle)
    end

    --- A monospaced block, for a remote call or a path the user may copy.
    function Card:addCode(text)
        local box = Primitives.sunken({
            Size = UDim2.new(1, 0, 0, 0),
            AutomaticSize = Enum.AutomaticSize.Y,
            LayoutOrder = self:_next(),
            Parent = self._body,
        })
        Util.padding(box.frame, 10, 12, 11, 12)
        local label = Primitives.label({
            Text = tostring(text or ''),
            TextSize = Theme.text.mono,
            Font = Theme.font.mono,
            TextColor3 = Theme.color.accentGlow,
            TextWrapped = true,
            AutomaticSize = Enum.AutomaticSize.Y,
            Size = UDim2.new(1, 0, 0, 0),
            TextYAlignment = Enum.TextYAlignment.Top,
            Parent = box.frame,
        })
        local handle = {
            kind = 'code',
            frame = box.frame,
            setText = function(_, next)
                label.Text = tostring(next)
            end,
            setVisible = function(_, visible)
                box.frame.Visible = visible and true or false
            end,
            destroy = function()
                pcall(function()
                    box.frame:Destroy()
                end)
            end,
        }
        return track(self, handle)
    end

    function Card:addDivider()
        local line = Util.new('Frame', {
            Size = UDim2.new(1, 0, 0, 1),
            BackgroundColor3 = Theme.color.stroke,
            BackgroundTransparency = 0,
            BorderSizePixel = 0,
            LayoutOrder = self:_next(),
            Parent = self._body,
        })
        local handle = {
            kind = 'divider',
            frame = line,
            setVisible = function(_, visible)
                line.Visible = visible and true or false
            end,
            destroy = function()
                pcall(function()
                    line:Destroy()
                end)
            end,
        }
        return track(self, handle)
    end

    --- A grid of key/value rows. Returns a handle with :set(key, value).
    function Card:addReadout(rows)
        local holder = Util.new('Frame', {
            Size = UDim2.new(1, 0, 0, 0),
            AutomaticSize = Enum.AutomaticSize.Y,
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            LayoutOrder = self:_next(),
            Parent = self._body,
        })
        Util.list(7, holder)

        local values = {}
        local function add(key, value)
            local row = Util.new('Frame', {
                Size = UDim2.new(1, 0, 0, Theme.size.rowHeight),
                BackgroundTransparency = 1,
                BorderSizePixel = 0,
                Parent = holder,
            })
            Primitives.label({
                Text = tostring(key),
                TextSize = Theme.text.label,
                TextColor3 = Theme.color.textDim,
                Size = UDim2.new(1, -110, 1, 0),
                TextTruncate = Enum.TextTruncate.AtEnd,
                Parent = row,
            })
            local readout = Primitives.label({
                Text = tostring(value),
                TextSize = Theme.text.label,
                Font = Theme.font.medium,
                TextXAlignment = Enum.TextXAlignment.Right,
                Position = UDim2.new(1, 0, 0, 0),
                AnchorPoint = Vector2.new(1, 0),
                Size = UDim2.new(0, 110, 1, 0),
                Parent = row,
            })
            values[tostring(key)] = readout
        end

        if type(rows) == 'table' then
            for index = 1, #rows do
                local row = rows[index]
                add(row[1] or row.key, row[2] or row.value)
            end
        end

        local handle = {
            kind = 'readout',
            frame = holder,
            set = function(_, key, value)
                local readout = values[tostring(key)]
                if readout then
                    readout.Text = tostring(value)
                    return true
                end
                add(key, value)
                return true
            end,
            setVisible = function(_, visible)
                holder.Visible = visible and true or false
            end,
            destroy = function()
                pcall(function()
                    holder:Destroy()
                end)
            end,
        }
        return track(self, handle)
    end

    --- A list of rows, each with the game's own icon for the thing it names,
    --- a label, a right-aligned detail and a click.
    --
    --  Built because rin asked for the drop scanner to show what an item
    --  actually is: "just put the asset or the icon, whatever, so I can
    --  understand like what item it is and I can TP to it". A row's icon is a
    --  content string the caller supplies -- this card does not look an item
    --  up, because the item tables live in the feature files and the library
    --  has never known a thing about Bloodlines.
    --
    --  A row with no icon still draws, with the first letter of its name in
    --  the icon's place. A blank square where a picture should be reads as a
    --  broken list; a letter reads as an item whose picture is not known.
    function Card:addIconList(options)
        options = options or {}
        local rowHeight = math.max(18, math.floor(tonumber(options.rowHeight) or 24))
        local iconPx = rowHeight - 6

        local holder = Util.new('Frame', {
            Size = UDim2.new(1, 0, 0, 0),
            AutomaticSize = Enum.AutomaticSize.Y,
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            LayoutOrder = self:_next(),
            Parent = self._body,
        })
        Util.list(3, holder)

        local empty = Primitives.label({
            Text = tostring(options.emptyText or 'Nothing yet.'),
            TextSize = Theme.text.label,
            TextColor3 = Theme.color.textDim,
            Size = UDim2.new(1, 0, 0, rowHeight),
            TextTruncate = Enum.TextTruncate.AtEnd,
            Parent = holder,
        })

        local drawn = {}

        local function clear()
            for _, row in ipairs(drawn) do
                pcall(function() row:Destroy() end)
            end
            drawn = {}
        end

        --- rows: { { icon = 'rbxassetid://..', text = 'Chakra Fruit',
        ---           detail = '412 studs', onClick = function() end }, ... }
        local function set(_, rows)
            clear()
            if type(rows) ~= 'table' or #rows == 0 then
                empty.Visible = true
                return
            end
            empty.Visible = false

            for index = 1, #rows do
                local row = rows[index]
                local surface = Primitives.sunken({
                    Size = UDim2.new(1, 0, 0, rowHeight),
                    Parent = holder,
                })
                surface.frame.LayoutOrder = index
                drawn[#drawn + 1] = surface.frame

                if type(row.icon) == 'string' and row.icon ~= '' then
                    Util.new('ImageLabel', {
                        Size = UDim2.fromOffset(iconPx, iconPx),
                        Position = UDim2.new(0, 3, 0.5, 0),
                        AnchorPoint = Vector2.new(0, 0.5),
                        BackgroundTransparency = 1,
                        BorderSizePixel = 0,
                        Image = row.icon,
                        ScaleType = Enum.ScaleType.Fit,
                        Parent = surface.frame,
                    })
                else
                    Primitives.label({
                        Text = string.upper(string.sub(tostring(row.text or '?'), 1, 1)),
                        TextSize = Theme.text.label,
                        TextColor3 = Theme.color.textDim,
                        Size = UDim2.fromOffset(iconPx, iconPx),
                        Position = UDim2.new(0, 3, 0.5, 0),
                        AnchorPoint = Vector2.new(0, 0.5),
                        TextXAlignment = Enum.TextXAlignment.Center,
                        Parent = surface.frame,
                    })
                end

                local detail = tostring(row.detail or '')
                Primitives.label({
                    Text = tostring(row.text or ''),
                    TextSize = Theme.text.label,
                    Size = UDim2.new(1, -(iconPx + 12 + (#detail > 0 and 96 or 0)), 1, 0),
                    Position = UDim2.new(0, iconPx + 9, 0, 0),
                    TextTruncate = Enum.TextTruncate.AtEnd,
                    Parent = surface.frame,
                })

                if #detail > 0 then
                    Primitives.label({
                        Text = detail,
                        TextSize = Theme.text.label,
                        TextColor3 = Theme.color.textDim,
                        TextXAlignment = Enum.TextXAlignment.Right,
                        Size = UDim2.new(0, 92, 1, 0),
                        Position = UDim2.new(1, -4, 0, 0),
                        AnchorPoint = Vector2.new(1, 0),
                        Parent = surface.frame,
                    })
                end

                if type(row.onClick) == 'function' then
                    local hit = Primitives.hit(surface.frame)
                    Util.hover(hit,
                        function() surface.setHover(true) end,
                        function() surface.setHover(false) end)
                    hit.MouseButton1Click:Connect(function()
                        Util.safeCall(row.onClick)
                    end)
                end
            end
        end

        local handle = {
            kind = 'iconlist',
            frame = holder,
            set = set,
            setRows = set,
            setVisible = function(_, visible)
                holder.Visible = visible and true or false
            end,
            destroy = function()
                clear()
                pcall(function() holder:Destroy() end)
            end,
        }
        return track(self, handle)
    end

    -- ── state ─────────────────────────────────────────────────

    function Card:setCollapsed(collapsed, instant)
        collapsed = collapsed and true or false
        self._collapsed = collapsed
        self._body.Visible = not collapsed
        if collapsed then
            self.frame.AutomaticSize = Enum.AutomaticSize.None
            if instant then
                self.frame.Size = UDim2.new(1, 0, 0, HEADER)
            else
                Util.tween(self.frame, Theme.motion.normal, {
                    Size = UDim2.new(1, 0, 0, HEADER),
                })
            end
        else
            self.frame.AutomaticSize = Enum.AutomaticSize.Y
        end
    end

    function Card:titleText()
        return self._title and self._title.Text or ''
    end

    function Card:isCollapsed()
        return self._collapsed
    end

    function Card:setTitle(title)
        self._title.Text = tostring(title)
    end

    function Card:setNote(note)
        self._note.Text = tostring(note or '')
    end

    function Card:setVisible(visible)
        self.frame.Visible = visible and true or false
    end

    function Card:isVisible()
        return self.frame.Visible == true
    end

    function Card:destroy()
        for index = #self._children, 1, -1 do
            local child = self._children[index]
            if child and type(child.destroy) == 'function' then
                pcall(child.destroy, child)
            end
        end
        self._children = {}
        self._maid:destroy()
    end

    return Card
end
