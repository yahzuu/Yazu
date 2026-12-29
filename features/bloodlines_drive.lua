-- ================================================================
--  features/bloodlines_drive.lua
--  Feature check: turn each farm on, watch what it actually does,
--  write down what happened.
--
--  rin asked for the farms to be exercised rather than confirmed to
--  load, on a machine whose executor runs elevated and whose console
--  cannot be read from outside. So this drives them from inside the
--  game and writes the result to disk, where the bench can read it.
--
--  Every line it writes is something it measured. A check that could
--  not run says so and says why; it never reports a feature as working
--  because its toggle flipped.
-- ================================================================

return function(State, Tabs, Services, Library)

local Options = getgenv().Options
local Toggles = getgenv().Toggles

local Players = Services and Services.Players or game:GetService('Players')
local LocalPlayer = Players.LocalPlayer

local DRIVE_BUILD = 'd2'
local TRIGGER = 'Yazu/run_feature_check.txt'
local REPORT = 'Yazu/feature_check.txt'
local SETTLE = 60

local lines = {}

local function say(line)
    lines[#lines + 1] = tostring(line)
    print('[yazu] check: ' .. tostring(line))
    if type(writefile) == 'function' then
        pcall(writefile, REPORT, table.concat(lines, '\n'))
    end
end

-- ================================================================
--  WHAT CAN BE OBSERVED
-- ================================================================

local function character()
    local me = LocalPlayer
    local char = me and me.Character
    if not char then return nil end
    return char,
        char:FindFirstChildOfClass('Humanoid'),
        char:FindFirstChild('HumanoidRootPart')
end

local function loadedIn()
    local _, _, root = character()
    return root ~= nil
end

local function here()
    local _, _, root = character()
    return root and root.Position or nil
end

--- How far the character moved between two positions, or nil if either
--- was unreadable. A farm that never moves the character is a farm that
--- did nothing, whatever its toggle says.
local function movedBetween(from, to)
    if not (from and to) then return nil end
    return (to - from).Magnitude
end

local function toggleOn(flag)
    local t = Toggles[flag]
    if not t then return false, 'no toggle named ' .. flag end
    t:SetValue(true)
    return t.Value == true
end

local function toggleOff(flag)
    local t = Toggles[flag]
    if t then t:SetValue(false) end
end

local function itemsPicked()
    local stats = State.BloodlinesSessionStats
    if type(stats) ~= 'function' then return nil end
    local ok, got = pcall(stats)
    if not ok or type(got) ~= 'table' then return nil end
    return got.items, got.bosses
end

-- ================================================================
--  THE CHECKS
-- ================================================================

--- Sit at a chakra point: travel, unlock, sit, and read the Humanoid
--- back to see whether the server actually seated the character.
local function checkChakraSit(pointName)
    say('')
    say('== Sit At Chakra Point: ' .. pointName)
    local rest = State.BloodlinesChakraRest
    if type(rest) ~= 'function' then
        say('  could not run: the hub did not publish the sit chain')
        return
    end
    local map = State.BL_ChakraMap
    if type(map) ~= 'table' then
        say('  could not run: no chakra point list (press Refresh Lists)')
        return
    end
    local point = map[pointName]
    if not point then
        local have = {}
        for name in pairs(map) do have[#have + 1] = name end
        table.sort(have)
        say('  could not run: "' .. pointName .. '" is not in the world now')
        say('  loaded points: ' .. table.concat(have, ', '))
        return
    end
    local before = here()
    local ok, why = rest(point)
    task.wait(2)
    local _, hum = character()
    local after = here()
    say('  travelled: ' .. tostring(movedBetween(before, after)) .. ' studs')
    say('  remotes: ' .. tostring(why))
    say('  Humanoid.Sit is now ' .. tostring(hum and hum.Sit))
    say('  result: ' .. (ok and 'sat' or 'did not sit'))
end

--- Teleport to an item the farm knows about, and measure the move.
local function checkItemTeleport()
    say('')
    say('== Item teleport')
    local travel = State.BloodlinesTravel
    if type(travel) ~= 'function' then
        say('  could not run: the hub did not publish a travel call')
        return
    end
    local map = State.BL_ChakraMap
    local point = type(map) == 'table' and (map['Training Grounds'] or next(map) and select(2, next(map)))
    if not point then
        say('  could not run: nothing in the world to travel to')
        return
    end
    local cf = point.GetPivot and point:GetPivot() or nil
    if not cf then
        say('  could not run: that target has no pivot')
        return
    end
    local before = here()
    local ok = travel('manual', cf + Vector3.new(0, 3, 0))
    task.wait(2)
    local after = here()
    local gap = movedBetween(before, after)
    say('  travel call: ' .. tostring(ok))
    say('  moved: ' .. tostring(gap) .. ' studs')
    say('  landed within 20 studs of the target: '
        .. tostring(after ~= nil and (after - cf.Position).Magnitude < 20))
end

--- Run a farm toggle for a while and report what changed while it was on.
local function checkFarm(label, flag, seconds, extras)
    say('')
    say('== ' .. label)
    local before = here()
    local itemsBefore, bossesBefore = itemsPicked()
    local on, why = toggleOn(flag)
    if not on then
        say('  could not run: ' .. tostring(why or 'the toggle refused to turn on'))
        return
    end
    say('  ' .. flag .. ' is on, watching for ' .. seconds .. 's')
    for _, extra in ipairs(extras or {}) do
        local got = toggleOn(extra)
        say('  ' .. extra .. ': ' .. (got and 'on' or 'would not turn on'))
    end

    local moved, waited = 0, 0
    local last = before
    while waited < seconds do
        task.wait(5)
        waited = waited + 5
        local now = here()
        local step = movedBetween(last, now)
        if step then moved = moved + step end
        last = now or last
    end

    local itemsAfter, bossesAfter = itemsPicked()
    toggleOff(flag)
    for _, extra in ipairs(extras or {}) do toggleOff(extra) end

    say('  walked: ' .. string.format('%.1f', moved) .. ' studs over ' .. waited .. 's')
    if itemsBefore and itemsAfter then
        say('  items picked up: ' .. tostring(itemsAfter - itemsBefore))
    else
        say('  items picked up: not counted on this run')
    end
    if bossesBefore and bossesAfter then
        say('  bosses killed: ' .. tostring(bossesAfter - bossesBefore))
    end
    if moved < 1 then
        say('  the character never moved. The farm either found nothing to')
        say('  go to, or it is not driving movement at all.')
    end
end

--- Fire the session webhook and report what Discord answered.
local function checkWebhook()
    say('')
    say('== Farm webhook')
    local post = State.BloodlinesSessionReport
    if type(post) ~= 'function' then
        say('  could not run: the hub did not publish the report call')
        return
    end
    local ok, note, status = post('bench feature check')
    say('  call returned: ' .. tostring(ok))
    say('  response: ' .. tostring(note))
    if status and status >= 200 and status < 300 then
        say('  Discord accepted it (HTTP ' .. tostring(status) .. ').')
        say('  Whether it appears in the channel is the one part this')
        say('  machine cannot see; rin confirms that end.')
    elseif status then
        say('  Discord refused it (HTTP ' .. tostring(status) .. ').')
    else
        say('  no status code came back, so acceptance is unproven.')
    end
end

-- ================================================================
--  THE RUN
-- ================================================================

local function runChecks()
    lines = {}
    say('[yazu] feature check ' .. DRIVE_BUILD .. ', place ' .. tostring(game.PlaceId))
    say('started ' .. tostring(os.time()))

    -- The first run reported that the hub had published none of its calls,
    -- while the self-check said bloodlines.lua loaded cleanly and the
    -- Teleport card had grown by exactly the button that publishes them.
    -- Both cannot be true, so this writes down what is actually on the
    -- table rather than leaving the next run to guess again.
    local keys = {}
    for key in pairs(State) do
        if type(key) == 'string' and string.sub(key, 1, 10) == 'Bloodlines' then
            keys[#keys + 1] = key
        end
    end
    table.sort(keys)
    say('State table: ' .. tostring(State))
    say('Bloodlines keys on it: ' .. #keys)
    say('  ' .. (#keys > 0 and table.concat(keys, ', ') or 'none'))

    checkChakraSit('Durana Village')
    checkItemTeleport()
    checkFarm('Boss Farm', 'BL_AutoFarm', 120, { 'BL_AutoAttack' })
    checkFarm('Item Farm', 'BL_AutoHarvest', 120, { 'BL_AutoLoot', 'BL_AutoFruits' })
    checkWebhook()

    say('')
    say('finished ' .. tostring(os.time()))
end

State.BloodlinesFeatureCheck = runChecks

-- A file is the only way in from outside: nothing beyond this machine can
-- press a button on a Roblox canvas. The settle wait is there because a
-- second hub starts in the same session and unloads the first one about
-- half a minute in, taking its threads with it.
task.spawn(function()
    local born = os.clock()
    while true do
        task.wait(5)
        if type(readfile) == 'function' and os.clock() - born >= SETTLE then
            local there = pcall(readfile, TRIGGER)
            if there then
                pcall(delfile, TRIGGER)
                local waited = 0
                while not loadedIn() and waited < 180 do
                    task.wait(2)
                    waited = waited + 2
                end
                local ok, err = pcall(runChecks)
                if not ok then
                    say('the check run itself threw: ' .. tostring(err))
                end
            end
        end
    end
end)

end
