-- ================================================================
--  Yazu | main.lua  —  THE ONLY FILE USERS EXECUTE
--  All other files are loaded from your GitHub repo below.
-- ================================================================

local repo = 'https://raw.githubusercontent.com/yahzuu/Yazu/main/'

-- raw.githubusercontent caches a file for minutes after a push, and an edge
-- near the player can hold the old copy long after the new one is live
-- everywhere else. The hub looks identical either way, so a run on stale
-- code is indistinguishable from a run on fresh code until something that
-- was just fixed is still broken. Several debugging rounds went that way.
-- A query string the CDN has not seen is a different cache key, so this
-- always pulls what was last pushed.
local function cacheBust(url)
    return url .. '?cb=' .. tostring(math.floor(tick() * 1000))
        .. tostring(math.random(100000, 999999))
end

local function load(path)
    return loadstring(game:HttpGet(cacheBust(repo .. path)))()
end

-- ── 1. UI Library ─────────────────────────────────────────────
--  Aurora, built in this repo under ui/. ui/Compat.lua puts the old Linoria
--  names (AddTab, AddLeftGroupbox, AddToggle, Toggles, Options) on top of it,
--  so every feature file keeps working unchanged and only this file moved.
local Aurora       = load('ui/init.lua')(load)
local Compat       = Aurora:Compat()
local Library      = Compat.build()
local ThemeManager = Compat.themeManager()
local SaveManager  = Compat.saveManager()

-- ── 2. Services & shared state ────────────────────────────────
local Services = load('core/services.lua')
local State    = load('core/state.lua')

-- ── 3. Window ─────────────────────────────────────────────────
local RunService       = Services.RunService
local UserInputService = Services.UserInputService

local Window = Library:CreateWindow({
    Title = 'Yazu',
    Subtitle = '0.0135',
    Footer = 'place ' .. tostring(game.PlaceId),
    AutoShow = true,
    ConfigFolder = 'Yazu',
})

-- Tab marks. These are PNGs in this repo under assets/icons/; the library
-- writes them into the executor's own workspace folder once and hands Roblox
-- a content id from there, so there is no Roblox upload and no moderation
-- wait. It runs off the main thread and every tab draws a Glyph until its
-- mark lands, so a blocked CDN or an executor with no getcustomasset costs
-- nothing but a line in the console.
pcall(function()
    Aurora:LoadIcons(function(url) return game:HttpGet(url) end)
end)

UserInputService.MouseIcon = ''
RunService.RenderStepped:Connect(function()
    if UserInputService.MouseIcon ~= '' then UserInputService.MouseIcon = '' end
end)

-- ── 4. Tabs ───────────────────────────────────────────────────
local placeId = game.PlaceId

-- rin approved this shape from the design. Six rows used to sit above the
-- rail groups with no group of their own, which made the rail read as a list
-- with a pile on top of it, and one of them was a second page also called
-- Misc. Every row is now in a group, and no name appears twice.
--
-- The group a universal page lands in depends on the place, because a game
-- with no groups at all gets a flat list and must not grow headers for two
-- pages. UNIVERSAL_GROUP is nil everywhere but Bloodlines.
local UNIVERSAL_GROUP = nil
local TOOLS_GROUP = nil
if placeId == 10266164381 then
    UNIVERSAL_GROUP = 'Any Game'
    TOOLS_GROUP = 'Tools'
end

local Tabs = {}

-- Place-specific tabs added BEFORE UI Settings
if placeId == 185655149 then
    Tabs.BXBRG = Window:AddTab('BXBRG')
end

if placeId == 6137321701 then
    Tabs.blair = Window:AddTab('blair')
end

if placeId == 6348640020 then
    Tabs.blair = Window:AddTab('blair')
end

if placeId == 10266164381 then
    -- Twenty pages across seven rail groups, the shape Zero Hub uses and rin
    -- asked for. The problem was never the look: the auto farm sat at
    -- Overview > Progression tabbox > Farm sub-tab, three levels down with no
    -- breadcrumb, so from inside it you could not see where you were.
    --
    -- The rule each page is built to: the page is named after the thing you
    -- want to do, not after the file the code lives in. Boss Farm, not
    -- Autoplay. Reports, not Diagnostics.
    Window:SetGameName('Bloodlines')

    -- MAIN. Safety comes here from its own World group: it is the first
    -- thing rin checks, not a corner of the world.
    Tabs.blHome       = Window:AddTab('Home', 'Main')
    Tabs.blCombat     = Window:AddTab('Combat', 'Main')
    Tabs.blSafety     = Window:AddTab('Safety', 'Main')
    Tabs.combat       = Tabs.blCombat

    -- FARM
    Tabs.blBossFarm   = Window:AddTab('Boss Farm', 'Farm')
    Tabs.blBeasts     = Window:AddTab('Tailed Beasts', 'Farm')
    Tabs.blItemFarm   = Window:AddTab('Item Farm', 'Farm')
    Tabs.blProgress   = Window:AddTab('Progression', 'Farm')
    Tabs.blWebhooks   = Window:AddTab('Webhooks', 'Farm')

    -- DEFENCE. Parry, the thing that teaches it, and Dodge. Dodge used to be
    -- a group holding exactly one page, which costs a row to say nothing.
    Tabs.blParry      = Window:AddTab('Parry', 'Defence')
    Tabs.blBuilder    = Window:AddTab('Builder', 'Defence')
    Tabs.blDodge      = Window:AddTab('Dodge', 'Defence')

    -- PLAYER. 'Utility', because the universal page is the one called Extras
    -- and neither of them should be called Misc.
    Tabs.blMovement   = Window:AddTab('Movement', 'Player')
    Tabs.blTeleport   = Window:AddTab('Teleport', 'Player')
    Tabs.blMisc       = Window:AddTab('Utility', 'Player')

    -- VISUALS
    Tabs.blPlayers    = Window:AddTab('Players', 'Visuals')
    Tabs.blItemsMobs  = Window:AddTab('Items & Mobs', 'Visuals')
    Tabs.blOverlays   = Window:AddTab('Overlays', 'Visuals')

    -- TOOLS. Dumper and Spy were already made above, into this group.
    Tabs.blReports    = Window:AddTab('Reports', 'Tools')
    Tabs.blServers    = Window:AddTab('Servers', 'Tools')
    -- Recording is what makes a report, so they share a page rather than
    -- costing two rows for one job.
    Tabs.blRecorder   = Tabs.blReports

    -- Older names every feature file still falls back to, so a groupbox that
    -- was not re-routed lands on a real page instead of erroring on a nil.
    Tabs.blOverview   = Tabs.blHome
    Tabs.blFarm       = Tabs.blBossFarm
    Tabs.blEsp        = Tabs.blPlayers
    Tabs.blDrops      = Tabs.blItemFarm
    Tabs.bloodlines   = Tabs.blHome
end

-- Bloodlines lobby, the menu place you land in after a failed hop:
-- PlaceId 5571328985, GameId 1946714362 (lobby dump manifest, 2026-12-28).
-- Same universe as the game, which is why a teleport between the two is allowed.
if placeId == 5571328985 then
    Tabs.lobby = Window:AddTab('Lobby')
end

-- Basketball: two place ids from the user; GameId 7529591378 is the universe of
-- place 119587547774646 (dump manifest), so every subplace of that game matches.
local BASKETBALL_PLACES = { [80681221431821] = true, [119587547774646] = true }
local BASKETBALL_GAME_ID = 7529591378
local isBasketball = BASKETBALL_PLACES[placeId] == true or game.GameId == BASKETBALL_GAME_ID
if isBasketball then
    Tabs.Basketball = Window:AddTab('Basketball')
end

-- Murder mystery: PlaceId 142823291, GameId 66654135 (dump manifest).
local isMM2 = placeId == 142823291 or game.GameId == 66654135
if isMM2 then
    Tabs.MM2 = Window:AddTab('MM2')
end
-- Ragdoll Football: PlaceId 81469298413354, GameId 10766921988 (dump manifest).
local isRagdoll = placeId == 81469298413354 or game.GameId == 10766921988
if isRagdoll then
    Tabs.Ragdoll = Window:AddTab('Ragdoll')
end
-- Ultimate Football: PlaceIds 4940687511 (dump) and 2338325648 (user), GameId 184199275.
local isUltimate = placeId == 4940687511 or placeId == 2338325648 or game.GameId == 184199275
if isUltimate then
    Tabs.UltimateFootball = Window:AddTab('Football')
end
-- Half Punch: PlaceId 73547227876007, GameId 10773149360 (dump manifest).
local isHalfPunch = placeId == 73547227876007 or game.GameId == 10773149360
if isHalfPunch then
    Tabs.HalfPunch = Window:AddTab('Half Punch')
end
-- Grand Piece Online: PlaceId 7465136166, GameId 648454481 (dump manifest, placeVersion 1662).
local isGPO = placeId == 7465136166 or game.GameId == 648454481
if isGPO then
    Tabs.GPO = Window:AddTab('GPO')
end
-- Titan / ODM-gear game: gameId 4658598196, mission place 13379349730, lobby place 14916516914 (dump manifests).
local isAOT = placeId == 13379349730 or placeId == 14916516914 or game.GameId == 4658598196
if isAOT then
    Tabs.AOT = Window:AddTab('AOT')
end
-- Volleyball Legends: PlaceId 73956553001240, GameId 6931042565 (dump manifest, placeVersion 4166).
local isVolleyball = placeId == 73956553001240 or game.GameId == 6931042565
if isVolleyball then
    Tabs.Volleyball = Window:AddTab('Volleyball')
end
-- The pages that show whatever rin is playing come after the ones that only
-- show here. They used to be first and ungrouped, which put a pile of rows
-- above the rail's own headings.
--
-- 'Extras', not 'Misc'. Bloodlines has a Player page that was also called
-- Misc, and a rail that answers the same word twice is a rail you have to
-- open both to tell apart.
Tabs.Aimbot = Window:AddTab('Aimbot', UNIVERSAL_GROUP)
Tabs.ESP    = Window:AddTab('ESP', UNIVERSAL_GROUP)
Tabs.Misc   = Window:AddTab('Extras', UNIVERSAL_GROUP)
Tabs.Dumper = Window:AddTab('Dumper', TOOLS_GROUP)
Tabs.Spy    = Window:AddTab('Spy', TOOLS_GROUP)

-- UI Settings must always be last, and keeps its own heading: sectionFor
-- returns Settings for it whatever group is asked for, which is right.
Tabs['UI Settings'] = Window:AddTab('UI Settings', UNIVERSAL_GROUP)

-- ── 5. Features ───────────────────────────────────────────────
-- Each feature is wrapped in pcall so one failing cannot block the others

-- Every load result is kept, not only warned about. Wave runs elevated and
-- its console cannot be read from outside, so a feature file that dies on
-- load takes a whole page down in silence -- which is exactly how the
-- Tailed Beasts page sat dead for two builds. The self-check below writes
-- this list to disk.
State.YazuLoads = {}

-- Every feature file starts with `local Toggles = getgenv().Toggles`, so it
-- works against whatever table is published at the moment it loads. That is
-- fine while one hub is running. It is not fine when a second one starts in
-- the same Luau VM, because the second hub's Compat publishes fresh Toggles
-- and Options tables over the first hub's, and a feature of the first hub
-- that happens to load after that moment reads the second hub's empty table.
-- Its own toggles were published into the first hub's table, so they are
-- simply not there, and the file dies on the first `Toggles.X:OnChanged`.
--
-- That is the failure the self-check kept catching: three files on one run,
-- two on another, none on the one before, never the same files twice,
-- always `attempt to index nil with 'OnChanged'`.
--
-- This run's tables are pinned back over the globals immediately before
-- every feature loads, so a feature always captures the tables belonging to
-- the hub that is loading it. Whether they had been replaced is recorded,
-- because a silent repair that nobody can see is how this went unnoticed.
local genv = (type(getgenv) == 'function' and getgenv()) or _G
genv.YAZU_RUNS = (tonumber(genv.YAZU_RUNS) or 0) + 1
local MY_RUN = genv.YAZU_RUNS
-- rin asked why it runs twice when the autoexec file only loads it once.
-- Worth answering with evidence rather than a theory, so each run writes
-- down the place it started in. Two runs both in the game place would mean
-- something really is injecting twice; a lobby run followed by a game run
-- means getgenv survived the teleport between them, which is a count of
-- places visited and not of hubs fighting each other.
genv.YAZU_RUN_PLACES = genv.YAZU_RUN_PLACES or {}
genv.YAZU_RUN_PLACES[#genv.YAZU_RUN_PLACES + 1] = tostring(game.PlaceId)
State.YazuRunPlaces = genv.YAZU_RUN_PLACES
local MY_TOGGLES = genv.Toggles
local MY_OPTIONS = genv.Options
State.YazuRun = MY_RUN
State.YazuTablesTaken = 0

local function pinTables()
    local taken = (genv.Toggles ~= MY_TOGGLES) or (genv.Options ~= MY_OPTIONS)
    if taken then
        State.YazuTablesTaken = State.YazuTablesTaken + 1
    end
    genv.Toggles = MY_TOGGLES
    genv.Options = MY_OPTIONS
    return taken
end

local function recordLoad(path, ok, err, attempts, taken)
    State.YazuLoads[#State.YazuLoads + 1] = {
        path = path,
        ok = ok and true or false,
        err = (not ok) and tostring(err) or nil,
        attempts = attempts or 1,
        taken = taken or false,
    }
end

-- ── Feature cleanups ──────────────────────────────────────────
--  A feature file may return a function that undoes what it did. They are
--  collected here and run on unload, and they are also parked in the shared
--  environment so that a LATER run can clean up after an earlier one: an
--  instance that was never asked to unload cannot clean itself, and before
--  tonight nothing else could either.
local CLEANUP_KEY = 'YAZU_FEATURE_CLEANUPS'
local cleanups = {}

local function keepCleanup(path, returned)
    if type(returned) ~= 'function' then return returned end
    cleanups[#cleanups + 1] = { path = path, fn = returned }
    return returned
end

--- Run every cleanup a previous run left parked, before this run adds its
--- own. Returns how many were run, which the self-check reports: a number
--- above zero means a previous run really had been leaking.
local function sweepPreviousRun()
    local g = (type(getgenv) == 'function' and getgenv()) or _G
    local parked = g[CLEANUP_KEY]
    g[CLEANUP_KEY] = nil
    if type(parked) ~= 'table' then return 0 end
    local ran = 0
    for _, entry in ipairs(parked) do
        if type(entry) == 'table' and type(entry.fn) == 'function' then
            local ok = pcall(entry.fn)
            if ok then ran = ran + 1 end
        end
    end
    if ran > 0 then
        print('[Yazu] swept ' .. ran .. ' leftover feature cleanup(s) from a previous run')
    end
    return ran
end

local SWEPT = sweepPreviousRun()

local function runCleanups()
    local ran = 0
    for index = #cleanups, 1, -1 do
        local entry = cleanups[index]
        if type(entry.fn) == 'function' and pcall(entry.fn) then ran = ran + 1 end
    end
    cleanups = {}
    local g = (type(getgenv) == 'function' and getgenv()) or _G
    g[CLEANUP_KEY] = nil
    return ran
end

local function safeLoad(path)
    -- xpcall rather than pcall: a traceback says which call reached the
    -- failing line, which a bare message does not. The self-check writes
    -- it to disk, and that is the only way it can be read on a machine
    -- where the executor runs elevated.
    local taken = pinTables()
    local trace
    local ok, err = xpcall(function()
        -- THE 2 FPS FAULT, 2026-12-29. This line used to be
        --     load(path)(State, Tabs, Services, Library)
        -- with the return value thrown on the floor. Every feature file ends
        -- with `return function() ... disconnect ... end`, and not one of
        -- those was ever called. A reload unloaded the UI and left every
        -- feature's Heartbeat and RenderStepped connection running, so each
        -- reload stacked another full set on top of the last. Seven runs were
        -- alive in rin's VM and the game was at 2 FPS with the CPU pinned,
        -- which is exactly what hundreds of orphaned per-frame callbacks
        -- look like. He guessed it himself: "maybe you forgot to unload the
        -- previous scripts".
        keepCleanup(path, load(path)(State, Tabs, Services, Library))
    end, function(message)
        trace = debug and debug.traceback and debug.traceback(tostring(message), 2) or nil
        return message
    end)
    recordLoad(path, ok, trace or err, 1, taken)
    if not ok then
        warn('[Yazu] Failed to load ' .. path .. ': ' .. tostring(err))
    end
end

-- Like safeLoad, but a feature that must be there (the Bloodlines recorder) is tried up to three times: a failed download or a
-- half-ready game is the usual reason it is missing on one run and present on the next.
-- The retry covers the download, not the feature.
--
-- It used to re-run the whole thing: fetch, compile and call, up to three
-- times. A feature that built half its UI and then threw got called again
-- and built that half a second time, which is why the self-check found the
-- Recorder page carrying two cards both named "What To Record". Fetching
-- and calling are separate now, so the body runs exactly once however many
-- times the download has to be retried.
local function safeLoadRetry(path, tries)
    local fn, last
    for attempt = 1, tries do
        local ok, got = pcall(load, path)
        if ok and type(got) == 'function' then
            fn = got
            break
        end
        last = ok and ('returned a ' .. type(got) .. ', not a function') or got
        warn('[Yazu] ' .. path .. ' fetch ' .. attempt .. '/' .. tries .. ' failed: ' .. tostring(last))
        task.wait(1.5)
    end
    if not fn then
        recordLoad(path, false, last, tries)
        return false
    end
    local taken = pinTables()
    -- pcall returns (true, <what the function returned>) on success and
    -- (false, <error>) on failure, so the second value is the cleanup OR the
    -- error and which one depends on the first. Spelled out, because reading
    -- a cleanup out of the third slot is a silent no-op.
    local ok, result = pcall(fn, State, Tabs, Services, Library)
    if ok then keepCleanup(path, result) end
    recordLoad(path, ok, ok and nil or result, 1, taken)
    if not ok then
        warn('[Yazu] ' .. path .. ' failed: ' .. tostring(result))
    end
    return ok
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
safeLoad('features/spy.lua') -- Spy tab: watch another script (remotes, HTTP, loadstring, hooks, GUIs), any game

local placeFeatures = {
    [185655149] = 'features/bloxburg.lua',
    [6137321701] = 'features/blair.lua',
    [6348640020] = 'features/blair.lua',
    [10266164381] = 'features/bloodlines.lua',
}

-- The Bloodlines world data (reward rooms, drop table, coordinates) has to be
-- in State before bloodlines.lua builds its UI from it. It is data only, and
-- bloodlines.lua runs without it.
if placeId == 5571328985 then
    safeLoad('features/bloodlines_autoplay.lua')       -- Lobby > Autoplay: press Play on the slot you were already on
end

if placeId == 10266164381 then
    safeLoad('features/bloodlines_data.lua')
end

if placeFeatures[placeId] then
    safeLoad(placeFeatures[placeId])
end

if placeId == 10266164381 then
    safeLoad('features/bloodlines_combat.lua')         -- Combat: visualizer, state, hitboxes, aim, opponent book
    safeLoad('features/bloodlines_sniper.lua')         -- Tailed Beast Sniper: find, join by Job ID, webhook
    safeLoadRetry('features/bloodlines_record.lua', 3) -- Safety > Recorder: remotes, server answers, paths, values, animations, snapshots
    safeLoad('features/bloodlines_dump.lua')           -- Safety > Reports: Full Dump (scripts, modules, remotes, world map)
    safeLoad('features/bloodlines_recovery.lua')       -- Drop Recovery: park the reward room when sensed, come back for the drops
    safeLoad('features/bloodlines_dodge.lua')          -- Boss Dodging: watch boss animations, move out of the way, come back
    safeLoad('features/bloodlines_guard.lua')          -- Guards: life force floor and the staff watch, both of which stop a run
    safeLoad('features/bloodlines_drops.lua')          -- Drop Scanner: ask the server for fruits and trinkets, go to them, pick them up
    safeLoad('features/bloodlines_trade.lua')          -- Bank, selling at the game's own price, and the five event shops
    safeLoad('features/bloodlines_watch.lua')          -- Session Watch: hookless recorder, safe to run beside another hub
    safeLoad('features/bloodlines_autoplay.lua')       -- Autoplay: Return To Lobby here; presses Play for you in the lobby
    safeLoad('features/bloodlines_drive.lua')         -- Feature check: drive each farm from a trigger file and write down what it did
    safeLoad('features/bloodlines_esp.lua')            -- ESP > Player Box: brackets, edge bars with true values, side text
end

-- ── Status strip ──────────────────────────────────────────────
--  The row under the chrome, on every page. The UI library owns the row and
--  reads nothing itself; these are the segments, and each one is a read of a
--  getter a Bloodlines feature has already published. Nothing here calls the
--  server, asks for an inventory snapshot or scans for staff: a poll runs
--  once a second on the render tick and anything that heavy belongs on a
--  button, not on a strip.
--
--  Every read is nil-guarded twice over. The getters only exist in place
--  10266164381 and only after the file that defines them has loaded, and a
--  feature file that failed to load is a hidden segment, not a dead row.
do
    local strip = type(Window.Status) == 'function' and Window:Status() or nil
    if strip then
        local function toggleOn(id)
            local toggle = MY_TOGGLES and MY_TOGGLES[id]
            return toggle ~= nil and toggle.Value == true
        end

        -- BloodlinesStatus copies its strings on every call, so the segments
        -- that read it share one call per tick rather than taking four.
        local cached, cachedAt = nil, -1
        local function status()
            local now = os.clock()
            if cached == nil or (now - cachedAt) > 0.4 then
                local ok, got = pcall(function()
                    return type(State.BloodlinesStatus) == 'function' and State.BloodlinesStatus() or nil
                end)
                cached = (ok and type(got) == 'table') and got or {}
                cachedAt = now
            end
            return cached
        end

        local function sessionStats()
            if type(State.BloodlinesSessionStats) ~= 'function' then return nil end
            local ok, got = pcall(State.BloodlinesSessionStats)
            if ok and type(got) == 'table' then return got end
            return nil
        end

        local function clockText(minutes)
            minutes = math.floor(tonumber(minutes) or 0)
            if minutes < 60 then return minutes .. 'm' end
            return ('%dh %02dm'):format(math.floor(minutes / 60), minutes % 60)
        end

        -- What the hub is doing. The farm line is the most specific answer, so
        -- it wins; the quest and fruit lines are what is left when no boss
        -- farm is on. Each is gated on its own toggle because the status table
        -- keeps the last line it was given after the feature is switched off.
        strip:segment('task', {
            label = 'TASK',
            order = 10,
            tone = 'accent',
            poll = function()
                local text = status()
                if toggleOn('BL_AutoFarm') and text.farm then return text.farm, 'accent' end
                if toggleOn('BL_AutoQuest') and text.quest then return text.quest, 'accent' end
                if toggleOn('BL_AutoFruits') and text.fruit then return text.fruit, 'accent' end
                if toggleOn('BL_AutoHarvest') and text.farm then return text.farm, 'accent' end
                return nil
            end,
        })

        -- Anything holding the run still. A life-force floor, the shelter, or
        -- a retreat, in that order, and all three are red: they mean the farm
        -- is not farming whatever the task line last said.
        strip:segment('hold', {
            label = 'HOLD',
            order = 20,
            tone = 'bad',
            poll = function()
                if type(State.BL_LifeHold) == 'string' and State.BL_LifeHold ~= '' then
                    return State.BL_LifeHold, 'bad'
                end
                if type(State.BL_ShelterHold) == 'string' and State.BL_ShelterHold ~= '' then
                    return State.BL_ShelterHold, 'bad'
                end
                local safety = State.BloodlinesSafety
                if type(safety) == 'table' and type(safety.isActive) == 'function' then
                    local ok, active = pcall(safety.isActive)
                    if ok and active then
                        local text = status()
                        return text.safety or 'retreating', 'bad'
                    end
                end
                local text = status()
                if text.avoid then return text.avoid, 'warn' end
                return nil
            end,
        })

        -- Life force, which is the number that ends a session when it runs
        -- out. The note beside it ("life force 3 / floor 2") is the guard's
        -- own wording, so the strip shows the bare value and lets the Guards
        -- page carry the sentence.
        strip:segment('life', {
            label = 'LIFE',
            order = 30,
            tone = 'good',
            poll = function()
                if type(State.BloodlinesLifeForce) ~= 'function' then return nil end
                local ok, value = pcall(State.BloodlinesLifeForce)
                if not ok or type(value) ~= 'number' then return nil end
                return tostring(value), (value <= 1 and 'bad') or (value <= 3 and 'warn') or 'good'
            end,
        })

        -- Items this session, and how long the session has been running. Both
        -- come off one getter, which also sets its own baselines on the first
        -- call; the strip asking for it at load is what starts that clock.
        strip:segment('items', {
            label = 'ITEMS',
            order = 40,
            tone = 'good',
            poll = function()
                local stats = sessionStats()
                if not stats or type(stats.items) ~= 'number' then return nil end
                return tostring(stats.items), stats.items > 0 and 'good' or 'dim'
            end,
        })

        strip:segment('session', {
            label = 'SESSION',
            order = 50,
            tone = 'dim',
            poll = function()
                local stats = sessionStats()
                if not stats or type(stats.minutes) ~= 'number' then return nil end
                local text = clockText(stats.minutes)
                if type(stats.deaths) == 'number' and stats.deaths > 0 then
                    text = text .. ' / ' .. stats.deaths .. ' died'
                end
                return text, 'dim'
            end,
        })

        -- How long this server has been up, which is the number that decides
        -- whether to hop. It is only written while Watch Server Age is on, so
        -- the segment is simply absent otherwise.
        strip:segment('server', {
            label = 'SERVER',
            order = 60,
            align = 'right',
            tone = 'dim',
            poll = function()
                if type(State.BloodlinesServerAge) ~= 'function' then return nil end
                local ok, seconds = pcall(State.BloodlinesServerAge)
                if not ok or type(seconds) ~= 'number' then return nil end
                local minutes = math.floor(seconds / 60)
                return 'up ' .. clockText(minutes), minutes > 180 and 'warn' or 'dim'
            end,
        })

        strip:refresh()
    end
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

if isGPO then
    safeLoad('features/gpo.lua') -- whole GPO tab: base, ESP / boss tools, farms, skills, movement
    safeLoad('features/gpo_record.lua') -- Record button: remotes, server events, animations, world, snapshots
end
-- A saved config must never start a GPO farm or the recorder on its own: GPO* / GA* / GR* toggles are not saved.
local GpoNoSaveIds = {}
if isGPO then
    for idx in pairs(Toggles) do
        if idx:sub(1, 3) == 'GPO' or idx:sub(1, 2) == 'GA' or idx:sub(1, 2) == 'GR' then GpoNoSaveIds[#GpoNoSaveIds + 1] = idx end
    end
end

if isAOT then
    safeLoad('features/aot.lua')
end

if isVolleyball then
    safeLoad('features/volleyball_legends.lua')
end
-- A saved config must never start an action on its own: these are the toggles
-- that act in the match. Everything else in the tab is a display option
-- (ESP, trajectory, landing marker, status panel) and does save and reload --
-- the old blanket "every VB_ toggle" rule was also throwing those away.
local VolleyballNoSaveIds = {}
if isVolleyball then
    local actionToggles = {
        'VB_AutoHit', 'VB_AutoJump', 'VB_AutoServe', 'VB_JumpServe', 'VB_ServeSpike',
        'VB_AutoPosition', 'VB_AutoTilt', 'VB_AimLook', 'VB_AimServe', 'VB_HitboxExpand',
    }
    for _, idx in ipairs(actionToggles) do
        if Toggles[idx] then VolleyballNoSaveIds[#VolleyballNoSaveIds + 1] = idx end
    end
end
-- A saved config must never switch the Bloodlines recorder or the risky-feature unlock on by itself.
local BloodlinesNoSaveIds = {}
if placeId == 10266164381 then
    for idx in pairs(Toggles) do
        if idx == 'BL_UnlockRisky' or idx:sub(1, 3) == 'BLR' then BloodlinesNoSaveIds[#BloodlinesNoSaveIds + 1] = idx end
        -- The two combat features that act rather than read must not come back
        -- on by themselves from a saved config.
        if idx == 'BLC_JutsuAim' or idx == 'BLC_AimAssist' then BloodlinesNoSaveIds[#BloodlinesNoSaveIds + 1] = idx end
        -- the hunt teleports between servers, so it never comes back on by itself
        if idx == 'BLS_Hunt' or idx == 'BLS_SweepArenas' or idx == 'BLS_JoinOnFind' then BloodlinesNoSaveIds[#BloodlinesNoSaveIds + 1] = idx end
    end
    -- the ESP player labels are always on; never saved, and a saved "off" is ignored while the autoload runs
    for _, idx in ipairs(State.BloodlinesEspAlways or {}) do BloodlinesNoSaveIds[#BloodlinesNoSaveIds + 1] = idx end
end
-- the spy never resumes paused or in a noisy mode from a saved config
for _, idx in ipairs({ 'SpyPause', 'SpyPropAll' }) do if Toggles[idx] then BloodlinesNoSaveIds[#BloodlinesNoSaveIds + 1] = idx end end

-- ── 6. UI Settings tab ────────────────────────────────────────
local UIGrp = Tabs['UI Settings']:AddRightGroupbox('Menu')
UIGrp:AddButton({ Text = 'Unload', Func = function()
    -- everything off first (every feature, not only GPO), then the GPO teardown, then the UI itself
    for _, t in pairs(Toggles) do
        if type(t) == 'table' and t.Value == true and type(t.SetValue) == 'function' then pcall(function() t:SetValue(false) end) end
    end
    pcall(function() local g = getgenv and getgenv() or _G if type(g.GPO_UNLOAD) == 'function' then g.GPO_UNLOAD() end end)
    Library:Unload()
end })
UIGrp:AddToggle('YazuAutoSave', { Text = 'Keep my settings', Default = true,
    Tooltip = 'Writes the autoload config a second after any change, so the next execute starts where this one left off. Action toggles are still left off on purpose.' })
-- The keybind row is VISIBLE. It used to be NoUI, which meant the only way
-- to hide the menu was a key nothing on screen named.
UIGrp:AddLabel('Hide menu'):AddKeyPicker('MenuKeybind', { Default = 'LeftAlt', NoUI = false, Text = 'Hide menu' })
Library:SetToggleKeybind(Options.MenuKeybind)
UIGrp:AddToggle('YazuWatermark', { Text = 'Watermark', Default = true,
    Tooltip = 'The small bar top-left showing FPS, ping and the hide key. Click it to bring the menu back.',
    Callback = function(on) pcall(function() Library:SetWatermarkVisibility(on) end) end })
-- Off by default. It named every bound key in a panel under the watermark,
-- which is a list of things rin already knows while the menu is open.
UIGrp:AddToggle('YazuKeybindList', { Text = 'Keybind list on screen', Default = false,
    Tooltip = 'A small panel under the watermark naming every bound key and lighting up while one is held. It stays on screen with the menu hidden.',
    Callback = function(on) pcall(function() Library:SetKeybindListVisibility(on) end) end })
UIGrp:AddLabel('Minimise'):AddKeyPicker('MinimiseKeybind', { Default = 'RightAlt', NoUI = false,
    Text = 'Roll up to the title bar',
    Callback = function() pcall(function() Library:ToggleMinimised() end) end })
UIGrp:AddSlider('YazuScale', { Text = 'Menu size', Default = 100, Min = 50, Max = 200,
    Rounding = 0, Suffix = '%',
    Tooltip = 'Scales the whole hub, menu, toasts and watermark together. Drag it until it fits your screen.',
    Callback = function(value) pcall(function() Library:SetScale(value) end) end })
-- The look. Tactical is the dense monospace idiom the serious menus use and
-- is what ships; Aurora is the rounded one every earlier screenshot was taken
-- against. Widgets already drawn keep the size they were built at, so a swap
-- shows fully on the next execute.
UIGrp:AddDropdown('YazuLook', { Text = 'Look', Values = { 'Tactical', 'Aurora' },
    Default = 'Tactical',
    Tooltip = 'Tactical is monospace with square corners and tight spacing. Aurora is the rounded look. Colours change at once; sizes settle on the next execute.',
    Callback = function(value)
        pcall(function() Aurora.Theme.setPreset(tostring(value)) end)
    end })

-- Toast size lives next to menu size because they are the same complaint.
-- The default is 178 wide with two on screen, down from 232 and three.
UIGrp:AddSlider('YazuToastWidth', { Text = 'Notification Width', Default = 150, Min = 120, Max = 300,
    Rounding = 0, Suffix = 'px',
    Tooltip = 'How wide a toast is. Drag it and post one with the button below to see the size change.',
    Callback = function(value) pcall(function() Library:SetNotifyWidth(value) end) end })
UIGrp:AddSlider('YazuToastStack', { Text = 'Notifications On Screen', Default = 2, Min = 1, Max = 6,
    Rounding = 0,
    Tooltip = 'How many stack up before the oldest is dropped. Lower this if a drop feed walks up your screen.',
    Callback = function(value) pcall(function() Library:SetNotifyStack(value) end) end })
UIGrp:AddButton({ Text = 'Post a test notification', Func = function()
    Library:Notify({ Title = 'Test', Description = 'This is the size it will be.', Time = 4 })
end })
UIGrp:AddLabel('Drag the corner at the bottom right to resize. Drag the Yazu name at the top left to move it.', true)
UIGrp:AddLabel('Click the X at the top right, press the hide key, or click the watermark. All three do the same thing.', true)

ThemeManager:SetLibrary(Library)
SaveManager:SetLibrary(Library)
SaveManager:IgnoreThemeSettings()
SaveManager:SetIgnoreIndexes({ 'MenuKeybind' })
SaveManager:SetIgnoreIndexes(MiscToggleIds)
SaveManager:SetIgnoreIndexes(GpoNoSaveIds)
SaveManager:SetIgnoreIndexes(BloodlinesNoSaveIds)
SaveManager:SetIgnoreIndexes(VolleyballNoSaveIds)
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
-- An old saved config holds BLRecord = false; the recorder starts itself, so a saved "off" is ignored while the autoload runs.
local blRecordSetValue
if placeId == 10266164381 and Toggles.BLRecord and type(Toggles.BLRecord.SetValue) == 'function' then
    blRecordSetValue = Toggles.BLRecord.SetValue
    Toggles.BLRecord.SetValue = function(self, value)
        if not value then return end
        return blRecordSetValue(self, value)
    end
end
local espGated = {}
if placeId == 10266164381 then
    for _, idx in ipairs(State.BloodlinesEspAlways or {}) do
        local toggle = Toggles[idx]
        if toggle and type(toggle.SetValue) == 'function' then
            local original = toggle.SetValue
            espGated[idx] = original
            toggle.SetValue = function(self, value)
                if not value then return end
                return original(self, value)
            end
        end
    end
end
-- This place's own file first; the shared pre-split file is a fallback so a
-- config saved before the split is not thrown away.
if not SaveManager:Load(AUTO_CONFIG) then
    SaveManager:Load('autosave')
end
for idx, original in pairs(espGated) do Toggles[idx].SetValue = original end
if type(State.BloodlinesEnforceEsp) == 'function' then pcall(State.BloodlinesEnforceEsp) end
if blRecordSetValue then Toggles.BLRecord.SetValue = blRecordSetValue end
for idx, original in pairs(gatedSetValue) do Toggles[idx].SetValue = original end
task.delay(1.5, function()
    if type(State.BloodlinesEnforceEsp) == 'function' then pcall(State.BloodlinesEnforceEsp) end
    for _, idx in ipairs(MiscToggleIds) do
        local toggle = Toggles[idx]
        if toggle and toggle.Value then toggle:SetValue(false) end
    end
end)
-- <<< autoload gate

-- ── 7. Keep my settings between executions ────────────────────
--  ui/Config.lua owns the files now: it writes Yazu/configs/<name>.json and
--  keeps the autoload name in Yazu/configs/autoload.txt. All this section does
--  is decide when to write, because a toggle can be flipped from code (a
--  retreat ending, a ladder giving up) and those changes are worth keeping
--  too. The sweep watches one dirty flag instead of hooking every control.
-- One file per place. The lobby and the main game have different flag sets
-- entirely (BLP_* only exists in the lobby, BL_* only in the main game), so a
-- shared file meant whichever place saved last wiped the other's settings and
-- the lobby's Autoplay was never in the file at all. rin: "if I want to press
-- autoplay then I'd have to press it each time."
local AUTO_CONFIG = 'autosave_' .. tostring(placeId)
local stored = SaveManager:GetAutoloadConfig()
-- A stored name from before this change is shared across places, so it is only
-- honoured when it already names this place's file.
local autoName = (stored == AUTO_CONFIG) and stored or AUTO_CONFIG

local saveDirty, lastTouch, saveArmed = false, 0, false
Library.SaveManager = {
    Save = function()
        if not saveArmed then return end
        saveDirty, lastTouch = true, os.clock()
    end,
}

local function writeConfigNow()
    local ok, err = SaveManager:Save(autoName)
    if not ok then
        warn('[Yazu] autosave failed: ' .. tostring(err))
        return false
    end
    -- the first successful write claims the autoload slot
    if not SaveManager:GetAutoloadConfig() then
        SaveManager:SetAutoloadConfig(autoName)
    end
    return true
end

task.spawn(function()
    -- armed only after the autoload has settled, so loading a config does not
    -- immediately rewrite it
    task.wait(3)
    saveArmed = true
    while not Library.Unloaded do
        task.wait(1)
        if saveDirty and Toggles.YazuAutoSave and Toggles.YazuAutoSave.Value
            and os.clock() - lastTouch >= 1 then
            saveDirty = false
            writeConfigNow()
        end
    end
end)

UIGrp:AddButton({ Text = 'Save my settings now', Func = function()
    if writeConfigNow() then
        Library:Notify('Saved to config ' .. autoName, 3)
    else
        Library:Notify('Could not write the config; this executor may have no writefile', 5)
    end
end })


-- ── 8. First thing you see ────────────────────────────────────
-- One toast. The watermark already carries the hide key, the hint line in the
-- window carries it again, and the search box is visible from the first frame,
-- so three startup messages were three too many.
task.spawn(function()
    local key = (Options.MenuKeybind and Options.MenuKeybind.Value) or 'LeftAlt'
    task.wait(1)
    Library:Notify(tostring(key) .. ' hides the menu. Search box at the top finds any setting.', 6)
end)

-- ── 9. Self-check ─────────────────────────────────────────────
--
--  rin: "look for bugs, because you're controlling my entire PC, so make
--  sure all the categories and panels are working, all the features as
--  well."
--
--  Wave runs elevated, so nothing printed can be read from outside the
--  machine. This writes what a person would otherwise have to read off
--  the console: which feature files loaded, which died and with what
--  error, and every page with how many cards and controls it ended up
--  carrying. A page with no cards is a feature that died on load, which
--  is the shape of bug that hides best -- the rail row is still there
--  and the page is simply empty.
--
--  It reads. It does not switch anything on. Flipping gameplay toggles
--  to see what happens would teleport rin's character around while he is
--  asleep, so the sweep stops at what can be checked without acting.

local function selfCheck()
    local lines = { '[yazu] self-check, place ' .. tostring(game.PlaceId) }

    local failed, loaded = {}, 0
    for _, entry in ipairs(State.YazuLoads or {}) do
        if entry.ok then
            loaded = loaded + 1
        else
            failed[#failed + 1] = entry
        end
    end
    lines[#lines + 1] = 'features loaded: ' .. loaded .. ', failed: ' .. #failed
    for _, entry in ipairs(failed) do
        lines[#lines + 1] = '  FAILED ' .. entry.path
            .. ' after ' .. entry.attempts .. ' try(s): ' .. tostring(entry.err)
    end

    -- A second hub in the same Luau VM republishes Toggles and Options over
    -- this one's. Anything but 'hub runs in this VM: 1' means two hubs were
    -- live together, and taken says how many features had to be handed this
    -- run's tables back before they could load.
    lines[#lines + 1] = 'hub runs in this VM: ' .. tostring(State.YazuRun)
    lines[#lines + 1] = 'places those runs started in: '
        .. table.concat(State.YazuRunPlaces or {}, ', ')
    lines[#lines + 1] = 'features that found the tables replaced: '
        .. tostring(State.YazuTablesTaken)

    -- The two numbers that would have caught the 2 FPS fault on the first
    -- reload instead of the seventh.
    --
    -- "cleanups held" is how many feature files handed back a function that
    -- undoes their work. Fewer than the number of features that return one
    -- means some are not being collected, which is the fault itself.
    --
    -- "swept from a previous run" is how many an earlier run had left parked
    -- and this run has just executed. Anything above zero means that run
    -- really was leaking, and the number says how much.
    lines[#lines + 1] = 'cleanups held: ' .. tostring(#cleanups)
        .. ', swept from a previous run: ' .. tostring(SWEPT)

    -- What is actually connected to the per-frame signals, which is the thing
    -- the player feels. getconnections is an executor function and is absent
    -- on some of them, so a missing count says so rather than reading as 0.
    if type(getconnections) == 'function' then
        local RunServiceLocal = game:GetService('RunService')
        local counts = {}
        for _, name in ipairs({ 'Heartbeat', 'RenderStepped', 'Stepped', 'PreRender', 'PreSimulation' }) do
            local ok, list = pcall(function() return getconnections(RunServiceLocal[name]) end)
            if ok and type(list) == 'table' then
                counts[#counts + 1] = name .. ' ' .. #list
            end
        end
        lines[#lines + 1] = 'per-frame connections in this client: '
            .. (#counts > 0 and table.concat(counts, ', ') or 'none readable')
        lines[#lines + 1] = '  (the game has its own; a number climbing across'
            .. ' reloads is this hub leaking)'
    else
        lines[#lines + 1] = 'per-frame connections: getconnections is not'
            .. ' available on this executor, so they cannot be counted'
    end
    local takenPaths = {}
    for _, entry in ipairs(State.YazuLoads or {}) do
        if entry.taken then
            takenPaths[#takenPaths + 1] = entry.path
        end
    end
    for _, path in ipairs(takenPaths) do
        lines[#lines + 1] = '  replaced before ' .. path
    end

    -- Library.Window is the class, not this window. The instance is the
    -- local the tabs were built on, with the shim's own copy as a backup.
    local window = (Window and (Window._window or Window)) or Library._window
    local sections = window and window._sections
    if not sections then
        lines[#lines + 1] = 'the window did not hand over its sections, nothing else to check'
        return table.concat(lines, '\n')
    end

    local emptyPages, pageCount, controlCount = {}, 0, 0
    for _, section in ipairs(sections) do
        lines[#lines + 1] = 'section ' .. tostring(section.name)
            .. ': ' .. #(section.pages or {}) .. ' pages'
        for _, page in ipairs(section.pages or {}) do
            pageCount = pageCount + 1
            local cards = (type(page.cards) == 'function') and page:cards() or {}
            local onPage = 0
            local parts = {}
            for _, card in ipairs(cards) do
                local count = tonumber(card._order) or 0
                onPage = onPage + count
                parts[#parts + 1] = tostring(card._title and card._title.Text or '?')
                    .. ' (' .. count .. ')'
            end
            controlCount = controlCount + onPage
            lines[#lines + 1] = '  ' .. tostring(page.title or page._title or '?')
                .. ': ' .. #cards .. ' cards, ' .. onPage .. ' controls'
                .. (#parts > 0 and ('  [' .. table.concat(parts, ', ') .. ']') or '')
            if #cards == 0 then
                emptyPages[#emptyPages + 1] = tostring(page.title or '?')
            end
        end
    end

    lines[#lines + 1] = 'pages: ' .. pageCount .. ', controls: ' .. controlCount
    if #emptyPages > 0 then
        lines[#lines + 1] = 'EMPTY PAGES (a feature died before it built anything):'
        for _, name in ipairs(emptyPages) do
            lines[#lines + 1] = '  ' .. name
        end
    else
        lines[#lines + 1] = 'no empty pages'
    end

    local flags = 0
    for _ in pairs(Toggles or {}) do flags = flags + 1 end
    local opts = 0
    for _ in pairs(Options or {}) do opts = opts + 1 end
    lines[#lines + 1] = 'toggles: ' .. flags .. ', options: ' .. opts

    return table.concat(lines, '\n')
end

-- Parked where a later run can find them, and wired to the UI's own unload so
-- that closing the menu does not leave the loops behind either.
do
    local g = (type(getgenv) == 'function' and getgenv()) or _G
    g[CLEANUP_KEY] = cleanups
    if type(Library.OnUnload) == 'function' then
        Library:OnUnload(function()
            local ran = runCleanups()
            print('[Yazu] unload: ran ' .. ran .. ' feature cleanup(s)')
        end)
    end
end

State.YazuFeatureCleanups = function()
    return #cleanups, SWEPT
end

State.YazuSelfCheck = selfCheck

-- ── Reload in place ───────────────────────────────────────────
-- rin: "if you want to update the script to see if it's updated, why don't
-- you just unload the script and then execute once again?"
--
-- He is right, and it is better than what the bench was doing. Wave runs
-- elevated, so its window cannot be clicked and its console cannot be read
-- from outside; the only way in has been the autoexec file, which means a
-- whole Roblox relaunch for every change. The hub can fetch and run itself,
-- though, so Yazu/run_reload.txt unloads this run and starts a fresh one in
-- the same Roblox session. No relaunch, and no second injection either.
--
-- The fetch comes first on purpose. Unloading and then failing to download
-- would leave the session with no hub at all and no way to ask for one.
local RELOAD_FILE = 'Yazu/run_reload.txt'
local UNLOAD_FILE = 'Yazu/run_unload.txt'
local HOP_FILE    = 'Yazu/run_hop.txt'

local function reloadInPlace()
    if type(readfile) ~= 'function' then return false, 'no filesystem' end
    local okSource, source = pcall(game.HttpGet, game,
        cacheBust(repo .. 'main.lua'), true)
    if not okSource or type(source) ~= 'string' or source == '' then
        warn('[Yazu] reload: could not fetch main.lua: ' .. tostring(source))
        return false, 'fetch failed'
    end
    local chunk, compileError = loadstring(source, 'yazu-main')
    if not chunk then
        warn('[Yazu] reload: main.lua would not compile: ' .. tostring(compileError))
        return false, 'compile failed'
    end
    print('[Yazu] reload: unloading this run and starting a fresh one')
    pcall(function()
        local g = getgenv and getgenv() or _G
        if type(g.GPO_UNLOAD) == 'function' then g.GPO_UNLOAD() end
    end)
    -- Before the UI goes. Unloading the window does not touch a feature's
    -- Heartbeat connection, which is how seven runs' worth of per-frame work
    -- ended up stacked on rin's client.
    local ran = runCleanups()
    print('[Yazu] reload: ran ' .. ran .. ' feature cleanup(s)')
    pcall(function() Library:Unload() end)
    task.wait(1)
    task.spawn(chunk)
    return true
end

--- Unload and stay gone. The reload path always starts a fresh run, which is
--- wrong when the point is to get the client back to nothing at all.
local function unloadForGood()
    local ran = runCleanups()
    pcall(function()
        local g = getgenv and getgenv() or _G
        if type(g.GPO_UNLOAD) == 'function' then g.GPO_UNLOAD() end
    end)
    pcall(function() Library:Unload() end)
    print('[Yazu] unloaded for good, after ' .. ran .. ' feature cleanup(s)')
    return ran
end

State.YazuUnload = unloadForGood

--- Leave for another server of the same place. rin asked for the rejoin
--- himself, because a fresh client is the only thing that clears connections
--- an earlier run leaked and nothing in this session can reach.
local function rejoin()
    local TeleportService = game:GetService('TeleportService')
    local Players = game:GetService('Players')
    local player = Players.LocalPlayer
    if not player then return false, 'no LocalPlayer' end
    runCleanups()
    -- The hub's own server picker when it is there, because it avoids the
    -- server being left and prefers a quiet one. TeleportToPlaceInstance
    -- would need a JobId this does not have, so plain Teleport is the
    -- fallback: the platform picks, which is still a different client.
    local picker = State.BloodlinesHop
    if type(picker) == 'function' then
        local ok = pcall(picker)
        if ok then return true, 'hopped through the hub picker' end
    end
    local ok, err = pcall(function()
        TeleportService:Teleport(game.PlaceId, player)
    end)
    if not ok then return false, tostring(err) end
    return true, 'teleported to another instance of this place'
end

State.YazuRejoin = rejoin

State.YazuReload = reloadInPlace

task.spawn(function()
    while true do
        task.wait(5)
        if Library.Unloaded then return end
        if type(readfile) == 'function' then
            if pcall(readfile, UNLOAD_FILE) then
                pcall(delfile, UNLOAD_FILE)
                unloadForGood()
                return
            end
            if pcall(readfile, HOP_FILE) then
                pcall(delfile, HOP_FILE)
                local ok, note = rejoin()
                print('[Yazu] rejoin: ' .. tostring(ok) .. ' -- ' .. tostring(note))
                return
            end
            local there = pcall(readfile, RELOAD_FILE)
            if there then
                pcall(delfile, RELOAD_FILE)
                reloadInPlace()
                return
            end
        end
    end
end)

task.spawn(function()
    task.wait(25)
    local ok, text = pcall(selfCheck)
    if not ok then
        text = '[yazu] self-check itself failed: ' .. tostring(text)
    end
    print(text)
    if type(writefile) == 'function' then
        pcall(writefile, 'Yazu/selfcheck.txt', text)
    end
end)

print("version0.0135")
