-- ================================================================
--  Yazu UI | ui/init.lua
--  Assembles the library and hands back one table.
--
--  Usage from the hub loader:
--      local Library = load('ui/init.lua')(load)
--      local Window  = Library:CreateWindow({ Title = 'Yazu', Subtitle = '0.02' })
--      local main    = Window:addSection('Main')
--      local home    = main:addPage('Home')
--      local card    = home:addCard('left', { title = 'Status' })
--      card:addToggle({ text = 'Auto farm', flag = 'farm_enabled' })
--
--  `load(path)` is the hub's own loader: it fetches the file from the repo
--  and runs it. Passing it in means this library has no opinion about where
--  it is hosted, and a local test harness can hand in its own reader.
-- ================================================================

return function(load)
    assert(type(load) == 'function', '[yazu-ui] init expects the hub loader function')

    local Theme = load('ui/Theme.lua')
    local Util = load('ui/Util.lua')
    local Glyph = load('ui/Glyph.lua')(Util)
    local Icons = load('ui/Icons.lua')(Util)
    local Primitives = load('ui/Primitives.lua')(Theme, Util)
    local Notify = load('ui/Notify.lua')(Theme, Util, Primitives, Glyph)

    local Widgets = {
        Button = load('ui/widgets/Button.lua')(Theme, Util, Primitives, Glyph),
        Toggle = load('ui/widgets/Toggle.lua')(Theme, Util, Primitives, Glyph),
        Slider = load('ui/widgets/Slider.lua')(Theme, Util, Primitives, Glyph),
        Input = load('ui/widgets/Input.lua')(Theme, Util, Primitives, Glyph),
        Dropdown = load('ui/widgets/Dropdown.lua')(Theme, Util, Primitives, Glyph),
        KeyPicker = load('ui/widgets/KeyPicker.lua')(Theme, Util, Primitives, Glyph),
        ColorPicker = load('ui/widgets/ColorPicker.lua')(Theme, Util, Primitives, Glyph),
    }

    local RawCard = load('ui/Card.lua')(Theme, Util, Primitives, Glyph, Widgets)
    local ConfigClass = load('ui/Config.lua')(Theme, Util)

    local Library = {}
    Library.version = '1.0.0'
    Library.Theme = Theme
    Library.Util = Util
    Library.Glyph = Glyph
    Library.Icons = Icons
    Library.Primitives = Primitives
    Library.Widgets = Widgets
    -- Library.Notify is also the method that posts a toast, defined further
    -- down, and the method wins. So the module itself is exposed under a name
    -- of its own; anything reading Library.Notify as a table was reading the
    -- function and silently getting nothing.
    Library.NotifyModule = Notify
    Library.config = nil
    Library.window = nil

    -- ── flag capture ──────────────────────────────────────────
    -- Any widget created with a .flag is registered with the live config, so
    -- a feature file never has to touch the config object itself.

    local FLAGGED_CARD_METHODS = {
        'addToggle', 'addSlider', 'addDropdown', 'addInput', 'addKeyPicker', 'addColorPicker',
    }

    local function captureFlag(options, handle)
        if Library.config and options and type(options.flag) == 'string' then
            Library.config:register(options.flag, handle)
        end
        return handle
    end

    local Card = setmetatable({}, { __index = RawCard })

    function Card.new(parent, options)
        local card = RawCard.new(parent, options)
        for index = 1, #FLAGGED_CARD_METHODS do
            local name = FLAGGED_CARD_METHODS[index]
            local original = card[name]
            if type(original) == 'function' then
                card[name] = function(selfCard, widgetOptions)
                    return captureFlag(widgetOptions, original(selfCard, widgetOptions))
                end
            end
        end
        return card
    end

    local RawPage = load('ui/Page.lua')(Theme, Util, Primitives, Glyph, Card)
    local Page = setmetatable({}, { __index = RawPage })

    function Page.new(parent, options)
        local page = RawPage.new(parent, options)
        local originalTile = page.addTile
        if type(originalTile) == 'function' then
            page.addTile = function(selfPage, tileOptions)
                return captureFlag(tileOptions, originalTile(selfPage, tileOptions))
            end
        end
        return page
    end

    local StatusStrip = load('ui/StatusStrip.lua')(Theme, Util, Primitives)
    local WindowClass = load('ui/Window.lua')(Theme, Util, Primitives, Glyph, Page, Notify, Icons, StatusStrip)
    local Tabbox = load('ui/Tabbox.lua')(Theme, Util, Primitives, Glyph, Card)

    Library.Card = Card
    Library.Page = Page
    Library.Window = WindowClass
    Library.StatusStrip = StatusStrip
    Library.Config = ConfigClass
    Library.Tabbox = Tabbox

    -- ── window ────────────────────────────────────────────────

    --- Options are accepted in both casings so an existing Linoria-style call
    --- site keeps working: Title/title, Subtitle/subtitle, and so on.
    -- @return the Window
    function Library:CreateWindow(options)
        options = options or {}

        local resolved = {
            title = options.title or options.Title or 'Yazu',
            subtitle = options.subtitle or options.Subtitle or '',
            footer = options.footer or options.Footer or '',
            width = options.width or options.Width,
            height = options.height or options.Height,
            hotkey = options.hotkey or options.Hotkey or options.MenuKeybind,
            accent = options.accent or options.Accent,
            blur = options.blur or options.Blur,
            blurSize = options.blurSize or options.BlurSize,
            notifySide = options.notifySide or options.NotifySide,
            visible = options.visible,
            -- The live-state row is on unless a call site asks for it off, so
            -- an existing Linoria-style call gets it without being changed.
            statusStrip = options.statusStrip ~= false and options.StatusStrip ~= false,
            statusInterval = options.statusInterval or options.StatusInterval,
        }
        if resolved.visible == nil then
            resolved.visible = options.AutoShow
        end

        local window = WindowClass.new(resolved)
        self.window = window

        local configFolder = options.configFolder or options.ConfigFolder or options.Folder or 'yazu'
        self.config = ConfigClass.new({
            folder = configFolder,
            onStatus = function(text, kind)
                window:notify({ title = 'Config', body = text, kind = kind, duration = 4 })
            end,
        })

        if not self.config.io.ok then
            -- Said once, where it will be read, instead of failing at the
            -- first save hours later.
            warn('[yazu-ui] config disabled: ' .. tostring(self.config.lastError))
        end

        return window
    end

    --- Post a toast without holding the window.
    function Library:Notify(options)
        if type(options) == 'string' then
            options = { body = options }
        end
        if not self.window then
            warn('[yazu-ui] Notify called before CreateWindow')
            return nil
        end
        return self.window:notify(options)
    end

    function Library:SetWatermark(text)
        if self.window then self.window:setWatermark(text) end
    end

    function Library:SetWatermarkVisibility(on)
        if self.window then self.window:setWatermarkVisible(on) end
    end

    --- The floating keybind list. Obsidian calls this the KeybindMenu.
    --- Roll the window up to its title bar, or back down.
    function Library:SetMinimised(on)
        if self.window then return self.window:setMinimised(on) end
        return nil
    end

    function Library:ToggleMinimised()
        if self.window then return self.window:setMinimised(not self.window:isMinimised()) end
        return nil
    end

    function Library:SetKeybindListVisibility(on)
        if self.window then self.window:setKeybindListVisible(on) end
    end

    --- Obsidian calls this SetDPIScale and takes a percentage; both names are
    --- here so a config written against either one loads.
    function Library:SetScale(value)
        if self.window then return self.window:setScale(value) end
        return nil
    end

    function Library:SetDPIScale(value)
        return Library:SetScale(value)
    end

    -- ── tab marks ─────────────────────────────────────────────

    --- Pull the tab marks into the executor's workspace folder.
    -- Runs off the main thread: sixteen HTTP requests at boot would stall the
    -- window for a second or two, and every call site already falls back to a
    -- drawn Glyph while this is in flight. After the first run the files are
    -- on disk and this costs nothing.
    --
    -- Nothing here can raise. An executor with no getcustomasset, a blocked
    -- CDN or a read-only workspace all end the same way: the drawn marks stay
    -- and one line goes to the console saying which.
    --
    -- @param httpGet function(url) -> string  injected so tests can drive it
    -- @param onDone  function(got, total, errs)|nil
    function Library:LoadIcons(httpGet, onDone)
        if type(httpGet) ~= 'function' then
            return false, 'no http'
        end
        local scope = (type(getgenv) == 'function' and getgenv()) or _G
        local env, missing = Icons.resolveEnv(scope)
        if not env then
            warn('[yazu-ui] tab marks: this executor has no ' .. tostring(missing)
                .. ', drawing them instead')
            if onDone then pcall(onDone, 0, #Icons.ORDER, { _env = missing }) end
            return false, missing
        end
        task.spawn(function()
            local got, total, errs = Icons.fetchAll(env, httpGet)
            if got == total then
                print(string.format('[yazu-ui] tab marks: %d of %d loaded from %s',
                    got, total, Icons.FOLDER))
            else
                local first
                for name, why in pairs(errs) do
                    first = tostring(name) .. ' (' .. tostring(why) .. ')'
                    break
                end
                warn(string.format('[yazu-ui] tab marks: %d of %d loaded, first failure %s',
                    got, total, tostring(first)))
            end
            -- Rows built before the fetch finished are still showing a dot.
            if self.window and self.window.refreshMarks then
                pcall(function() self.window:refreshMarks() end)
            end
            if onDone then pcall(onDone, got, total, errs) end
        end)
        return true
    end

    --- A mark for a tab, or nil when it has not loaded. The caller falls back
    --- to Glyph; this never substitutes a mark of its own.
    function Library:Mark(name, size, colour)
        return Icons.image(name, size, colour)
    end

    --- Toast width in pixels, 120 to 300. Returns the width actually applied,
    --- or nil when no window is open yet.
    function Library:SetNotifyWidth(px)
        if self.window and self.window.notifications then
            return self.window.notifications:setWidth(px)
        end
        return nil
    end

    --- How many toasts may sit on screen at once, 1 to 6.
    function Library:SetNotifyStack(n)
        if self.window and self.window.notifications then
            return self.window.notifications:setMaxLive(n)
        end
        return nil
    end

    function Library:SetAccent(colour)
        if type(colour) == 'string' then
            colour = Theme.fromHex(colour)
        end
        if typeof(colour) ~= 'Color3' then
            return false
        end
        Theme.setAccent(colour)
        return true
    end

    function Library:Toggle()
        if self.window then
            self.window:toggle()
        end
    end

    function Library:SetVisible(visible)
        if self.window then
            self.window:setVisible(visible)
        end
    end

    --- Build the standard config card on a page. Returns the card, or nil when
    --- there is no config (no window yet).
    function Library:BuildConfigCard(page, side)
        if not self.config then
            return nil
        end
        return self.config:buildCard(page, side)
    end

    --- Load the autoload config, if one is set. Call it once, after every page
    --- and widget exists -- a flag registered later will not be filled in.
    function Library:RunAutoload()
        if not self.config then
            return nil
        end
        return self.config:runAutoload()
    end

    --- The Linoria surface, for feature files written against the old library.
    --- Loaded on demand so a script that does not need it does not pay for it.
    function Library:Compat()
        if not self._compat then
            self._compat = load('ui/Compat.lua')(self)
        end
        return self._compat
    end

    function Library:Unload()
        if self.window then
            pcall(function()
                self.window:destroy()
            end)
            self.window = nil
        end
        self.config = nil
    end

    return Library
end
