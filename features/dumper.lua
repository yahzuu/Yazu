-- ================================================================
--  features/dumper.lua
--  Script Dump | Instance Tree | Network Meta | Env Globals | Remote Spy
--  Compatible with LinoriaLib
-- ================================================================

return function(State, Tabs, Services, Library)

-- ================================================================
--  SERVICES
-- ================================================================

local RunService     = game:GetService("RunService")
local PlayersService = game:GetService("Players")
local HttpService    = game:GetService("HttpService")
local LocalPlayer    = PlayersService.LocalPlayer

-- ================================================================
--  FILESYSTEM
--  Nothing filesystem-related runs at load time.
--  The folder is created lazily on the first button press.
--  This was the original crash — makefolder() was called at load
--  time with no pcall, killing the whole feature before any UI built.
-- ================================================================

local Options = getgenv().Options
local Toggles = getgenv().Toggles

-- ================================================================
--  SAVE WORLD
--
--  rin asked for a world save rather than another script dump,
--  because the script dump only ever carries what was streamed in
--  around him. He pointed at UniversalSynSaveInstance.
--
--  The loader below is the project's own documented loadstring,
--  copied as published. Its own README requires this credit line and
--  forbids claiming authorship:
--
--      UniversalSynSaveInstance https://discord.gg/wx4ThpAsmw
--      https://github.com/luau/UniversalSynSaveInstance
--
--  The options below are read from the project's own LuaDoc, in a copy
--  of saveinstance.luau taken from a fork (astralsc) because the
--  upstream repo answers 404 from this bench and the mirror rin linked
--  carries only the loader stub. A fork is not the authority on what
--  the loader actually fetches, so every option is passed inside a
--  pcall and the call is retried with an empty table if it throws.
--
--  Set deliberately, with the project's own default in brackets:
--
--    Binary = false        [true]  The default writes a compressed
--                                  .rbxl. XML opens in Studio just the
--                                  same and can be read off the disk
--                                  from here, which a zstd binary
--                                  cannot without decoding it first.
--    FilePath              [false] Default auto-names the file and
--                                  AvoidFileOverwrite adds (1), (2).
--                                  A timestamped path under Yazu/ means
--                                  the file does not have to be hunted
--                                  for and two saves never collide.
--    ContinueOnError = true [false] One unreadable property should not
--                                  throw away a save that takes minutes.
--
--  Left at their defaults on purpose, all of them off:
--
--    SafeMode, KillAllScripts   would close this hub mid-save
--    ShutdownWhenDone           would close rin's game
--    Anonymous                  marked RISKY by the project: it rewrites
--                               text matching the player's name and id
--                               anywhere in the output
--    TreatUnionsAsParts         marked RISKY: loses union geometry
--    SavePlayerCharacters       off by default, so no player character
--                               is written out. Player objects are kept
--                               out by naming Player in IgnoreList, see
--                               the options table below.
-- ================================================================

local USSI_SOURCES = {
    'https://raw.githubusercontent.com/luau/UniversalSynSaveInstance/main/',
    'https://codeberg.org/phoriah/UniversalSynSaveInstance/raw/branch/main/',
    'https://raw.githubusercontent.com/rbxlx/UniversalSynSaveInstance/main/',
}
local USSI_CACHE = 'ussi_cache/saveinstance.luau'

-- Nothing outside this machine can read an elevated executor's console,
-- so the save writes its own breadcrumbs. Every stage appends one line
-- to Yazu/saveworld_stage.txt. If the save stops, the last line says
-- where, which beats guessing at a silent black box.
--  Bumped by hand on every change to this section. The log's first line
--  carries it, so a run on a stale copy from the CDN is obvious at a
--  glance instead of being mistaken for the fix not working.
local SAVE_BUILD = 's5'
local STAGE_FILE = 'Yazu/saveworld_stage.txt'
local stageLines = {}

local function stage(line)
    stageLines[#stageLines + 1] = tostring(os.time()) .. '  ' .. tostring(line)
    print('[yazu] save stage: ' .. tostring(line))
    if type(writefile) == 'function' then
        pcall(writefile, STAGE_FILE, table.concat(stageLines, '\n'))
    end
end

local function loadSaveInstance()
    for _, base in ipairs(USSI_SOURCES) do
        stage('fetching ' .. base)
        local ok, source = pcall(game.HttpGet, game, base .. 'saveinstance.luau', true)
        if not ok then
            stage('  fetch threw: ' .. tostring(source))
        elseif type(source) ~= 'string' or source == '' then
            stage('  fetch gave a ' .. type(source))
        else
            stage('  got ' .. tostring(#source) .. ' bytes')
        end
        if ok and type(source) == 'string' and source ~= '' then
            local chunk, compileError = loadstring(source, 'saveinstance')
            if not chunk then
                stage('  would not compile: ' .. tostring(compileError))
            end
            if chunk then
                stage('  compiled, using this one')
                task.spawn(function()
                    pcall(makefolder, 'ussi_cache')
                    pcall(writefile, USSI_CACHE, source)
                end)
                return chunk
            end
        end
    end
    -- Nothing reachable: the copy from last time, if there is one.
    stage('no source reachable, trying the cached copy')
    local ok, cached = pcall(readfile, USSI_CACHE)
    if ok and type(cached) == 'string' and cached ~= '' then
        stage('cache held ' .. tostring(#cached) .. ' bytes')
        return loadstring(cached, 'saveinstance')
    end
    stage('no cached copy either')
    return nil
end

local saving = false

local function saveWorld()
    if saving then return false, 'already running' end
    if type(loadstring) ~= 'function' then
        return false, 'this executor has no loadstring'
    end
    saving = true
    stage('saveWorld called')
    local chunk = loadSaveInstance()
    if not chunk then
        saving = false
        stage('no chunk, giving up')
        return false, 'could not fetch saveinstance from any source'
    end
    stage('running the chunk')
    local okRun, saveinstance = pcall(chunk)
    if not okRun then
        saving = false
        stage('the chunk threw: ' .. tostring(saveinstance))
        return false, 'saveinstance threw while loading: ' .. tostring(saveinstance)
    end
    if type(saveinstance) ~= 'function' then
        saving = false
        stage('the chunk returned a ' .. type(saveinstance) .. ', not a function')
        return false, 'saveinstance did not return a function'
    end
    stage('got the function')
    -- rin: "for their version it doesn't include the players."
    -- He is right, and the source says so twice:
    --
    --     if not IsolatePlayers and
    --        SaveInstanceOptions_valid.SaveNotCreatable == nil then
    --         IgnoreList.Player = true
    --     end
    --
    --     if not OPTIONS.SavePlayerCharacters then
    --         ... IgnoreList[Character] = true
    --
    -- So on the defaults no Player object and no character is written.
    -- That first one is conditional, though: it stops happening the
    -- moment anything sets SaveNotCreatable. Naming Player in the list
    -- outright does not depend on any of that.
    --
    -- Setting IgnoreList replaces the default rather than adding to it,
    -- so the default's own two entries are repeated here verbatim:
    --     IgnoreList = { "CoreGui", "CorePackages", Packages = false }
    local wanted = 'Yazu/world_' .. tostring(os.time()) .. '.rbxlx'
    local options = {
        Binary = false,
        FilePath = wanted,
        ContinueOnError = true,
        IgnoreList = { 'CoreGui', 'CorePackages', 'Player', Packages = false },
    }
    task.spawn(function()
        print('[yazu] Save World: UniversalSynSaveInstance https://discord.gg/wx4ThpAsmw')
        stage('calling saveinstance, FilePath ' .. tostring(options.FilePath))
        local ok, err = pcall(saveinstance, options)
        if ok then
            stage('saveinstance returned')
        else
            stage('saveinstance threw: ' .. tostring(err))
        end
        if not ok then
            -- The option names come from a fork's copy of the source, not
            -- from whatever the loader just fetched. If they are wrong,
            -- the project's own defaults are better than no save.
            warn('[yazu] Save World refused those options (' .. tostring(err)
                .. '), retrying on the project defaults')
            ok, err = pcall(saveinstance, {})
            stage('retry on defaults: ' .. tostring(ok) .. ' ' .. tostring(err))
        end
        if ok then
            stage('finished')
            print('[yazu] Save World finished.')
        else
            warn('[yazu] Save World failed: ' .. tostring(err))
        end
        saving = false
    end)
    return true, wanted
end

--- Every file the executor's workspace holds, as a set. listfiles only
--- walks one level, so this walks the folders it names as well.

--- Run the save and write down where the file actually landed. The
--- project's options were left at their defaults because they could not
--- be read, so the output path is found rather than assumed: the folder
--- is listed before and after, and whatever is new is the answer.
-- No directory walk in here, and that is deliberate. The first version
-- listed every file in the Wave workspace before and after the save, to
-- name what was new. listfiles on that folder returns thousands of
-- entries and the walk called isfolder on each one without yielding,
-- which Roblox ends by terminating the thread outright. A terminated
-- thread is not an error: pcall does not catch it, nothing is raised,
-- and the save simply never happened. Three runs died that way without
-- a line of output. The save already knows the path it asked for, so
-- the path is all this needs to watch.
local function saveWorldAndReport()
    local ok, wanted = saveWorld()
    if not ok then
        if type(writefile) == 'function' then
            pcall(writefile, 'Yazu/saveworld_report.txt',
                '[yazu] Save World did not start: ' .. tostring(wanted))
        end
        return false, wanted
    end
    task.spawn(function()
        local lines = {
            '[yazu] Save World, started at ' .. tostring(os.time()),
            'asked for: ' .. tostring(wanted),
        }
        local waited = 0
        while saving and waited < 1800 do
            task.wait(5)
            waited = waited + 5
        end
        lines[#lines + 1] = 'finished after about ' .. waited .. 's'

        local landed, size = nil, 'unknown'
        if type(isfile) == 'function' then
            local okFile, there = pcall(isfile, wanted)
            landed = okFile and there or false
        end
        if type(getfilesize) == 'function' then
            local okSize, bytes = pcall(getfilesize, wanted)
            if okSize then size = tostring(bytes) .. ' bytes' end
        end
        if landed == nil then
            -- No isfile on this executor: reading it is the only test.
            local okRead, body = pcall(readfile, wanted)
            landed = okRead and type(body) == 'string' and body ~= ''
            if landed and size == 'unknown' then
                size = tostring(#body) .. ' bytes'
            end
        end
        lines[#lines + 1] = 'file there: ' .. tostring(landed)
        lines[#lines + 1] = 'size: ' .. size
        stage('report: there=' .. tostring(landed) .. ' size=' .. size)

        if type(writefile) == 'function' then
            pcall(writefile, 'Yazu/saveworld_report.txt', table.concat(lines, '\n'))
        end
        print(table.concat(lines, '\n'))
    end)
    return true
end

State.YazuSaveWorld = saveWorldAndReport

-- A file is the only way to tell a run on an elevated executor to do
-- something, because nothing outside the machine can press a button on a
-- Roblox canvas. If Yazu/run_save_world.txt is there, the save runs and
-- the file is deleted, so it never fires twice off one write.
--
-- This polls rather than checking once at a fixed delay. A single check
-- 30 seconds in meant the file had to be on the disk before the launch,
-- and 30 seconds in is the loading screen: the save would have run
-- against a world with almost nothing streamed into it. Polling means
-- the file can be dropped at any point in a session that is already
-- running and already loaded in.
task.spawn(function()
    -- Two hubs start in one Roblox session: the self-check reports
    -- "hub runs in this VM: 2" every time. The second one unloads the
    -- first, roughly half a minute in, and every thread the first hub
    -- owned goes with it. A save claimed at second five was being killed
    -- at second thirty, which is why four runs logged the trigger and
    -- then stopped dead with no error.
    --
    -- Nothing here runs until this hub has been alive long enough for
    -- that to have happened already.
    local BORN = os.clock()
    local SETTLE = 60

    local function loadedIn()
        local me = PlayersService.LocalPlayer
        if not me then
            return false
        end
        local character = me.Character
        if not character then
            return false
        end
        return character:FindFirstChild('HumanoidRootPart') ~= nil
    end

    -- Roblox streams in only what is near the player, so a save taken in
    -- one village has nothing from the next one in it. The Durana sensei
    -- was missing from the first save for exactly that reason. This
    -- trigger walks the character to a coordinate first, waits for the
    -- world to arrive around it, and only then saves.
    --
    --  CONFIRMED: the game's own map table labels this point
    --  "Durana Village".
    --      PointName part at 1887.2225, -128.1394, 1020.4687
    --      [world_1798533195.rbxlx | place 10266164381 | 2026-12-29]
    --  Every entry is a chakra point, measured from its own Model's child
    --  part named Main in the world save taken at Durana Village. rin:
    --  "there's no need to walk to the second village, you can just
    --  teleport to the chakra points." These are those points.
    --
    --  [world_1798534348.rbxlx | place 10266164381 | 2026-12-29]
    --
    --  One save per region is how the blanks get filled: a boss, an NPC or
    --  an icon that is not near the player is simply not in the file, so
    --  the file has to be taken near it.
    local SURVEY_SPOTS = {
        ['Yazu/run_durana_save.txt'] = {
            name = 'Durana Village',
            cf = CFrame.new(1885.20, -125.47, 1019.00),
            waitFor = 'Durana Sensei',
        },
        ['Yazu/run_snow_save.txt'] = {
            name = 'Snow Village',
            cf = CFrame.new(-2750.07, -56.165, -5028.563),
            waitFor = 'Snow Sensei',
        },
        ['Yazu/run_sorythia_save.txt'] = {
            name = 'Sorythia Village',
            cf = CFrame.new(123.501, -41.97, -69.5),
            waitFor = 'Sorythia Sensei',
        },
        ['Yazu/run_rain_save.txt'] = {
            name = 'Rain Village',
            cf = CFrame.new(-2027.195, -15.969, 327.744),
            waitFor = 'Rain Sensei',
        },
        ['Yazu/run_depths_save.txt'] = {
            name = 'Flaming Depths',
            cf = CFrame.new(2840.63, 212.315, -9979.237),
            waitFor = 'Haku Boss',
        },
        ['Yazu/run_ascent_save.txt'] = {
            name = 'The Ascent',
            cf = CFrame.new(-4038.428, 218.638, -2935.614),
            waitFor = 'Wooden Golem',
        },
    }

    --- Walk there, then wait for the thing worth measuring to stream in.
    --- Returns whether it arrived, and how long the wait took.
    local function surveyTo(spot)
        -- bloodlines.lua already publishes a mover-locked travel call, so
        -- this uses that rather than a second one of its own. 'manual' is
        -- the owner, which is what a retreat in progress will yield to.
        local travelFn = State and State.BloodlinesTravel
        if type(travelFn) ~= 'function' then
            stage('no travel function published, cannot move to ' .. spot.name)
            return false, 0
        end
        local function travel(cf) return travelFn('manual', cf) end
        local moved = travel(spot.cf)
        stage('travel to ' .. spot.name .. ': ' .. tostring(moved))
        if not moved then return false, 0 end
        local waited = 0
        while waited < 150 do
            task.wait(5)
            waited = waited + 5
            if workspace:FindFirstChild(spot.waitFor) then
                stage(spot.waitFor .. ' streamed in after ' .. waited .. 's')
                -- A model arrives before everything around it does.
                task.wait(20)
                return true, waited
            end
            -- Standing still can stop the client asking for more, so nudge
            -- back onto the mark every other pass.
            if waited % 10 == 0 then travel(spot.cf) end
        end
        stage(spot.waitFor .. ' never streamed in, saving what is here anyway')
        return false, waited
    end

    while true do
        task.wait(5)
        if type(readfile) == 'function' then
            for path, spot in pairs(SURVEY_SPOTS) do
                local there = pcall(readfile, path)
                if there and os.clock() - BORN >= SETTLE then
                    pcall(delfile, path)
                    stage('save build ' .. SAVE_BUILD .. ', survey trigger for ' .. spot.name)
                    local waited = 0
                    while not loadedIn() and waited < 180 do
                        task.wait(2)
                        waited = waited + 2
                    end
                    surveyTo(spot)
                    local started, why = pcall(saveWorldAndReport)
                    if not started then
                        stage('saveWorldAndReport threw: ' .. tostring(why))
                    end
                end
            end
            local ok = pcall(readfile, 'Yazu/run_save_world.txt')
            if ok and os.clock() - BORN >= SETTLE then
                stage('save build ' .. SAVE_BUILD .. ', trigger file seen')
                -- Nothing is worth saving until the character exists: the
                -- map streams in around it.
                local waited = 0
                while not loadedIn() and waited < 180 do
                    task.wait(2)
                    waited = waited + 2
                end
                stage('loaded in: ' .. tostring(loadedIn())
                    .. ', waited ' .. tostring(waited) .. 's')
                task.wait(10)
                -- The trigger file is claimed here, not when it is first
                -- seen. A second injection in the same Roblox session
                -- unloads the first hub and takes its threads with it, so a
                -- hub that deleted the file and then died left nothing for
                -- the surviving hub to act on. Whichever hub is still alive
                -- at the settle mark is the one that claims it.
                pcall(delfile, 'Yazu/run_save_world.txt')
                stage('calling saveWorldAndReport')
                -- A throw in here used to kill this loop outright and the
                -- thread died without a word, which is exactly the failure
                -- the breadcrumbs exist to catch.
                local started, why = pcall(saveWorldAndReport)
                if not started then
                    stage('saveWorldAndReport threw: ' .. tostring(why))
                end
            end
        end
    end
end)

local FOLDER_ROOT    = "YazuDumper"
local FOLDER_SESSION = FOLDER_ROOT .. "/" .. tostring(os.time())
local filesystemReady = false

local function initFilesystem()
    if filesystemReady then
        return true
    end
    if type(makefolder) ~= "function" then
        Library:Notify("makefolder() not supported on this executor")
        return false
    end
    local ok, err = pcall(function()
        makefolder(FOLDER_ROOT)
        makefolder(FOLDER_SESSION)
    end)
    if not ok then
        Library:Notify("Folder creation failed: " .. tostring(err))
        return false
    end
    filesystemReady = true
    return true
end

local function safeWrite(filename, content)
    if not initFilesystem() then
        return false
    end
    if type(writefile) ~= "function" then
        Library:Notify("writefile() not supported on this executor")
        return false
    end
    local path = FOLDER_SESSION .. "/" .. filename
    local ok, err = pcall(writefile, path, content)
    if not ok then
        Library:Notify("Write error: " .. tostring(err))
        return false
    end
    return true
end

local function safeRead(filename)
    if not filesystemReady then
        return ""
    end
    if type(readfile) ~= "function" then
        return ""
    end
    local path = FOLDER_SESSION .. "/" .. filename
    local ok, data = pcall(readfile, path)
    if ok and type(data) == "string" then
        return data
    end
    return ""
end

-- ================================================================
--  GENERAL ERROR WRAPPER
-- ================================================================

local function guarded(fn)
    local ok, err = pcall(fn)
    if not ok then
        Library:Notify("Error: " .. tostring(err))
    end
    return ok
end

-- ================================================================
--  INSTANCE PATH BUILDER
-- ================================================================

local function buildInstancePath(inst)
    if not inst then
        return "nil"
    end
    if inst == game then
        return "game"
    end

    local parts = {}
    local current = inst
    while current and current ~= game do
        table.insert(parts, 1, current.Name)
        current = current.Parent
    end

    if #parts == 0 then
        return "game"
    end

    local firstIsService = false
    pcall(function()
        game:GetService(parts[1])
        firstIsService = true
    end)

    local result
    if firstIsService then
        result = 'game:GetService("' .. parts[1] .. '")'
    else
        result = 'game["' .. parts[1] .. '"]'
    end

    for i = 2, #parts do
        local segment = parts[i]
        if segment:match("[^%w_]") or segment:match("^%d") then
            result = result .. '["' .. segment .. '"]'
        else
            result = result .. "." .. segment
        end
    end

    return result
end

-- ================================================================
--  SOURCE EXTRACTION
-- ================================================================

local function extractSource(inst)
    if inst:IsA("Script") then
        return "-- [ServerScript] not readable from the client"
    end

    local ok, result = pcall(function()
        if type(decompile) == "function" then
            local d = decompile(inst)
            if type(d) == "string" and #d > 0 then
                return d
            end
        end
        local s = inst.Source
        if type(s) == "string" and #s > 0 then
            return s
        end
        return nil
    end)

    if ok and result then
        return result
    end
    if ok then
        return "-- source was empty"
    end
    return "-- decompile failed: " .. tostring(result)
end

-- ================================================================
--  SCRIPT DUMP ENGINE
-- ================================================================

local function runScriptDump(containers, outputFilename)
    local scriptCount = 0

    local chunks = {
        "-- ===========================================================",
        "-- Yazu Universal Script Dump",
        "-- Generated : " .. os.date("%Y-%m-%d %H:%M:%S"),
        "-- PlaceId   : " .. tostring(game.PlaceId),
        "-- GameId    : " .. tostring(game.GameId),
        "-- ===========================================================",
        "",
    }

    for i = 1, #containers do
        local label     = containers[i][1]
        local container = containers[i][2]

        if container then
            table.insert(chunks, string.rep("=", 60))
            table.insert(chunks, "-- CONTAINER: " .. label)
            table.insert(chunks, string.rep("=", 60))
            table.insert(chunks, "")

            local ok, descendants = pcall(function()
                return container:GetDescendants()
            end)

            if ok and descendants then
                for _, inst in ipairs(descendants) do
                    local isScript = inst:IsA("LocalScript")
                        or inst:IsA("ModuleScript")
                        or inst:IsA("Script")

                    if isScript then
                        scriptCount = scriptCount + 1

                        local header = string.format(
                            "-- [%s]  %s  (%s)",
                            label,
                            inst:GetFullName(),
                            inst.ClassName
                        )

                        local source = extractSource(inst)

                        table.insert(chunks, header)
                        table.insert(chunks, source)
                        table.insert(chunks, "")
                        table.insert(chunks, string.rep("-", 60))
                        table.insert(chunks, "")

                        RunService.RenderStepped:Wait()
                    end
                end
            end
        end
    end

    safeWrite(outputFilename, table.concat(chunks, "\n"))
    return scriptCount
end

-- ================================================================
--  FULL DUMP  (all services + LocalPlayer containers)
-- ================================================================

local function dumpAllScripts()
    local lp = LocalPlayer

    local containers = {
        { "Workspace",         workspace                             },
        { "ReplicatedStorage", game:GetService("ReplicatedStorage") },
        { "ReplicatedFirst",   game:GetService("ReplicatedFirst")   },
        { "StarterGui",        game:GetService("StarterGui")        },
        { "StarterPack",       game:GetService("StarterPack")       },
        { "Players",           PlayersService                        },
    }

    pcall(function()
        if lp.Backpack then
            table.insert(containers, { "LP/Backpack", lp.Backpack })
        end
    end)
    pcall(function()
        if lp.PlayerGui then
            table.insert(containers, { "LP/PlayerGui", lp.PlayerGui })
        end
    end)
    pcall(function()
        if lp.Character then
            table.insert(containers, { "LP/Character", lp.Character })
        end
    end)

    return runScriptDump(containers, "ALL_Scripts.lua")
end

-- ================================================================
--  SINGLE SERVICE DUMP
-- ================================================================

local function dumpSingleService(serviceName)
    local serviceInstance
    local ok, err = pcall(function()
        if serviceName == "Workspace" then
            serviceInstance = workspace
        else
            serviceInstance = game:GetService(serviceName)
        end
    end)

    if not ok or not serviceInstance then
        Library:Notify("Could not get service " .. serviceName .. ": " .. tostring(err))
        return 0
    end

    local containers = {
        { serviceName, serviceInstance },
    }

    return runScriptDump(containers, "Service_" .. serviceName .. ".lua")
end

-- ================================================================
--  LOCALPLAYER CONTAINER DUMP
-- ================================================================

local function dumpLocalPlayerContainer(label, containerGetter)
    local container
    local ok, err = pcall(function()
        container = containerGetter()
    end)

    if not ok or not container then
        Library:Notify("Could not get LP/" .. label .. ": " .. tostring(err))
        return 0
    end

    local containers = {
        { "LP/" .. label, container },
    }

    return runScriptDump(containers, "LP_" .. label .. ".lua")
end

-- ================================================================
--  INSTANCE TREE DUMP
-- ================================================================

local function buildTreeNode(inst, depth)
    local node = {
        Name      = inst.Name,
        ClassName = inst.ClassName,
        Children  = {},
    }

    if inst:IsA("BasePart") then
        table.insert(node.Children, {
            Name  = "_Position",
            Value = tostring(inst.Position),
        })
    end

    if depth < 8 then
        local ok, children = pcall(function()
            return inst:GetChildren()
        end)
        if ok and children then
            for _, child in ipairs(children) do
                table.insert(node.Children, buildTreeNode(child, depth + 1))
            end
        end
    end

    return node
end

local function dumpInstanceTree()
    local tree = buildTreeNode(game, 0)
    local ok, encoded = pcall(function()
        return HttpService:JSONEncode(tree)
    end)
    if not ok then
        Library:Notify("JSON encode failed: " .. tostring(encoded))
        return
    end
    safeWrite("Instance_Tree.json", encoded)
end

-- ================================================================
--  NETWORK METADATA DUMP
-- ================================================================

local function dumpNetworkMetadata()
    local players     = PlayersService:GetPlayers()
    local playerNames = {}

    for _, player in ipairs(players) do
        table.insert(playerNames, player.Name)
    end

    local lines = {
        "=== Yazu Network Metadata Snapshot ===",
        "Timestamp    : " .. os.date("%Y-%m-%d %H:%M:%S"),
        "GameId       : " .. tostring(game.GameId),
        "PlaceId      : " .. tostring(game.PlaceId),
        "JobId        : " .. tostring(game.JobId),
        "PlaceVersion : " .. tostring(game.PlaceVersion),
        "PlayerCount  : " .. tostring(#players),
        "PlayerNames  : " .. table.concat(playerNames, ", "),
        "",
    }

    local newContent = table.concat(lines, "\n")
    local existing   = safeRead("Network_Meta.txt")
    safeWrite("Network_Meta.txt", existing .. newContent)
end

-- ================================================================
--  ENVIRONMENT GLOBALS DUMP
-- ================================================================

local function dumpEnvGlobals()
    if type(getgenv) ~= "function" then
        Library:Notify("getgenv() not available on this executor")
        return
    end

    local env = getgenv()
    if type(env) ~= "table" then
        Library:Notify("getgenv() did not return a table")
        return
    end

    local lines = {
        "=== Yazu Environment Globals ===",
        "Timestamp: " .. os.date("%Y-%m-%d %H:%M:%S"),
        "",
    }

    local keys = {}
    for k in pairs(env) do
        table.insert(keys, k)
    end
    table.sort(keys, function(a, b)
        return tostring(a) < tostring(b)
    end)

    for _, k in ipairs(keys) do
        local v    = env[k]
        local line = string.format(
            "%-40s = %-35s [%s]",
            tostring(k),
            tostring(v),
            type(v)
        )
        table.insert(lines, line)
    end

    safeWrite("Env_Globals.txt", table.concat(lines, "\n"))
end

-- ================================================================
--  REMOTE SPY
--  Backend ported directly from Remote2Script v2 by Luckyxero.
--
--  Architecture mirrors R2Sv2 exactly:
--    1. Hook captures args at TOP LEVEL of vararg function (Lua 5.1 rule)
--    2. args[#args] = nil  strips the trailing nil Roblox appends to varargs
--    3. method:match("Server")  broad match catches FireServer/InvokeServer
--    4. Entries queued into namecallDump table, NOT processed inline
--    5. RunService.Stepped drains the queue every frame (same as R2Sv2)
--    6. getfenv(2).script  retrieves the caller script instance
--    7. RemoteFunction return values captured via InvokeServer pcall
--    8. GetPath / GetType / Table_TS  ported verbatim for correct serialisation
--    9. Original namecall called with ORIGINAL ... not the stripped args
-- ================================================================

-- HasSpecial: true if string contains any control char, whitespace, or punctuation.
-- Used by GetPath to decide whether a path segment needs bracket notation.
local HasSpecial = function(str)
    return (str:match("%c") or str:match("%s") or str:match("%p")) ~= nil
end

-- GetPath: builds a valid Lua path expression pointing to any Instance.
-- Ported verbatim from R2Sv2's GetPath function.
local GetPath = function(Inst)
    local Obj   = Inst
    local parts = {}
    local temp  = {}
    local hasError = false

    while Obj ~= game do
        if Obj == nil then
            hasError = true
            break
        end
        -- Use ClassName when the parent is game (service root), else use Name
        table.insert(temp, Obj.Parent == game and Obj.ClassName or tostring(Obj))
        Obj = Obj.Parent
    end

    -- First segment is always game:GetService("ClassName")
    table.insert(parts, 'game:GetService("' .. temp[#temp] .. '")')

    -- Remaining segments use dot or bracket notation depending on the name
    for i = #temp - 1, 1, -1 do
        table.insert(parts,
            HasSpecial(temp[i])
            and '["' .. temp[i] .. '"]'
            or  "."  .. temp[i]
        )
    end

    return hasError
        and "nil -- Path contained invalid instance"
        or  table.concat(parts, "")
end

-- GetType: serialises any Roblox value to its Lua constructor string.
-- Ported verbatim from R2Sv2's GetType function.
local GetType = function(value)
    local Types = {
        EnumItem = function()
            return "Enum." .. tostring(value.EnumType) .. "." .. tostring(value.Name)
        end,
        Instance = function()
            return GetPath(value)
        end,
        CFrame = function()
            return "CFrame.new(" .. tostring(value) .. ")"
        end,
        Vector3 = function()
            return "Vector3.new(" .. tostring(value) .. ")"
        end,
        BrickColor = function()
            return 'BrickColor.new("' .. tostring(value) .. '")'
        end,
        Color3 = function()
            return "Color3.new(" .. tostring(value) .. ")"
        end,
        string = function()
            local S = tostring(value)
            return '"' .. S .. '"'
        end,
        Ray = function()
            return "Ray.new(Vector3.new("
                .. tostring(value.Origin)
                .. "), Vector3.new("
                .. tostring(value.Direction)
                .. "))"
        end,
    }
    local t = typeof(value)
    if Types[t] ~= nil then
        return Types[t]()
    end
    return tostring(value)
end

-- Table_TS: recursively serialises a Lua/Roblox table to a table literal string.
-- Ported verbatim from R2Sv2's Table_TS function.
-- Forward-declared so GetType can call it and it can call itself recursively.
local Table_TS
Table_TS = function(T)
    local M = {}
    for i, v in pairs(T) do
        local I = "\n\t" .. (type(i) == "number"
            and "["  .. i  .. "] = "
            or  '["' .. i  .. '"] = ')
        table.insert(M, I .. (type(v) == "table" and Table_TS(v) or GetType(v)))
    end
    return "\n{" .. table.concat(M, ", ") .. "\n}"
end

-- namecall_script: builds the complete Lua script string for one captured call.
-- Ported verbatim from R2Sv2's namecall_script function.
-- Uses `...` directly — valid here because this IS the vararg function level.
local namecall_script = function(object, method, ...)
    local scriptStr = "-- Script generated by Yazu RemoteSpy\n"
                   .. "-- yazu dumper\n"
                   .. " \n"
    local argNames = {}
    for i, v in pairs({...}) do
        scriptStr = scriptStr
            .. "local A_" .. i .. " = "
            .. (type(v) == "table" and Table_TS(v) or GetType(v))
            .. "\n"
        table.insert(argNames, "A_" .. i)
    end
    scriptStr = scriptStr .. "local Event = " .. GetPath(object) .. "\n\n"
    scriptStr = scriptStr .. "Event:" .. method .. "(" .. table.concat(argNames, ", ") .. ")"
    return scriptStr
end

-- ----------------------------------------------------------------
--  Spy state variables
-- ----------------------------------------------------------------
local spyIsActive      = false   -- whether the spy is currently logging
local spyLogBuffer     = {}      -- list of {script, caller, object, method, freturn} entries
local namecallDump     = {}      -- queue filled by the hook, drained by Stepped
local spyTotalFired    = 0       -- running count of all intercepted calls
local spyHookInstalled = false   -- whether __namecall has been patched
local spyOriginalCall  = nil     -- saved reference to the original __namecall

-- ----------------------------------------------------------------
--  flushSpyLog: writes the current in-memory buffer to Remote_Log.lua.
--  Called automatically every 25 calls and when spy is disabled.
-- ----------------------------------------------------------------
local function flushSpyLog()
    if #spyLogBuffer == 0 then
        return
    end

    local lines = {
        "-- ===========================================================",
        "-- Yazu Remote Spy Log",
        "-- Flushed  : " .. os.date("%Y-%m-%d %H:%M:%S"),
        "-- Total    : " .. tostring(spyTotalFired) .. " calls this session",
        "-- ===========================================================",
        "",
    }

    for _, entry in ipairs(spyLogBuffer) do
        -- Write the generated call script
        table.insert(lines, entry.script)
        -- If we captured a return value (RemoteFunction), append it
        if entry.freturn then
            table.insert(lines, "-- Return value: " .. tostring(entry.freturn))
        end
        -- If we have the caller script instance, note its full name
        if entry.caller then
            local ok, name = pcall(function()
                return entry.caller:GetFullName()
            end)
            if ok and name then
                table.insert(lines, "-- Caller: " .. name)
            end
        end
        table.insert(lines, string.rep("-", 40))
        table.insert(lines, "")
    end

    safeWrite("Remote_Log.lua", table.concat(lines, "\n"))
end

-- ----------------------------------------------------------------
--  installSpyHook: patches game.__namecall once.
--  Safe to call multiple times — exits immediately if already hooked.
-- ----------------------------------------------------------------
local function installSpyHook()
    if spyHookInstalled then
        return true
    end

    -- Verify required executor functions exist before touching the metatable
    if type(getrawmetatable) ~= "function" then
        Library:Notify("RemoteSpy: getrawmetatable() not available on this executor")
        return false
    end

    if type(getnamecallmethod) ~= "function" then
        Library:Notify("RemoteSpy: getnamecallmethod() not available on this executor")
        return false
    end

    -- Get the game object's metatable
    local gameMeta
    local metaOk, metaErr = pcall(function()
        gameMeta = getrawmetatable(game)
    end)

    if not metaOk or not gameMeta then
        Library:Notify("RemoteSpy: getrawmetatable(game) failed — " .. tostring(metaErr))
        return false
    end

    -- Unlock the metatable so we can overwrite __namecall
    if type(setreadonly) == "function" then
        pcall(setreadonly, gameMeta, false)
    elseif type(make_writeable) == "function" then
        pcall(make_writeable, gameMeta)
    end

    -- Save original __namecall before overwriting
    spyOriginalCall = gameMeta.__namecall

    if not spyOriginalCall then
        Library:Notify("RemoteSpy: __namecall is nil — cannot hook on this executor")
        return false
    end

    -- ============================================================
    --  THE HOOK — ported directly from R2Sv2's on_namecall
    --
    --  CRITICAL RULES FOLLOWED:
    --  [1] local args = {...}   — varargs captured at the OUTERMOST
    --      level of this function, before ANY nested function call.
    --      Lua 5.1 forbids reading `...` from inside a nested closure.
    --
    --  [2] args[#args] = nil    — strips the trailing nil Roblox
    --      appends to the vararg list on every namecall invocation.
    --
    --  [3] method:match("Server") — broad pattern matches both
    --      "FireServer" and "InvokeServer" (and their variants).
    --
    --  [4] "CharacterSoundEvent" is skipped — same as R2Sv2.
    --
    --  [5] The entry is QUEUED into namecallDump, not processed
    --      inline. Heavy work (file I/O, notifications) happens on
    --      the Stepped drain loop below, not inside the hook.
    --
    --  [6] The original is called with the ORIGINAL `...`, NOT with
    --      unpack(args). We stripped the trailing nil from args only
    --      for our own use; the game must receive the original call
    --      untouched so no functionality is broken.
    -- ============================================================
    gameMeta.__namecall = function(object, ...)
        local method = getnamecallmethod()

        -- [1] Capture varargs into a plain table at the top level of this function
        local args = {...}

        -- [2] Strip trailing nil that Roblox appends
        args[#args] = nil

        -- Only intercept when spy is active, method contains "Server",
        -- and the object is not the noisy CharacterSoundEvent remote
        if spyIsActive
            and method ~= nil
            and method:match("Server")
            and object.Name ~= "CharacterSoundEvent"
        then
            -- [3] Attempt to get the script that made this call (pcall: getfenv may be absent)
            local callerScript = nil
            pcall(function()
                callerScript = getfenv(2).script
            end)

            -- [4] For RemoteFunction, capture the return value via InvokeServer
            --     Wrapped in pcall so a network error never breaks the hook
            local freturnStr = nil
            if object.ClassName == "RemoteFunction" then
                pcall(function()
                    local freturn = {pcall(object.InvokeServer, object, unpack(args))}
                    -- select(2, ...) drops the pcall success boolean, keeping only the values
                    freturn = {select(2, unpack(freturn))}
                    if #freturn == 0 then
                        freturnStr = object.Name .. " is a void type RemoteFunction"
                    else
                        freturnStr = Table_TS(freturn)
                    end
                end)
            end

            -- [5] Build the script string now (uses unpack(args) — safe, args is a plain table)
            --     Then queue the complete entry for the Stepped drain loop
            local builtScript = namecall_script(
                object,
                object.ClassName == "RemoteEvent" and "FireServer" or "InvokeServer",
                unpack(args)
            )

            namecallDump[#namecallDump + 1] = {
                script  = builtScript,
                caller  = callerScript,
                object  = object,
                method  = method,
                freturn = freturnStr,
            }
        end

        -- [6] Always forward the ORIGINAL varargs to the real namecall
        return spyOriginalCall(object, ...)
    end

    spyHookInstalled = true
    return true
end

-- ----------------------------------------------------------------
--  Stepped drain loop — mirrors R2Sv2's Step:Connect pattern.
--  Empties namecallDump every frame, updating the buffer and firing
--  notifications. Doing this outside the hook keeps the hook fast.
-- ----------------------------------------------------------------
RunService.Stepped:Connect(function()
    while #namecallDump > 0 do
        local entry = table.remove(namecallDump, 1)

        spyTotalFired = spyTotalFired + 1

        -- Add to in-memory buffer
        table.insert(spyLogBuffer, entry)

        -- Cap buffer at 300 entries to prevent unbounded memory growth
        if #spyLogBuffer > 300 then
            table.remove(spyLogBuffer, 1)
        end

        -- Auto-flush to file every 25 calls
        if spyTotalFired % 25 == 0 then
            flushSpyLog()
        end

        -- Notify with remote name and method
        Library:Notify(
            string.format(
                "[Spy] #%d  %s : %s",
                spyTotalFired,
                entry.object.Name,
                entry.method
            ),
            3
        )
    end
end)

-- ----------------------------------------------------------------
--  Public controls
-- ----------------------------------------------------------------
local function enableRemoteSpy()
    if spyIsActive then
        Library:Notify("Remote Spy is already running")
        return
    end
    local hookOk = installSpyHook()
    if hookOk then
        spyIsActive = true
        Library:Notify("Remote Spy: ENABLED")
    end
end

local function disableRemoteSpy()
    if not spyIsActive then
        Library:Notify("Remote Spy is not running")
        return
    end
    spyIsActive = false
    flushSpyLog()
    Library:Notify(
        string.format(
            "Remote Spy: DISABLED — %d calls logged to Remote_Log.lua",
            spyTotalFired
        )
    )
end

local function clearRemoteLog()
    spyLogBuffer  = {}
    namecallDump  = {}
    spyTotalFired = 0
    Library:Notify("Remote log buffer cleared")
end

-- ================================================================
--  UI — LEFT GROUPBOX 1: Main Dump Actions
-- ================================================================

local DumperGroupbox = Tabs.Dumper:AddLeftGroupbox('Dumper')

-- rin: "low-key fix up the dumpers, it looks a little messy." It was
-- eighteen buttons down three stacked cards, one per service, with
-- ReplicatedStorage listed twice. It is one card now: pick what you want
-- in a list and press the one button.
local DUMP_TARGETS = {
    'Scripts', 'Instance Tree', 'Network', 'Globals',
    'Workspace', 'ReplicatedStorage', 'ReplicatedFirst',
    'StarterGui', 'StarterPack', 'Players',
    'Backpack', 'PlayerGui', 'Character',
}

local SERVICE_TARGETS = {
    Workspace = 'Workspace',
    ReplicatedStorage = 'ReplicatedStorage',
    ReplicatedFirst = 'ReplicatedFirst',
    StarterGui = 'StarterGui',
    StarterPack = 'StarterPack',
    Players = 'Players',
}

local PLAYER_TARGETS = {
    Backpack = function() return LocalPlayer.Backpack end,
    PlayerGui = function() return LocalPlayer.PlayerGui end,
    Character = function() return LocalPlayer.Character end,
}

--- Whatever shape the dropdown hands back, as a list of names.
local function pickedTargets()
    local value = Options.DumpPick and Options.DumpPick.Value
    local out = {}
    if type(value) == 'string' then
        if value ~= '' then out[#out + 1] = value end
    elseif type(value) == 'table' then
        for key, entry in pairs(value) do
            if type(key) == 'number' then
                if type(entry) == 'string' and entry ~= '' then out[#out + 1] = entry end
            elseif entry == true and type(key) == 'string' then
                out[#out + 1] = key
            end
        end
    end
    table.sort(out)
    return out
end

--- Run one target. Returns a line for the notification.
local function runTarget(name)
    if name == 'Scripts' then
        return 'scripts: ' .. dumpAllScripts()
    elseif name == 'Instance Tree' then
        dumpInstanceTree()
        return 'instance tree'
    elseif name == 'Network' then
        dumpNetworkMetadata()
        return 'network'
    elseif name == 'Globals' then
        dumpEnvGlobals()
        return 'globals'
    end
    local service = SERVICE_TARGETS[name]
    if service then
        return service .. ': ' .. dumpSingleService(service)
    end
    local container = PLAYER_TARGETS[name]
    if container then
        return name .. ': ' .. dumpLocalPlayerContainer(name, container)
    end
    return name .. ': not a target this build knows'
end

DumperGroupbox:AddButton({
    Text = 'Save World',
    Tooltip = 'Writes the whole place out as an .rbxlx you can open',
    Func = function()
        guarded(function()
            local ok, err = saveWorldAndReport()
            Library:Notify(ok and 'Save World started. Watch the console.'
                or ('Save World: ' .. tostring(err)), 8)
        end)
    end,
})

DumperGroupbox:AddButton({
    Text = 'Full Dump',
    Tooltip = 'Scripts, instance tree, network and globals, in one go',
    Func = function()
        guarded(function()
            local count = dumpAllScripts()
            dumpInstanceTree()
            dumpNetworkMetadata()
            dumpEnvGlobals()
            Library:Notify(string.format('Full dump done, %d scripts saved', count))
        end)
    end,
})

DumperGroupbox:AddDropdown('DumpPick', {
    Text = 'Dump',
    Values = DUMP_TARGETS,
    Multi = true,
    AllowNull = true,
    Tooltip = 'What to write out. None = scripts',
})

DumperGroupbox:AddButton({
    Text = 'Dump Picked',
    Func = function()
        guarded(function()
            local picked = pickedTargets()
            if #picked == 0 then picked = { 'Scripts' } end
            local done = {}
            for _, name in ipairs(picked) do
                done[#done + 1] = runTarget(name)
            end
            Library:Notify(table.concat(done, ', '), 8)
        end)
    end,
})

DumperGroupbox:AddButton({
    Text = 'Show Output Folder',
    Func = function()
        Library:Notify('Output: ' .. FOLDER_SESSION)
    end,
})

-- ================================================================
--  UI — RIGHT GROUPBOX: Remote Spy
-- ================================================================

local SpyGroupbox = Tabs.Dumper:AddRightGroupbox('Remote Spy')

SpyGroupbox:AddLabel('Hooks FireServer / InvokeServer')
SpyGroupbox:AddLabel('via __namecall metatable hook.')

SpyGroupbox:AddButton({
    Text = 'Enable Remote Spy',
    Func = function()
        enableRemoteSpy()
    end,
})

SpyGroupbox:AddButton({
    Text = 'Disable + Save Log',
    Func = function()
        disableRemoteSpy()
    end,
})

SpyGroupbox:AddButton({
    Text = 'Flush Log Now',
    Func = function()
        guarded(function()
            flushSpyLog()
            Library:Notify(
                string.format('Flushed %d entries to Remote_Log.lua', #spyLogBuffer)
            )
        end)
    end,
})

SpyGroupbox:AddButton({
    Text = 'Clear Log Buffer',
    Func = function()
        clearRemoteLog()
    end,
})

SpyGroupbox:AddButton({
    Text = 'Show Call Count',
    Func = function()
        Library:Notify(
            string.format(
                'Total fired: %d   Buffered: %d',
                spyTotalFired, #spyLogBuffer
            )
        )
    end,
})

end -- return function
