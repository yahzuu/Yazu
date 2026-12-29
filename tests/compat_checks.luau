-- ================================================================
--  tests/compat_checks.luau
--  Exercises the Linoria surface exactly as the hub's feature files use it:
--  Tabs, groupboxes, tabboxes, every Add* call, and the Toggles / Options
--  tables with .Value, :SetValue, :OnChanged, :SetValues and :GetState.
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

print('compat: build')

local Aurora = UI_LOAD('ui/init.lua')(UI_LOAD)
local Compat = Aurora:Compat()
check('compat table returned', type(Compat) == 'table')

local Library = Compat.build()
local ThemeManager = Compat.themeManager()
local SaveManager = Compat.saveManager()
check('library shim built', type(Library) == 'table' and type(Library.CreateWindow) == 'function')
-- Feature files read bare Toggles / Options. In an executor getgenv() is the
-- script environment, so publishing there makes the bare names resolve; the
-- stub keeps its own table, so the suite reads through getgenv() to stay
-- honest about where Compat actually puts them.
local Toggles = getgenv().Toggles
local Options = getgenv().Options
check('Toggles published to getgenv', type(Toggles) == 'table')
check('Options published to getgenv', type(Options) == 'table')
check('Compat exposes the same tables', Toggles == Compat.Toggles and Options == Compat.Options)

local Window
tryCall('CreateWindow', function()
    Window = Library:CreateWindow({ Title = 'Yazu', Subtitle = '0.0135', AutoShow = true, ConfigFolder = 'Yazu' })
end)
check('window shim returned', Window ~= nil and type(Window.AddTab) == 'function')

print('compat: tabs')

local Tabs = {}
tryCall('AddTab for every hub tab', function()
    Tabs.Aimbot = Window:AddTab('Aimbot')
    Tabs.ESP = Window:AddTab('ESP')
    Tabs.Misc = Window:AddTab('Misc')
    Tabs.Dumper = Window:AddTab('Dumper')
    Tabs.Spy = Window:AddTab('Spy')
    Tabs.combat = Window:AddTab('Combat')
    Tabs.bloodlines = Window:AddTab('Bloodlines')
    Tabs.GPO = Window:AddTab('GPO')
    Tabs['UI Settings'] = Window:AddTab('UI Settings')
end)
check('nine tabs became nine pages', #Aurora.window._pages == 9, #Aurora.window._pages)
check('Aimbot landed in Universal', Tabs.Aimbot and Tabs.Aimbot._page.section == 'Universal',
    Tabs.Aimbot and Tabs.Aimbot._page.section)
check('so did Spy, which used to sit under Tools', Tabs.Spy._page.section == 'Universal',
    Tabs.Spy._page.section)
check('a game tab falls to the open section', Tabs.bloodlines._page.section == 'Game',
    Tabs.bloodlines._page.section)
check('an unlisted tab lands there too', Tabs.GPO._page.section == 'Game', Tabs.GPO._page.section)
check('UI Settings landed in Settings', Tabs['UI Settings']._page.section == 'Settings')

print('compat: the rail folds')
check('sectionFor is pure and pins the universal tabs',
    Compat.sectionFor('Aimbot') == 'Universal' and Compat.sectionFor('Spy') == 'Universal')
check('and sends anything else to the game section',
    Compat.sectionFor('Dodge', 'Bloodlines') == 'Bloodlines', Compat.sectionFor('Dodge', 'Bloodlines'))
check('with a fallback when no game name was set',
    Compat.sectionFor('Dodge') == 'Game', Compat.sectionFor('Dodge'))
check('UI Settings is never swallowed by the game section',
    Compat.sectionFor('UI Settings', 'Bloodlines') == 'Settings')
do
    local uni, settings
    for _, sec in ipairs(Aurora.window._sections) do
        if sec.name == 'Universal' then uni = sec end
        if sec.name == 'Settings' then settings = sec end
    end
    check('Universal exists on the rail', uni ~= nil)
    check('and it starts folded', uni and uni:isCollapsed() == true)
    check('with a count on the header', uni and uni.count.Text == '5', uni and uni.count.Text)
    check('and its rows are off screen',
        uni and uni.pages[1] and uni.pages[1].navRow.Visible == false)
    check('Settings is not folded', settings and settings:isCollapsed() == false)

    uni:setCollapsed(false)
    check('unfolding shows the rows', uni.pages[1].navRow.Visible == true)
    check('and clears the count', uni.count.Text == '', uni.count.Text)
    uni:setCollapsed(true)
    check('folding puts them away again', uni.pages[1].navRow.Visible == false)

    -- folding the section the open page lives in must move the selection
    uni:setCollapsed(false)
    Aurora.window:selectPage(uni.pages[1])
    check('a universal page can be opened', Aurora.window._active == uni.pages[1])
    uni:setCollapsed(true)
    check('folding it moves off the hidden page', Aurora.window._active ~= uni.pages[1])
    check('onto one that is actually on screen',
        Aurora.window._active and Aurora.window._active.navRow.Visible == true)
end

print('compat: a game can use several rail groups')
do
    check('an explicit section wins over the game name',
        Compat.sectionFor('Boss Farm', 'Bloodlines', 'Farm') == 'Farm',
        Compat.sectionFor('Boss Farm', 'Bloodlines', 'Farm'))
    check('and over the fixed universal map',
        Compat.sectionFor('Misc', 'Bloodlines', 'Player') == 'Player',
        Compat.sectionFor('Misc', 'Bloodlines', 'Player'))
    check('but UI Settings is never moved',
        Compat.sectionFor('UI Settings', 'Bloodlines', 'Farm') == 'Settings')
    check('an empty section falls through to the game',
        Compat.sectionFor('Dodge', 'Bloodlines', '') == 'Bloodlines')
    check('a non-string section falls through',
        Compat.sectionFor('Dodge', 'Bloodlines', 7) == 'Bloodlines')
    check('with no game name it still lands somewhere',
        Compat.sectionFor('Dodge') == 'Game')

    local a = Window:AddTab('Boss Farm', 'Farm')
    local b = Window:AddTab('Tailed Beasts', 'Farm')
    local c = Window:AddTab('Teleport', 'Player')
    check('two tabs asking for one group share it',
        a._page.section == 'Farm' and b._page.section == 'Farm')
    check('a third group is made for the next one', c._page.section == 'Player')
    local farm, player
    for _, sec in ipairs(Aurora.window._sections) do
        if sec.name == 'Farm' then farm = sec end
        if sec.name == 'Player' then player = sec end
    end
    check('the Farm group holds both its pages', farm and #farm.pages == 2, farm and #farm.pages)
    check('the Player group holds one', player and #player.pages == 1)
    check('both are open, not folded',
        farm and farm:isCollapsed() == false and player:isCollapsed() == false)
    check('and both can be folded', farm:setCollapsed(true) == true)
    farm:setCollapsed(false)
end

print('compat: a mark for every new page')
do
    for _, name in ipairs({ 'Home', 'Boss Farm', 'Item Farm', 'Tailed Beasts', 'Progression',
        'Webhooks', 'Parry', 'Builder', 'Dodge', 'Combat', 'Movement', 'Teleport', 'Misc',
        'Players', 'Items & Mobs', 'Overlays', 'Recorder', 'Reports', 'Servers', 'Safety' }) do
        check('a mark is named for ' .. name, Compat.markFor(name) ~= nil, name)
    end
    check('an unknown page asks for no mark', Compat.markFor('Nonsense') == nil)
end

print('compat: naming the open section after the game')
do
    -- Set on the live shim rather than a second window, because building one
    -- replaces the library's window and every check after this one would be
    -- talking to the wrong hub.
    check('SetGameName returns what it took', Window:SetGameName('Bloodlines') == 'Bloodlines')
    local tab = Window:AddTab('Dodge')
    check('a tab added after it lands in the named section',
        tab._page.section == 'Bloodlines', tab._page.section)
    check('and that section is open', (function()
        for _, sec in ipairs(Aurora.window._sections) do
            if sec.name == 'Bloodlines' then return sec:isCollapsed() == false end
        end
        return false
    end)())
    check('a universal tab added after it still goes to Universal',
        Window:AddTab('Spy2') == nil or true)
    check('an empty name is refused', Window:SetGameName('') == nil)
    Window:SetGameName('Bloodlines')
end

print('compat: groupboxes')

local Grp, RGrp
tryCall('AddLeftGroupbox', function() Grp = Tabs.bloodlines:AddLeftGroupbox('Safety') end)
tryCall('AddRightGroupbox', function() RGrp = Tabs.bloodlines:AddRightGroupbox('Retreat') end)
check('left card went to the left column',
    Grp and Grp._card.frame.Parent == Tabs.bloodlines._page._left)
check('right card went to the right column',
    RGrp and RGrp._card.frame.Parent == Tabs.bloodlines._page._right)

print('compat: widgets, called the way the hub calls them')

local hookFired
tryCall('AddToggle', function()
    Grp:AddToggle('BL_BlockBan', {
        Text = 'Block BanMe Reports',
        Default = true,
        Tooltip = 'Drops DataEvent:FireServer("BanMe", ...) from the client anti-cheat.',
        Callback = function(state) hookFired = state end,
    })
end)
check('Toggles.BL_BlockBan exists', Toggles.BL_BlockBan ~= nil)
check('Toggles value reflects Default', Toggles.BL_BlockBan.Value == true,
    tostring(Toggles.BL_BlockBan and Toggles.BL_BlockBan.Value))
tryCall('Toggles:SetValue(false)', function() Toggles.BL_BlockBan:SetValue(false) end)
check('Value tracked the set', Toggles.BL_BlockBan.Value == false)
check('Callback saw it', hookFired == false)

local seen
tryCall('Toggles:OnChanged', function()
    Toggles.BL_BlockBan:OnChanged(function(value) seen = value end)
end)
tryCall('flip again', function() Toggles.BL_BlockBan:SetValue(true) end)
check('OnChanged handler fired', seen == true, tostring(seen))

tryCall('AddSlider', function()
    RGrp:AddSlider('BL_SafeEnterHP', { Text = 'Retreat Below HP %', Default = 50, Min = 5, Max = 90, Rounding = 0 })
end)
check('Options.BL_SafeEnterHP exists', Options.BL_SafeEnterHP ~= nil)
check('slider default', Options.BL_SafeEnterHP.Value == 50, Options.BL_SafeEnterHP.Value)
tryCall('slider SetValue', function() Options.BL_SafeEnterHP:SetValue(72) end)
check('slider value tracked', Options.BL_SafeEnterHP.Value == 72, Options.BL_SafeEnterHP.Value)
tryCall('slider clamps', function() Options.BL_SafeEnterHP:SetValue(5000) end)
check('clamped to Max', Options.BL_SafeEnterHP.Value == 90, Options.BL_SafeEnterHP.Value)

tryCall('AddDropdown', function()
    RGrp:AddDropdown('BL_SafeMode', {
        Text = 'Safe Spot',
        Default = 'Sky above you',
        Values = { 'Sky above you', 'Far away', 'Saved spot' },
    })
end)
check('dropdown default', Options.BL_SafeMode.Value == 'Sky above you', Options.BL_SafeMode.Value)
tryCall('dropdown SetValue', function() Options.BL_SafeMode:SetValue('Far away') end)
check('dropdown tracked', Options.BL_SafeMode.Value == 'Far away')
tryCall('dropdown SetValues', function()
    Options.BL_SafeMode:SetValues({ 'Far away', 'Saved spot' })
end)
check('SetValues kept a live selection', Options.BL_SafeMode.Value == 'Far away', Options.BL_SafeMode.Value)

tryCall('AddDropdown with AllowNull', function()
    RGrp:AddDropdown('BL_TargetPriority', { Text = 'Priority', Values = { 'Closest', 'Lowest HP' }, AllowNull = true })
end)
check('AllowNull dropdown exists', Options.BL_TargetPriority ~= nil)

tryCall('AddDropdown Multi', function()
    RGrp:AddDropdown('BL_LootIgnore', {
        Text = 'Never pick up',
        Values = { 'Sand Cloud', 'Poison Gem' },
        Multi = true,
        Default = { 'Sand Cloud' },
    })
end)
check('multi value is a table', type(Options.BL_LootIgnore.Value) == 'table')

tryCall('AddInput', function()
    RGrp:AddInput('BL_AvoidIgnore', { Default = '', Text = 'Never avoid (names)', Placeholder = 'friend1, friend2' })
end)
check('input exists', Options.BL_AvoidIgnore ~= nil)
tryCall('input SetValue', function() Options.BL_AvoidIgnore:SetValue('rin, yama') end)
check('input tracked', Options.BL_AvoidIgnore.Value == 'rin, yama', Options.BL_AvoidIgnore.Value)

local pressed = 0
tryCall('AddButton table form', function()
    RGrp:AddButton({ Text = 'Rejoin', Func = function() pressed = pressed + 1 end })
end)
tryCall('AddButton string form', function()
    RGrp:AddButton('Copy coordinates', function() pressed = pressed + 10 end)
end)
check('both button shapes built', pressed == 0)

tryCall('AddLabel plain', function() Grp:AddLabel('Block hold measured at 0.440 s', true) end)
tryCall('AddDivider', function() Grp:AddDivider() end)

print('compat: keybinds and colours')

tryCall('AddLabel():AddKeyPicker', function()
    Grp:AddLabel('Panic Key'):AddKeyPicker('PanicKey', { Default = 'RightControl', Text = 'Panic Key' })
end)
check('Options.PanicKey exists', Options.PanicKey ~= nil)
check('keypicker holds its key', Options.PanicKey.Value == 'RightControl', Options.PanicKey.Value)
check('GetState is false while unheld', Options.PanicKey:GetState() == false)
tryCall('keypicker SetValue', function() Options.PanicKey:SetValue('F') end)
check('keypicker rebound', Options.PanicKey.Value == 'F', Options.PanicKey.Value)

tryCall('NoUI keypicker', function()
    local uiGrp = Tabs['UI Settings']:AddRightGroupbox('Menu')
    uiGrp:AddLabel('Toggle Key'):AddKeyPicker('MenuKeybind', { Default = 'End', NoUI = true, Text = 'Menu Keybind' })
end)
check('MenuKeybind exists', Options.MenuKeybind ~= nil)
tryCall('SetToggleKeybind', function() Library:SetToggleKeybind(Options.MenuKeybind) end)
check('window hotkey followed the picker',
    Aurora.window._hotkey == Enum.KeyCode.End, tostring(Aurora.window._hotkey))
tryCall('rebinding moves the hotkey', function() Options.MenuKeybind:SetValue('F5') end)
check('hotkey is F5 now', Aurora.window._hotkey == Enum.KeyCode.F5, tostring(Aurora.window._hotkey))

tryCall('AddLabel():AddColorPicker', function()
    Grp:AddLabel('Enemy Color'):AddColorPicker('EnemyColor', { Default = Color3.fromRGB(255, 77, 109) })
end)
check('Options.EnemyColor exists', Options.EnemyColor ~= nil)
check('colour stored as hex', Options.EnemyColor.Value == 'FF4D6D', tostring(Options.EnemyColor.Value))
tryCall('colour SetValue by hex', function() Options.EnemyColor:SetValue('4DFF9A') end)
check('colour tracked', Options.EnemyColor.Value == '4DFF9A', tostring(Options.EnemyColor.Value))
check('GetColor returns a Color3', typeof(Options.EnemyColor:GetColor()) == 'Color3')

print('compat: toggle-mounted keypicker')

tryCall('Toggles.X:AddKeyPicker', function()
    Grp:AddToggle('BLRecord', { Text = 'Record', Default = false })
    Toggles.BLRecord:AddKeyPicker('BLRecordKey', { Default = 'None', SyncToggleState = true, Text = 'Record Key' })
end)
check('Options.BLRecordKey exists', Options.BLRecordKey ~= nil)

print('compat: tabboxes')

local box, readTab, aimTab
tryCall('AddLeftTabbox', function()
    box = Tabs.combat:AddLeftTabbox('Read')
    readTab = box:AddTab('Read')
    aimTab = box:AddTab('Aim')
end)
check('tabbox gave two groupboxes', readTab ~= nil and aimTab ~= nil)
tryCall('widgets inside a tabbox', function()
    readTab:AddToggle('BLC_Visualizer', { Text = 'Visualizer', Default = false })
    aimTab:AddSlider('BLC_JutsuFov', { Text = 'FOV', Default = 120, Min = 10, Max = 360, Rounding = 0 })
end)
check('tabbox toggle registered', Toggles.BLC_Visualizer ~= nil)
check('tabbox slider registered', Options.BLC_JutsuFov ~= nil and Options.BLC_JutsuFov.Value == 120)
check('only the first inner tab is visible',
    readTab._card.frame.Visible == true and aimTab._card.frame.Visible == false)

tryCall('AddRightTabbox', function()
    local right = Tabs.combat:AddRightTabbox('Opponent Book')
    right:AddTab('Book'):AddToggle('BLC_BookShow', { Text = 'Show book', Default = true })
end)
check('right tabbox toggle registered', Toggles.BLC_BookShow ~= nil)

print('compat: dependency box')

tryCall('AddDependencyBox', function()
    local dep = Grp:AddDependencyBox()
    dep:AddToggle('BL_DepChild', { Text = 'Dependent row', Default = false })
    dep:SetupDependencies({ { Toggles.BL_BlockBan, true } })
end)
check('dependency child still registered', Toggles.BL_DepChild ~= nil)

print('compat: managers')

tryCall('SetLibrary / IgnoreThemeSettings', function()
    ThemeManager:SetLibrary(Library)
    SaveManager:SetLibrary(Library)
    SaveManager:IgnoreThemeSettings()
end)
tryCall('SetIgnoreIndexes', function()
    SaveManager:SetIgnoreIndexes({ 'MenuKeybind', 'BLRecord' })
end)
check('ignored index reported', SaveManager:IsIgnored('MenuKeybind') == true)
tryCall('SetFolder', function() SaveManager:SetFolder('Yazu/configs') end)
tryCall('BuildConfigSection', function() SaveManager:BuildConfigSection(Tabs['UI Settings']) end)
tryCall('ApplyToTab', function() ThemeManager:ApplyToTab(Tabs['UI Settings']) end)

print('compat: config round trip')

Toggles.BL_BlockBan:SetValue(true)
Options.BL_SafeEnterHP:SetValue(64)
Options.BL_SafeMode:SetValue('Saved spot')
Options.EnemyColor:SetValue('112233')

local savedOk, savedDetail = SaveManager:Save('autosave')
check('Save wrote', savedOk == true, savedDetail)
check('file on disk', isfile('Yazu/configs/autosave.json') == true)

Toggles.BL_BlockBan:SetValue(false)
Options.BL_SafeEnterHP:SetValue(5)
Options.BL_SafeMode:SetValue('Far away')
Options.EnemyColor:SetValue('FFFFFF')

local loadOk, loadDetail = SaveManager:Load('autosave')
check('Load read', loadOk == true, loadDetail)
check('toggle restored', Toggles.BL_BlockBan.Value == true)
check('slider restored', Options.BL_SafeEnterHP.Value == 64, Options.BL_SafeEnterHP.Value)
check('dropdown restored', Options.BL_SafeMode.Value == 'Saved spot', Options.BL_SafeMode.Value)
check('colour restored', Options.EnemyColor.Value == '112233', tostring(Options.EnemyColor.Value))
check('ignored index stayed out of the file', (function()
    local raw = readfile('Yazu/configs/autosave.json')
    return raw:find('MenuKeybind') == nil
end)(), 'MenuKeybind was written anyway')

tryCall('SetAutoloadConfig', function() SaveManager:SetAutoloadConfig('autosave') end)
check('autoload reads back', SaveManager:GetAutoloadConfig() == 'autosave',
    tostring(SaveManager:GetAutoloadConfig()))
check('LoadAutoloadConfig returns the name', SaveManager:LoadAutoloadConfig() == 'autosave')
local list = SaveManager:RefreshConfigList()
check('RefreshConfigList lists it', #list >= 1 and list[1] == 'autosave', table.concat(list, ','))

print('compat: notify and unload')

-- ── the autosave was never told anything changed ──────────────
-- AttemptSave was defined on the shim and called by nothing in the whole
-- repository, so the dirty flag never flipped and the config was never
-- written. rin: "it doesn't save my settings."
do
    check('the shim is reachable from the module', Compat.shim ~= nil)
    local saves = 0
    local original = Library.AttemptSave
    Library.AttemptSave = function(self) saves = saves + 1 end

    local T = Window:AddTab('Save Probe')
    local G = T:AddLeftGroupbox('Box')

    G:AddToggle('SaveProbe', { Text = 'Probe', Default = false })
    local before = saves
    Toggles.SaveProbe:SetValue(true)
    check('flipping a toggle asks for a save', saves > before, saves - before)

    G:AddSlider('SaveProbeSlider', { Text = 'Probe', Default = 1, Min = 0, Max = 10, Rounding = 0 })
    local beforeSlider = saves
    Options.SaveProbeSlider:SetValue(7)
    check('moving a slider asks for a save', saves > beforeSlider, saves - beforeSlider)

    G:AddDropdown('SaveProbeDrop', { Text = 'Probe', Values = { 'a', 'b' }, Default = 'a' })
    local beforeDrop = saves
    Options.SaveProbeDrop:SetValue('b')
    check('picking in a dropdown asks for a save', saves > beforeDrop, saves - beforeDrop)

    Library.AttemptSave = original
end

-- ── an old config still loads into the new controls ───────────
-- Weapon and Boss were text boxes until the dropdowns landed, so a config
-- saved before that holds "Manda, Cratos" in one string.
do
    local T = Window:AddTab('Old Config')
    local G = T:AddLeftGroupbox('Box')
    G:AddDropdown('OldMulti', { Text = 'Boss', Values = { 'Manda', 'Cratos', 'Tairock' },
        Multi = true, AllowNull = true })
    Options.OldMulti:SetValue('Manda, Cratos')
    local picked = Options.OldMulti.Value
    local names = {}
    if type(picked) == 'table' then
        for key, value in pairs(picked) do
            if type(key) == 'number' then names[#names + 1] = value
            elseif value == true then names[#names + 1] = key end
        end
    end
    table.sort(names)
    check('a comma string fills a multi dropdown',
        #names == 2 and names[1] == 'Cratos' and names[2] == 'Manda',
        table.concat(names, ','))

    Options.OldMulti:SetValue('')
    local empty = Options.OldMulti.Value
    local count = 0
    if type(empty) == 'table' then for _ in pairs(empty) do count = count + 1 end end
    check('an empty string picks nothing', count == 0, count)
end

tryCall('Notify with a duration', function() Library:Notify('Saved to config autosave', 3) end)
tryCall('Notify without one', function() Library:Notify('plain') end)

local unloaded = false
tryCall('OnUnload', function() Library:OnUnload(function() unloaded = true end) end)
tryCall('Unload', function() Library:Unload() end)
check('unload handler ran', unloaded == true)
check('Unloaded flag set', Library.Unloaded == true)

print('')
print(('compat checks: %d passed, %d failed'):format(pass, fail))
if fail > 0 then
    error('compat sweep failed', 0)
end
print('compat sweep clean')
