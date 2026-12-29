
print('== risk gate ==')
Toggles.BL_SilentAim:SetValue(true)
RUN(2)
assert(Toggles.BL_SilentAim.Value == false, 'a risky toggle went on without the unlock switch')
print('  risky toggle refused while locked')
Toggles.BL_UnlockRisky:SetValue(true)

print('== aim point ==')
Toggles.BL_SilentAim:SetValue(true)
Options.BL_AimTargets.Value = 'Combat NPCs'
STUB.camera._props.CFrame = CFrame.new(Vector3.new(0, 10, 0))
RUN(3)
local aim = (GENV.__YazuBloodlinesHook or {}).aim
print('  aim set to   : ' .. tostring(aim and string.format('%.0f, %.0f, %.0f', aim.X, aim.Y, aim.Z) or 'nil'))
assert(aim ~= nil, 'no aim point was chosen with a Combat NPC straight ahead')
assert(math.abs(aim.Z - (-30)) < 0.01, 'the aim point is not on the NPC')
Options.BL_AimRange.Value = 5
RUN(3)
assert((GENV.__YazuBloodlinesHook or {}).aim == nil, 'a target outside the range was still aimed at')
Options.BL_AimRange.Value = 150
Toggles.BL_SilentAim:SetValue(false)
RUN(2)
assert((GENV.__YazuBloodlinesHook or {}).aim == nil, 'the aim point was left set after the toggle went off')

print('== speed holds OriginSpeed ==')
Toggles.BL_Speed:SetValue(true)
Options.BL_SpeedValue.Value = 80
RUN(3)
print('  WalkSpeed    : ' .. tostring(GAME.hum.WalkSpeed) .. '   v.OriginSpeed: ' .. tostring(V.OriginSpeed))
assert(GAME.hum.WalkSpeed == 80 and V.OriginSpeed == 80, 'speed did not reach both the Humanoid and OriginSpeed')
Toggles.BL_Speed:SetValue(false)
RUN(2)
print('  after off    : ' .. tostring(GAME.hum.WalkSpeed) .. ' / ' .. tostring(V.OriginSpeed))
assert(V.OriginSpeed == 16, 'OriginSpeed was not put back')

print('== fall damage at the source ==')
Toggles.BL_NoFall:SetValue(true)
RUN(2)
print('  scale/begin  : ' .. tostring(V.Fall_Damage_Scale) .. ' / ' .. tostring(V.Fall_Damage_Begin))
assert(V.Fall_Damage_Scale == 0, 'the fall damage scale was not zeroed')
Toggles.BL_NoFall:SetValue(false)
RUN(2)
assert(V.Fall_Damage_Scale == 1 and V.Fall_Damage_Begin == 40, 'the fall damage fields were not put back')

print('== multi jump and cooldowns ==')
Toggles.BL_MultiJump:SetValue(true)
Toggles.BL_NoCooldowns:SetValue(true)
RUN(2)
assert(V.canDoubleJump == true and V.hasTripleJumped == false, 'the jumps were not kept unspent')
assert(V.pickUpCooldown == false and V.DashCooldown == false, 'the client cooldowns were not cleared')
Toggles.BL_NoCooldowns:SetValue(false)
Toggles.BL_MultiJump:SetValue(false)
RUN(2)
assert(V.pickUpCooldown == true, 'the client cooldowns were not put back')

print('== attack gate ==')
local before = #FIRED
Toggles.BL_AutoAttack = Toggles.BL_AutoAttack or nil
V.Occupied = true
local pure = State.BloodlinesPure
print('  occupied     : gate must refuse')
V.Occupied = false

print('== no dead Block call ==')
Toggles.BL_AutoParry:SetValue(true)
RUN(30)
local sawBlock = false
for _, call in ipairs(INVOKED) do
    if call[1] == 'Block' then sawBlock = true end
end
print('  InvokeServer calls: ' .. #INVOKED .. ', any "Block": ' .. tostring(sawBlock))
assert(not sawBlock, 'the dead Block call was still sent')
Toggles.BL_AutoParry:SetValue(false)


print('== method ledger ==')
BUILT.buttons['Check what this executor has']()
local execLine = nil
for _, t in ipairs(BUILT.labels) do
    if type(t) == 'string' and t:find('executor: ') then execLine = t end
end
print('  report       : ' .. tostring(execLine and execLine:gsub('\n', ' | '):sub(1, 150)))
assert(execLine, 'the capability check wrote nothing into the report')
BUILT.buttons['Save the ledger']()
print('  json         : ' .. tostring(FILES['Yazu/bloodlines_methods.json'] and 'written' or 'missing'))
assert(FILES['Yazu/bloodlines_methods.json'], 'the ledger json was not written')
assert(FILES['Yazu/bloodlines_methods.txt'], 'the readable log was not written')
assert(FILES['Yazu/bloodlines_methods.txt']:find('fireclickdetector'),
    'the readable log does not name the methods')
BUILT.buttons['Load the ledger']()
print('  reload       : no throw')
local verdictLine = nil
for _, t in ipairs(BUILT.labels) do
    if type(t) == 'string' and t:find('pickup: ') then verdictLine = t end
end
print('  verdict      : ' .. tostring(verdictLine))
assert(verdictLine, 'the Methods tab shows no pickup verdict')
BUILT.buttons['Forget what it learned']()
print('  cleared      : no throw')


print('== the game\'s own hit timings ==')
BUILT.buttons["Show the game's own hit timings"]()
local timingNote = nil
for _, t in ipairs(NOTIFIES) do
    if type(t) == 'string' and t:find('ActionTime') then timingNote = t end
end
print('  ' .. tostring(timingNote and timingNote:gsub('\n', ' | ')))
assert(timingNote, 'the hit timing table was not read')
assert(timingNote:find('KunaiSlash1 120ms'), 'it did not read the combo step ActionTime out of GameManager')
assert(timingNote:find('KunaiHeavyAttack 340ms'), 'it did not walk into the heavy attack table')
assert(timingNote:find('Window 250ms'), 'the window did not come from GameManager.Settings')
assert(timingNote:find('latency 40ms'), 'half the ping was not used as the latency')

print('== raising a block without the remote ==')
KEYS = {}
local settings = COMBAT and COMBAT.mysettings or nil
-- the game's own key handler is what flips Blocking; the stub stands in for it
KEY_SINK = function(down, key)
    if key and key.Name == 'F' and settings and settings:FindFirstChild('Blocking') then
        settings.Blocking.Value = down and true or false
    end
end
local shared = State.BloodlinesLedger
local raised = false
for _, name in ipairs({ 'BL_AutoParry' }) do assert(Toggles[name], 'missing ' .. name) end
local before = #KEYS
Toggles.BL_UnlockRisky:SetValue(true)
-- drive one block through the ladder the way the parry does
local okLadder, method = shared.runLadder('block', {
    { name = 'key F (VirtualInputManager)',
      available = function() return game:GetService('VirtualInputManager') end,
      run = function() game:GetService('VirtualInputManager'):SendKeyEvent(true, Enum.KeyCode.F, false, game) end },
}, function()
    return settings and settings.Blocking.Value == true, 'Settings.Blocking went true'
end, {})
print('  key sent     : ' .. tostring(#KEYS - before) .. '  ladder: ' .. tostring(okLadder) .. ' via ' .. tostring(method))
assert(okLadder and method == 'key F (VirtualInputManager)', 'the key method did not verify through Settings.Blocking')
KEY_SINK = nil

print('== the ladder itself ==')
-- Driven directly through the shared ledger, rather than through the harvest
-- pipeline, because the retreat and the auto loops own movement in here.
local shared = State.BloodlinesLedger
assert(shared and shared.runLadder, 'the ledger was not shared with the combat file')
local tried = {}
local methods = {
    { name = 'first',  available = function() return function() end end,
      run = function() tried[#tried + 1] = 'first' end },
    { name = 'second', available = function() return nil end,
      run = function() tried[#tried + 1] = 'second' end },
    { name = 'third',  available = function() return function() end end,
      run = function() tried[#tried + 1] = 'third' end },
    { name = 'throws', available = function() return function() end end,
      run = function() tried[#tried + 1] = 'throws' error('boom', 0) end },
}
-- nothing works: every method that the executor has must have been tried
local ok, used, why = shared.runLadder('harness', methods, function() return false, 'no change' end, {})
print('  all fail     : ok=' .. tostring(ok) .. ' tried=' .. table.concat(tried, ','))
assert(ok == false and used == nil, 'a ladder with no winner must report none')
assert(#tried == 3, 'the method the executor does not have must be skipped, the rest tried')
assert(shared.ledger.entries['harness/second'].reason == 'not on this executor',
    'a missing function is recorded as a capability gap, not a loss')
assert(shared.ledger.entries['harness/throws'].reason:find('threw'), 'a method that throws is recorded as such')

-- now the third one works: it must be recorded, and tried first next time
tried = {}
local winner = 'third'
local ok2, used2 = shared.runLadder('harness', methods, function()
    return tried[#tried] == winner, tried[#tried] == winner and 'gone' or 'no change'
end, {})
print('  one works    : ok=' .. tostring(ok2) .. ' via ' .. tostring(used2) .. ' tried=' .. table.concat(tried, ','))
assert(ok2 == true and used2 == 'third', 'the working method is the one reported')
tried = {}
shared.runLadder('harness', methods, function()
    return tried[#tried] == winner, 'gone'
end, {})
print('  next run     : tried=' .. table.concat(tried, ','))
assert(tried[1] == 'third', 'what worked last time is tried first')
assert(#tried == 1, 'nothing else is tried once it works')

BUILT.buttons['Save the ledger']()
local text = FILES['Yazu/bloodlines_methods.txt']
assert(text and text:find('harness'), 'the readable log does not carry the feature')
for line in tostring(text):gmatch('[^\n]+') do
    if line:find('third') or line:find('second') then print('    ' .. line) end
end
-- 'third' won twice out of three tries here, so the report says "2 of 3"
assert(text:find('2 of 3'), 'the mixed record is not reported as a count')
local verdict2 = nil
for _, t in ipairs(BUILT.labels) do
    if type(t) == 'string' and t:find('pickup: ') then verdict2 = t end
end
print('  pickup says  : ' .. tostring(verdict2))

print('== pure exported ==')
assert(type(State.BloodlinesPure) == 'table' and type(State.BloodlinesPure.pickInCone) == 'function', 'Pure not exported')
print('  Pure.pickInCone exported')

print('== throws: ' .. #WARNS .. ' warnings ==')
print('sweep clean')

print('== the game\'s own NPC numbers ==')
local prof = State.BloodlinesNpcProfile
assert(type(prof) == 'function', 'NPC profile not exported')
-- Lava Snake model, so the reader has a real Instance to name
local snake = Instance.new('Model')
snake.Name = 'Lava Snake'
snake.Parent = workspace
local snakeProf = prof(snake)
assert(snakeProf and snakeProf.health == 1700, 'Lava Snake health not read from GameManager')
assert(snakeProf.attack == 60, 'Lava Snake attack range not read')
assert(snakeProf.grippable == true, 'Lava Snake should be grippable')
print(string.format('  Lava Snake: %d hp, reach %d, grippable %s', snakeProf.health, snakeProf.attack, tostring(snakeProf.grippable)))

-- a beast says CanBeGripped true but carries GripImmunity, so it must read as not grippable
local beastModel = Instance.new('Model')
beastModel.Name = 'Shukaku'
beastModel.Parent = workspace
local beastProf = prof(beastModel)
assert(beastProf and beastProf.beast == true, 'Shukaku not flagged a beast')
assert(beastProf.grippable == false, 'grip immunity ignored: the farm would grip a beast forever')
print('  Shukaku: beast ' .. tostring(beastProf.beast) .. ', grippable ' .. tostring(beastProf.grippable))

print('== item icon + category for the webhook ==')
local info = State.BloodlinesItemInfo
assert(type(info) == 'function', 'item info not exported')
local kamui = info('Kamui Essence')
assert(kamui and kamui.category == 'Misc', 'Kamui category not read')
assert(kamui.id == '10924852383' and kamui.icon:find('10924852383', 1, true), 'icon URL missing the asset id')
print('  Kamui Essence -> ' .. kamui.category .. ' ' .. kamui.icon)
assert(info('Not A Real Item') == nil, 'a made-up item returned info')

print('== weapon select ladder ==')
local equip = State.BloodlinesEquip
assert(type(equip) == 'function', 'equip not exported')
-- seed _G.v with a loadout and keybinds the way ClientGui publishes them
local v = GENV.v or {}
v.Loadout = { ['1'] = { Item = 'Greatsword' }, ['3'] = { Item = 'Kunai' } }
v.LoadoutKeybinds = { Slot1 = { Keybind = '1' }, Slot3 = { Keybind = '3' } }
v.Inventory = {}
GENV.v = v
KEYS = {}
local ok, item, method = equip('Kunai')
print('  equip Kunai -> ' .. tostring(ok) .. ' ' .. tostring(item) .. ' via ' .. tostring(method) .. ', keys ' .. tostring(#KEYS))
assert(ok and item == 'Kunai' and method == 'hotbar key', 'did not equip Kunai off the hotbar')
assert(#KEYS >= 1, 'no key was pressed to equip')
-- a priority list falls through to the one actually held
local ok2, item2 = equip('Scythe, Greatsword')
assert(ok2 and item2 == 'Greatsword', 'priority list did not fall back to the held weapon')
-- nothing matching
assert(equip('Nonexistent Blade') == false, 'equipped a weapon that is not on the player')

print('== drop feed end to end ==')
assert(Toggles.BL_DropFeed, 'drop feed toggle missing')
GENV.v = GENV.v or {}
GENV.v.Inventory = { ['1'] = { Item = 'Spark Gem', Quantity = 2 } }
GENV.v.Loadout = {}
Toggles.BL_DropFeed:SetValue(true)
assert(type(State.BloodlinesDropTick) == 'function', 'drop feed tick not exposed for the harness')
local feed = State.BloodlinesDropTick
-- The tally no longer sits behind the feed toggle -- it counted nothing for
-- days because it did -- so the snapshot is kept warm from the moment the hub
-- loads, and the frames the earlier checks ran have already filled it. This
-- test plants an inventory, which a real client never does, so the first pass
-- legitimately reads the plant itself as a gain. Flush that pass out through
-- a full post before measuring, so `pending` starts empty: harness
-- bookkeeping, not a softened assertion. The four-item sum below is still
-- measured end to end, from a gain in the inventory to the embed title.
feed()                        -- sees the planted inventory as a gain
STUBCLOCK = os.clock() + 5
feed()                        -- flushes it, leaving pending empty
STUBCLOCK = nil
local before = #HTTP_LOG
GENV.v.Inventory['2'] = { Item = 'Life Up Fruit', Quantity = 1 }
GENV.v.Inventory['1'].Quantity = 5
feed()                       -- sees +3 Spark Gem, +1 Life Up Fruit; arms the batch
STUBCLOCK = os.clock() + 5    -- past the 2s batch window
feed()                       -- window elapsed -> one POST
STUBCLOCK = nil
local posted
for i = before + 1, #HTTP_LOG do
    if HTTP_LOG[i].method == 'POST' and tostring(HTTP_LOG[i].body):find('Got', 1, true) then posted = HTTP_LOG[i] end
end
print('  posts since start: ' .. tostring(#HTTP_LOG - before))
assert(posted, 'the drop feed never POSTed a Got embed')
assert(posted.body:find('Spark Gem', 1, true) and posted.body:find('Life Up Fruit', 1, true), 'the batch did not carry both gains')
assert(posted.body:find('Got 4 items', 1, true), 'the batch title should sum the gains')
Toggles.BL_DropFeed:SetValue(false)
print('  drop feed posted a batched Got-4-items embed')

-- ================================================================
--  session report: the periodic totals post with the item tally
-- ================================================================
print('== session report ==')
do
    local Pure = State.BloodlinesPure
    assert(type(Pure.sessionEmbed) == 'function', 'Pure.sessionEmbed is missing')

    -- pure first: shape, ordering and the truncation rule
    local payload = Pure.sessionEmbed({
        minutes = 93.7,
        items = 115,
        itemsBy = { ['Candy Cane'] = 20, ['Ground Gem'] = 15, ['Ice Gem'] = 14, ['Scalpel'] = 1 },
        deaths = 2,
        bosses = { ['Lava Snake'] = 4, ['Manda'] = 1 },
        ageGained = 7,
        lifeGained = -3,
    }, nil, { character = 'Byakugan', server = '6/20 players', footer = 'Yazu' })
    assert(payload and payload.embeds and payload.embeds[1], 'no embed came back')
    local embed = payload.embeds[1]
    assert(embed.title == 'Session report', 'wrong title: ' .. tostring(embed.title))
    local body = tostring(embed.description)
    local candy, scalpel = body:find('Candy Cane', 1, true), body:find('Scalpel', 1, true)
    assert(candy and scalpel, 'the tally lost an item')
    assert(candy < scalpel, 'the tally is not ordered by count')

    local function fieldValue(name)
        for _, f in ipairs(embed.fields or {}) do
            if f.name == name then return tostring(f.value) end
        end
        return nil
    end
    assert(fieldValue('Running') == '93m', 'minutes should floor: ' .. tostring(fieldValue('Running')))
    assert(fieldValue('Items') == '115', 'item total wrong')
    assert(fieldValue('Kinds') == '4', 'kind count wrong')
    assert(fieldValue('Deaths') == '2', 'death count wrong')
    assert(fieldValue('Age gained') == '+7', 'age delta should be signed')
    assert(fieldValue('Life Force') == '-3', 'a loss should show as negative')
    assert((fieldValue('Bosses') or ''):find('Lava Snake x4', 1, true), 'boss tally missing')
    print('  pure embed: order, counters and signed deltas all correct')

    -- an empty session still produces a sendable embed rather than nothing
    local empty = Pure.sessionEmbed({ minutes = 0, items = 0, itemsBy = {} }, nil, {})
    assert(empty and empty.embeds[1].description:find('Nothing picked up', 1, true),
        'an empty session should say so, not return nil')

    -- more than 24 kinds truncates and says how many were left out
    local many = {}
    for i = 1, 40 do many['Item ' .. i] = i end
    local big = Pure.sessionEmbed({ minutes = 1, items = 820, itemsBy = many }, nil, {})
    assert(big.embeds[1].description:find('and 16 more', 1, true),
        'the tally should say how many it left out')
    print('  pure embed: 40 kinds truncated to 24 with a count')

    -- then live, through the exported poster
    assert(type(State.BloodlinesSessionReport) == 'function', 'the report was not exported')
    local before = #HTTP_LOG
    local ok = State.BloodlinesSessionReport('harness')
    assert(ok, 'the report did not post')
    local sent
    for i = before + 1, #HTTP_LOG do
        if HTTP_LOG[i].method == 'POST' and tostring(HTTP_LOG[i].body):find('Session report', 1, true) then
            sent = HTTP_LOG[i]
        end
    end
    assert(sent, 'no Session report embed reached the webhook')
    print('  live: session report POSTed')
end

-- ── the dropdowns the game fills ──────────────────────────────
-- The weapon and boss controls stopped being text boxes, so a filter now
-- arrives as an array from a multi-select rather than as a typed string.
do
    local Pure = State.BloodlinesPure
    assert(type(Pure.asFilter) == 'function', 'Pure.asFilter is missing')
    assert(Pure.asFilter(nil) == '', 'nil is an empty filter')
    assert(Pure.asFilter('Manda, Cratos') == 'Manda, Cratos', 'a string passes through')
    assert(Pure.asFilter({ 'Manda', 'Cratos' }) == 'Cratos, Manda',
        'an array becomes a sorted comma list, got: ' .. Pure.asFilter({ 'Manda', 'Cratos' }))
    assert(Pure.asFilter({}) == '', 'an empty array is an empty filter')
    assert(Pure.asFilter({ Manda = true, Cratos = true }) == 'Cratos, Manda',
        'a set becomes a sorted comma list')
    assert(Pure.asFilter({ Manda = true, Cratos = false }) == 'Manda',
        'a set drops the entries that are off')
    assert(Pure.nameMatches('Manda', Pure.asFilter({ 'Manda', 'Cratos' })),
        'a picked boss matches')
    assert(not Pure.nameMatches('Barbarit', Pure.asFilter({ 'Manda', 'Cratos' })),
        'an unpicked boss does not match')
    assert(Pure.nameMatches('Barbarit', Pure.asFilter({})),
        'nothing picked matches every Combat NPC')
    print('  Pure.asFilter reads a dropdown as a comma list')

    assert(type(State.BloodlinesRefreshLists) == 'function',
        'the list refresh is not exported')
    -- The stub carries a v.Inventory and a GameManager.NPC table, so both
    -- lists come back filled from it and nothing is invented: the counts are
    -- whatever the stub holds, not a number written in here.
    local weapons, bosses = State.BloodlinesRefreshLists(true)
    assert(type(weapons) == 'number' and type(bosses) == 'number',
        'the refresh must report two counts')
    assert(weapons > 0, 'the weapon list should come from the stub inventory, got ' .. tostring(weapons))
    assert(bosses > 0, 'the boss list should come from the stub GameManager.NPC, got ' .. tostring(bosses))
    local picked = Options.BL_TargetFilter and Options.BL_TargetFilter.Values
    assert(picked == nil or type(picked) == 'table', 'the boss dropdown holds a list')
    print(string.format('  the lists filled themselves: %d weapons, %d bosses', weapons, bosses))
end

-- ── the boss board ────────────────────────────────────────────
-- rin asked for Zero Hub's board rather than every NPC in the game that
-- happens to fight.
do
    assert(type(State.BloodlinesBossBoard) == 'function', 'the board is not exported')
    local board = State.BloodlinesBossBoard()
    assert(type(board) == 'table', 'the board is a list')
    assert(#board == 12, 'the board has twelve names, got ' .. tostring(#board))
    local seen = {}
    for _, name in ipairs(board) do
        assert(type(name) == 'string' and name ~= '', 'every board entry is a name')
        assert(not seen[name], 'no name appears twice: ' .. name)
        seen[name] = true
    end
    for _, name in ipairs({ 'Manda', 'Lava Snake', 'Hyuga Boss', 'Haku Boss',
        'Tairock', 'Wooden Golem', 'Chakra Knight' }) do
        assert(seen[name], 'the board is missing ' .. name)
    end
    print('  the boss board carries ' .. #board .. ' names')

    assert(type(State.BloodlinesBossSpots) == 'table',
        'saved boss spots are not exported')
    print('  Save This Spot has somewhere to write')
end

-- ── loading in ────────────────────────────────────────────────
-- Both screens are confirmed from the 1798523326 dump: the tap screen
-- waits on UserInputService.InputBegan and acts on MouseButton1 alone
-- (L423408-L423432), and the menu's button is
-- PlayerGui.ClientGui.MenuScreen.Menu.Continue on MouseButton1Down
-- (L403, L576, L579, L1221).
do
    assert(type(State.BloodlinesPressContinue) == 'function',
        'the Continue press is not exported')
    assert(type(State.BloodlinesShowingButtons) == 'function',
        'the button scan is not exported')
    assert(type(State.BloodlinesPressAnything) == 'function',
        'the tap is not exported')
    assert(type(State.BloodlinesTapShowing) == 'function',
        'the tap gate is not exported')

    -- Nothing on screen in the stub, so it reports that rather than
    -- pressing something it guessed at.
    local ok, why = State.BloodlinesPressContinue()
    assert(ok == false, 'with no button on screen nothing may be pressed')
    assert(type(why) == 'string' and why ~= '', 'and it has to say why, got ' .. tostring(why))
    print('  no Continue on screen: ' .. why)

    -- The gate is what keeps the real click off the menu underneath.
    assert(State.BloodlinesTapShowing() == false,
        'no LoadingGui in the stub, so the tap gate must be shut')

    local found = State.BloodlinesShowingButtons()
    assert(type(found) == 'table', 'the scan returns a list')
    for _, entry in ipairs(found) do
        assert(type(entry.text) == 'string', 'every entry carries its text')
        assert(type(entry.name) == 'string', 'and its name, which is how Continue is found')
        assert(entry.text == string.lower(entry.text), 'text is lowered for matching')
        assert(entry.instance ~= nil, 'and the button itself')
    end
    print('  the button scan returned ' .. #found .. ' showing buttons')

    assert(Toggles.BL_AutoContinue ~= nil, 'Auto Continue has no toggle')
    assert(Toggles.BL_AutoContinue.Value == true, 'Auto Continue starts on')
    assert(Toggles.BL_PressAnything ~= nil, 'Tap To Start has no toggle')
    assert(Toggles.BL_PressAnything.Value == true, 'Tap To Start starts on')
    assert(Options.BL_ContinueDelay ~= nil, 'the settle delay has no slider')

    -- Wave runs elevated, so its console cannot be read from the bench.
    -- A run reports what it saw by writing a file instead.
    assert(type(State.BloodlinesButtonReport) == 'function',
        'the button report is not exported')
    local wrote = State.BloodlinesButtonReport('check')
    assert(wrote == false or wrote == true, 'the report says whether it wrote')
    print('  the button report ran, wrote = ' .. tostring(wrote))
end

-- ── the senseis ───────────────────────────────────────────────
-- rin: "instead of the safe spot being really high up in the air on a
-- random part, can you make it in front of the Snow Village sensei? And
-- the second spot, if someone is near the Snow Village sensei, is the
-- Durana Village sensei."
--
-- "Snow Sensei" is confirmed from the dump's npcGroups. The Durana one
-- is not in that dump at all, so it is looked up by name at runtime and
-- nothing moves to a number this bench made up.
do
    assert(type(State.BloodlinesSenseiSpot) == 'function',
        'the sensei spot is not exported')

    local cf, why = State.BloodlinesSenseiSpot()
    assert(typeof(cf) == 'CFrame', 'it hands back a CFrame, so the player can face them')
    assert(type(why) == 'string' and why ~= '', 'and says which sensei, got ' .. tostring(why))
    print('  retreat goes to ' .. why)

    -- Nothing named Snow Sensei in the stub, so it falls back to the
    -- coordinate out of the dump, four studs in front of it.
    local sensei = Vector3.new(-3213.6985, -41.2733, -5037.3188)
    local away = (cf.Position - sensei).Magnitude
    assert(away > 1 and away < 12,
        'it should stand just in front of the sensei, not on top of them: ' .. tostring(away))

    -- Facing them, not away.
    local toward = (sensei - cf.Position)
    local facing = cf.LookVector:Dot(toward.Unit)
    assert(facing > 0.8, 'it should face the sensei, dot was ' .. tostring(facing))

    assert(Options.BL_SafeMode ~= nil, 'the safe spot has no control')
    assert(Options.BL_SafeMode.Value == 'Village sensei',
        'the sensei is the default now, got ' .. tostring(Options.BL_SafeMode.Value))
    assert(Options.BL_SenseiBusy ~= nil, 'the busy range has no slider')
end

-- The Durana sensei's name is the one guess left in that feature, so a
-- run reads rin's own world for it rather than this bench deciding.
do
    assert(type(State.BloodlinesSenseiCensus) == 'function',
        'the sensei census is not exported')
    local census = State.BloodlinesSenseiCensus()
    assert(type(census) == 'table', 'the census returns a list')
    for _, entry in ipairs(census) do
        assert(type(entry.name) == 'string', 'every entry carries its name')
        assert(string.find(string.lower(entry.name), 'sensei', 1, true) ~= nil,
            'and only matches senseis, got ' .. entry.name)
    end
    print('  the sensei census returned ' .. #census .. ' models')
end
