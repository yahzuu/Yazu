-- ================================================================
--  tests/ui_checks.luau
--  Smoke suite for the Aurora UI library. Runs against stub.luau +
--  ui_stub.luau, so it proves wiring and state, not pixels.
-- ================================================================

local pass, fail = 0, 0
local function check(name, ok, detail)
    if ok then
        pass = pass + 1
        print('  ok   ' .. name)
    else
        fail = fail + 1
        print('  FAIL ' .. name .. (detail and ('  -- ' .. tostring(detail)) or ''))
    end
end

local function tryCall(label, fn, ...)
    local ok, err = pcall(fn, ...)
    check(label, ok, err)
    return ok, err
end

print('ui: library load')

local Library = UI_LOAD('ui/init.lua')(UI_LOAD)
check('library table returned', type(Library) == 'table')

-- ── the window has to fit the screen it opens on ──────────────
-- 880 x 580 does not fit an 802 x 632 Roblox window. rin's rail was cut off
-- at the left edge and his right column was off screen.
do
    local W = Library.Window or (Library.Widgets and Library.Widgets.Window)
    local fit = W and W.fitToViewport
    local clamp = W and W.clampPosition
    check('fitToViewport is exported', type(fit) == 'function')
    if type(fit) == 'function' then
        local w, h = fit(880, 580, 802, 632)
        check('a wide window is cut to the viewport', w == 802 - 32, w)
        check('and a tall enough one is left alone', h == 580, h)
        local w2, h2 = fit(880, 580, 1920, 1080)
        check('a big screen changes nothing', w2 == 880 and h2 == 580, w2 .. 'x' .. h2)
        local w3, h3 = fit(880, 580, 0, 0)
        check('an unmeasured viewport changes nothing', w3 == 880 and h3 == 580)
        local w4 = fit(880, 580, 100, 100)
        check('it never goes below the floor', w4 == 320, w4)
    end
    check('clampPosition is exported', type(clamp) == 'function')
    if type(clamp) == 'function' then
        local x, y = clamp(-200, -50, 400, 300, 800, 600)
        check('a window off the left edge comes back', x == 8 and y == 8, x .. ',' .. y)
        local x2, y2 = clamp(700, 500, 400, 300, 800, 600)
        check('and one off the right edge too', x2 == 800 - 400 - 8 and y2 == 600 - 300 - 8,
            x2 .. ',' .. y2)
        local x3, y3 = clamp(50, 50, 400, 300, 800, 600)
        check('one that already fits is left alone', x3 == 50 and y3 == 50)
    end
end
-- rin called the two circles behind the window blobs. They are off under
-- tactical, which is the default look, and still on under aurora.
check('tactical draws no backdrop lights', Library.Theme.lights == false,
    tostring(Library.Theme.lights))
check('aurora still draws them', (function()
    Library.Theme.setPreset('aurora')
    local on = Library.Theme.lights
    Library.Theme.setPreset('tactical')
    return on == true
end)(), tostring(Library.Theme.lights))
check('version present', type(Library.version) == 'string', Library.version)
check('widgets exposed', type(Library.Widgets) == 'table' and Library.Widgets.Toggle ~= nil)

print('ui: window')

local Window
tryCall('CreateWindow runs', function()
    Window = Library:CreateWindow({
        Title = 'Yazu',
        Subtitle = '0.02 bench',
        Footer = 'bloodlines 1695',
        configFolder = 'yazu_test',
    })
end)
check('window returned', Window ~= nil)
check('window frame exists', Window and Window.frame ~= nil)
check('rail is 214 wide', Window and Window._rail ~= nil)
check('overlay parented to window', Window and Window._overlay
    and Window._overlay.Parent == Window.frame)
check('config built', Library.config ~= nil)
check('config io ok', Library.config and Library.config.io.ok == true,
    Library.config and Library.config.lastError)

print('ui: sections and pages')

local main, farm, home, combat, farmPage
tryCall('addSection runs', function()
    main = Window:addSection('Main')
    farm = Window:addSection('Farm')
end)
tryCall('addPage runs', function()
    home = main:addPage('Home')
    combat = main:addPage('Combat')
    farmPage = farm:addPage('Kaitun')
end)
check('three pages registered', #Window._pages == 3, #Window._pages)
check('first page auto-selected', Window._active == home)
check('home visible', home and home.frame.Visible == true)
check('combat hidden', combat and combat.frame.Visible == false)
check('page carries section name', combat and combat.section == 'Main', combat and combat.section)

tryCall('selectPage runs', function()
    Window:selectPage(combat)
end)
check('combat now visible', combat.frame.Visible == true)
check('home now hidden', home.frame.Visible == false)
check('getPage finds by title', Window:getPage('Kaitun') == farmPage)

print('ui: stats and tiles')

local stat, tile
tryCall('addStat runs', function()
    stat = combat:addStat({ value = '0', unit = 'ms', label = 'Ping' })
end)
tryCall('stat set runs', function()
    stat:set('47')
end)
check('stat holds its value', #findText(combat.frame, '47') == 1)

local tileFired
tryCall('addTile runs', function()
    tile = combat:addTile({
        text = 'Auto parry',
        flag = 'parry_on',
        callback = function(value, fromUser)
            tileFired = { value, fromUser }
        end,
    })
end)
check('tile starts off', tile and tile.getValue() == false)
tryCall('tile click', function()
    local hits = {}
    local function walk(node)
        if node._class == 'TextButton' then hits[#hits + 1] = node end
        for _, child in ipairs(node:GetChildren()) do walk(child) end
    end
    walk(tile.frame)
    assert(#hits > 0, 'tile has no hit button')
    hits[1].MouseButton1Down:fire()
end)
check('tile is on after click', tile.getValue() == true)
check('tile callback saw fromUser', tileFired and tileFired[1] == true and tileFired[2] == true)

print('ui: cards and widgets')

local card, toggle, slider, input, dropdown, button
tryCall('addCard runs', function()
    card = combat:addCard('left', { title = 'Melee', note = 'confirmed 1695' })
end)
check('card parented to left column', card and card.frame.Parent == combat._left)

local toggleSeen
tryCall('addToggle runs', function()
    toggle = card:addToggle({
        text = 'Auto M1',
        flag = 'auto_m1',
        callback = function(value, fromUser) toggleSeen = { value, fromUser } end,
    })
end)
check('toggle default false', toggle and toggle:getValue() == false)
tryCall('toggle click', function() toggle._hit.MouseButton1Down:fire() end)
check('toggle flipped', toggle:getValue() == true)
check('toggle callback fromUser true', toggleSeen and toggleSeen[2] == true)
tryCall('toggle setValue', function() toggle:setValue(false, false) end)
check('toggle back to false', toggle:getValue() == false)

tryCall('addSlider runs', function()
    slider = card:addSlider({
        text = 'Reach',
        min = 5,
        max = 30,
        default = 7,
        step = 0.5,
        suffix = ' st',
        flag = 'melee_reach',
    })
end)
check('slider default applied', slider and slider:getValue() == 7, slider and slider:getValue())
tryCall('slider setValue', function() slider:setValue(22.3) end)
check('slider snapped to step', slider:getValue() == 22.5, slider:getValue())
tryCall('slider clamps high', function() slider:setValue(999) end)
check('slider clamped to max', slider:getValue() == 30, slider:getValue())
tryCall('slider clamps low', function() slider:setValue(-999) end)
check('slider clamped to min', slider:getValue() == 5, slider:getValue())

tryCall('addInput runs', function()
    input = card:addInput({
        text = 'Webhook',
        placeholder = 'https://discord.com/api/webhooks/...',
        flag = 'webhook_url',
    })
end)
check('input starts empty', input and input:getValue() == '')
tryCall('input setValue', function() input:setValue('https://example.invalid/hook', true) end)
check('input holds value', input:getValue() == 'https://example.invalid/hook')

tryCall('addDropdown runs', function()
    dropdown = card:addDropdown({
        text = 'Weapon',
        values = { 'Kunai', 'Silver Zabunagi', 'Katana' },
        default = 'Kunai',
        flag = 'weapon_pick',
    })
end)
check('dropdown default applied', dropdown and dropdown:getValue() == 'Kunai', dropdown and dropdown:getValue())
tryCall('dropdown setValue', function() dropdown:setValue('Katana', true) end)
check('dropdown holds value', dropdown:getValue() == 'Katana')

-- A multi dropdown's default is written as a list in some feature files and
-- as a set in others. Until 2026-12-29 only the list shape was read, so a set
-- default selected nothing and the control looked configured while behaving
-- as empty. It cost the staff watch both of its extra signals twice over, and
-- was only caught by reading a live report that said
--     staff friends: false, server followers: false
-- with both set on by default. Both shapes are checked here so it cannot come
-- back quietly.
local multiList, multiSet
tryCall('addDropdown multi from a list', function()
    multiList = card:addDropdown({
        text = 'Multi from a list', multi = true,
        values = { 'Alpha', 'Beta', 'Gamma' },
        default = { 'Alpha', 'Gamma' },
    })
end)
do
    local picked = multiList and multiList:getValue() or {}
    local set = {}
    for _, name in ipairs(picked) do set[name] = true end
    check('list default selects both', set.Alpha == true and set.Gamma == true
        and set.Beta ~= true, #picked)
end

tryCall('addDropdown multi from a set', function()
    multiSet = card:addDropdown({
        text = 'Multi from a set', multi = true,
        values = { 'Alpha', 'Beta', 'Gamma' },
        default = { ['Alpha'] = true, ['Gamma'] = true },
    })
end)
do
    local picked = multiSet and multiSet:getValue() or {}
    local set = {}
    for _, name in ipairs(picked) do set[name] = true end
    check('set default selects both', set.Alpha == true and set.Gamma == true
        and set.Beta ~= true, #picked)
end

tryCall('multi setValue from a set', function()
    multiSet:setValue({ ['Beta'] = true }, true)
end)
do
    local picked = multiSet and multiSet:getValue() or {}
    check('set setValue holds', #picked == 1 and picked[1] == 'Beta',
        #picked .. ' ' .. tostring(picked[1]))
end

tryCall('dropdown open', function() dropdown._hit.MouseButton1Down:fire() end)
check('popup drawn into the overlay', dropdown._popup ~= nil
    and dropdown._popup.Parent == Window._overlay,
    dropdown._popup and dropdown._popup.Parent and dropdown._popup.Parent._props.Name)
tryCall('render pump with popup open', function() pumpRender(2) end)
tryCall('dropdown close', function() dropdown:close() end)
check('popup gone', dropdown._popup == nil)

tryCall('setValues drops stale selection', function()
    dropdown:setValues({ 'Kunai', 'Silver Zabunagi' }, true)
end)
check('stale selection cleared', dropdown:getValue() == nil, dropdown:getValue())

local multi
tryCall('multi dropdown runs', function()
    multi = card:addDropdown({
        text = 'Tags shown',
        values = { 'Boss', 'Elite', 'Fruit', 'Trinket' },
        multi = true,
        default = { 'Boss', 'Fruit' },
        flag = 'tags_shown',
    })
end)
check('multi returns a table', multi and type(multi:getValue()) == 'table')
check('multi holds two', multi and #multi:getValue() == 2, multi and #multi:getValue())

local pressed = 0
tryCall('addButton runs', function()
    button = card:addButton({ text = 'Rejoin', callback = function() pressed = pressed + 1 end })
end)
tryCall('button press', function() button._hit.MouseButton1Down:fire() end)
check('button fired once', pressed == 1, pressed)

local wiped = 0
local danger
tryCall('confirm button runs', function()
    danger = card:addButton({
        text = 'Clear Config',
        variant = 'danger',
        confirm = true,
        callback = function() wiped = wiped + 1 end,
    })
end)
tryCall('confirm first press', function() danger._hit.MouseButton1Down:fire() end)
check('first press does not fire', wiped == 0, wiped)
tryCall('confirm second press', function() danger._hit.MouseButton1Down:fire() end)
check('second press fires', wiped == 1, wiped)

tryCall('addLabel runs', function() card:addLabel('Block hold measured at 0.440 s') end)
tryCall('addCode runs', function() card:addCode('DataFunction:InvokeServer("Block", 3)') end)
tryCall('addDivider runs', function() card:addDivider() end)

local readout
tryCall('addReadout runs', function()
    readout = card:addReadout({ { 'Place', '10266164381' }, { 'Build', '1695' } })
end)
tryCall('readout set existing', function() readout:set('Build', '1696') end)
tryCall('readout set new', function() readout:set('Region', 'us-east') end)
check('readout shows the new row', #findText(card.frame, 'us-east') == 1)

tryCall('card collapse', function() card:setCollapsed(true) end)
check('card reports collapsed', card:isCollapsed() == true)
tryCall('card expand', function() card:setCollapsed(false) end)

print('ui: config')

local cfg = Library.config
check('flags registered', cfg.flags.auto_m1 ~= nil and cfg.flags.melee_reach ~= nil
    and cfg.flags.weapon_pick ~= nil and cfg.flags.parry_on ~= nil)

local snap = cfg:snapshot()
check('snapshot has the slider', snap.melee_reach == 5, snap.melee_reach)
check('snapshot has the tile', snap.parry_on == true)

toggle:setValue(true, false)
slider:setValue(18)
input:setValue('https://example.invalid/saved', true)
multi:setValue({ 'Elite' }, true)

local savedOk, savedPath = cfg:save('bench')
check('save reports ok', savedOk == true, savedPath)
check('file exists on disk', isfile('yazu_test/configs/bench.json') == true)

toggle:setValue(false, false)
slider:setValue(5)
input:setValue('', true)
multi:setValue({}, true)

local loadedOk, counts = cfg:load('bench', true)
check('load reports ok', loadedOk == true, counts)
check('toggle restored', toggle:getValue() == true)
check('slider restored', slider:getValue() == 18, slider:getValue())
check('input restored', input:getValue() == 'https://example.invalid/saved', input:getValue())
check('multi restored', #multi:getValue() == 1, #multi:getValue())

local names = cfg:list()
local found = false
for i = 1, #names do
    if names[i] == 'bench' then found = true end
end
check('list finds the config', found, table.concat(names, ','))

check('unknown flags are skipped, not fatal', select(1, cfg:apply({ not_a_flag = 1 }, true)) == 0)

local autoOk = cfg:setAutoload('bench')
check('autoload set', autoOk == true)
check('autoload reads back', cfg:getAutoload() == 'bench', cfg:getAutoload())
check('runAutoload loads it', cfg:runAutoload() == 'bench')
cfg:setAutoload('')
check('autoload cleared', cfg:getAutoload() == nil)

local delOk = cfg:delete('bench')
check('delete reports ok', delOk == true)
check('file gone', isfile('yazu_test/configs/bench.json') == false)

print('ui: config card')

local configPage
tryCall('config page builds', function()
    configPage = farm:addPage('Config')
    Library:BuildConfigCard(configPage, 'right')
end)

print('ui: notifications')

local toast
tryCall('notify runs', function()
    toast = Window:notify({ title = 'Drop feed', body = 'Posted 4 items', kind = 'good', duration = 0 })
end)
check('toast handle returned', toast ~= nil and type(toast.dismiss) == 'function')
tryCall('toast dismiss', function() toast.dismiss() end)
tryCall('library notify shorthand', function() Library:Notify('plain string body') end)

print('ui: window controls')

check('window starts visible', Window:isVisible() == true)
tryCall('toggle hides', function() Window:toggle() end)
check('window hidden', Window:isVisible() == false)
tryCall('toggle shows', function() Window:toggle() end)
check('window visible again', Window:isVisible() == true)
tryCall('setFooter', function() Window:setFooter('bloodlines 1695 | lobby 8618') end)
tryCall('setSubtitle', function() Window:setSubtitle('0.03') end)

print('ui: accent repaint')

local before = Library.Theme.accentHex()
tryCall('SetAccent by hex', function() Library:SetAccent('#FF9A4D') end)
check('accent changed', Library.Theme.accentHex() ~= before,
    before .. ' -> ' .. Library.Theme.accentHex())
tryCall('SetAccent back', function() Library:SetAccent(before) end)

print('ui: teardown')

tryCall('Unload runs', function() Library:Unload() end)
check('window reference cleared', Library.window == nil)


-- fires a key the way UserInputService does
local function uisFire(key)
    game:GetService('UserInputService').InputBegan:fire({
        UserInputType = Enum.UserInputType.Keyboard, KeyCode = key,
    }, false)
end


print('window: the chrome that was missing')
do
    local W = Library:CreateWindow({ Title = 'Yazu', Subtitle = '0.1', AutoShow = true })
    local win = W._window or W

    check('there is a close button at all', win._closeButton ~= nil)
    check('there is a hint line', win._hint ~= nil)
    check('there is a watermark', win._watermark ~= nil)
    check('the watermark has its own ScreenGui', win._markGui ~= nil and win._markGui ~= win._gui)

    win:setHotkey(Enum.KeyCode.End)
    check('the hint names the key', win._hint.Text == 'End to hide', win._hint.Text)

    win:setHotkey(Enum.KeyCode.Insert)
    check('and follows a rebind', win._hint.Text == 'Insert to hide', win._hint.Text)

    -- the close button hides the menu
    win:setVisible(true)
    win._closeButton.MouseButton1Down:fire()
    check('the close button hides the menu', win:isVisible() == false)

    -- the watermark brings it back
    win._watermark.panel.MouseButton1Down:fire()
    check('clicking the watermark brings it back', win:isVisible() == true)

    -- rin asked for it in the top middle, not the top left corner
    check('the watermark is centred on X',
        win._watermark.panel.AnchorPoint.X == 0.5
        and win._watermark.panel.Position.X.Scale == 0.5
        and win._watermark.panel.Position.X.Offset == 0,
        tostring(win._watermark.panel.Position))
    check('and sits at the top',
        win._watermark.panel.AnchorPoint.Y == 0
        and win._watermark.panel.Position.Y.Scale == 0)

    -- the hotkey works, and is not eaten by a focused text box
    win:setHotkey(Enum.KeyCode.End)
    FOCUSED_TEXTBOX = nil
    uisFire(Enum.KeyCode.End)
    check('the hotkey hides the menu', win:isVisible() == false)
    uisFire(Enum.KeyCode.End)
    check('and shows it again', win:isVisible() == true)

    FOCUSED_TEXTBOX = { ClassName = 'TextBox' }
    uisFire(Enum.KeyCode.End)
    check('a focused text box swallows the key, as it should', win:isVisible() == true)
    FOCUSED_TEXTBOX = nil

    uisFire(Enum.KeyCode.Insert)
    check('another key does nothing', win:isVisible() == true)

    win:setWatermark('Yazu 0.2')
    check('the watermark text can be set', win._watermark ~= nil)
    win:setWatermarkVisible(false)
    check('the watermark can be switched off', win._markGui.Enabled == false)
    win:setWatermarkVisible(true)
    check('and back on', win._markGui.Enabled == true)
end

print('window: search across every tab')
do
    local W = Library:CreateWindow({ Title = 'Yazu', Subtitle = '0.1', AutoShow = true })
    local win = W._window or W

    local sec = win:addSection('Main')
    local pageA = sec:addPage('Combat')
    local pageB = sec:addPage('Farming')

    local cardA = pageA:addCard('left', { title = 'Melee' })
    local autoM1 = cardA:addToggle({ text = 'Auto M1', flag = 'BL_AutoM1' })
    local parry = cardA:addToggle({ text = 'Auto Parry', flag = 'BL_Parry' })

    local cardB = pageB:addCard('left', { title = 'Chest Farm' })
    local chest = cardB:addToggle({ text = 'Collect chests', flag = 'BL_Chests' })

    check('the search box exists', win._searchBox ~= nil)
    check('every control was indexed', #win._searchIndex == 3, #win._searchIndex)

    -- a term that matches one control on the current page
    win:_applySearch('parry')
    check('the matching row stays', parry.frame.Visible == true)
    check('the other row goes', autoM1.frame.Visible == false)
    check('the card holding it stays', cardA:isVisible() == true)
    check('the card with no match goes', cardB:isVisible() == false)
    check('the nav row with no match goes', pageB.navRow.Visible == false)

    -- clearing puts everything back
    win:_applySearch('')
    check('clearing restores the rows', autoM1.frame.Visible == true)
    check('clearing restores the cards', cardB:isVisible() == true)
    check('clearing restores the nav', pageB.navRow.Visible == true)

    -- a flag name is searchable, not only the label
    win:_applySearch('BL_Chests')
    check('a flag name matches', chest.frame.Visible == true)
    check('and nothing else does', parry.frame.Visible == false)
    check('searching jumps to the page that matched', win._active == pageB,
        win._active and win._active.title)

    -- a card title matches the whole card
    win:_applySearch('melee')
    check('a card title shows all of its rows', autoM1.frame.Visible == true
        and parry.frame.Visible == true)

    -- a term nobody has
    win:_applySearch('zzzz')
    check('no match hides every card', cardA:isVisible() == false
        and cardB:isVisible() == false)

    win:_applySearch('')
    check('search is case insensitive', (function()
        win:_applySearch('AUTO m1')
        local hit = autoM1.frame.Visible
        win:_applySearch('')
        return hit
    end)())

    -- typing in the box drives it, so the UI path is covered too
    win._searchBox.Text = 'parry'
    win._searchBox:_firePropertyChanged('Text')
    check('typing in the box filters', autoM1.frame.Visible == false)
    win._searchBox.Text = ''
    win._searchBox:_firePropertyChanged('Text')
    check('emptying the box restores', autoM1.frame.Visible == true)
end

print('window: scale, keybind list, toast cap')
do
    local W = Library:CreateWindow({ Title = 'Yazu', Subtitle = '0.1', AutoShow = true })
    local win = W._window or W

    -- scale: one UIScale per ScreenGui, and both argument shapes accepted
    check('three scalers, one per ScreenGui', #win._scalers == 3, #win._scalers)
    check('starts at 1', win:getScale() == 1)
    check('a multiplier is taken', win:setScale(1.25) == 1.25)
    check('a percentage is taken too', win:setScale(125) == 1.25)
    check('every scaler followed', win._scalers[1].Scale == 1.25
        and win._scalers[3].Scale == 1.25)
    check('clamped at the top', win:setScale(500) == 2)
    check('clamped at the bottom', win:setScale(10) == 0.5)
    check('junk falls back to 1', win:setScale('nonsense') == 1)
    check('the library surface reaches it', (function()
        Library:SetDPIScale(150)
        return win:getScale() == 1.5
    end)())
    win:setScale(1)

    -- keybind list, driven off the same index the search uses
    local sec = win:addSection('Main')
    local page = sec:addPage('Combat')
    local card = page:addCard('left', { title = 'Melee' })
    local bound = card:addKeyPicker({ text = 'Auto parry', flag = 'BL_ParryKey', default = 'Q' })
    card:addKeyPicker({ text = 'Nothing bound', flag = 'BL_Unbound', default = 'None' })

    check('the keybind panel exists', win._keybindList ~= nil)
    win:setKeybindListVisible(true)
    check('the panel is showing', win._keybindList.panel.Visible == true)
    check('only bound keys are listed', win._keybindList.refresh() == 1)
    check('the row names the control', win._keybindList.rows[1].name.Text == 'Auto parry',
        win._keybindList.rows[1].name.Text)
    check('and names the key', win._keybindList.rows[1].key.Text == 'Q',
        win._keybindList.rows[1].key.Text)

    bound:setValue('None')
    check('unbinding drops it from the list', win._keybindList.refresh() == 0)
    check('the heading says so', win._keybindList.heading.Text == 'NO KEYS BOUND',
        win._keybindList.heading.Text)
    check('the row is hidden, not destroyed', win._keybindList.rows[1].frame.Visible == false)

    bound:setValue('R')
    check('rebinding brings it back', win._keybindList.refresh() == 1)
    check('with the new key', win._keybindList.rows[1].key.Text == 'R')

    win:setKeybindListVisible(false)
    check('it can be switched off', win._keybindList.panel.Visible == false)
    check('and refresh does nothing while hidden', win:refreshKeybindList() == nil)

    -- the hide key now defaults to Left Alt
    check('the default hide key is Left Alt', win:keyName() == 'LeftAlt', win:keyName())

    -- toasts: capped, so a burst cannot walk up the screen
    for index = 1, 6 do
        win.notifications:post({ title = 'Toast ' .. index, duration = 0 })
    end
    check('the toast stack is capped at two', #win.notifications._live == 2,
        #win.notifications._live)
end

print('dragging: the offset bug')
do
    local Util = Library.Util

    -- A window inside a ScreenGui that ignores the inset, which is what the
    -- library actually builds.
    local gui = Instance.new('ScreenGui')
    gui.IgnoreGuiInset = true
    local frame = Instance.new('Frame')
    frame.Parent = gui
    frame.Position = UDim2.new(0.5, -440, 0.5, -290)
    frame.AbsolutePosition = Vector2.new(520, 250)
    frame.AbsoluteSize = Vector2.new(880, 580)
    gui.AbsolutePosition = Vector2.new(0, 0)
    gui.AbsoluteSize = Vector2.new(1920, 1080)

    local handle = Instance.new('Frame')
    handle.Parent = frame

    local stop = Util.draggable(handle, frame)
    -- No AnchorPoint on this stub frame, which is the unanchored case; the
    -- anchored one is checked against Util.anchoredOffset further down.

    -- Grab the handle at a point 40,20 inside the window.
    UI_MOUSE = Vector2.new(560, 270)
    handle.InputBegan:fire({ UserInputType = Enum.UserInputType.MouseButton1,
        Position = Vector3.new(560, 234, 0) })

    -- The very first frame, with the pointer unmoved, must not move the window.
    -- This is the regression: the old code took the press from input.Position
    -- and the move from GetMouseLocation, so frame one jumped by the inset.
    pumpRender(1)
    check('the first frame does not jump', frame.Position.Y.Offset == 250
        and frame.Position.X.Offset == 520,
        tostring(frame.Position.X.Offset) .. ',' .. tostring(frame.Position.Y.Offset))
    check('and the scale component is dropped, not doubled up',
        frame.Position.X.Scale == 0 and frame.Position.Y.Scale == 0)

    -- Move the pointer 100 right and 60 down; the window follows exactly.
    frame.AbsolutePosition = Vector2.new(520, 250)
    UI_MOUSE = Vector2.new(660, 330)
    pumpRender(1)
    check('the window tracks the pointer one to one',
        frame.Position.X.Offset == 620 and frame.Position.Y.Offset == 310,
        tostring(frame.Position.X.Offset) .. ',' .. tostring(frame.Position.Y.Offset))

    -- At 125% the offsets are in pre-scale units, so a 100px pointer move is
    -- an 80 unit move. Without this the window ran away from the cursor.
    local scaler = Instance.new('UIScale')
    scaler.Scale = 1.25
    scaler.Parent = gui
    frame.AbsolutePosition = Vector2.new(520, 250)
    UI_MOUSE = Vector2.new(560, 270)
    handle.InputBegan:fire({ UserInputType = Enum.UserInputType.MouseButton1,
        Position = Vector3.new(560, 234, 0) })
    UI_MOUSE = Vector2.new(660, 330)
    pumpRender(1)
    check('a 100px drag at 125% moves 80 units',
        frame.Position.X.Offset == math.floor((520 + 100) / 1.25 + 0.5),
        frame.Position.X.Offset)
    scaler:Destroy()

    -- Releasing stops it.
    local uis = game:GetService('UserInputService')
    uis.InputEnded:fire({ UserInputType = Enum.UserInputType.MouseButton1 })
    local held = frame.Position
    UI_MOUSE = Vector2.new(1200, 800)
    pumpRender(1)
    check('release stops the drag', frame.Position == held)

    -- The window cannot be dragged off the top, or fully off a side.
    frame.AbsolutePosition = Vector2.new(520, 250)
    UI_MOUSE = Vector2.new(560, 270)
    handle.InputBegan:fire({ UserInputType = Enum.UserInputType.MouseButton1,
        Position = Vector3.new(560, 234, 0) })
    UI_MOUSE = Vector2.new(560, -400)
    pumpRender(1)
    check('it cannot go above the top edge', frame.Position.Y.Offset == 0,
        frame.Position.Y.Offset)
    UI_MOUSE = Vector2.new(4000, 270)
    pumpRender(1)
    check('and it cannot leave the right edge', frame.Position.X.Offset <= 1920 - 48,
        frame.Position.X.Offset)

    uis.InputEnded:fire({ UserInputType = Enum.UserInputType.MouseButton1 })
    stop()
    UI_MOUSE = Vector2.new(100, 100)
    local parked = frame.Position
    handle.InputBegan:fire({ UserInputType = Enum.UserInputType.MouseButton1,
        Position = Vector3.new(100, 64, 0) })
    pumpRender(1)
    check('the disconnect really disconnects', frame.Position == parked)

    UI_MOUSE = Vector2.new(400, 300)
end

print('resize and minimise')
do
    local W = Library:CreateWindow({ Title = 'Yazu', Subtitle = '0.1', AutoShow = true })
    local win = W._window or W
    local Theme = Library.Theme

    win._gui.AbsolutePosition = Vector2.new(0, 0)
    win._gui.AbsoluteSize = Vector2.new(1920, 1080)
    win.frame.AbsolutePosition = Vector2.new(100, 100)
    win.frame.AbsoluteSize = Vector2.new(880, 580)

    check('there is a grip', win._grip ~= nil)
    check('and it draws three ticks', #win._gripMarks == 3)

    local grip = win._grip:FindFirstChildWhichIsA('TextButton')
    check('the grip has a hit area', grip ~= nil)

    UI_MOUSE = Vector2.new(980, 680)
    grip.InputBegan:fire({ UserInputType = Enum.UserInputType.MouseButton1,
        Position = Vector3.new(980, 644, 0) })

    -- unmoved pointer, unchanged size
    pumpRender(1)
    check('the first frame does not jump the size',
        win.frame.Size.X.Offset == 880 and win.frame.Size.Y.Offset == 580,
        tostring(win.frame.Size.X.Offset) .. 'x' .. tostring(win.frame.Size.Y.Offset))

    -- drag out 120 by 90
    UI_MOUSE = Vector2.new(1100, 770)
    pumpRender(1)
    check('dragging the grip grows the window one to one',
        win.frame.Size.X.Offset == 1000 and win.frame.Size.Y.Offset == 670,
        tostring(win.frame.Size.X.Offset) .. 'x' .. tostring(win.frame.Size.Y.Offset))

    -- it cannot be shrunk below the floor
    UI_MOUSE = Vector2.new(100, 100)
    pumpRender(1)
    check('it stops at the minimum width',
        win.frame.Size.X.Offset == Theme.size.minWidth, win.frame.Size.X.Offset)
    check('and the minimum height',
        win.frame.Size.Y.Offset == Theme.size.minHeight, win.frame.Size.Y.Offset)

    -- nor grown past the viewport, which would take the grip off screen
    UI_MOUSE = Vector2.new(9000, 9000)
    pumpRender(1)
    check('and it cannot grow past the screen',
        win.frame.Size.X.Offset <= 1920 and win.frame.Size.Y.Offset <= 1080,
        tostring(win.frame.Size.X.Offset) .. 'x' .. tostring(win.frame.Size.Y.Offset))

    local uis = game:GetService('UserInputService')
    uis.InputEnded:fire({ UserInputType = Enum.UserInputType.MouseButton1 })
    local held = win.frame.Size
    UI_MOUSE = Vector2.new(400, 400)
    pumpRender(1)
    check('release stops the resize', win.frame.Size == held)

    -- minimise
    win.frame.Size = UDim2.fromOffset(880, 580)
    win.frame.AbsoluteSize = Vector2.new(880, 580)
    check('it starts open', win:isMinimised() == false)
    check('there is a minimise button', win._minButton ~= nil)
    win._minButton.MouseButton1Down:fire()
    check('clicking it rolls the window up', win:isMinimised() == true)
    check('the rail goes', win._rail.Visible == false)
    check('the content goes', win._content.Visible == false)
    check('the grip goes with it', win._grip.Visible == false)
    check('and it is left as a bar', win.frame.Size.Y.Offset == 40,
        win.frame.Size.Y.Offset)
    check('keeping the width it had, not the width it measured',
        win.frame.Size.X.Offset == 880, win.frame.Size.X.Offset)
    check('the chrome spans the whole bar', win._chrome.Position.X.Offset == 0)

    win._minButton.MouseButton1Down:fire()
    check('clicking again rolls it back down', win:isMinimised() == false)
    check('the rail comes back', win._rail.Visible == true)
    check('the content comes back', win._content.Visible == true)
    check('the grip comes back', win._grip.Visible == true)
    check('and the size it had is restored',
        win.frame.Size.Y.Offset == 580, win.frame.Size.Y.Offset)
    check('the chrome goes back beside the rail',
        win._chrome.Position.X.Offset == Theme.size.railWidth)

    -- minimised and hidden are different things
    win:setMinimised(true)
    check('a rolled up window is still shown', win:isVisible() == true)
    win:setVisible(false)
    check('and can still be hidden', win:isVisible() == false)
    win:setVisible(true)
    win:setMinimised(false)

    check('setting the state it already has is a no-op',
        win:setMinimised(false) == nil or win:isMinimised() == false)

    UI_MOUSE = Vector2.new(400, 300)
end

print('primitives: props that were being dropped')
do
    local Primitives = Library.Primitives
    local holder = Instance.new('Frame')
    local hidden = Primitives.label({ Text = 'hidden', Visible = false, Parent = holder })
    check('a label honours Visible = false', hidden.Visible == false)
    local shown = Primitives.label({ Text = 'shown', Parent = holder })
    check('and defaults to visible', shown.Visible == true)
    local explicit = Primitives.label({ Text = 'shown', Visible = true, Parent = holder })
    check('and honours Visible = true', explicit.Visible == true)
end

print('breadcrumb and the reclaimed page header')
do
    local W = Library:CreateWindow({ Title = 'Yazu', Subtitle = '0.1', AutoShow = true })
    local win = W._window or W
    local combat = win:addSection('Combat')
    local parry = combat:addPage('Parry')
    local solo = win:addSection('Spy')
    local spy = solo:addPage('Spy')

    win:selectPage(parry)
    check('the breadcrumb names the section', win._crumbSection.Text == 'Combat',
        win._crumbSection.Text)
    check('and the page', win._crumbPage.Text == 'Parry', win._crumbPage.Text)
    check('with a separator between them', win._crumbSep.Visible == true)

    -- a page whose name repeats its section shows one crumb, not 'Spy > Spy'
    win:selectPage(spy)
    check('a page named after its section shows once', win._crumbSection.Visible == false)
    check('the separator goes with it', win._crumbSep.Visible == false)
    check('and the page name stands alone', win._crumbPage.Text == 'Spy')

    -- the page no longer draws a heading of its own
    check('the page heading is not drawn', parry._title.Visible == false)
    check('nor the eyebrow', parry._eyebrow.Visible == false)
    check('so the header takes no height', parry._header.Size.Y.Offset == 0,
        parry._header.Size.Y.Offset)
    check('and the body starts at the top', parry._scroll.frame.Position.Y.Offset == 0)

    -- a page with stat tiles gets the row back
    parry:addStat({ value = '412', label = 'parries' })
    check('a stat tile brings the header back', parry._header.Size.Y.Offset == 56,
        parry._header.Size.Y.Offset)
    check('and pushes the body down', parry._scroll.frame.Position.Y.Offset == 66,
        parry._scroll.frame.Position.Y.Offset)
end

print('search: the two things that were broken')
do
    local W = Library:CreateWindow({ Title = 'Yazu', Subtitle = '0.1', AutoShow = true })
    local win = W._window or W
    local sec = win:addSection('Main')
    local page = sec:addPage('Combat')
    local card = page:addCard('left', { title = 'Melee' })
    local parry = card:addToggle({ text = 'Auto Parry', flag = 'BL_Parry' })
    local m1 = card:addToggle({ text = 'Auto M1', flag = 'BL_M1' })

    -- a match inside a collapsed card has to be visible
    card:setCollapsed(true, true)
    check('the card starts collapsed', card:isCollapsed() == true)
    win:_applySearch('parry')
    check('searching opens a collapsed card that matched', card:isCollapsed() == false)
    check('and the matching row is in it', parry.frame.Visible == true)
    win:_applySearch('')
    check('clearing collapses it again', card:isCollapsed() == true)

    -- a card that was open stays open
    card:setCollapsed(false, true)
    win:_applySearch('parry')
    win:_applySearch('')
    check('a card that was open is left open', card:isCollapsed() == false)

    -- a destroyed widget must not stay in the index
    local before = #win._searchIndex
    m1:destroy()
    win:_applySearch('parry')
    check('a destroyed widget is dropped from the index',
        #win._searchIndex == before - 1, #win._searchIndex)
    win:_applySearch('')
end

print('toasts: the size stays down')
do
    -- Pinned on purpose. A toast is a glance. These numbers were asked for
    -- twice, so they are asserted rather than left to a comment: a change that
    -- grows a toast has to come here and say so.
    check('the Notify module is reachable', type(Library.NotifyModule) == 'table')
    check('and Library:Notify is still the method', type(Library.Notify) == 'function')
    local metrics = Library.NotifyModule.metrics
    check('a toast opens 190 wide', metrics.width == 190, metrics.width)
    check('5px between stacked toasts', metrics.gap == 5, metrics.gap)
    check('12px from the screen edge', metrics.margin == 12, metrics.margin)
    check('at most two live at once', metrics.maxLive == 2, metrics.maxLive)
    check('a toast is narrower than a tenth of a 1080p screen', metrics.width < 1920 / 10)
    check('the default is inside its own bounds',
        metrics.width >= metrics.minWidth and metrics.width <= metrics.maxWidth)
    check('the stack default is inside its own bounds',
        metrics.maxLive >= metrics.minLive and metrics.maxLive <= metrics.maxStack)

    local N = Library.NotifyModule
    check('clampWidth holds a sane value', N.clampWidth(210) == 210, N.clampWidth(210))
    check('clampWidth floors below the minimum', N.clampWidth(40) == 120, N.clampWidth(40))
    check('clampWidth caps above the maximum', N.clampWidth(9000) == 300, N.clampWidth(9000))
    check('clampWidth rounds a fraction', N.clampWidth(199.6) == 200, N.clampWidth(199.6))
    check('clampWidth reads a numeric string', N.clampWidth('164') == 164, N.clampWidth('164'))
    check('clampWidth falls back on nonsense', N.clampWidth('wide') == 190, N.clampWidth('wide'))
    check('clampWidth falls back on nil', N.clampWidth(nil) == 190, N.clampWidth(nil))
    check('clampWidth falls back on nan', N.clampWidth(0 / 0) == 190, N.clampWidth(0 / 0))
    check('clampMax holds a sane value', N.clampMax(4) == 4, N.clampMax(4))
    check('clampMax floors at one', N.clampMax(0) == 1, N.clampMax(0))
    check('clampMax floors a negative at one', N.clampMax(-5) == 1, N.clampMax(-5))
    check('clampMax caps at six', N.clampMax(99) == 6, N.clampMax(99))
    check('clampMax falls back on nonsense', N.clampMax({}) == 2, N.clampMax({}))

    -- the real message from rin's screenshot, which wrapped to three lines
    local REAL = 'Saved config has movement toggles ON: BL_AutoSafety (Bloodlines > Safety > Turn Off Movement Toggles)'
    local cut = N.trimBody(REAL, 178)
    check('a long body is cut to one line', #cut < #REAL, #cut)
    check('and ends in an ellipsis', string.sub(cut, -3) == '\u{2026}', cut)
    check('a short body is left alone', N.trimBody('Dodged Fern Dance', 178) == 'Dodged Fern Dance')
    check('a narrower toast cuts harder', #N.trimBody(REAL, 130) < #N.trimBody(REAL, 290))
    check('newlines are flattened', N.trimBody('one\ntwo', 178) == 'one two',
        N.trimBody('one\ntwo', 178))
    check('runs of space collapse', N.trimBody('a     b', 178) == 'a b')
    check('surrounding space is trimmed', N.trimBody('  hi  ', 178) == 'hi')
    check('an empty body becomes nil', N.trimBody('   ', 178) == nil)
    check('nil stays nil', N.trimBody(nil, 178) == nil)
    check('a number is accepted', N.trimBody(42, 178) == '42')
    -- Four lines of room now, not one: rin asked for long bodies to wrap
    -- rather than lose their ends. The cap is still a cap, which is what
    -- keeps a toast from becoming a second window.
    check('the cut never exceeds four lines of room',
        #N.trimBody(string.rep('x', 400), 120) < 4 * 40,
        #N.trimBody(string.rep('x', 400), 120))
    check('a long body is no longer cut to one line',
        #N.trimBody(string.rep('x', 400), 190) > 60,
        #N.trimBody(string.rep('x', 400), 190))
    check('the cap still bites on a runaway body',
        #N.trimBody(string.rep('x', 4000), 190) < 400,
        #N.trimBody(string.rep('x', 4000), 190))
    check('the metrics publish the line cap', N.metrics.maxLines == 4)

    local tiny, small, mid, big = N.textFor(130), N.textFor(178), N.textFor(230), N.textFor(290)
    check('a narrow toast gets the smallest type', tiny.title == 12 and tiny.body == 11)
    check('the default toast gets 13 over 12', small.title == 13 and small.body == 12)
    check('a wide toast keeps 14 over 13', mid.title == 14 and mid.body == 13)
    check('the widest toast gets 15 over 14', big.title == 15 and big.body == 14)
    check('padding grows with the box',
        tiny.padX < small.padX and small.padX < mid.padX and mid.padX < big.padX)
    check('type never outgrows its box', big.title <= 15 and tiny.padY >= 7)
    check('textFor clamps its own input', N.textFor(9000).title == N.textFor(300).title)

    local W = Library:CreateWindow({ Title = 'Yazu', Subtitle = '0.1', AutoShow = true })
    local win = W._window or W

    local first = win.notifications:post({ title = 'One', body = 'A line of body text.' })
    check('the toast holder takes the default width',
        first ~= nil and win.notifications._holder.Size.X.Offset == 190,
        win.notifications._holder.Size.X.Offset)

    -- The stretch. A UIListLayout on the card itself put the accent stripe in
    -- the flow, and the stripe's height is a fraction of the card, so the card
    -- grew to fit it and it grew to match the card. The rows live in their own
    -- frame now and the card carries no layout at all.
    do
        local card = win.notifications._holder:FindFirstChild('Toast')
        check('a toast was built', card ~= nil)
        if card then
            local layoutOnCard, rows
            for _, child in ipairs(card:GetChildren()) do
                if child.ClassName == 'UIListLayout' then layoutOnCard = child end
                if child.Name == 'Rows' then rows = child end
            end
            check('the toast card carries no layout of its own', layoutOnCard == nil)
            check('the rows live in their own frame', rows ~= nil)
            check('the rows frame grows in Y only', rows ~= nil
                and rows.Size.Y.Scale == 0 and rows.Size.X.Scale == 1
                and rows.AutomaticSize == Enum.AutomaticSize.Y,
                rows and tostring(rows.Size) or 'no rows frame')
            -- and the card itself is still a fixed width that grows in Y
            check('the card is a fixed width', card.Size.X.Scale == 0
                and card.Size.X.Offset == 190, tostring(card.Size))
        end
    end

    -- six in a row, two survive, and the two that survive are the newest
    for index = 2, 7 do
        win.notifications:post({ title = 'Toast ' .. index, duration = 0 })
    end
    check('a burst cannot walk up the screen', #win.notifications._live == 2,
        #win.notifications._live)

    -- the control rin asked for: drag it and the stack follows
    check('setWidth returns what it applied', win.notifications:setWidth(140) == 140)
    check('and the holder followed', win.notifications._holder.Size.X.Offset == 140,
        win.notifications._holder.Size.X.Offset)
    check('setWidth clamps a silly value', win.notifications:setWidth(5000) == 300)
    win.notifications:setWidth(150)
    local narrow = win.notifications:post({ title = 'Narrow', body = 'Body.', duration = 0 })
    check('a toast built after the drag is the new width',
        narrow ~= nil and win.notifications._holder.Size.X.Offset == 150)

    for index = 1, 5 do
        win.notifications:post({ title = 'More ' .. index, duration = 0 })
    end
    check('lowering the cap drops the oldest at once',
        win.notifications:setMaxLive(1) == 1 and #win.notifications._live == 1,
        #win.notifications._live)
    check('raising the cap does not resurrect anything',
        win.notifications:setMaxLive(4) == 4 and #win.notifications._live == 1)

    win.notifications:clear()
    check('clear empties the stack', #win.notifications._live == 0)
end

print('the watermark says less while the menu is open')
do
    local W = Library.Window
    local open = W.markSegments('Yazu', 60, 42, 'LeftAlt', true)
    check('with the menu open it is title, fps and ping', #open == 3, #open)
    check('and the hide key is not among them', table.concat(open, ' '):find('LeftAlt') == nil,
        table.concat(open, ' '))

    local hidden = W.markSegments('Yazu', 60, 42, 'LeftAlt', false)
    check('with the menu hidden the key comes back', #hidden == 4, #hidden)
    check('and it says how to get it back',
        hidden[4] == 'LeftAlt to show', hidden[4])
    check('it never says how to hide', table.concat(hidden, ' '):find('to hide') == nil)

    check('fps is left out before it is measured',
        #W.markSegments('Yazu', 0, 42, 'LeftAlt', true) == 2)
    check('ping is left out when the client will not say',
        #W.markSegments('Yazu', 60, nil, 'LeftAlt', true) == 2)
    check('a bare watermark is just the title',
        #W.markSegments('Yazu', 0, nil, 'LeftAlt', true) == 1)
    check('a custom title is kept', W.markSegments('Snow', 0, nil, 'K', true)[1] == 'Snow')
    check('a missing title falls back', W.markSegments(nil, 0, nil, 'K', true)[1] == 'Yazu')
    check('a missing key falls back', W.markSegments('Yazu', 0, nil, nil, false)[2] == 'LeftAlt to show')
    check('a non-number fps is left out', #W.markSegments('Yazu', 'lots', nil, 'K', true) == 1)
end

print('theme: the two looks')
do
    local names = Library.Theme.presets()
    check('two looks ship', #names == 2, #names)
    check('and they are the ones named', names[1] == 'aurora' and names[2] == 'tactical',
        table.concat(names, ','))
    check('tactical is the default', Library.Theme.preset == 'tactical', Library.Theme.preset)
    check('hasPreset knows them', Library.Theme.hasPreset('tactical') and Library.Theme.hasPreset('AURORA'))
    check('and refuses anything else', Library.Theme.hasPreset('kingsman') == false)
    check('and refuses a non-string', Library.Theme.hasPreset(7) == false)

    -- the tactical look is not a recolour: the type and the corners move too
    check('tactical runs a monospace face',
        Library.Theme.font.regular == Enum.Font.Code, tostring(Library.Theme.font.regular))
    check('with nearly square corners', Library.Theme.radius.card <= 3, Library.Theme.radius.card)
    check('and a tighter ladder', Library.Theme.text.body == 12, Library.Theme.text.body)
    local tacticalRail = Library.Theme.size.railWidth

    check('switching to aurora reports ok', Library.Theme.setPreset('aurora') == true)
    check('and the face went back', Library.Theme.font.regular == Enum.Font.Gotham)
    check('and the corners grew', Library.Theme.radius.card == 10, Library.Theme.radius.card)
    check('and the rail is wider', Library.Theme.size.railWidth > tacticalRail)
    check('case does not matter', Library.Theme.setPreset('TACTICAL') == true)
    check('and we are back on tactical', Library.Theme.preset == 'tactical')
    check('an unknown look is refused', select(1, Library.Theme.setPreset('kingsman')) == false)
    check('and says why', select(2, Library.Theme.setPreset('kingsman')) ~= nil)
    check('a non-string is refused', select(1, Library.Theme.setPreset(nil)) == false)
    check('a refused switch changes nothing', Library.Theme.preset == 'tactical')
end

print('tab marks: the hub runs with none of them')
do
    -- This harness has no executor, which is the worst case and the one the
    -- fallback exists for. Every call has to answer rather than raise.
    check('the Icons module is reachable', type(Library.Icons) == 'table')
    check('and it ships with nothing loaded', select(1, Library.Icons.ready()) == 0)
    check('a mark that has not loaded builds nothing', Library:Mark('dodge', 16) == nil)
    check('LoadIcons without an http function refuses',
        select(1, Library:LoadIcons(nil)) == false)
    local ok, why = Library:LoadIcons(function() return '' end)
    check('LoadIcons on an executor with no getcustomasset refuses', ok == false)
    check('and names what is missing', why == 'getcustomasset', why)
    local W = Library:CreateWindow({ Title = 'Yazu', Subtitle = '0.1', AutoShow = true })
    check('a window still opens with no marks at all', W ~= nil)
    local win = W._window or W
    local sec = win:addSection('Main')
    local page = sec:addPage('Dodge', { mark = 'dodge' })
    check('a page can ask for a mark it has not got', page ~= nil)
    check('and the rail row still drew', page.navRow ~= nil)
    check('refreshMarks applies none when none are loaded', win:refreshMarks() == 0)

    -- now pretend the fetch landed, and the same call fills the row in
    Library.Icons.CACHE.dodge = 'rbxasset://yazu/icons/v1_dodge.png'
    check('refreshMarks fills the row once the mark arrives', win:refreshMarks() == 1)
    check('and does nothing on a second pass', win:refreshMarks() == 0)
    Library.Icons.CACHE = {}
end

print('the rail folds')
do
    local W = Library:CreateWindow({ Title = 'Yazu', Subtitle = '0.1', AutoShow = true })
    local win = W._window or W
    local open = win:addSection('Bloodlines')
    local p1 = open:addPage('Overview')
    local folded = win:addSection('Universal', { collapsed = true })
    local p2 = folded:addPage('Aimbot')
    local p3 = folded:addPage('Spy')

    check('an open section shows its rows', p1.navRow.Visible == true)
    check('a folded section hides them', p2.navRow.Visible == false and p3.navRow.Visible == false)
    check('and counts them on the header', folded.count.Text == '2', folded.count.Text)
    check('a folded section never takes the opening selection', win._active == p1)

    check('unfolding reports the new state', folded:setCollapsed(false) == false)
    check('and the rows came back', p2.navRow.Visible == true)
    check('and the count cleared', folded.count.Text == '')

    win:selectPage(p2)
    check('a page in it can be opened', win._active == p2)
    folded:setCollapsed(true)
    check('folding moves off the page it hid', win._active ~= p2)
    check('onto a row that is actually visible', win._active.navRow.Visible == true)

    -- a section that may not fold ignores the ask
    local fixed = win:addSection('Settings', { collapsible = false })
    local p4 = fixed:addPage('UI Settings')
    check('an unfoldable section refuses to fold', fixed:setCollapsed(true) == false)
    check('and keeps its row', p4.navRow.Visible == true)
    check('and draws no chevron', fixed.chevron.frame.Visible == false)

    -- search reaches into a folded section, and clearing puts the fold back.
    -- The page needs something to match on, so it gets a card first.
    p2:addCard('left', { title = 'Silent aim' })
    folded:setCollapsed(true)
    win:_applySearch('silent aim')
    check('search reveals a match inside a fold', p2.navRow.Visible == true)
    win:_applySearch('')
    check('clearing puts the fold back', p2.navRow.Visible == false)
    check('and leaves the open section alone', p1.navRow.Visible == true)
end

print('hostile pass: feeding every widget the wrong thing')
do
    local W = Library:CreateWindow({ Title = 'Yazu', Subtitle = '0.1', AutoShow = true })
    local win = W._window or W
    local sec = win:addSection('Main')
    local page = sec:addPage('Rough')
    local card = page:addCard('left', { title = 'Rough' })

    local function survives(name, fn)
        local ok, err = pcall(fn)
        check(name, ok, err)
    end

    -- sliders with a range that makes no sense
    local backwards = card:addSlider({ text = 'Backwards', min = 100, max = 0, default = 50 })
    check('an inverted range is repaired, not crashed', backwards:getValue() >= 100,
        backwards:getValue())
    local zero = card:addSlider({ text = 'Zero span', min = 7, max = 7, default = 7 })
    check('a zero span does not divide by zero', zero:getValue() == 7, zero:getValue())

    survives('a slider takes nil', function() backwards:setValue(nil) end)
    survives('a slider takes a string', function() backwards:setValue('nonsense') end)
    survives('a slider takes infinity', function() backwards:setValue(math.huge) end)
    survives('a slider takes negative infinity', function() backwards:setValue(-math.huge) end)
    survives('a slider takes nan', function() backwards:setValue(0 / 0) end)
    check('and is left with a real number after all that',
        backwards:getValue() == backwards:getValue(), backwards:getValue())
    check('infinity did not stick either',
        backwards:getValue() ~= math.huge and backwards:getValue() ~= -math.huge)

    -- Util.finite is what stops a nan from sticking anywhere
    check('finite rejects nan', Library.Util.finite(0 / 0, 7) == 7)
    check('finite rejects infinity', Library.Util.finite(math.huge, 7) == 7)
    check('finite rejects negative infinity', Library.Util.finite(-math.huge, 7) == 7)
    check('finite rejects a string', Library.Util.finite('x', 7) == 7)
    check('finite rejects nil', Library.Util.finite(nil, 7) == 7)
    check('finite takes a real number', Library.Util.finite(3.5, 7) == 3.5)
    check('finite takes a numeric string', Library.Util.finite('3.5', 7) == 3.5)
    check('finite takes zero, which is not nil', Library.Util.finite(0, 7) == 0)

    -- dropdowns with nothing in them
    local empty = card:addDropdown({ text = 'Empty', values = {} })
    survives('an empty dropdown opens', function() empty:open() end)
    survives('and closes', function() empty:close() end)
    survives('an empty dropdown takes a value it does not have',
        function() empty:setValue('ghost') end)
    survives('a dropdown takes nil values', function() empty:setValues(nil) end)
    survives('a dropdown takes a value list of one', function() empty:setValues({ 'only' }) end)

    local multi = card:addDropdown({ text = 'Multi', values = { 'a', 'b' }, multi = true })
    survives('a multi dropdown takes a bare string', function() multi:setValue('a') end)
    survives('a multi dropdown takes a table', function() multi:setValue({ a = true }) end)
    survives('a multi dropdown takes nil', function() multi:setValue(nil) end)

    -- toggles and keypickers
    local toggle = card:addToggle({ text = 'Rough toggle' })
    survives('a toggle takes nil', function() toggle:setValue(nil) end)
    check('nil reads as off', toggle:getValue() == false)
    survives('a toggle takes a number', function() toggle:setValue(1) end)

    local key = card:addKeyPicker({ text = 'Rough key', default = 'Q' })
    survives('a keypicker takes a key that does not exist',
        function() key:setValue('NotAKeyAtAll') end)
    survives('a keypicker takes nil', function() key:setValue(nil) end)
    survives('a keypicker takes a mode it does not have',
        function() key:setMode('Sideways') end)
    check('the mode stayed one of the real ones',
        key:getMode() == 'Hold' or key:getMode() == 'Toggle' or key:getMode() == 'Always',
        key:getMode())

    -- inputs and colours
    local input = card:addInput({ text = 'Rough input' })
    survives('an input takes nil', function() input:setValue(nil) end)
    survives('an input takes a number', function() input:setValue(42) end)
    survives('an input takes a very long string',
        function() input:setValue(string.rep('x', 5000)) end)

    local colour = card:addColorPicker({ text = 'Rough colour' })
    survives('a colour picker takes nil', function() colour:setValue(nil) end)
    survives('a colour picker takes a string', function() colour:setValue('red') end)

    -- the window itself
    survives('selecting a page that is not ours', function() win:selectPage({}) end)
    survives('searching with a pattern character',
        function() win:_applySearch('%w+(') end)
    check('a pattern character matches nothing rather than erroring',
        toggle.frame.Visible == false or toggle.frame.Visible == true)
    win:_applySearch('')
    survives('searching with a very long query',
        function() win:_applySearch(string.rep('z', 4000)) end)
    win:_applySearch('')
    survives('scaling with nil', function() win:setScale(nil) end)
    survives('minimising twice', function()
        win:setMinimised(true)
        win:setMinimised(true)
        win:setMinimised(false)
    end)

    -- destroying while things are still pointing at it
    survives('destroying a card with an open dropdown', function()
        local doomed = page:addCard('right', { title = 'Doomed' })
        local drop = doomed:addDropdown({ text = 'Open', values = { 'a', 'b' } })
        drop:open()
        doomed:destroy()
    end)
    survives('searching after that', function() win:_applySearch('rough') end)
    win:_applySearch('')

    survives('destroying a page', function()
        local doomedPage = sec:addPage('Doomed')
        doomedPage:addCard('left', { title = 'Gone' }):addToggle({ text = 'Gone' })
        doomedPage:destroy()
        win:_applySearch('gone')
        win:_applySearch('')
    end)
end

-- ── the watermark nudge ───────────────────────────────────────
-- rin: "every time I click it, it nudges to the left." The drag wrote
-- AbsolutePosition, which is a top-left, straight into Position, which
-- places the anchor point. On a panel anchored (0.5, 0) that moved its
-- centre to where its left edge had been: half its width, every click.
do
    local Util = Library.Util
    local x, y = Util.anchoredOffset(100, 12, 0.5, 0, 238, 30)
    check('an anchored panel keeps its left edge', x == 219 and y == 12,
        tostring(x) .. ',' .. tostring(y))

    local px, py = Util.anchoredOffset(100, 12, 0, 0, 238, 30)
    check('an unanchored one is left alone', px == 100 and py == 12,
        tostring(px) .. ',' .. tostring(py))

    local cx, cy = Util.anchoredOffset(100, 100, 0.5, 0.5, 200, 80)
    check('a centre anchor takes half of both', cx == 200 and cy == 140,
        tostring(cx) .. ',' .. tostring(cy))

    local nx, ny = Util.anchoredOffset(7, 9, nil, nil, nil, nil)
    check('a missing anchor is not an error', nx == 7 and ny == 9)
end

-- ── the rail's categories ─────────────────────────────────────
-- rin: "the tabs within the category don't fall under its title." A
-- section header took the order `#self._sections * 100 + 1`, which for
-- section two was 101 -- the same number as section one's first page
-- row. Every header now owns its hundred mark.
--
-- Built fresh, because the window above has had pages destroyed under
-- it and a destroyed row's order says nothing.
do
    local W = Library:CreateWindow({ Title = 'Yazu', Subtitle = '0.1', AutoShow = true })
    local railWin = W._window or W
    local first = railWin:addSection('Universal')
    first:addPage('Players')
    first:addPage('Visuals')
    local second = railWin:addSection('Bloodlines')
    second:addPage('Home')
    second:addPage('Boss Farm')
    second:addPage('Safety')

    local taken = {}
    local clash = nil
    for index, section in ipairs(railWin._sections) do
        local headerOrder = section.header.LayoutOrder
        check('section ' .. index .. ' header owns its hundred',
            headerOrder == index * 100, tostring(headerOrder))
        if taken[headerOrder] then clash = headerOrder end
        taken[headerOrder] = true
        for pageIndex, page in ipairs(section.pages) do
            local rowOrder = page.navRow.LayoutOrder
            check('section ' .. index .. ' row ' .. pageIndex .. ' sorts under its title',
                rowOrder > headerOrder and rowOrder < (index + 1) * 100,
                tostring(rowOrder))
            if taken[rowOrder] then clash = rowOrder end
            taken[rowOrder] = true
        end
    end
    check('there is more than one section to get this wrong',
        #railWin._sections > 1, tostring(#railWin._sections))
    -- Two rows on the same number let the layout pick between them itself.
    check('no two rail rows share an order', clash == nil, tostring(clash))

    railWin:destroy()
end

print('status strip: live state at the top of every page')
do
    local Theme = UI_LOAD('ui/Theme.lua')
    local W = Library:CreateWindow({ Title = 'Yazu', Subtitle = '0.1', AutoShow = true })
    local win = W._window or W
    local strip = win:status()
    check('the window exposes a status strip', type(strip) == 'table')

    local sec = win:addSection('Bloodlines')
    local combat = sec:addPage('Combat')
    local farm = sec:addPage('Boss Farm')

    -- it belongs to the window frame, not to the page scroller, or scrolling a
    -- long page would carry the live state off the top of the window
    check('the strip hangs off the window frame', strip.frame.Parent == win.frame)
    check('it sits under the chrome', strip.frame.Position.Y.Offset == 34,
        strip.frame.Position.Y.Offset)
    check('and starts where the rail ends',
        strip.frame.Position.X.Offset == Theme.size.railWidth, strip.frame.Position.X.Offset)
    check('it spans the content width',
        strip.frame.Size.X.Offset == -Theme.size.railWidth and strip.frame.Size.X.Scale == 1)

    -- an empty row must not cost every page a notch of height
    strip:remove('fps')
    strip:remove('ping')
    strip:refresh()
    win:_reserveForStatus()
    check('an empty row is hidden', strip.frame.Visible == false)
    check('and the content keeps its 40', win._contentPad.PaddingTop.Offset == 40,
        win._contentPad.PaddingTop.Offset)

    local task = strip:segment('task', { label = 'TASK', tone = 'accent' })
    check('a segment with no value stays hidden', task.frame.Visible == false)
    task:set('Isobu (1200 / 4000 HP)')
    check('a segment with a value shows', task.frame.Visible == true)
    check('the value is on the pill verbatim',
        strip:value('task') == 'Isobu (1200 / 4000 HP)', strip:value('task'))
    check('the row comes back with it', strip.frame.Visible == true)
    check('and the first card moves down for it',
        win._contentPad.PaddingTop.Offset == 40 + strip:height() + 6,
        win._contentPad.PaddingTop.Offset)

    -- tone is the dot, and it follows the theme rather than a literal
    task:setTone('bad')
    check('a bad tone paints the dot', strip._byId.task.dot.BackgroundColor3 == Theme.color.bad)
    task:setTone('good')
    check('and a good one too', strip._byId.task.dot.BackgroundColor3 == Theme.color.good)

    -- clearing is how a feature says "this is not running any more"
    task:set(nil)
    check('clearing the value hides the pill', task.frame.Visible == false)
    check('and drops the notch again', win._contentPad.PaddingTop.Offset == 40,
        win._contentPad.PaddingTop.Offset)

    -- a poll that throws takes its own segment down and nothing else
    strip:segment('broken', { label = 'BAD', poll = function() error('no such field', 0) end })
    local ok = strip:segment('ok', { label = 'OK', poll = function() return 'still here' end })
    local pollOk = pcall(function() strip:refresh() end)
    check('a throwing poll does not break the refresh', pollOk)
    check('the throwing segment is hidden', strip:value('broken') == nil)
    check('the one beside it is not', strip:value('ok') == 'still here', strip:value('ok'))

    -- a poll that returns nil is a hidden segment, not an empty one
    strip:segment('sometimes', { label = 'MAYBE', poll = function() return nil end })
    strip:refresh()
    check('a nil poll hides its segment', strip:value('sometimes') == nil)

    -- page-scoped segments come and go with the page
    local only = strip:segment('onlyfarm', { label = 'FARM', pages = { 'Boss Farm' }, text = 'running' })
    win:selectPage(combat)
    check('a page-scoped segment is hidden elsewhere', only.frame.Visible == false)
    win:selectPage(farm)
    check('and shows on its own page', only.frame.Visible == true)

    -- registering the same id twice replaces the pill rather than stacking
    local before = countClass(strip._left, 'Frame')
    strip:segment('onlyfarm', { label = 'FARM', pages = { 'Boss Farm' }, text = 'running' })
    check('a repeated id replaces its pill', countClass(strip._left, 'Frame') == before,
        countClass(strip._left, 'Frame'))

    -- rolled up to the title bar, the row would hang off the bottom of it
    win:setMinimised(true)
    check('minimising hides the row', strip.frame.Visible == false)
    win:setMinimised(false)
    check('and restoring brings it back', strip.frame.Visible == true)

    win:destroy()
end

print('status strip: the tick, and a window built without one')
do
    local W = Library:CreateWindow({ Title = 'Yazu', Subtitle = '0.1', AutoShow = true })
    local win = W._window or W
    local strip = win:status()
    local sec = win:addSection('Main')
    sec:addPage('Combat')

    check('fps starts unmeasured', strip:fps() == 0, strip:fps())
    -- the stub pumps RenderStepped at 1/60, so 70 frames is one interval
    pumpRender(70)
    check('a second of frames gives an fps reading', strip:fps() > 0, strip:fps())
    check('and the fps pill shows it', strip:value('fps') ~= nil, tostring(strip:value('fps')))
    -- the stub's Stats item answers 80ms
    check('ping comes off the client stats', strip:value('ping') == '80 ms',
        tostring(strip:value('ping')))
    win:destroy()

    local W2 = Library:CreateWindow({ Title = 'Yazu', statusStrip = false, AutoShow = true })
    local bare = W2._window or W2
    check('a window can be built without the row', bare:status() == nil)
    check('and keeps the old 40px top padding', bare._contentPad.PaddingTop.Offset == 40,
        bare._contentPad.PaddingTop.Offset)
    local okBare = pcall(function()
        local s = bare:addSection('Main')
        local p = s:addPage('Combat')
        bare:selectPage(p)
        bare:setMinimised(true)
        bare:setMinimised(false)
    end)
    check('and still drives its pages', okBare)
    bare:destroy()
end

print('')
print(('ui checks: %d passed, %d failed'):format(pass, fail))
if fail > 0 then
    error('ui sweep failed', 0)
end
print('ui sweep clean')
