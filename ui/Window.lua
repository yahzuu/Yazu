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

return function(Theme, Util, Primitives, Glyph, Page, Notify, Icons, StatusStrip)
    local Window = {}
    Window.__index = Window

    local UserInputService = game:GetService('UserInputService')
    local RunService = game:GetService('RunService')

    -- Height of the window when it is rolled up to its title bar.
    local MIN_BAR = 40

    -- The chrome strip (breadcrumb, search, close) is 34 tall and overlays the
    -- content frame, and the content is padded clear of it. The status strip
    -- sits immediately under it and takes its own bite out of that padding.
    local CHROME_HEIGHT = 34
    local CONTENT_TOP = 40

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

    --- Shrink a window so it fits the screen it is opening on, keeping its
    --- shape. 880 x 580 does not fit in an 802 x 632 Roblox window: rin's
    --- menu had its rail cut off at the left edge and its right side off
    --- screen, which is most of why it read as "huge". Pure.
    -- @param width number   wanted width
    -- @param height number  wanted height
    -- @param viewX number   viewport width
    -- @param viewY number   viewport height
    -- @param margin number|nil  gap to leave on each side, default 16
    -- @return number width, number height
    function Window.fitToViewport(width, height, viewX, viewY, margin)
        margin = tonumber(margin) or 16
        width = tonumber(width) or 0
        height = tonumber(height) or 0
        viewX = tonumber(viewX) or 0
        viewY = tonumber(viewY) or 0
        -- No viewport yet (the ScreenGui has not been measured): leave it be
        -- rather than clamp to zero.
        if viewX <= 0 or viewY <= 0 then
            return width, height
        end
        local maxW = math.max(320, viewX - margin * 2)
        local maxH = math.max(240, viewY - margin * 2)
        return math.min(width, maxW), math.min(height, maxH)
    end

    --- Keep a window fully on screen. Returns the clamped top-left corner.
    --- Pure.
    function Window.clampPosition(x, y, width, height, viewX, viewY, margin)
        margin = tonumber(margin) or 8
        if (tonumber(viewX) or 0) <= 0 or (tonumber(viewY) or 0) <= 0 then
            return x, y
        end
        local maxX = math.max(margin, viewX - width - margin)
        local maxY = math.max(margin, viewY - height - margin)
        return math.clamp(x, margin, maxX), math.clamp(y, margin, maxY)
    end

    function Window.new(options)
        options = options or {}
        local self = setmetatable({}, Window)
        self._maid = Util.maid()
        self._sections = {}
        self._pages = {}
        self._navButtons = {}
        self._active = nil
        self._visible = options.visible ~= false
        self._hotkey = options.hotkey or Enum.KeyCode.LeftAlt
        self.kind = 'window'

        if options.accent then
            Theme.setAccent(options.accent)
        end

        local width = options.width or Theme.size.defaultWidth
        local height = options.height or Theme.size.defaultHeight

        self._gui, self.guiParentKind = screenGui('YazuHub')
        self._maid:give(self._gui)

        -- The window has to fit the screen it opens on. The default 880 x 580
        -- is wider than a windowed Roblox client, and the overflow is what put
        -- rin's rail off the left edge.
        do
            local view = self._gui.AbsoluteSize
            width, height = Window.fitToViewport(width, height, view.X, view.Y)
        end

        self._toastGui = screenGui('YazuToasts')
        self._maid:give(self._toastGui)

        -- ── scale ─────────────────────────────────────────────
        -- One UIScale per ScreenGui, the way Obsidian does it. Nothing in the
        -- library reads this value; every size stays in its own units and the
        -- engine multiplies. That is what makes the whole hub resizable from
        -- one slider without a single hardcoded number being touched.
        self._scale = tonumber(options.scale) or 1
        self._scalers = {}
        local function scaler(parent)
            local inst = Util.new('UIScale', { Scale = self._scale, Parent = parent })
            self._scalers[#self._scalers + 1] = inst
            self._maid:give(inst)
            return inst
        end
        scaler(self._gui)
        scaler(self._toastGui)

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

        -- Alt-tab, a resize, or going full screen all move the viewport under
        -- the window. Refit rather than leave half of it off screen.
        self._maid:give(self._gui:GetPropertyChangedSignal('AbsoluteSize'):Connect(function()
            self:refit()
        end))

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
            BackgroundTransparency = 0,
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
        Util.corner(17, mark)   -- a round badge, like the reference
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

        -- ── resize grip ───────────────────────────────────────
        -- Bottom-right corner. Three stacked diagonal ticks, which is the mark
        -- every tool uses for this, over a hit area larger than the mark so it
        -- can actually be grabbed.
        self._grip = Util.new('Frame', {
            Size = UDim2.fromOffset(18, 18),
            Position = UDim2.new(1, -3, 1, -3),
            AnchorPoint = Vector2.new(1, 1),
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            ZIndex = 45,
            Name = 'Grip',
            Parent = self.frame,
        })
        self._gripMarks = {}
        for index = 1, 3 do
            local tick = Util.new('Frame', {
                Size = UDim2.fromOffset(2 + (index - 1) * 4, 2),
                Position = UDim2.new(1, -2, 1, -2 - (index - 1) * 4),
                AnchorPoint = Vector2.new(1, 1),
                BackgroundColor3 = Theme.color.textGhost,
                BorderSizePixel = 0,
                ZIndex = 46,
                Parent = self._grip,
            })
            Util.corner(1, tick)
            self._gripMarks[index] = tick
        end

        local gripHit = Primitives.hit(self._grip, 47)
        self._maid:give(Util.hover(gripHit, function()
            for index = 1, #self._gripMarks do
                self._gripMarks[index].BackgroundColor3 = Theme.color.accent
            end
        end, function()
            for index = 1, #self._gripMarks do
                self._gripMarks[index].BackgroundColor3 = Theme.color.textGhost
            end
        end))

        self._maid:give(Util.resizable(gripHit, self.frame, {
            minWidth = Theme.size.minWidth,
            minHeight = Theme.size.minHeight,
            onResize = function()
                self:_refreshCrumb()
            end,
        }))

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
            BackgroundTransparency = 0,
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
        -- 40 at the top clears the chrome strip, which overlays this frame at
        -- y 0..34 holding the breadcrumb, search box and close button. The page
        -- no longer draws a header of its own, so without this the first card
        -- would start underneath the breadcrumb. The status strip, when it has
        -- anything to say, raises this by its own height; _reserveForStatus
        -- owns that number from here on.
        self._contentPad = Util.padding(self._content, CONTENT_TOP, Theme.pad.page, 16, Theme.pad.page)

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

        -- Breadcrumb. Zero Hub names where you are at the top left of the
        -- content area rather than giving the page a heading of its own, which
        -- saves a whole row of height on every page and still answers the
        -- question the heading was there to answer.
        self._crumbSection = Primitives.label({
            Text = '',
            TextSize = Theme.text.body,
            TextColor3 = Theme.color.textDim,
            Position = UDim2.fromOffset(Theme.pad.page, 9),
            Size = UDim2.fromOffset(150, 17),
            ZIndex = 41,
            Parent = self._chrome,
        })

        self._crumbSep = Primitives.label({
            Text = '\u{203A}',
            TextSize = Theme.text.body,
            TextColor3 = Theme.color.textGhost,
            TextXAlignment = Enum.TextXAlignment.Center,
            Position = UDim2.fromOffset(Theme.pad.page, 9),
            Size = UDim2.fromOffset(14, 17),
            Visible = false,
            ZIndex = 41,
            Parent = self._chrome,
        })

        self._crumbPage = Primitives.label({
            Text = '',
            TextSize = Theme.text.body,
            Font = Theme.font.medium,
            TextColor3 = Theme.color.text,
            Position = UDim2.fromOffset(Theme.pad.page, 9),
            Size = UDim2.fromOffset(200, 17),
            ZIndex = 41,
            Parent = self._chrome,
        })

        self._hint = Primitives.label({
            Text = '',
            TextSize = Theme.text.small,
            TextColor3 = Theme.color.textGhost,
            TextXAlignment = Enum.TextXAlignment.Right,
            Position = UDim2.new(1, -98, 0, 10),
            Size = UDim2.fromOffset(200, 15),
            AnchorPoint = Vector2.new(1, 0),
            ZIndex = 41,
            Parent = self._chrome,
        })

        local function chromeButton(offsetFromRight, makeGlyph, onClick)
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
            local icon = makeGlyph(12, Theme.color.textDim)
            icon.frame.Position = UDim2.fromScale(0.5, 0.5)
            icon.frame.AnchorPoint = Vector2.new(0.5, 0.5)
            icon.frame.ZIndex = 42
            icon.frame.Parent = button
            button.MouseEnter:Connect(function()
                Util.tween(button, Theme.motion.fast, { BackgroundTransparency = 0.35 })
                icon.repaint(Theme.color.text)
            end)
            button.MouseLeave:Connect(function()
                Util.tween(button, Theme.motion.fast, { BackgroundTransparency = 1 })
                icon.repaint(Theme.color.textDim)
            end)
            button.MouseButton1Down:Connect(onClick)
            return button, icon
        end

        self._closeButton, self._closeIcon = chromeButton(32, Glyph.close, function()
            self:setVisible(false)
        end)

        self._minButton, self._minIcon = chromeButton(58, Glyph.dash, function()
            self:setMinimised(not self:isMinimised())
        end)

        -- ── search ────────────────────────────────────────────
        -- Two hundred controls across a dozen pages is more than anyone can
        -- hold in their head. Type here and every page, card and row that
        -- does not match disappears until you clear it.
        self._searchIndex = {}

        local searchSurface = Primitives.sunken({
            Size = UDim2.fromOffset(188, 26),
            Position = UDim2.new(1, -254, 0, 5),
            Name = 'Search',
            radius = 8,
            Parent = self._chrome,
        })
        searchSurface.frame.ZIndex = 41
        self._searchSurface = searchSurface

        local searchIcon = Glyph.search(11, Theme.color.textGhost)
        searchIcon.frame.Position = UDim2.new(0, 9, 0.5, 0)
        searchIcon.frame.AnchorPoint = Vector2.new(0, 0.5)
        searchIcon.frame.ZIndex = 42
        searchIcon.frame.Parent = searchSurface.frame
        self._searchIcon = searchIcon

        self._searchBox = Util.new('TextBox', {
            Size = UDim2.new(1, -30, 1, 0),
            Position = UDim2.fromOffset(26, 0),
            BackgroundTransparency = 1,
            Text = '',
            PlaceholderText = 'Search every tab',
            PlaceholderColor3 = Theme.color.textGhost,
            TextColor3 = Theme.color.text,
            TextSize = Theme.text.small,
            Font = Theme.font.regular,
            TextXAlignment = Enum.TextXAlignment.Left,
            ClearTextOnFocus = false,
            ZIndex = 42,
            Parent = searchSurface.frame,
        })

        self._maid:give(self._searchBox:GetPropertyChangedSignal('Text'):Connect(function()
            self:_applySearch(self._searchBox.Text)
        end))

        -- ── status strip ──────────────────────────────────────
        -- One row of live state under the chrome, on every page. It is a
        -- child of the window frame rather than of the content frame, so the
        -- page scroller cannot scroll it away, and the content padding above
        -- is what keeps the first card off it.
        if options.statusStrip ~= false and StatusStrip then
            self._status = StatusStrip.new(self.frame, {
                interval = options.statusInterval,
                pad = Theme.pad.page,
            })
            self._status.frame.Position = UDim2.fromOffset(Theme.size.railWidth, CHROME_HEIGHT)
            self._status.frame.Size = UDim2.new(1, -Theme.size.railWidth, 0, self._status:height())
            self._maid:give(self._status)
            self._maid:give(self._status.changed:connect(function()
                self:_reserveForStatus()
            end))

            -- Frames per second and round-trip time, in the corner the
            -- watermark uses outside the window. They are the two numbers rin
            -- checks before deciding whether the hub or the server is the one
            -- lagging, and the watermark is hidden behind the window exactly
            -- when the window is the thing being read.
            self._status:segment('fps', {
                label = 'FPS',
                order = 10,
                align = 'right',
                tone = 'dim',
                poll = function()
                    local fps = self._status:fps()
                    if fps <= 0 then return nil end
                    return tostring(fps), (fps < 20 and 'bad') or (fps < 45 and 'warn') or 'good'
                end,
            })
            self._status:segment('ping', {
                label = 'PING',
                order = 20,
                align = 'right',
                tone = 'dim',
                poll = function()
                    local ping = self:_ping()
                    if not ping then return nil end
                    return ping .. ' ms', (ping > 250 and 'bad') or (ping > 120 and 'warn') or 'good'
                end,
            })
            self:_reserveForStatus()
        end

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
            scaler(gui)
            self:_buildKeybindList(gui)

            -- Top middle, not the top left corner. rin asked for it there and
            -- it is also where it stops covering a game HUD that lives in the
            -- corner. AnchorPoint carries the centring so the panel stays
            -- centred when its width changes.
            local panel = Util.new('TextButton', {
                Size = UDim2.fromOffset(238, 30),
                AnchorPoint = Vector2.new(0.5, 0),
                Position = UDim2.new(0.5, 0, 0, 12),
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
            -- MouseButton1Down, not Activated. Activated only fires once the
            -- button is released over the button, which rin read as the click
            -- landing on the release instead of on the press.
            panel.MouseButton1Down:Connect(function()
                self:toggle()
            end)

            local state = {
                title = tostring(options.title or 'Yazu'),
                key = 'LeftAlt',
                frames = 0,
                clock = os.clock(),
                fps = 0,
            }

            local function redraw()
                label.Text = table.concat(
                    Window.markSegments(state.title, state.fps, self:_ping(), state.key, self._visible),
                    '   ')
                dot.BackgroundColor3 = Theme.color.accent
            end

            self._maid:give(RunService.RenderStepped:Connect(function()
                state.frames = state.frames + 1
                local now = os.clock()
                if now - state.clock >= 1 then
                    state.fps = math.floor(state.frames / (now - state.clock) + 0.5)
                    state.frames, state.clock = 0, now
                    redraw()
                    -- the keybind list rides the same once-a-second tick, so a
                    -- held key lights its dot without a connection of its own
                    self:refreshKeybindList()
                end
            end))

            self._watermark = {
                gui = gui,
                panel = panel,
                setKey = function(name)
                    state.key = tostring(name or 'LeftAlt')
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

    function Window:_paintChrome()
        if self._gripMarks then
            for index = 1, #self._gripMarks do
                self._gripMarks[index].BackgroundColor3 = Theme.color.textGhost
            end
        end
        if self._minIcon then
            self._minIcon.repaint(self:isMinimised() and Theme.color.accent
                or Theme.color.textDim)
        end
        if self._crumbSection then
            self._crumbSection.TextColor3 = Theme.color.textDim
            self._crumbSep.TextColor3 = Theme.color.textGhost
            self._crumbPage.TextColor3 = Theme.color.text
            self:_refreshCrumb()
        end
        if self._hint then self._hint.TextColor3 = Theme.color.textGhost end
        if self._status then self._status:_paint() end
        if self._closeIcon then self._closeIcon.repaint(Theme.color.textDim) end
        if self._searchIcon then self._searchIcon.repaint(Theme.color.textGhost) end
        if self._searchSurface then self._searchSurface.repaint() end
        if self._searchBox then
            self._searchBox.TextColor3 = Theme.color.text
            self._searchBox.PlaceholderColor3 = Theme.color.textGhost
        end
    end

    --- The live-state row, or nil when the window was built without one.
    --- Features register their segments through this.
    function Window:status()
        return self._status
    end

    --- Give the content frame back its 40px top padding when the strip has
    --- nothing to show, and take the strip's height out of it when it has.
    --- A row of empty pills is worse than no row, and a permanent 32px notch
    --- in every page for a row that never fills is worse still.
    function Window:_reserveForStatus()
        local strip = self._status
        if not strip then
            if self._contentPad then
                self._contentPad.PaddingTop = UDim.new(0, CONTENT_TOP)
            end
            return CONTENT_TOP
        end
        local filled = strip:shown() > 0
        strip.frame.Visible = filled and not self:isMinimised()
        local top = CONTENT_TOP
        if filled then
            top = top + strip:height() + 6
        end
        if self._contentPad then
            self._contentPad.PaddingTop = UDim.new(0, top)
        end
        return top
    end

    function Window:_paint()
        self:_paintChrome()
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
    --- Add a rail section.
    -- @param name string
    -- @param options table|nil
    --        .collapsed boolean  start folded away (default false)
    --        .collapsible boolean  may be folded at all (default true)
    --
    -- A section folds because rin's rail had every universal tab sitting
    -- above the game tabs permanently, and only the game tabs get used in a
    -- session. Folded, the section is one row with a count on it.
    function Window:addSection(name, options)
        options = options or {}
        local section = {
            name = tostring(name),
            pages = {},
            collapsed = options.collapsed == true,
            collapsible = options.collapsible ~= false,
        }

        local header = Util.new('Frame', {
            Size = UDim2.new(1, 0, 0, 28),
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            -- The section is appended below, after this header is built, so
            -- #self._sections is still one short here. It used to read
            -- `#self._sections * 100 + 1`, which gave section two's header
            -- the order 101 -- the same band as section one's first page
            -- row, whose orders start at 101 too. The rows of one category
            -- therefore sorted after the next category's title, which is
            -- rin's "the tabs don't fall under its title". A header now owns
            -- the hundred mark and its rows the numbers above it.
            LayoutOrder = (#self._sections + 1) * 100,
            ZIndex = 4,
            Name = 'SectionHeader',
            Parent = self._nav.frame,
        })
        section.header = header

        local chevron = Glyph.chevron(9, Theme.color.textGhost)
        chevron.frame.Position = UDim2.new(0, 11, 1, -9)
        chevron.frame.AnchorPoint = Vector2.new(0, 0.5)
        chevron.frame.ZIndex = 5
        chevron.frame.Visible = section.collapsible
        chevron.frame.Parent = header
        section.chevron = chevron

        local titleLeft = section.collapsible and 24 or 11
        section.title = Primitives.label({
            Text = string.upper(section.name),
            TextSize = Theme.text.tiny,
            Font = Theme.font.medium,
            TextColor3 = Theme.color.textGhost,
            Position = UDim2.fromOffset(titleLeft, 0),
            Size = UDim2.new(1, -(titleLeft + 30), 1, 0),
            TextYAlignment = Enum.TextYAlignment.Bottom,
            TextTruncate = Enum.TextTruncate.AtEnd,
            ZIndex = 5,
            Parent = header,
        })

        -- The count is the whole point of folding: it says what is in there
        -- without opening it.
        section.count = Primitives.label({
            Text = '',
            TextSize = Theme.text.tiny,
            TextColor3 = Theme.color.textGhost,
            TextXAlignment = Enum.TextXAlignment.Right,
            Position = UDim2.new(1, -22, 0, 0),
            Size = UDim2.fromOffset(16, 28),
            TextYAlignment = Enum.TextYAlignment.Bottom,
            ZIndex = 5,
            Parent = header,
        })

        self._sections[#self._sections + 1] = section

        --- Show or hide every page row in this section.
        -- @param on boolean
        -- @param silent boolean|nil  skip the chevron turn, for a restore
        function section:setCollapsed(on, silent)
            if not self.collapsible then
                on = false
            end
            self.collapsed = on and true or false
            for _, page in ipairs(self.pages) do
                if page.navRow then
                    page.navRow.Visible = not self.collapsed
                end
            end
            self.chevron.rotate(self.collapsed and -90 or 0)
            self.count.Text = self.collapsed and tostring(#self.pages) or ''
            if not silent and self._window then
                -- A folded section must not leave the open page hidden behind
                -- it, so selection moves to the first page that is still on
                -- screen. Without this the content pane keeps showing a page
                -- whose row is gone, which reads as the hub being stuck.
                if self.collapsed and self._window._active then
                    for _, page in ipairs(self.pages) do
                        if page == self._window._active then
                            self._window:_selectFirstVisible()
                            break
                        end
                    end
                end
            end
            return self.collapsed
        end

        function section:isCollapsed()
            return self.collapsed == true
        end

        if section.collapsible then
            local hit = Primitives.hit(header, 6)
            self._maid:give(hit.MouseButton1Down:Connect(function()
                section:setCollapsed(not section.collapsed)
            end))
            self._maid:give(Util.hover(hit, function()
                section.title.TextColor3 = Theme.color.textDim
                section.chevron.repaint(Theme.color.textDim)
            end, function()
                section.title.TextColor3 = Theme.color.textGhost
                section.chevron.repaint(Theme.color.textGhost)
            end))
        end

        --- Add a page to this section. Returns the Page.
        function section:addPage(title, pageOptions)
            return Window._addPage(self._window or section._window, section, title, pageOptions)
        end

        section._window = self
        if section.collapsed then
            section:setCollapsed(true, true)
        end
        return section
    end

    --- Put marks on every rail row that has one and is still showing a dot.
    --- Called when the fetch finishes; cheap and safe to call again.
    -- @return number how many rows gained a mark on this pass
    function Window:refreshMarks()
        local applied = 0
        for _, entry in ipairs(self._navButtons or {}) do
            if entry.applyMark and entry.applyMark() then
                applied = applied + 1
                entry.paint()
            end
        end
        return applied
    end

    --- Move to the first page whose rail row is on screen. Used when folding
    --- a section hides the page that was open.
    function Window:_selectFirstVisible()
        for _, section in ipairs(self._sections or {}) do
            if not section.collapsed then
                for _, page in ipairs(section.pages or {}) do
                    if page.navRow and page.navRow.Visible then
                        self:selectPage(page)
                        return page
                    end
                end
            end
        end
        return nil
    end

    function Window._addPage(self, section, title, pageOptions)
        pageOptions = Util.copy(pageOptions)
        pageOptions.title = title
        pageOptions.section = section.name
        pageOptions.overlay = self._overlay
        -- Every control this page builds reports itself to the window's search
        -- index. _indexingPage is what stamps each entry with its page, and it
        -- is set around the whole life of the page rather than only at build
        -- time, because cards are added long after the page is created.
        pageOptions.index = function(entry)
            local previous = self._indexingPage
            self._indexingPage = pageOptions._page
            self:_register(entry)
            self._indexingPage = previous
        end

        local page = Page.new(self._content, pageOptions)
        pageOptions._page = page
        self._pages[#self._pages + 1] = page
        section.pages[#section.pages + 1] = page

        -- nav row
        local order = 0
        for index = 1, #self._sections do
            if self._sections[index] == section then
                -- Above its own header, which sits on index * 100.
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

        -- A 3px bar on the leading edge marks the active page. Zero Hub reads
        -- the way it does partly because of this: the bar says where you are
        -- from the corner of your eye, so the row itself needs almost no fill
        -- and the rail stays quiet.
        local activeBar = Util.new('Frame', {
            Size = UDim2.new(0, 3, 0, 16),
            Position = UDim2.new(0, 0, 0.5, 0),
            AnchorPoint = Vector2.new(0, 0.5),
            BackgroundColor3 = Theme.color.accent,
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            ZIndex = 6,
            Parent = row,
        })
        Util.corner(2, activeBar)

        local dot = Glyph.dot(7, Theme.color.textGhost, true)
        dot.frame.Position = UDim2.new(0, 11, 0.5, 0)
        dot.frame.AnchorPoint = Vector2.new(0, 0.5)
        dot.frame.ZIndex = 5
        dot.frame.Parent = row

        -- The mark, when one has been fetched. Marks arrive off the main
        -- thread a moment after the window opens, so the dot is built first
        -- and stays as the fallback: a row never waits on a download.
        local markHolder = Util.new('Frame', {
            Size = UDim2.fromOffset(14, 14),
            Position = UDim2.new(0, 8, 0.5, 0),
            AnchorPoint = Vector2.new(0, 0.5),
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            ZIndex = 5,
            Visible = false,
            Parent = row,
        })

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
            markName = pageOptions.mark,
            markHolder = markHolder,
            mark = nil,
        }

        --- Swap the dot for an uploaded mark, once one exists. Safe to call
        --- repeatedly; it builds at most one mark per row and does nothing
        --- when the mark has not been fetched.
        function entry.applyMark()
            if entry.mark or not entry.markName or not Icons then
                return false
            end
            local built = Icons.image(entry.markName, 14, Theme.color.textGhost)
            if not built then
                return false
            end
            built.frame.ZIndex = 5
            built.frame.Parent = markHolder
            entry.mark = built
            markHolder.Visible = true
            dot.frame.Visible = false
            return true
        end

        function entry.paint()
            local active = self._active == page
            label.TextColor3 = active and Theme.color.text or Theme.color.textDim
            label.Font = active and Theme.font.medium or Theme.font.regular
            if entry.mark then
                entry.mark.repaint(active and Theme.color.accent or Theme.color.textGhost)
            end
            dot.repaint(active and Theme.color.accent or Theme.color.textGhost)
            dot.setGlow(active and not entry.mark)
            activeBar.BackgroundColor3 = Theme.color.accent
            activeBar.BackgroundTransparency = active and 0 or 1
            row.BackgroundColor3 = Theme.color.stroke
            row.BackgroundTransparency = active and Theme.alpha.navActive or Theme.alpha.navIdle
            rowBorder.Color = Theme.color.stroke
            rowBorder.Transparency = active and 0 or 1
        end

        self._maid:give(hit.MouseButton1Down:Connect(function()
            self:selectPage(page)
        end))

        self._maid:give(Util.hover(hit, function()
            if self._active ~= page then
                -- the row's colour is Theme.color.stroke, a real grey now,
                -- so a hover paints it rather than veiling white over it
                Util.tween(row, Theme.motion.fast, { BackgroundTransparency = 0.45 })
            end
        end, function()
            entry.paint()
        end))

        page.navRow = row
        self._navButtons[#self._navButtons + 1] = entry
        entry.applyMark()
        entry.paint()

        -- A page added to a folded section stays folded away, and the header
        -- count follows it. Otherwise the first tab registered after a fold
        -- pops out on its own.
        if section.collapsed then
            row.Visible = false
            if section.count then
                section.count.Text = tostring(#section.pages)
            end
        end

        if not self._active and row.Visible then
            self:selectPage(page)
        end

        return page
    end

    --- Lay the breadcrumb out from the left. TextBounds is only right after a
    --- frame has been drawn, so the section's width is measured rather than
    --- guessed; on the first call it may be zero, and _paint calls this again.
    function Window:_refreshCrumb()
        if not self._crumbPage then
            return
        end
        local page = self._active
        local section = page and page.section or ''
        local title = page and page.title or ''

        self._crumbSection.Text = tostring(section)
        self._crumbPage.Text = tostring(title)

        local x = Theme.pad.page
        if section ~= '' and section ~= title then
            local width = math.max(self._crumbSection.TextBounds.X, 1)
            self._crumbSection.Visible = true
            self._crumbSection.Size = UDim2.fromOffset(width + 2, 17)
            self._crumbSep.Visible = true
            self._crumbSep.Position = UDim2.fromOffset(x + width + 4, 9)
            x = x + width + 20
        else
            self._crumbSection.Visible = false
            self._crumbSep.Visible = false
        end
        self._crumbPage.Position = UDim2.fromOffset(x, 9)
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
        self:_refreshCrumb()
        -- Page-scoped segments come and go with the page, and the poll is only
        -- once a second, so the row is told at once rather than lagging the
        -- page change by up to a second.
        if self._status then
            self._status:setPage(page and page.title, page and page.section)
            self._status:refresh()
            self:_reserveForStatus()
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
        self:refreshKeybindList()
    end

    --- What the watermark says, as segments. Pure.
    --
    -- The hide key used to be on here always. rin's point: with the menu
    -- open in front of you, being told which key closes it is noise -- you
    -- just pressed it to get here. It is only worth saying when the menu is
    -- gone and the watermark is the one thing left on screen, which is the
    -- reason the watermark exists at all.
    --
    -- @param title string
    -- @param fps number   0 means not measured yet
    -- @param ping number|nil
    -- @param key string
    -- @param visible boolean  is the menu on screen
    -- @return table array of strings
    function Window.markSegments(title, fps, ping, key, visible)
        local parts = { tostring(title or 'Yazu') }
        if type(fps) == 'number' and fps > 0 then
            parts[#parts + 1] = fps .. ' fps'
        end
        if ping then
            parts[#parts + 1] = ping .. ' ms'
        end
        if not visible then
            parts[#parts + 1] = tostring(key or 'LeftAlt') .. ' to show'
        end
        return parts
    end

    --- Shrink the window to the current viewport and pull it back on screen.
    --- Safe to call at any time; does nothing before the gui is measured.
    -- @return number width, number height
    function Window:refit()
        if not (self.frame and self._gui) then return 0, 0 end
        local view = self._gui.AbsoluteSize
        if view.X <= 0 or view.Y <= 0 then
            return self.frame.Size.X.Offset, self.frame.Size.Y.Offset
        end
        local width, height = Window.fitToViewport(
            self.frame.Size.X.Offset, self.frame.Size.Y.Offset, view.X, view.Y)
        if width ~= self.frame.Size.X.Offset or height ~= self.frame.Size.Y.Offset then
            self.frame.Size = UDim2.fromOffset(width, height)
        end
        local x, y = Window.clampPosition(
            self.frame.AbsolutePosition.X, self.frame.AbsolutePosition.Y,
            width, height, view.X, view.Y)
        self.frame.Position = UDim2.fromOffset(x, y)
        return width, height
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

    -- ── keybind list ──────────────────────────────────────────
    -- Obsidian's most-used feature by a distance: a small panel, away from the
    -- menu, naming every bound key and whether it is live right now. With the
    -- menu hidden it is the only thing on screen that says what the keys do.
    function Window:_buildKeybindList(parent)
        local gui = parent
        local panel = Util.new('Frame', {
            Size = UDim2.fromOffset(182, 40),
            Position = UDim2.fromOffset(18, 58),
            BackgroundColor3 = Theme.color.panelDeep,
            BackgroundTransparency = 0.1,
            BorderSizePixel = 0,
            Visible = false,
            ZIndex = 360,
            Name = 'Keybinds',
            AutomaticSize = Enum.AutomaticSize.Y,
            Parent = gui,
        })
        Util.corner(Theme.radius.control, panel)
        Util.stroke(Theme.color.stroke, 0.5, panel)
        Util.padding(panel, 8, 8, 9, 9)
        Util.list(4, panel)
        self._maid:give(panel)

        local heading = Primitives.label({
            Text = 'KEYBINDS',
            TextSize = Theme.text.tiny,
            Font = Theme.font.medium,
            TextColor3 = Theme.color.textGhost,
            Size = UDim2.new(1, 0, 0, 12),
            LayoutOrder = 0,
            ZIndex = 361,
            Parent = panel,
        })

        local rows = {}
        self._keybindList = {
            panel = panel,
            heading = heading,
            rows = rows,
        }

        --- Rebuild from the search index, which already holds every control.
        function self._keybindList.refresh()
            local wanted = {}
            for _, entry in ipairs(self._searchIndex) do
                local widget = entry.widget
                if widget and widget.kind == 'keypicker' and widget.getValue
                    and widget:getValue() ~= 'None' then
                    wanted[#wanted + 1] = entry
                end
            end

            for index = 1, #wanted do
                local row = rows[index]
                if not row then
                    row = {}
                    row.frame = Util.new('Frame', {
                        Size = UDim2.new(1, 0, 0, 15),
                        BackgroundTransparency = 1,
                        LayoutOrder = index,
                        ZIndex = 361,
                        Parent = panel,
                    })
                    row.dot = Glyph.dot(5, Theme.color.textGhost, false)
                    row.dot.frame.Position = UDim2.new(0, 1, 0.5, 0)
                    row.dot.frame.AnchorPoint = Vector2.new(0, 0.5)
                    row.dot.frame.ZIndex = 362
                    row.dot.frame.Parent = row.frame
                    row.name = Primitives.label({
                        TextSize = Theme.text.tiny,
                        TextColor3 = Theme.color.textDim,
                        Position = UDim2.fromOffset(13, 0),
                        Size = UDim2.new(1, -62, 1, 0),
                        TextTruncate = Enum.TextTruncate.AtEnd,
                        ZIndex = 362,
                        Parent = row.frame,
                    })
                    row.key = Primitives.label({
                        TextSize = Theme.text.tiny,
                        Font = Theme.font.medium,
                        TextColor3 = Theme.color.textFaint,
                        Size = UDim2.new(0, 48, 1, 0),
                        Position = UDim2.new(1, -48, 0, 0),
                        TextXAlignment = Enum.TextXAlignment.Right,
                        ZIndex = 362,
                        Parent = row.frame,
                    })
                    rows[index] = row
                    self._maid:give(row.frame)
                end

                local entry = wanted[index]
                local widget = entry.widget
                local live = widget.getState and widget:getState() == true
                row.frame.Visible = true
                row.frame.LayoutOrder = index
                row.name.Text = tostring(entry.text ~= '' and entry.text or entry.flag or 'bind')
                row.name.TextColor3 = live and Theme.color.text or Theme.color.textDim
                row.key.Text = tostring(widget:getValue())
                row.dot.repaint(live and Theme.color.accent or Theme.color.textGhost)
            end

            for index = #wanted + 1, #rows do
                rows[index].frame.Visible = false
            end

            heading.Text = #wanted > 0 and 'KEYBINDS' or 'NO KEYS BOUND'
            return #wanted
        end

        function self._keybindList.setVisible(on)
            panel.Visible = on and true or false
            if on then
                self._keybindList.refresh()
            end
        end

        return self._keybindList
    end

    --- Show or hide the keybind list.
    function Window:setKeybindListVisible(on)
        if self._keybindList then
            self._keybindList.setVisible(on)
        end
    end

    function Window:refreshKeybindList()
        if self._keybindList and self._keybindList.panel.Visible then
            return self._keybindList.refresh()
        end
        return nil
    end

    -- ── minimise ──────────────────────────────────────────────
    --- Roll the window up to its title bar. The rail, content and chrome are
    --- hidden rather than destroyed, so every control keeps its state and its
    --- connections; coming back is one property each.
    function Window:setMinimised(on)
        on = on and true or false
        if self._minimised == on then
            return on
        end
        self._minimised = on

        if on then
            self._restoreSize = self.frame.Size
            self._rail.Visible = false
            self._content.Visible = false
            if self._grip then self._grip.Visible = false end
            if self._searchSurface then self._searchSurface.frame.Visible = false end
            if self._crumbSection then self._crumbSection.Visible = false end
            if self._crumbSep then self._crumbSep.Visible = false end
            if self._crumbPage then self._crumbPage.Visible = false end
            if self._hint then self._hint.Visible = false end
            -- The status row sits at y 34, which is inside the 40px bar the
            -- window rolls up to, so leaving it visible would show a row of
            -- pills hanging off the bottom edge of the title bar.
            if self._status then self._status.frame.Visible = false end
            -- The chrome strip is anchored to the rail's width, which is now
            -- hidden, so it has to span the whole bar while rolled up.
            self._chrome.Size = UDim2.new(1, 0, 0, 34)
            self._chrome.Position = UDim2.fromOffset(0, 0)
            -- Keep the width component as it is written, not as it measures.
            -- AbsoluteSize is after the UIScale, so taking the width from
            -- there would shrink the bar by the scale every time you rolled
            -- the window up at anything but 100%.
            local width = self._restoreSize.X
            self.frame.Size = UDim2.new(width.Scale, width.Offset, 0, MIN_BAR)
        else
            self._rail.Visible = true
            self._content.Visible = true
            if self._grip then self._grip.Visible = true end
            if self._searchSurface then self._searchSurface.frame.Visible = true end
            if self._crumbPage then self._crumbPage.Visible = true end
            if self._hint then self._hint.Visible = true end
            self._chrome.Size = UDim2.new(1, -Theme.size.railWidth, 0, 34)
            self._chrome.Position = UDim2.fromOffset(Theme.size.railWidth, 0)
            self.frame.Size = self._restoreSize
                or UDim2.fromOffset(Theme.size.defaultWidth, Theme.size.defaultHeight)
            self:_refreshCrumb()
            self:_reserveForStatus()
        end

        if self._minIcon then
            self._minIcon.repaint(on and Theme.color.accent or Theme.color.textDim)
        end
        return on
    end

    function Window:isMinimised()
        return self._minimised == true
    end

    --- Scale the whole hub. Takes either a multiplier (1.25) or a percentage
    --- (125); both arrive from config files in the wild, so both are accepted.
    --- Clamped to 50%-200%, because past that the window leaves the screen.
    function Window:setScale(value)
        value = Util.finite(value, 1)
        if value > 5 then
            value = value / 100
        end
        value = math.clamp(value, 0.5, 2)
        self._scale = value
        for index = 1, #self._scalers do
            self._scalers[index].Scale = value
        end
        return value
    end

    function Window:getScale()
        return self._scale
    end

    --- Called by every card this window owns, once per control built.
    function Window:_register(entry)
        if type(entry) ~= 'table' then return end
        entry.page = self._indexingPage
        local parts = {}
        if entry.text and entry.text ~= '' then parts[#parts + 1] = tostring(entry.text) end
        if entry.flag then parts[#parts + 1] = tostring(entry.flag) end
        if entry.tooltip then parts[#parts + 1] = tostring(entry.tooltip) end
        if entry.card then parts[#parts + 1] = entry.card:titleText() end
        if entry.page then parts[#parts + 1] = tostring(entry.page.title or '') end
        entry.haystack = string.lower(table.concat(parts, ' '))
        self._searchIndex[#self._searchIndex + 1] = entry
    end

    --- Show only what matches. An empty query puts everything back exactly as
    --- it was, including which cards were collapsed, because the filter only
    --- ever touches Visible.
    function Window:_applySearch(query)
        query = string.lower(tostring(query or ''))
        query = string.match(query, '^%s*(.-)%s*$') or ''
        local clearing = query == ''
        self._searching = not clearing

        local cardHit, pageHit = {}, {}

        -- An entry whose widget has been destroyed leaves a frame with no
        -- parent behind. Drop those as they are found rather than letting the
        -- index grow stale across a tab that was rebuilt.
        for index = #self._searchIndex, 1, -1 do
            local entry = self._searchIndex[index]
            local frame = entry.widget and entry.widget.frame
            if not frame or not frame.Parent then
                table.remove(self._searchIndex, index)
            else
                local hit = clearing or string.find(entry.haystack, query, 1, true) ~= nil
                frame.Visible = hit
                if hit and not clearing then
                    cardHit[entry.card] = true
                    if entry.page then pageHit[entry.page] = (pageHit[entry.page] or 0) + 1 end
                end
            end
        end

        for _, section in ipairs(self._sections or {}) do
            for _, page in ipairs(section.pages or {}) do
                local pageMatches = 0
                for _, card in ipairs(page:cards()) do
                    local titleHit = not clearing
                        and string.find(string.lower(card:titleText()), query, 1, true) ~= nil
                    if titleHit then
                        -- the whole card matched by name, so show all of it
                        for _, child in ipairs(card._children or {}) do
                            if child.frame then child.frame.Visible = true end
                        end
                        cardHit[card] = true
                    end
                    local show = clearing or cardHit[card] == true
                    card:setVisible(show)

                    -- A match inside a collapsed card used to show the card and
                    -- nothing in it, because collapsing hides the body rather
                    -- than the rows. So a searching card is opened, and the
                    -- state it had before the search is put back on clear.
                    if clearing then
                        if card._collapsedBeforeSearch ~= nil then
                            card:setCollapsed(card._collapsedBeforeSearch, true)
                            card._collapsedBeforeSearch = nil
                        end
                    elseif show then
                        if card._collapsedBeforeSearch == nil then
                            card._collapsedBeforeSearch = card:isCollapsed() and true or false
                        end
                        if card:isCollapsed() then
                            card:setCollapsed(false, true)
                        end
                    end

                    if show and not clearing then pageMatches = pageMatches + 1 end
                end
                if page.navRow then
                    -- Clearing the box puts the rail back how it was, folds
                    -- included. A match inside a folded section still shows
                    -- its row while the search is live, which is the only way
                    -- to find a setting you have folded away.
                    page.navRow.Visible = clearing
                        and not section.collapsed
                        or (pageMatches > 0)
                end
                if not clearing and pageMatches > 0 then
                    pageHit[page] = math.max(pageHit[page] or 0, pageMatches)
                end
            end
        end

        -- Land on a page that actually has something, so a search never shows
        -- you an empty page while the match sits one tab over.
        if not clearing and self._active and not pageHit[self._active] then
            for _, section in ipairs(self._sections or {}) do
                for _, page in ipairs(section.pages or {}) do
                    if pageHit[page] then
                        self:selectPage(page)
                        return
                    end
                end
            end
        end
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
        return 'LeftAlt'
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
