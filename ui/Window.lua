-- ================================================================
--  Yazu UI | ui/Window.lua
--  The shell: rail, navigation, page host, overlay, toasts, hotkey.
--  Depends on Theme, Util, Primitives, Glyph, Page, Notify.
--
--  Three ScreenGuis are created, deliberately:
--    * the window's own, which hides with the menu
--    * a toast layer, which does not -- a webhook failure or a ban warning
--      is worth seeing while the menu is closed, which is most of the time
--    * the watermark, which does not either. With the window hidden there
--      was previously nothing left on screen saying the hub was loaded or
--      which key brings it back. Clicking the watermark reopens the menu.
-- ================================================================

return function(Theme, Util, Primitives, Glyph, Page, Notify)
    local Window = {}
    Window.__index = Window

    local UserInputService = game:GetService('UserInputService')
    local RunService = game:GetService('RunService')

    local function screenGui(name)
        local parent, how = Util.guiParent()
        local gui = Util.new('ScreenGui', {
            Name = name,
            ResetOnSpawn = false,
            IgnoreGuiInset = true,
            ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
            DisplayOrder = 9999,
        })
        Util.protect(gui)
        if parent then
            gui.Parent = parent
        end
        return gui, how
    end

    --- @param options
    ---        .title     string
    ---        .subtitle  string
    ---        .width     number
    ---        .height    number
    ---        .hotkey    Enum.KeyCode   default Insert
    ---        .accent    Color3|nil
    ---        .blur      boolean        scene blur while open, default false
    ---        .visible   boolean        start shown, default true
    function Window.new(options)
        options = options or {}
        local self = setmetatable({}, Window)
        self._maid = Util.maid()
        self._sections = {}
        self._pages = {}
        self._navButtons = {}
        self._active = nil
        self._visible = options.visible ~= false
        self._hotkey = options.hotkey or Enum.KeyCode.Insert
        self.kind = 'window'

        if options.accent then
            Theme.setAccent(options.accent)
        end

        local width = options.width or Theme.size.defaultWidth
        local height = options.height or Theme.size.defaultHeight

        self._gui, self.guiParentKind = screenGui('YazuHub')
        self._maid:give(self._gui)

        self._toastGui = screenGui('YazuToasts')
        self._maid:give(self._toastGui)

        -- ── root ──────────────────────────────────────────────
        self.frame = Util.new('Frame', {
            Size = UDim2.fromOffset(width, height),
            Position = UDim2.new(0.5, -width / 2, 0.5, -height / 2),
            BackgroundColor3 = Theme.color.ground,
            BackgroundTransparency = 0.04,
            BorderSizePixel = 0,
            ClipsDescendants = true,
            Visible = self._visible,
            Name = 'Window',
            Parent = self._gui,
        })
        Util.corner(Theme.radius.window, self.frame)
        self._border = Util.stroke(Theme.color.stroke, 0.86, self.frame)

        self._lights = Primitives.lights(self.frame)

        -- ── rail ──────────────────────────────────────────────
        self._rail = Util.new('Frame', {
            Size = UDim2.new(0, Theme.size.railWidth, 1, 0),
            BackgroundColor3 = Theme.color.rail,
            BackgroundTransparency = Theme.alpha.rail,
            BorderSizePixel = 0,
            ZIndex = 2,
            Name = 'Rail',
            Parent = self.frame,
        })
        self._railEdge = Util.new('Frame', {
            Size = UDim2.new(0, 1, 1, 0),
            Position = UDim2.new(1, -1, 0, 0),
            BackgroundColor3 = Theme.color.stroke,
            BackgroundTransparency = 0.93,
            BorderSizePixel = 0,
            ZIndex = 3,
            Parent = self._rail,
        })

        -- brand block, doubles as the drag handle
        self._brand = Util.new('Frame', {
            Size = UDim2.new(1, 0, 0, 76),
            BackgroundTransparency = 1,
            ZIndex = 3,
            Name = 'Brand',
            Parent = self._rail,
        })

        local mark = Util.new('Frame', {
            Size = UDim2.fromOffset(34, 34),
            Position = UDim2.fromOffset(Theme.pad.rail + 8, 21),
            BackgroundColor3 = Theme.color.accent,
            BorderSizePixel = 0,
            ZIndex = 4,
            Parent = self._brand,
        })
        Util.corner(12, mark)
        self._markGradient = Util.gradient(Theme.color.accentGlow, Theme.color.accentDeep, mark, 145)
        self._mark = mark

        self._markLetter = Primitives.label({
            Text = 'Y',
            TextSize = 15,
            Font = Theme.font.bold,
            TextColor3 = Theme.color.ground,
            TextXAlignment = Enum.TextXAlignment.Center,
            Size = UDim2.fromScale(1, 1),
            ZIndex = 5,
            Parent = mark,
        })

        self._brandTitle = Primitives.label({
            Text = tostring(options.title or 'Yazu'),
            TextSize = 14,
            Font = Theme.font.medium,
            Position = UDim2.fromOffset(Theme.pad.rail + 53, 22),
            Size = UDim2.new(1, -(Theme.pad.rail + 60), 0, 17),
            TextTruncate = Enum.TextTruncate.AtEnd,
            ZIndex = 4,
            Parent = self._brand,
        })

        self._brandSub = Primitives.label({
            Text = tostring(options.subtitle or ''),
            TextSize = Theme.text.small,
            TextColor3 = Theme.color.textFaint,
            Position = UDim2.fromOffset(Theme.pad.rail + 53, 38),
            Size = UDim2.new(1, -(Theme.pad.rail + 60), 0, 14),
            TextTruncate = Enum.TextTruncate.AtEnd,
            ZIndex = 4,
            Parent = self._brand,
        })

        self._maid:give(Util.draggable(self._brand, self.frame))

        -- nav list
        self._nav = Primitives.scroller({
            Size = UDim2.new(1, 0, 1, -76 - 54),
            Position = UDim2.fromOffset(0, 76),
            gap = 2,
            Parent = self._rail,
        })
        self._nav.frame.ZIndex = 3
        Util.padding(self._nav.frame, 0, Theme.pad.rail - 4, 10, Theme.pad.rail - 4)

        -- footer
        self._footer = Util.new('Frame', {
            Size = UDim2.new(1, 0, 0, 54),
            Position = UDim2.new(0, 0, 1, -54),
            BackgroundTransparency = 1,
            ZIndex = 3,
            Parent = self._rail,
        })
        Util.new('Frame', {
            Size = UDim2.new(1, -(Theme.pad.rail * 2), 0, 1),
            Position = UDim2.fromOffset(Theme.pad.rail, 0),
            BackgroundColor3 = Theme.color.stroke,
            BackgroundTransparency = 0.93,
            BorderSizePixel = 0,
            ZIndex = 3,
            Parent = self._footer,
        })
        self._footerText = Primitives.label({
            Text = tostring(options.footer or ''),
            TextSize = Theme.text.tiny,
            TextColor3 = Theme.color.textFaint,
            Position = UDim2.fromOffset(Theme.pad.rail + 8, 18),
            Size = UDim2.new(1, -(Theme.pad.rail * 2 + 8), 0, 16),
            TextTruncate = Enum.TextTruncate.AtEnd,
            ZIndex = 4,
            Parent = self._footer,
        })

        -- ── content ───────────────────────────────────────────
        self._content = Util.new('Frame', {
            Size = UDim2.new(1, -Theme.size.railWidth, 1, 0),
            Position = UDim2.fromOffset(Theme.size.railWidth, 0),
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            ClipsDescendants = true,
            ZIndex = 2,
            Name = 'Content',
            Parent = self.frame,
        })
        Util.padding(self._content, 24, Theme.pad.page, 22, Theme.pad.page)

        -- ── chrome ────────────────────────────────────────────
        -- A close button and a line saying which key hides the menu. The
        -- window had neither. A hub you cannot close, with no sign of the key
        -- that brings it back, is a hub nobody can use.
        self._chrome = Util.new('Frame', {
            Size = UDim2.new(1, -Theme.size.railWidth, 0, 34),
            Position = UDim2.fromOffset(Theme.size.railWidth, 0),
            BackgroundTransparency = 1,
            ZIndex = 40,
            Name = 'Chrome',
            Parent = self.frame,
        })

        self._hint = Primitives.label({
            Text = '',
            TextSize = Theme.text.small,
            TextColor3 = Theme.color.textGhost,
            TextXAlignment = Enum.TextXAlignment.Right,
            Position = UDim2.new(1, -72, 0, 10),
            Size = UDim2.fromOffset(200, 15),
            AnchorPoint = Vector2.new(1, 0),
            ZIndex = 41,
            Parent = self._chrome,
        })

        local function chromeButton(offsetFromRight, glyph, onClick)
            local button = Util.new('TextButton', {
                Size = UDim2.fromOffset(26, 26),
                Position = UDim2.new(1, -offsetFromRight, 0, 5),
                BackgroundColor3 = Theme.color.stroke,
                BackgroundTransparency = 1,
                AutoButtonColor = false,
                Text = '',
                ZIndex = 41,
                Parent = self._chrome,
            })
            Util.corner(8, button)
            local icon = Primitives.label({
                Text = glyph,
                TextSize = 15,
                Font = Theme.font.bold,
                TextColor3 = Theme.color.textDim,
                TextXAlignment = Enum.TextXAlignment.Center,
                Size = UDim2.fromScale(1, 1),
                ZIndex = 42,
                Parent = button,
            })
            button.MouseEnter:Connect(function()
                Util.tween(button, Theme.motion.fast, { BackgroundTransparency = 0.86 })
                icon.TextColor3 = Theme.color.text
            end)
            button.MouseLeave:Connect(function()
                Util.tween(button, Theme.motion.fast, { BackgroundTransparency = 1 })
                icon.TextColor3 = Theme.color.textDim
            end)
            button.Activated:Connect(onClick)
            return button, icon
        end

        self._closeButton = chromeButton(32, 'X', function()
            self:setVisible(false)
        end)

        -- ── overlay ───────────────────────────────────────────
        -- Dropdown popups and the tooltip live here, above every page.
        self._overlay = Util.new('Frame', {
            Size = UDim2.new(1, -Theme.size.railWidth, 1, 0),
            Position = UDim2.fromOffset(Theme.size.railWidth, 0),
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            ZIndex = 250,
            Name = 'Overlay',
            Parent = self.frame,
        })

        self.tooltip = Primitives.tooltipHost(self._overlay)

        -- ── watermark ─────────────────────────────────────────
        -- Its own ScreenGui, so it stays on screen when the menu is hidden.
        -- This is the piece that was missing: with the window gone there was
        -- nothing left telling you the hub was loaded or which key brings it
        -- back. Clicking it reopens the menu, so the key is not the only way.
        do
            local gui = screenGui('YazuMark')
            self._markGui = gui
            self._maid:give(gui)

            local panel = Util.new('TextButton', {
                Size = UDim2.fromOffset(238, 30),
                Position = UDim2.fromOffset(18, 18),
                BackgroundColor3 = Theme.color.panelDeep,
                BackgroundTransparency = 0.08,
                BorderSizePixel = 0,
                AutoButtonColor = false,
                Text = '',
                ZIndex = 5,
                Parent = gui,
            })
            Util.corner(10, panel)
            Util.stroke(Theme.color.stroke, 0.88, panel)

            local dot = Util.new('Frame', {
                Size = UDim2.fromOffset(6, 6),
                Position = UDim2.fromOffset(11, 12),
                BackgroundColor3 = Theme.color.accent,
                BorderSizePixel = 0,
                ZIndex = 6,
                Parent = panel,
            })
            Util.corner(999, dot)

            local label = Primitives.label({
                Text = 'Yazu',
                TextSize = Theme.text.small,
                TextColor3 = Theme.color.textDim,
                Position = UDim2.fromOffset(25, 0),
                Size = UDim2.new(1, -33, 1, 0),
                TextTruncate = Enum.TextTruncate.AtEnd,
                ZIndex = 6,
                Parent = panel,
            })

            Util.draggable(panel, panel)
            panel.Activated:Connect(function()
                self:toggle()
            end)

            local state = {
                title = tostring(options.title or 'Yazu'),
                key = 'End',
                frames = 0,
                clock = os.clock(),
                fps = 0,
            }

            local function redraw()
                local parts = { state.title }
                if state.fps > 0 then parts[#parts + 1] = state.fps .. ' fps' end
                local ping = self:_ping()
                if ping then parts[#parts + 1] = ping .. ' ms' end
                parts[#parts + 1] = state.key .. ' to ' .. (self._visible and 'hide' or 'show')
                label.Text = table.concat(parts, '   ')
                dot.BackgroundColor3 = Theme.color.accent
            end

            self._maid:give(RunService.RenderStepped:Connect(function()
                state.frames = state.frames + 1
                local now = os.clock()
                if now - state.clock >= 1 then
                    state.fps = math.floor(state.frames / (now - state.clock) + 0.5)
                    state.frames, state.clock = 0, now
                    redraw()
                end
            end))

            self._watermark = {
                gui = gui,
                panel = panel,
                setKey = function(name)
                    state.key = tostring(name or 'End')
                    redraw()
                end,
                setText = function(text)
                    state.title = tostring(text or 'Yazu')
                    redraw()
                end,
                setVisible = function(on)
                    gui.Enabled = on and true or false
                end,
                redraw = redraw,
            }
            redraw()
        end

        -- ── toasts ────────────────────────────────────────────
        self.notifications = Notify.new(self._toastGui, options.notifySide)
        self._maid:give(self.notifications)

        -- ── blur ──────────────────────────────────────────────
        self._blur = Primitives.backdropBlur(options.blurSize or 14)
        self._blurWanted = options.blur and true or false
        self._maid:give(self._blur)
        if self._blurWanted and self._visible then
            self._blur.setEnabled(true)
        end

        -- ── hotkey ────────────────────────────────────────────
        -- `processed` is true for every keystroke while any text box has focus,
        -- the game's chat included. Honouring it blindly meant the toggle key
        -- silently did nothing once you had clicked into a box, which is the
        -- one thing that makes a menu feel broken. Ask what is focused instead.
        self._maid:give(UserInputService.InputBegan:Connect(function(input)
            if input.UserInputType ~= Enum.UserInputType.Keyboard then
                return
            end
            if UserInputService:GetFocusedTextBox() then
                return
            end
            if input.KeyCode == self._hotkey then
                self:toggle()
            end
        end))

        self._maid:give(Theme.onRepaint(function()
            self:_paint()
        end))

        self:_refreshHint()
        self:_paint()
        return self
    end

    function Window:_paint()
        self.frame.BackgroundColor3 = Theme.color.ground
        self._border.Color = Theme.color.stroke
        self._rail.BackgroundColor3 = Theme.color.rail
        self._railEdge.BackgroundColor3 = Theme.color.stroke
        self._mark.BackgroundColor3 = Theme.color.accent
        self._markGradient.Color = ColorSequence.new(Theme.color.accentGlow, Theme.color.accentDeep)
        self._markLetter.TextColor3 = Theme.color.ground
        self._brandTitle.TextColor3 = Theme.color.text
        self._brandSub.TextColor3 = Theme.color.textFaint
        self._footerText.TextColor3 = Theme.color.textFaint
        self._lights.repaint()
        self._nav.repaint()
        self.tooltip.repaint()
        for index = 1, #self._navButtons do
            self._navButtons[index].paint()
        end
    end

    -- ── navigation ────────────────────────────────────────────

    --- A named group in the rail. Pages are added to a section, never to the
    --- window directly, so the rail always has its headings.
    function Window:addSection(name)
        local section = {
            name = tostring(name),
            pages = {},
        }

        section.header = Primitives.label({
            Text = string.upper(section.name),
            TextSize = Theme.text.tiny,
            Font = Theme.font.medium,
            TextColor3 = Theme.color.textGhost,
            Size = UDim2.new(1, 0, 0, 28),
            TextYAlignment = Enum.TextYAlignment.Bottom,
            LayoutOrder = #self._sections * 100 + 1,
            ZIndex = 4,
            Parent = self._nav.frame,
        })
        Util.padding(section.header, 0, 0, 5, 11)

        self._sections[#self._sections + 1] = section

        --- Add a page to this section. Returns the Page.
        function section:addPage(title, pageOptions)
            return Window._addPage(self._window or section._window, section, title, pageOptions)
        end

        section._window = self
        return section
    end

    function Window._addPage(self, section, title, pageOptions)
        pageOptions = Util.copy(pageOptions)
        pageOptions.title = title
        pageOptions.section = section.name
        pageOptions.overlay = self._overlay

        local page = Page.new(self._content, pageOptions)
        self._pages[#self._pages + 1] = page
        section.pages[#section.pages + 1] = page

        -- nav row
        local order = 0
        for index = 1, #self._sections do
            if self._sections[index] == section then
                order = index * 100 + 1 + #section.pages
                break
            end
        end

        local row = Util.new('Frame', {
            Size = UDim2.new(1, 0, 0, Theme.size.navHeight),
            BackgroundColor3 = Theme.color.stroke,
            BackgroundTransparency = Theme.alpha.navIdle,
            BorderSizePixel = 0,
            LayoutOrder = order,
            ZIndex = 4,
            Name = 'Nav',
            Parent = self._nav.frame,
        })
        Util.corner(11, row)
        local rowBorder = Util.stroke(Theme.color.stroke, 1, row)

        local dot = Glyph.dot(7, Theme.color.textGhost, true)
        dot.frame.Position = UDim2.new(0, 11, 0.5, 0)
        dot.frame.AnchorPoint = Vector2.new(0, 0.5)
        dot.frame.ZIndex = 5
        dot.frame.Parent = row

        local label = Primitives.label({
            Text = tostring(title),
            TextSize = Theme.text.body,
            TextColor3 = Theme.color.textDim,
            Position = UDim2.fromOffset(28, 0),
            Size = UDim2.new(1, -38, 1, 0),
            TextTruncate = Enum.TextTruncate.AtEnd,
            ZIndex = 5,
            Parent = row,
        })

        local hit = Primitives.hit(row, 6)

        local entry = {
            page = page,
            row = row,
            label = label,
            dot = dot,
            border = rowBorder,
        }

        function entry.paint()
            local active = self._active == page
            label.TextColor3 = active and Theme.color.text or Theme.color.textDim
            label.Font = active and Theme.font.medium or Theme.font.regular
            dot.repaint(active and Theme.color.accent or Theme.color.textGhost)
            dot.setGlow(active)
            row.BackgroundColor3 = Theme.color.stroke
            row.BackgroundTransparency = active and Theme.alpha.navActive or Theme.alpha.navIdle
            rowBorder.Color = Theme.color.stroke
            rowBorder.Transparency = active and 0.9 or 1
        end

        self._maid:give(hit.Activated:Connect(function()
            self:selectPage(page)
        end))

        self._maid:give(Util.hover(hit, function()
            if self._active ~= page then
                Util.tween(row, Theme.motion.fast, { BackgroundTransparency = 0.945 })
            end
        end, function()
            entry.paint()
        end))

        self._navButtons[#self._navButtons + 1] = entry
        entry.paint()

        if not self._active then
            self:selectPage(page)
        end

        return page
    end

    function Window:selectPage(page)
        if self._active == page then
            return
        end
        self._active = page
        for index = 1, #self._pages do
            self._pages[index]:setVisible(self._pages[index] == page)
        end
        for index = 1, #self._navButtons do
            self._navButtons[index].paint()
        end
        self.tooltip.hide()
    end

    --- Find a page by its title. Returns nil when there is no such page.
    function Window:getPage(title)
        for index = 1, #self._pages do
            if self._pages[index].title == title then
                return self._pages[index]
            end
        end
        return nil
    end

    -- ── visibility ────────────────────────────────────────────

    function Window:setVisible(visible)
        visible = visible and true or false
        if visible == self._visible then
            return
        end
        self._visible = visible
        self.frame.Visible = true
        if visible then
            self.frame.Size = UDim2.fromOffset(
                self.frame.AbsoluteSize.X, self.frame.AbsoluteSize.Y)
            Util.tween(self.frame, Theme.motion.normal, { BackgroundTransparency = 0.04 })
        else
            self.tooltip.hide()
            Util.tween(self.frame, Theme.motion.fast, { BackgroundTransparency = 1 })
            task.delay(Theme.motion.fast + 0.02, function()
                if not self._visible and self.frame and self.frame.Parent then
                    self.frame.Visible = false
                end
            end)
        end
        if self._blurWanted then
            self._blur.setEnabled(visible)
        end
        -- the watermark says "End to hide" or "End to show" depending
        if self._watermark then self._watermark.redraw() end
    end

    function Window:setWatermark(text)
        if self._watermark then self._watermark.setText(text) end
    end

    function Window:setWatermarkVisible(on)
        if self._watermark then self._watermark.setVisible(on) end
    end

    function Window:toggle()
        self:setVisible(not self._visible)
    end

    function Window:isVisible()
        return self._visible
    end

    --- Round-trip time in milliseconds, or nil when the client will not say.
    function Window:_ping()
        local ok, value = pcall(function()
            local stats = game:GetService('Stats')
            local item = stats and stats.Network and stats.Network.ServerStatsItem
            local ping = item and item['Data Ping']
            return ping and math.floor(ping:GetValue() + 0.5) or nil
        end)
        if ok and type(value) == 'number' and value > 0 then return value end
        return nil
    end

    function Window:keyName()
        local key = self._hotkey
        if typeof(key) == 'EnumItem' then return key.Name end
        return 'End'
    end

    function Window:_refreshHint()
        local name = self:keyName()
        if self._hint then
            self._hint.Text = name .. ' to hide'
        end
        if self._watermark then
            self._watermark.setKey(name)
        end
    end

    function Window:setHotkey(keyCode)
        if typeof(keyCode) == 'EnumItem' then
            self._hotkey = keyCode
            self:_refreshHint()
            return true
        end
        return false
    end

    function Window:setBlur(enabled)
        self._blurWanted = enabled and true or false
        self._blur.setEnabled(self._blurWanted and self._visible)
    end

    function Window:setFooter(text)
        self._footerText.Text = tostring(text or '')
    end

    function Window:setSubtitle(text)
        self._brandSub.Text = tostring(text or '')
    end

    -- ── passthrough ───────────────────────────────────────────

    function Window:notify(options)
        return self.notifications:post(options)
    end

    function Window:setAccent(colour)
        return Theme.setAccent(colour)
    end

    function Window:destroy()
        for index = #self._pages, 1, -1 do
            pcall(function()
                self._pages[index]:destroy()
            end)
        end
        self._pages = {}
        self._navButtons = {}
        self._sections = {}
        self._maid:destroy()
    end

    return Window
end
