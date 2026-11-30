-- ================================================================
--  Yazu | main.lua  —  THE ONLY FILE USERS EXECUTE
--  All other files are loaded from your GitHub repo below.
-- ================================================================

local repo = 'https://raw.githubusercontent.com/yahzuu/Yazu/main/'

local function load(path)
    return loadstring(game:HttpGet(repo .. path))()
end

-- ── 1. UI Library (Obsidian: Linoria-style API, maintained) ──────
-- The old Linoria setup is kept in main_linoria_backup.lua.
local libRepo      = 'https://raw.githubusercontent.com/deividcomsono/Obsidian/main/'
local Library      = loadstring(game:HttpGet(libRepo .. 'Library.lua'))()
local ThemeManager = loadstring(game:HttpGet(libRepo .. 'addons/ThemeManager.lua'))()
local SaveManager  = loadstring(game:HttpGet(libRepo .. 'addons/SaveManager.lua'))()

-- Linoria put Toggles / Options in the global table and every feature file reads
-- them from there; Obsidian keeps them on the Library, so share them the same way.
local genv = (type(getgenv) == 'function' and getgenv()) or _G
genv.Toggles = Library.Toggles
genv.Options = Library.Options
Toggles, Options = Library.Toggles, Library.Options
Library.ForceCheckbox = false

-- ── 2. Services & shared state ────────────────────────────────
local Services = load('core/services.lua')
local State    = load('core/state.lua')

-- ── 3. Window ─────────────────────────────────────────────────
local RunService       = Services.RunService
local UserInputService = Services.UserInputService

local Window = Library:CreateWindow({
    Title = 'Yazu',
    Footer = 'version 0.0127',
    Center = true,
    AutoShow = true,
    Resizable = true,
    NotifySide = 'Right',
})

UserInputService.MouseIcon = ''
RunService.RenderStepped:Connect(function()
    if UserInputService.MouseIcon ~= '' then UserInputService.MouseIcon = '' end
end)

-- ── 4. Tabs ───────────────────────────────────────────────────
local placeId = game.PlaceId

local Tabs = {
    Aimbot = Window:AddTab('Aimbot', 'crosshair'),
    ESP    = Window:AddTab('ESP', 'eye'),
    Misc   = Window:AddTab('Misc', 'wrench'),
    Dumper = Window:AddTab('Dumper', 'database'),

}

-- Place-specific tabs added BEFORE UI Settings
if placeId == 185655149 then
    Tabs.BXBRG = Window:AddTab('BXBRG', 'house')
end

if placeId == 6137321701 then
    Tabs.blair = Window:AddTab('blair', 'ghost')
end

if placeId == 6348640020 then
    Tabs.blair = Window:AddTab('blair', 'ghost')
end

if placeId == 10266164381 then
    Tabs.bloodlines = Window:AddTab('bloodlines', 'swords')
end

-- Basketball: two place ids from the user; GameId 7529591378 is the universe of
-- place 119587547774646 (dump manifest), so every subplace of that game matches.
local BASKETBALL_PLACES = { [80681221431821] = true, [119587547774646] = true }
local BASKETBALL_GAME_ID = 7529591378
local isBasketball = BASKETBALL_PLACES[placeId] == true or game.GameId == BASKETBALL_GAME_ID
if isBasketball then
    Tabs.Basketball = Window:AddTab('Basketball', 'circle-dot')
end

-- Murder mystery: PlaceId 142823291, GameId 66654135 (dump manifest).
local isMM2 = placeId == 142823291 or game.GameId == 66654135
if isMM2 then
    Tabs.MM2 = Window:AddTab('MM2', 'knife')
end
-- Ragdoll Football: PlaceId 81469298413354, GameId 10766921988 (dump manifest).
local isRagdoll = placeId == 81469298413354 or game.GameId == 10766921988
if isRagdoll then
    Tabs.Ragdoll = Window:AddTab('Ragdoll', 'trophy')
end
-- Ultimate Football: PlaceIds 4940687511 (dump) and 2338325648 (user), GameId 184199275.
local isUltimate = placeId == 4940687511 or placeId == 2338325648 or game.GameId == 184199275
if isUltimate then
    Tabs.UltimateFootball = Window:AddTab('Football', 'trophy')
end
-- Half Punch: PlaceId 73547227876007, GameId 10773149360 (dump manifest).
local isHalfPunch = placeId == 73547227876007 or game.GameId == 10773149360
if isHalfPunch then
    Tabs.HalfPunch = Window:AddTab('Half Punch', 'hand-fist')
end
-- UI Settings must always be last
Tabs['UI Settings'] = Window:AddTab('UI Settings', 'settings')

-- ── 5. Features ───────────────────────────────────────────────
-- Each feature is wrapped in pcall so one failing cannot block the others

local function safeLoad(path)
    local ok, err = pcall(function()
        load(path)(State, Tabs, Services, Library)
    end)
    if not ok then
        warn('[Yazu] Failed to load ' .. path .. ': ' .. tostring(err))
    end
end

safeLoad('features/aimbot.lua')
safeLoad('features/esp.lua')
-- >>> misc toggle capture
local togglesBeforeMisc = {}
for idx in pairs(Toggles) do togglesBeforeMisc[idx] = true end
safeLoad('features/misc.lua')
-- Every toggle misc.lua just created that starts off. Toggles that start on by design
-- (for example DesyncAutoOff, a safety option) are left alone.
local MiscToggleIds = {}
for idx, toggle in pairs(Toggles) do
    if not togglesBeforeMisc[idx] and toggle.Value == false then MiscToggleIds[#MiscToggleIds + 1] = idx end
end
table.sort(MiscToggleIds)
-- <<< misc toggle capture
safeLoad('features/dumper.lua')
safeLoad('features/game_dumper.lua')
safeLoad('features/universal_dumper.lua')

local placeFeatures = {
    [185655149] = 'features/bloxburg.lua',
    [6137321701] = 'features/blair.lua',
    [6348640020] = 'features/blair.lua',
    [10266164381] = 'features/bloodlines.lua',
}

if placeFeatures[placeId] then
    safeLoad(placeFeatures[placeId])
end

if isBasketball then
    safeLoad('features/basketball.lua')
end

if isMM2 then
    safeLoad('features/mm2.lua')
end

if isRagdoll then
    safeLoad('features/ragdoll_football.lua')
end

if isUltimate then
    safeLoad('features/ultimate_football.lua')
end

if isHalfPunch then
    safeLoad('features/half_punch.lua')
end

-- ── Scrollbars ────────────────────────────────────────────────
-- Obsidian (like Linoria) scrolls each tab column with the wheel but hides the
-- bar (ScrollBarThickness 0). Show a thin bar in the theme's accent color.
local function showScrollbars()
    for _, tab in pairs(Tabs) do
        for _, side in pairs(type(tab) == 'table' and tab.Sides or {}) do
            if typeof(side) == 'Instance' and side:IsA('ScrollingFrame') then
                side.ScrollBarThickness = 4
                side.ScrollBarImageTransparency = 0.15
                side.VerticalScrollBarInset = Enum.ScrollBarInset.ScrollBar
                side.ScrollBarImageColor3 = Library.Scheme and Library.Scheme.AccentColor or Color3.fromRGB(125, 85, 255)
                if type(Library.AddToRegistry) == 'function' then
                    Library:AddToRegistry(side, { ScrollBarImageColor3 = 'AccentColor' })
                end
            end
        end
    end
end
pcall(showScrollbars)

-- ── 6. UI Settings tab ────────────────────────────────────────
local UIGrp = Tabs['UI Settings']:AddRightGroupbox('Menu')
UIGrp:AddButton({ Text = 'Unload', Func = function() Library:Unload() end })
UIGrp:AddLabel('Toggle Key'):AddKeyPicker('MenuKeybind', { Default = 'End', NoUI = true, Text = 'Menu Keybind' })
Library.ToggleKeybind = Options.MenuKeybind

ThemeManager:SetLibrary(Library)
SaveManager:SetLibrary(Library)
SaveManager:IgnoreThemeSettings()
SaveManager:SetIgnoreIndexes({ 'MenuKeybind' })
SaveManager:SetIgnoreIndexes(MiscToggleIds)
ThemeManager:SetFolder('Yazu')
SaveManager:SetFolder('Yazu/configs')
SaveManager:BuildConfigSection(Tabs['UI Settings'])
ThemeManager:ApplyToTab(Tabs['UI Settings'])
-- >>> autoload gate
-- A saved config must never switch a Misc feature on (Fly, Desync, Null Strike, ...).
-- During the autoload, SetValue(true) is ignored for those toggles; saved sliders and
-- dropdowns still load. A short follow-up pass turns off anything that slipped through.
local gatedSetValue = {}
for _, idx in ipairs(MiscToggleIds) do
    local toggle = Toggles[idx]
    if toggle and type(toggle.SetValue) == 'function' then
        local original = toggle.SetValue
        gatedSetValue[idx] = original
        toggle.SetValue = function(self, value)
            if value then return end
            return original(self, value)
        end
    end
end
SaveManager:LoadAutoloadConfig()
for idx, original in pairs(gatedSetValue) do Toggles[idx].SetValue = original end
task.delay(1.5, function()
    for _, idx in ipairs(MiscToggleIds) do
        local toggle = Toggles[idx]
        if toggle and toggle.Value then toggle:SetValue(false) end
    end
end)
-- <<< autoload gate

print("version0.0127")
