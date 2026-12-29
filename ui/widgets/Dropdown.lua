-- ================================================================
--  Yazu UI | ui/widgets/Dropdown.lua
--  Depends on Theme, Util, Primitives, Glyph.
--
--  One widget covers all three shapes seen in the references:
--      single-select      one value, a tick on the chosen row
--      multi-select       comma-joined truncated value, a tick per row
--      searchable         a search row pinned above the list
--
--  options:
--      text        string|nil   label above the control
--      values      {string}     the list
--      default     string|{string}|nil
--      multi       boolean
--      searchable  boolean|nil  nil means auto: on once the list passes 12
--      empty       string       closed text when nothing is chosen, default '--'
--      allowNone   boolean      single-select may be cleared by re-clicking
--      overlay     Frame        where the open list is drawn; see note below
--      flag        string|nil
--      callback    function(value, fromUser)
--      disabled    boolean
--
--  The open list is drawn into `overlay`, a high-ZIndex frame at the window
--  root, not into the row. A popup parented inside a scrolling card is
--  clipped by it -- that is the single most common way a menu's dropdowns
--  end up half visible.
-- ================================================================

return function(Theme, Util, Primitives, Glyph)
    local Dropdown = {}
    Dropdown.__index = Dropdown

    local UserInputService = game:GetService('UserInputService')

    local ROW_HEIGHT = 28
    local SEARCH_HEIGHT = 32
    local AUTO_SEARCH_AT = 12

    function Dropdown.new(parent, options)
        options = options or {}
        local self = setmetatable({}, Dropdown)
        self._maid = Util.maid()
        self._popMaid = Util.maid()
        self._multi = options.multi and true or false
        self._empty = tostring(options.empty or '--')
        self._allowNone = options.allowNone and true or false
        self._disabled = options.disabled and true or false
        self._callback = options.callback
        self._changed = Util.signal()
        self._overlay = options.overlay
        self._open = false
        self._rows = {}
        self._filter = ''
        self.flag = options.flag
        self.kind = self._multi and 'dropdown-multi' or 'dropdown'

        self._values = Util.isStringList(options.values) and Util.copy(options.values) or {}
        if options.searchable == nil then
            self._searchable = #self._values >= AUTO_SEARCH_AT
        else
            self._searchable = options.searchable and true or false
        end

        -- Selection is a set for multi, a single string (or nil) for single.
        self._selected = {}
        if self._multi then
            -- Both shapes. A multi default is written as a list in some
            -- feature files and as a set in others, and until 2026-12-29 only
            -- the list was read: the loop ran to #default, which is 0 for a
            -- set, so a set default selected nothing at all. The symptom is a
            -- dropdown that looks configured and behaves as empty. It cost
            -- the staff watch both of its extra signals, reported as
            -- "staff friends: false, server followers: false" with both set
            -- on, and gpo.lua's skill picker has the same shape.
            if type(options.default) == 'table' then
                for index = 1, #options.default do
                    self._selected[tostring(options.default[index])] = true
                end
                for key, value in pairs(options.default) do
                    if type(key) == 'string' and value == true then
                        self._selected[key] = true
                    end
                end
            elseif type(options.default) == 'string' then
                self._selected[options.default] = true
            end
        else
            self._single = type(options.default) == 'string' and options.default or nil
        end

        local hasLabel = options.text ~= nil
        local height = hasLabel
            and (18 + Theme.pad.gapLabel + Theme.size.controlHeight)
            or Theme.size.controlHeight

        self.frame = Util.new('Frame', {
            Size = UDim2.new(1, 0, 0, height),
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            LayoutOrder = options.order or 0,
            Name = 'Dropdown',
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

        self._display = Primitives.label({
            Text = self._empty,
            TextSize = Theme.text.label,
            Position = UDim2.new(0, 13, 0, 0),
            Size = UDim2.new(1, -38, 1, 0),
            TextTruncate = Enum.TextTruncate.AtEnd,
            ZIndex = 4,
            Parent = self._surface.frame,
        })

        self._chevron = Glyph.chevron(10, Theme.color.textFaint)
        self._chevron.frame.Position = UDim2.new(1, -13, 0.5, 0)
        self._chevron.frame.AnchorPoint = Vector2.new(1, 0.5)
        self._chevron.frame.ZIndex = 4
        self._chevron.frame.Parent = self._surface.frame

        self._hit = Primitives.hit(self._surface.frame)

        self._maid:give(self._hit.MouseButton1Down:Connect(function()
            if self._disabled then
                return
            end
            self:toggleOpen()
        end))

        self._maid:give(Util.hover(self._hit, function()
            if not self._disabled and not self._open then
                self._surface.setHover(true)
            end
        end, function()
            if not self._open then
                self._surface.setHover(false)
            end
        end))

        self._maid:give(Theme.onRepaint(function()
            self:_paint()
        end))

        self:_paint()
        return self
    end

    -- ── display ───────────────────────────────────────────────

    function Dropdown:_selectedList()
        if not self._multi then
            return self._single and { self._single } or {}
        end
        local out = {}
        -- Walk `_values` rather than the set, so the closed text keeps the
        -- list's own order instead of a hash order that changes per session.
        for index = 1, #self._values do
            local value = self._values[index]
            if self._selected[value] then
                out[#out + 1] = value
            end
        end
        return out
    end

    function Dropdown:_paint()
        local chosen = self:_selectedList()
        local text
        if #chosen == 0 then
            text = self._empty
            self._display.TextColor3 = Theme.color.textGhost
        else
            text = Util.joinTruncated(chosen, 42)
            self._display.TextColor3 = self._disabled and Theme.color.textGhost or Theme.color.text
        end
        self._display.Text = text
        self._chevron.repaint(self._open and Theme.color.accent or Theme.color.textFaint)
        self._chevron.rotate(self._open and 180 or 0)
        self._surface.repaint()
        if self._open then
            self._surface.setActive(true)
        end
        if self._label then
            self._label.TextColor3 = self._disabled and Theme.color.textGhost or Theme.color.textDim
        end
    end

    -- ── the popup ─────────────────────────────────────────────

    function Dropdown:_visibleValues()
        if self._filter == '' then
            return self._values
        end
        local out = {}
        for index = 1, #self._values do
            if Util.matches(self._values[index], self._filter) then
                out[#out + 1] = self._values[index]
            end
        end
        return out
    end

    function Dropdown:_buildRows()
        if not self._list then
            return
        end
        for index = 1, #self._rows do
            pcall(function()
                self._rows[index]:Destroy()
            end)
        end
        self._rows = {}

        local visible = self:_visibleValues()

        if #visible == 0 then
            local none = Primitives.label({
                Text = self._filter == '' and 'Nothing to choose' or 'No match',
                TextSize = Theme.text.small,
                TextColor3 = Theme.color.textGhost,
                TextXAlignment = Enum.TextXAlignment.Center,
                Size = UDim2.new(1, 0, 0, ROW_HEIGHT),
                ZIndex = 302,
                Parent = self._list.frame,
            })
            self._rows[1] = none
            return
        end

        for index = 1, #visible do
            local value = visible[index]
            local isOn = self._multi and self._selected[value] or (self._single == value)

            local row = Util.new('Frame', {
                Size = UDim2.new(1, 0, 0, ROW_HEIGHT),
                BackgroundColor3 = Theme.color.strokeLit,
                BackgroundTransparency = 1,
                BorderSizePixel = 0,
                LayoutOrder = index,
                ZIndex = 302,
                Name = 'Row',
                Parent = self._list.frame,
            })
            Util.corner(7, row)

            Primitives.label({
                Text = value,
                TextSize = Theme.text.label,
                TextColor3 = isOn and Theme.color.text or Theme.color.textDim,
                Position = UDim2.new(0, 11, 0, 0),
                Size = UDim2.new(1, -36, 1, 0),
                TextTruncate = Enum.TextTruncate.AtEnd,
                ZIndex = 303,
                Parent = row,
            })

            if isOn then
                local tick = Glyph.check(10, Theme.color.accent)
                tick.frame.Position = UDim2.new(1, -11, 0.5, 0)
                tick.frame.AnchorPoint = Vector2.new(1, 0.5)
                tick.frame.ZIndex = 303
                tick.frame.Parent = row
            end

            local hit = Primitives.hit(row, 304)
            self._popMaid:give(hit.MouseButton1Down:Connect(function()
                self:_choose(value)
            end))
            self._popMaid:give(Util.hover(hit, function()
                Util.tween(row, Theme.motion.fast, { BackgroundTransparency = 0 })
            end, function()
                Util.tween(row, Theme.motion.fast, { BackgroundTransparency = 1 })
            end))

            self._rows[#self._rows + 1] = row
        end
    end

    function Dropdown:_popupHeight()
        local rows = #self:_visibleValues()
        if rows == 0 then
            rows = 1
        end
        local body = rows * ROW_HEIGHT + (rows - 1) * 2
        local chrome = 12 + (self._searchable and (SEARCH_HEIGHT + 8) or 0)
        return math.min(body + chrome, Theme.size.dropdownMax)
    end

    function Dropdown:_place()
        if not self._popup or not self._overlay then
            return
        end
        local anchor = self._surface.frame
        local origin = self._overlay.AbsolutePosition
        local at = anchor.AbsolutePosition
        local size = anchor.AbsoluteSize
        local height = self:_popupHeight()

        local x = at.X - origin.X
        local below = at.Y - origin.Y + size.Y + 6
        local above = at.Y - origin.Y - height - 6

        -- Flip upward when there is not room beneath inside the overlay.
        local roomBelow = (origin.Y + below + height) <= (origin.Y + self._overlay.AbsoluteSize.Y)
        local y = roomBelow and below or math.max(above, 4)

        self._popup.Size = UDim2.fromOffset(size.X, height)
        self._popup.Position = UDim2.fromOffset(x, y)
    end

    function Dropdown:open()
        if self._open or self._disabled then
            return
        end
        if not self._overlay then
            warn('[yazu-ui] dropdown has no overlay to draw into; it would be clipped')
            return
        end
        self._open = true
        self._filter = ''

        self._popup = Util.new('Frame', {
            Size = UDim2.fromOffset(10, 10),
            BackgroundColor3 = Theme.color.panelDeep,
            BackgroundTransparency = 0.02,
            BorderSizePixel = 0,
            ZIndex = 300,
            Name = 'DropdownPopup',
            ClipsDescendants = true,
            Parent = self._overlay,
        })
        self._popMaid:give(self._popup)
        Util.corner(Theme.radius.control, self._popup)
        Util.stroke(Theme.color.accent, 0.72, self._popup)
        Util.padding(self._popup, 6)

        local listTop = 0

        if self._searchable then
            local search = Primitives.sunken({
                Size = UDim2.new(1, 0, 0, SEARCH_HEIGHT),
                Parent = self._popup,
            })
            search.frame.ZIndex = 301
            local mark = Glyph.search(11, Theme.color.textGhost)
            mark.frame.Position = UDim2.new(0, 10, 0.5, 0)
            mark.frame.AnchorPoint = Vector2.new(0, 0.5)
            mark.frame.ZIndex = 302
            mark.frame.Parent = search.frame

            local box = Util.new('TextBox', {
                Size = UDim2.new(1, -36, 1, 0),
                Position = UDim2.new(0, 29, 0, 0),
                BackgroundTransparency = 1,
                Text = '',
                PlaceholderText = 'search...',
                PlaceholderColor3 = Theme.color.textGhost,
                TextColor3 = Theme.color.text,
                TextSize = Theme.text.label,
                Font = Theme.font.regular,
                TextXAlignment = Enum.TextXAlignment.Left,
                ClearTextOnFocus = false,
                ZIndex = 302,
                Parent = search.frame,
            })
            self._popMaid:give(box:GetPropertyChangedSignal('Text'):Connect(function()
                self._filter = box.Text
                self:_buildRows()
                self:_place()
            end))
            listTop = SEARCH_HEIGHT + 8
            task.defer(function()
                if self._open and box.Parent then
                    pcall(function()
                        box:CaptureFocus()
                    end)
                end
            end)
        end

        self._list = Primitives.scroller({
            Size = UDim2.new(1, 0, 1, -listTop),
            Position = UDim2.fromOffset(0, listTop),
            gap = 2,
            Parent = self._popup,
        })
        self._list.frame.ZIndex = 301

        self:_buildRows()
        self:_place()
        self:_paint()

        -- Close on a click anywhere that is not the popup or this control.
        self._popMaid:give(UserInputService.InputBegan:Connect(function(input, processed)
            if input.UserInputType ~= Enum.UserInputType.MouseButton1
                and input.UserInputType ~= Enum.UserInputType.Touch then
                return
            end
            task.defer(function()
                if not self._open or not self._popup then
                    return
                end
                local mouse = UserInputService:GetMouseLocation()
                local function inside(gui)
                    if not gui or not gui.Parent then
                        return false
                    end
                    local pos = gui.AbsolutePosition
                    local size = gui.AbsoluteSize
                    return mouse.X >= pos.X and mouse.X <= pos.X + size.X
                        and mouse.Y >= pos.Y and mouse.Y <= pos.Y + size.Y
                end
                if not inside(self._popup) and not inside(self._surface.frame) then
                    self:close()
                end
            end)
        end))

        -- Follow the control if the window is dragged while this is open.
        local RunService = game:GetService('RunService')
        self._popMaid:give(RunService.RenderStepped:Connect(function()
            if self._open then
                self:_place()
            end
        end))
    end

    function Dropdown:close()
        if not self._open then
            return
        end
        self._open = false
        self._popMaid:destroy()
        self._popMaid = Util.maid()
        self._popup = nil
        self._list = nil
        self._rows = {}
        self._surface.setActive(false)
        self._surface.setHover(false)
        self:_paint()
    end

    function Dropdown:toggleOpen()
        if self._open then
            self:close()
        else
            self:open()
        end
    end

    function Dropdown:_choose(value)
        if self._multi then
            self._selected[value] = not self._selected[value] or nil
            self:_buildRows()
            self:_paint()
            self:_report(true)
            return
        end
        if self._single == value and self._allowNone then
            self._single = nil
        else
            self._single = value
        end
        self:_paint()
        self:_report(true)
        self:close()
    end

    function Dropdown:_report(fromUser)
        local value
        if self._multi then
            value = self:_selectedList()
        else
            value = self._single
        end
        Util.safeCall(self._callback, value, fromUser and true or false)
        self._changed:fire(value, fromUser and true or false)
    end

    -- ── public ────────────────────────────────────────────────

    --- Current value: a string (or nil) for single, an array for multi.
    function Dropdown:getValue()
        if self._multi then
            return self:_selectedList()
        end
        return self._single
    end

    function Dropdown:setValue(value, silent)
        if self._multi then
            self._selected = {}
            -- Set shape too, for the same reason as the default above: a
            -- saved config written as { ['X'] = true } must load back as X.
            if type(value) == 'table' then
                for key, entry in pairs(value) do
                    if type(key) == 'string' and entry == true then
                        self._selected[key] = true
                    end
                end
                for index = 1, #value do
                    self._selected[tostring(value[index])] = true
                end
            elseif type(value) == 'string' and value ~= '' then
                -- A comma list, because these controls used to be text boxes
                -- and a config saved then holds "Manda, Cratos" as one string.
                -- Without this the whole entry is read as a single name that
                -- matches nothing.
                for token in string.gmatch(value, '[^,;\n]+') do
                    local name = string.match(token, '^%s*(.-)%s*$')
                    if name ~= '' then self._selected[name] = true end
                end
            end
        else
            self._single = type(value) == 'string' and value or nil
        end
        if self._open then
            self:_buildRows()
        end
        self:_paint()
        if not silent then
            self:_report(false)
        end
    end

    --- Replace the list. Any selection that is no longer in it is dropped,
    --- which is reported, because a feature holding a stale name is a bug
    --- that only shows up much later.
    function Dropdown:setValues(values, silent)
        if not Util.isStringList(values) then
            return false, 'setValues expects an array of strings'
        end
        self._values = Util.copy(values)

        local present = {}
        for index = 1, #self._values do
            present[self._values[index]] = true
        end

        local dropped = false
        if self._multi then
            for value in pairs(self._selected) do
                if not present[value] then
                    self._selected[value] = nil
                    dropped = true
                end
            end
        elseif self._single and not present[self._single] then
            self._single = nil
            dropped = true
        end

        if self._open then
            self:_buildRows()
            self:_place()
        end
        self:_paint()
        if dropped and not silent then
            self:_report(false)
        end
        return true
    end

    function Dropdown:getValues()
        return Util.copy(self._values)
    end

    function Dropdown:onChanged(fn)
        local disconnect = self._changed:connect(fn)
        Util.safeCall(fn, self:getValue(), false)
        return disconnect
    end

    function Dropdown:setText(text)
        if self._label then
            self._label.Text = tostring(text)
        end
    end

    function Dropdown:setDisabled(disabled)
        self._disabled = disabled and true or false
        if self._disabled then
            self:close()
        end
        self:_paint()
    end

    function Dropdown:setVisible(visible)
        self.frame.Visible = visible and true or false
        if not visible then
            self:close()
        end
    end

    function Dropdown:destroy()
        self:close()
        self._changed:destroy()
        self._popMaid:destroy()
        self._maid:destroy()
    end

    return Dropdown
end
