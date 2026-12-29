-- ================================================================
--  Yazu UI | ui/Compat.lua
--  The Linoria surface, on top of Aurora. Depends on the assembled Library.
--
--  The hub's 21 feature files make 436 AddToggle, 261 AddSlider, 223
--  AddButton, 131 AddLabel, 77 AddTab and 757 Toggles/Options calls between
--  them. Rewriting all of that by hand is how working features get broken, so
--  the old names keep working and only main.lua moves.
--
--  What is faithful: tabs, groupboxes, tabboxes, every widget, the Toggles and
--  Options tables with .Value / :SetValue / :OnChanged / :SetValues /
--  :GetState, Library:Notify, Library:Unload and the config manager.
--  What is not: AddDependencyBox returns a plain container, so dependent rows
--  stay visible instead of hiding. Nothing in the hub relies on the hiding --
--  basketball.lua already wraps the call in pcall and carries on without it.
-- ================================================================

return function(Library)
    local Theme = Library.Theme
    local Util = Library.Util
    local Tabbox = Library.Tabbox

    local Compat = {}

    -- The two tables every feature file reads. Linoria publishes them as
    -- globals through getgenv, and so do we.
    local Toggles, Options = {}, {}
    Compat.Toggles = Toggles
    Compat.Options = Options

    local genv = (type(getgenv) == 'function' and getgenv()) or _G
    genv.Toggles = Toggles
    genv.Options = Options

    -- Rail grouping for the tabs the hub creates. An unlisted tab is a game
    -- tab; that is the only kind the hub adds beyond this list.
    -- Universal holds everything that works in any place. It folds, and it
    -- starts folded: rin's rail had five universal tabs sitting above the
    -- game tabs in every session, and the game tabs are the ones used.
    -- Anything unlisted is a game tab and lands in the open section.
    local SECTION_FOR = {
        Aimbot = 'Universal',
        ESP = 'Universal',
        Extras = 'Universal',
        Dumper = 'Universal',
        Spy = 'Universal',
        ['UI Settings'] = 'Settings',
    }

    -- Per-section rail behaviour. An unlisted section is open and foldable.
    local SECTION_RULES = {
        Universal = { collapsed = true },
        ['Any Game'] = { collapsed = true },
        Settings = { collapsed = false },
    }

    -- Which drawn mark a tab gets on the rail. A tab with no entry keeps the
    -- dot, which is what every tab had before.
    local MARK_FOR = {
        Aimbot = 'aimbot',
        ESP = 'esp',
        -- 'Misc' appeared twice in this table, once here and once among the
        -- Bloodlines pages, so the second quietly won. Both pages are now
        -- named for what they hold and neither is called Misc.
        Extras = 'misc',
        Utility = 'misc',
        Dumper = 'dumper',
        Spy = 'spy',
        ['UI Settings'] = 'settings',
        Overview = 'overview',
        Home = 'overview',
        Farm = 'farm',
        ['Boss Farm'] = 'farm',
        ['Item Farm'] = 'drops',
        ['Tailed Beasts'] = 'combat',
        Progression = 'overview',
        Webhooks = 'spy',
        Parry = 'combat',
        Builder = 'settings',
        Dodge = 'dodge',
        Combat = 'combat',
        Movement = 'dodge',
        Teleport = 'farm',
        Players = 'boxesp',
        ['Items & Mobs'] = 'esp',
        Overlays = 'universal',
        ['Box ESP'] = 'boxesp',
        Drops = 'drops',
        Recorder = 'recorder',
        Reports = 'dumper',
        Servers = 'universal',
        Safety = 'safety',
    }

    --- The mark name for a tab, or nil. Pure.
    function Compat.markFor(tabName)
        return MARK_FOR[tabName]
    end

    --- Which rail section a tab belongs in. Pure.
    --
    -- Order of precedence: a section the caller named outright, then the
    -- fixed map for the universal tabs, then the game's own section.
    --
    -- The caller naming it is what lets a game put its tabs in several rail
    -- groups instead of one. Bloodlines has twenty pages; under one heading
    -- that is a list you scroll, which is the thing rin could not navigate.
    -- @param tabName string
    -- @param gameName string|nil
    -- @param explicit string|nil  a section the caller asked for
    function Compat.sectionFor(tabName, gameName, explicit)
        -- UI Settings is never swallowed by a game group, whatever is asked.
        local fixed = SECTION_FOR[tabName]
        if fixed == 'Settings' then
            return fixed
        end
        if type(explicit) == 'string' and explicit ~= '' then
            return explicit
        end
        if fixed then
            return fixed
        end
        return gameName or 'Game'
    end

    -- ── value wrappers ────────────────────────────────────────
    -- Linoria hands feature code an object with .Value and a handful of
    -- methods. Aurora's handles use different names, so each one is wrapped
    -- once, here, and .Value is kept current by the widget's own change
    -- signal rather than read on demand.

    local function wrap(index, handle, kind)
        local wrapper = {
            Type = kind,
            Index = index,
            Handle = handle,
            Value = nil,
        }

        local function pull()
            local ok, value = pcall(handle.getValue, handle)
            if ok then
                wrapper.Value = value
            end
        end
        pull()

        if type(handle.onChanged) == 'function' then
            pcall(function()
                handle:onChanged(function()
                    pull()
                    -- Every control's change passes through here, and this is
                    -- the only place that tells the autosave something moved.
                    -- AttemptSave was defined and never called by anything in
                    -- the repository, so saveDirty was never set, so the
                    -- config was never written. rin: "it doesn't save my
                    -- settings, if I want to press autoplay I'd have to press
                    -- it each time." He was right and it had never worked.
                    local shim = Compat.shim
                    if shim and type(shim.AttemptSave) == 'function' then
                        pcall(shim.AttemptSave, shim)
                    end
                end)
            end)
        end

        function wrapper:SetValue(value)
            local ok = pcall(handle.setValue, handle, value, false)
            pull()
            return ok
        end

        function wrapper:OnChanged(fn)
            if type(handle.onChanged) ~= 'function' then
                return function() end
            end
            return handle:onChanged(function(...)
                pull()
                Util.safeCall(fn, wrapper.Value, ...)
            end)
        end

        function wrapper:SetText(text)
            if type(handle.setText) == 'function' then
                handle:setText(text)
            end
        end

        function wrapper:SetVisible(visible)
            if type(handle.setVisible) == 'function' then
                handle:setVisible(visible)
            end
        end

        function wrapper:SetDisabled(disabled)
            if type(handle.setDisabled) == 'function' then
                handle:setDisabled(disabled)
            end
        end

        function wrapper:SetValues(values)
            if type(handle.setValues) == 'function' then
                handle:setValues(values, true)
                pull()
                return true
            end
            return false
        end

        function wrapper:GetState()
            if type(handle.getState) == 'function' then
                return handle:getState()
            end
            return wrapper.Value == true
        end

        function wrapper:GetColor()
            if type(handle.getColour) == 'function' then
                return handle:getColour()
            end
            return nil
        end

        function wrapper:Destroy()
            if type(handle.destroy) == 'function' then
                pcall(handle.destroy, handle)
            end
        end

        return wrapper
    end

    local function publishToggle(index, handle)
        local wrapper = wrap(index, handle, 'Toggle')

        -- Toggles.X:AddKeyPicker(id, opts) -- gpo_record and bloodlines_record
        -- both bind a recorder hotkey straight onto the toggle.
        function wrapper:AddKeyPicker(pickerIndex, pickerOptions)
            pickerOptions = pickerOptions or {}
            local card = handle._card or wrapper._card
            if not card then
                return nil
            end
            local picker = card:addKeyPicker({
                text = pickerOptions.Text or pickerIndex,
                default = pickerOptions.Default,
                mode = pickerOptions.Mode,
                noUI = pickerOptions.NoUI,
                tooltip = pickerOptions.Tooltip,
                flag = pickerIndex,
            })
            local pickerWrapper = wrap(pickerIndex, picker, 'KeyPicker')
            Options[pickerIndex] = pickerWrapper

            -- SyncToggleState is the Linoria behaviour the recorder expects:
            -- pressing the key flips the toggle itself.
            if pickerOptions.SyncToggleState then
                picker:onClick(function()
                    wrapper:SetValue(not wrapper.Value)
                end)
            end
            return pickerWrapper
        end

        Toggles[index] = wrapper
        return wrapper
    end

    local function publishOption(index, handle, kind)
        local wrapper = wrap(index, handle, kind)
        Options[index] = wrapper
        return wrapper
    end

    -- ── groupbox ──────────────────────────────────────────────

    local Groupbox = {}
    Groupbox.__index = Groupbox

    local function newGroupbox(card)
        return setmetatable({ _card = card, _last = nil }, Groupbox)
    end

    function Groupbox:AddToggle(index, options)
        options = options or {}
        local handle = self._card:addToggle({
            text = options.Text or index,
            default = options.Default,
            tooltip = options.Tooltip,
            flag = index,
            callback = options.Callback,
        })
        handle._card = self._card
        self._last = handle
        return publishToggle(index, handle)
    end

    function Groupbox:AddSlider(index, options)
        options = options or {}
        local handle = self._card:addSlider({
            text = options.Text or index,
            default = options.Default,
            min = options.Min,
            max = options.Max,
            places = options.Rounding,
            step = options.Rounding == 0 and 1 or nil,
            suffix = options.Suffix,
            tooltip = options.Tooltip,
            flag = index,
            callback = options.Callback,
        })
        self._last = handle
        return publishOption(index, handle, 'Slider')
    end

    function Groupbox:AddDropdown(index, options)
        options = options or {}
        local values = options.Values or {}

        -- SpecialType = 'Player' fills itself from the player list, which is
        -- what mm2.lua expects.
        local isPlayers = options.SpecialType == 'Player'
        if isPlayers then
            values = {}
            local players = game:GetService('Players')
            for _, player in ipairs(players:GetPlayers()) do
                values[#values + 1] = player.Name
            end
        end

        local handle = self._card:addDropdown({
            text = options.Text or index,
            values = values,
            default = options.Default,
            multi = options.Multi,
            allowNone = options.AllowNull,
            tooltip = options.Tooltip,
            flag = index,
            callback = options.Callback,
        })
        self._last = handle
        local wrapper = publishOption(index, handle, 'Dropdown')

        if isPlayers then
            local players = game:GetService('Players')
            local function refresh()
                local names = {}
                for _, player in ipairs(players:GetPlayers()) do
                    names[#names + 1] = player.Name
                end
                pcall(function()
                    handle:setValues(names, true)
                end)
            end
            players.PlayerAdded:Connect(refresh)
            players.PlayerRemoving:Connect(function()
                task.defer(refresh)
            end)
        end

        return wrapper
    end

    function Groupbox:AddInput(index, options)
        options = options or {}
        local handle = self._card:addInput({
            text = options.Text or index,
            placeholder = options.Placeholder,
            default = options.Default,
            numeric = options.Numeric,
            min = options.Min,
            max = options.Max,
            maxLength = options.MaxLength,
            tooltip = options.Tooltip,
            flag = index,
            callback = options.Callback or options.Finished,
        })
        self._last = handle
        return publishOption(index, handle, 'Input')
    end

    function Groupbox:AddButton(options, maybeFunc)
        -- Both shapes are in the hub: AddButton({ Text =, Func = }) and the
        -- older AddButton('Text', func).
        if type(options) == 'string' then
            options = { Text = options, Func = maybeFunc }
        end
        options = options or {}
        local handle = self._card:addButton({
            text = options.Text or 'Button',
            tooltip = options.Tooltip,
            confirm = options.DoubleClick,
            callback = options.Func or options.Callback,
        })
        self._last = handle
        -- Linoria returns the button so a second one can be chained onto it;
        -- the hub never chains, but the object is handed back all the same.
        return handle
    end

    function Groupbox:AddLabel(text, wrapText)
        local card = self._card
        local label = card:addLabel(text, { wrap = wrapText })
        local holder = {
            Label = label,
            SetText = function(_, next)
                label:setText(next)
            end,
            SetVisible = function(_, visible)
                label:setVisible(visible)
            end,
        }

        -- AddLabel('Aim Key'):AddKeyPicker(...) is how every keybind in the
        -- hub is declared, so the label has to answer both calls.
        function holder:AddKeyPicker(index, options)
            options = options or {}
            local picker = card:addKeyPicker({
                text = options.Text or text,
                default = options.Default,
                mode = options.Mode,
                noUI = options.NoUI,
                tooltip = options.Tooltip,
                flag = index,
                callback = options.Callback,
                onClick = options.Callback and nil or nil,
            })
            if options.NoUI then
                label:setVisible(false)
            end
            return publishOption(index, picker, 'KeyPicker')
        end

        function holder:AddColorPicker(index, options)
            options = options or {}
            local picker = card:addColorPicker({
                text = options.Text or text,
                default = options.Default,
                transparency = options.Transparency,
                tooltip = options.Tooltip,
                flag = index,
                callback = options.Callback,
            })
            label:setVisible(false)
            return publishOption(index, picker, 'ColorPicker')
        end

        return holder
    end

    --- Rows with the game's own icons, clickable. Nothing in Linoria has
    --- this shape, so it is spelled the way the rest of the shim is rather
    --- than imitating a control that does not exist.
    function Groupbox:AddIconList(options)
        local list = self._card:addIconList(options)
        local holder = {
            List = list,
            SetRows = function(_, rows) list.set(nil, rows) end,
            SetVisible = function(_, visible) list.setVisible(nil, visible) end,
        }
        return holder
    end

    function Groupbox:AddDivider()
        self._card:addDivider()
        return self
    end

    --- Linoria hides the rows inside a dependency box until its condition is
    --- met. Here it is a plain container on the same card: the rows show.
    function Groupbox:AddDependencyBox()
        local box = newGroupbox(self._card)
        function box:SetupDependencies()
            return box
        end
        return box
    end

    -- ── tab ───────────────────────────────────────────────────

    local Tab = {}
    Tab.__index = Tab

    -- Each card gets a tile in the header, tinted by what the card is for.
    -- The feature files pass a plain name, so the tint is derived from that
    -- name rather than added to 200 call sites: the same word always lands on
    -- the same colour, and a name that matches nothing falls back to green.
    local TINT_WORDS = {
        { 'parry', 'good' }, { 'block', 'good' }, { 'dodge', 'warn' },
        { 'attack', 'bad' }, { 'combat', 'bad' }, { 'kill', 'bad' },
        { 'farm', 'warn' }, { 'auto', 'warn' }, { 'drop', 'warn' },
        { 'esp', 'accent' }, { 'visual', 'accent' }, { 'render', 'accent' },
        { 'player', 'accent' }, { 'teleport', 'accent' }, { 'movement', 'accent' },
        { 'spy', 'bad' }, { 'record', 'bad' }, { 'log', 'bad' },
        { 'webhook', 'warn' }, { 'alert', 'warn' }, { 'notif', 'warn' },
        { 'config', 'textDim' }, { 'menu', 'textDim' }, { 'ui', 'textDim' },
        { 'safety', 'good' }, { 'health', 'good' },
    }

    local function tintFor(name)
        local lowered = string.lower(tostring(name or ''))
        for index = 1, #TINT_WORDS do
            local word, key = TINT_WORDS[index][1], TINT_WORDS[index][2]
            if string.find(lowered, word, 1, true) then
                return Theme.color[key]
            end
        end
        return Theme.color.accent
    end

    function Tab:AddLeftGroupbox(name)
        return newGroupbox(self._page:addCard('left', { title = name, tint = tintFor(name) }))
    end

    function Tab:AddRightGroupbox(name)
        return newGroupbox(self._page:addCard('right', { title = name, tint = tintFor(name) }))
    end

    function Tab:_tabbox(side, name)
        local column = side == 'right' and self._page._right or self._page._left
        local order
        if side == 'right' then
            self._page._rightOrder = self._page._rightOrder + 1
            order = self._page._rightOrder
        else
            self._page._leftOrder = self._page._leftOrder + 1
            order = self._page._leftOrder
        end
        local box = Tabbox.new(column, {
            overlay = self._page._overlay,
            order = order,
            title = name,
        })
        self._boxes[#self._boxes + 1] = box
        local shim = { _box = box }
        function shim:AddTab(tabName)
            return newGroupbox(box:addTab(tabName))
        end
        return shim
    end

    function Tab:AddLeftTabbox(name)
        return self:_tabbox('left', name)
    end

    function Tab:AddRightTabbox(name)
        return self:_tabbox('right', name)
    end

    -- ── window ────────────────────────────────────────────────

    local WindowShim = {}
    WindowShim.__index = WindowShim

    --- Name the open section after the game. Call it before the first
    --- AddTab; after that the section exists and keeps the name it was given.
    function WindowShim:SetGameName(name)
        self._gameName = type(name) == 'string' and #name > 0 and name or nil
        return self._gameName
    end

    --- Add a tab.
    -- @param name string
    -- @param section string|nil  which rail group it goes in; defaults to the
    --        game's own group, or Universal for the tabs in the fixed map
    function WindowShim:AddTab(name, section)
        local sectionName = Compat.sectionFor(name, self._gameName, section)
        local section = self._sections[sectionName]
        if not section then
            section = self._window:addSection(sectionName, SECTION_RULES[sectionName])
            self._sections[sectionName] = section
        end
        local page = section:addPage(name, { mark = Compat.markFor(name) })
        local tab = setmetatable({
            _page = page,
            _window = self._window,
            _boxes = {},
            Name = name,
        }, Tab)
        self._tabs[name] = tab
        return tab
    end

    function WindowShim:AddKeyPicker()
        return nil
    end

    --- The live-state row at the top of every page, or nil on a window built
    --- without one. A feature registers its segments through this rather than
    --- reaching into _window, because the Linoria shim is the only window a
    --- feature file is handed.
    function WindowShim:Status()
        if type(self._window.status) ~= 'function' then
            return nil
        end
        return self._window:status()
    end

    -- ── library ───────────────────────────────────────────────

    --- Build the Linoria-shaped library. Hand it the Aurora Library table.
    --- The shim built most recently. wrap() reaches the autosave through this,
    --- because it is defined above build() and cannot see the local.
    Compat.shim = nil

    function Compat.build()
        local shim = {}
        shim.Unloaded = false
        shim.Toggles = Toggles
        shim.Options = Options
        shim.Aurora = Library
        shim.ToggleKeybind = nil
        shim.SaveManager = nil

        local unloadHandlers = {}

        function shim:CreateWindow(options)
            options = options or {}
            local window = Library:CreateWindow({
                Title = options.Title or 'Yazu',
                Subtitle = options.Subtitle,
                Footer = options.Footer,
                AutoShow = options.AutoShow ~= false,
                configFolder = options.ConfigFolder or 'Yazu',
            })
            self.Window = window
            self.AuroraWindow = window

            -- Sections are created on demand, in the order AddTab first names
            -- each one, which is the order main.lua declares the pages in.
            --
            -- There used to be a loop here over a SECTION_ORDER list that set
            -- each name to nil in an empty table, so it ordered nothing and
            -- the comment above it was wrong. The order was always the
            -- declaration order; now that is the only thing claiming to set it.
            local sections = {}

            local windowShim = setmetatable({
                _window = window,
                _sections = sections,
                _tabs = {},
            }, WindowShim)
            self._windowShim = windowShim
            return windowShim
        end

        function shim:Notify(text, duration)
            if type(text) == 'table' then
                duration = text.Time or text.Duration
                text = text.Title or text.Description or text.Text or ''
            end
            return Library:Notify({
                body = tostring(text),
                duration = tonumber(duration) or 4,
            })
        end

        function shim:OnUnload(fn)
            if type(fn) == 'function' then
                unloadHandlers[#unloadHandlers + 1] = fn
            end
        end

        Compat.shim = shim

        -- Silent on purpose. This fires on every control the user touches,
        -- so a toast here is one per click.
        function shim:AttemptSave()
            if self.SaveManager and type(self.SaveManager.Save) == 'function' then
                pcall(self.SaveManager.Save, self.SaveManager, nil, true)
            end
        end

        function shim:Unload()
            if self.Unloaded then
                return
            end
            self.Unloaded = true
            for index = 1, #unloadHandlers do
                pcall(unloadHandlers[index])
            end
            Library:Unload()
        end

        function shim:SetWatermark(text)
            if self._windowShim then
                self._windowShim._window:setWatermark(text)
            end
        end

        function shim:SetMinimised(on)
            if self._windowShim then
                self._windowShim._window:setMinimised(on)
            end
        end

        function shim:SetKeybindListVisibility(on)
            if self._windowShim then
                self._windowShim._window:setKeybindListVisible(on)
            end
        end

        function shim:SetWatermarkVisibility(on)
            if self._windowShim then
                self._windowShim._window:setWatermarkVisible(on)
            end
        end

        function shim:SetToggleKeybind(option)
            -- Accepts the Options entry a keypicker published, and keeps the
            -- window's hotkey in step with it.
            if not option or not self._windowShim then
                return false
            end
            local window = self._windowShim._window
            local function apply(name)
                local key = Enum.KeyCode[tostring(name)]
                if key then
                    window:setHotkey(key)
                end
            end
            apply(option.Value)
            if type(option.OnChanged) == 'function' then
                option:OnChanged(function(value)
                    apply(value)
                end)
            end
            self.ToggleKeybind = option
            return true
        end

        return shim
    end

    -- ── save and theme managers ───────────────────────────────

    --- A stand-in for Linoria's SaveManager, backed by ui/Config.lua.
    function Compat.saveManager()
        local manager = { AutoloadLabel = nil }
        local ignored = {}

        function manager:SetLibrary()
            return self
        end

        function manager:IgnoreThemeSettings()
            return self
        end

        function manager:SetIgnoreIndexes(list)
            if type(list) ~= 'table' then
                return self
            end
            for index = 1, #list do
                ignored[list[index]] = true
                if Library.config then
                    Library.config:ignore(list[index], true)
                end
            end
            return self
        end

        function manager:SetFolder(folder)
            -- Linoria is handed 'Yazu/configs'; Config appends '/configs'
            -- itself, so the tail is stripped rather than nested twice.
            if type(folder) == 'string' and Library.config then
                local base = folder:gsub('/configs$', '')
                if base ~= Library.config.folder then
                    warn('[yazu-ui] config folder is ' .. Library.config.folder
                        .. ', SetFolder asked for ' .. base)
                end
            end
            return self
        end

        function manager:BuildConfigSection(tab)
            if not tab or not tab._page then
                return nil
            end
            return Library:BuildConfigCard(tab._page, 'right')
        end

        function manager:Save(name, silent)
            if not Library.config then
                return false, 'no config'
            end
            return Library.config:save(name, silent)
        end

        function manager:Load(name)
            if not Library.config then
                return false, 'no config'
            end
            return Library.config:load(name, false)
        end

        function manager:Delete(name)
            if not Library.config then
                return false, 'no config'
            end
            return Library.config:delete(name)
        end

        function manager:RefreshConfigList()
            if not Library.config then
                return {}
            end
            return Library.config:list()
        end

        function manager:LoadAutoloadConfig()
            if not Library.config then
                return nil
            end
            return Library.config:runAutoload()
        end

        function manager:SetAutoloadConfig(name)
            if not Library.config then
                return false
            end
            return Library.config:setAutoload(name)
        end

        function manager:GetAutoloadConfig()
            if not Library.config then
                return nil
            end
            return Library.config:getAutoload()
        end

        function manager:IsIgnored(index)
            return ignored[index] == true
        end

        return manager
    end

    --- Linoria's ThemeManager, reduced to what the hub calls. Aurora has one
    --- look; only the accent moves, and that lives on the config.
    function Compat.themeManager()
        local manager = {}

        function manager:SetLibrary()
            return self
        end

        function manager:SetFolder()
            return self
        end

        function manager:ApplyToTab(tab)
            if not tab or not tab._page then
                return nil
            end
            local card = tab._page:addCard('left', { title = 'Appearance' })
            card:addInput({
                text = 'Accent (hex)',
                placeholder = Theme.accentHex(),
                default = Theme.accentHex(),
                maxLength = 7,
                callback = function(value)
                    local colour = Theme.fromHex(value)
                    if colour then
                        Theme.setAccent(colour)
                    end
                end,
            })
            card:addLabel('One accent colour drives the whole menu: rail dot, '
                .. 'toggles, sliders, tiles and every glow.')
            return card
        end

        function manager:ApplyToGroupbox()
            return nil
        end

        return manager
    end

    return Compat
end
