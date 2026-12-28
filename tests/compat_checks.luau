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
check('Aimbot landed in Core', Tabs.Aimbot and Tabs.Aimbot._page.section == 'Core',
    Tabs.Aimbot and Tabs.Aimbot._page.section)
check('Bloodlines got its own section', Tabs.bloodlines._page.section == 'Bloodlines',
    Tabs.bloodlines._page.section)
check('an unlisted tab falls to Game', Tabs.GPO._page.section == 'Game', Tabs.GPO._page.section)
check('UI Settings landed in Settings', Tabs['UI Settings']._page.section == 'Settings')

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
