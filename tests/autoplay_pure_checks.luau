-- ================================================================
--  tests/autoplay_pure_checks.luau
--  Lobby autoplay: slot resolution, the Play precondition, and the
--  retry schedule. The whole point of these is that the thing which
--  must never happen -- a slot swap or a press on an empty slot --
--  is decided here, in a function that can be checked without a game.
-- ================================================================

local pass, fail = 0, 0
local function check(name, ok, detail)
    if ok then pass = pass + 1 print('  ok   ' .. name)
    else fail = fail + 1 print('  FAIL ' .. name .. (detail and ('  -- ' .. tostring(detail)) or '')) end
end

local Pure = AUTOPLAY_PURE
check('pure table loaded', type(Pure) == 'table')

print('autoplay: slot numbers')
check('Slot1 is 1', Pure.slotNumber('Slot1') == 1)
check('Slot20 is 20', Pure.slotNumber('Slot20') == 20)
check('SelectedSlot is not a slot', Pure.slotNumber('SelectedSlot') == nil)
check('Slot is not a slot', Pure.slotNumber('Slot') == nil)
check('slot1 lowercase is refused', Pure.slotNumber('slot1') == nil)
check('Slot1x is refused', Pure.slotNumber('Slot1x') == nil)
check('a number is refused', Pure.slotNumber(3) == nil)
check('nil is refused', Pure.slotNumber(nil) == nil)

print('autoplay: resolving which slot to play')
local data = {
    SelectedSlot = 'Slot3',
    Slot1 = { Name = 'Old', Bloodline = 'Uchiha' },
    Slot3 = { Name = 'Ahmed', Title = 'of the Leaf', Bloodline = 'Hinata Byakugan',
              Village = 'Rogue', Rank = 'S Rated', Age = 41, LifeForce = 88 },
}

local slot, mustSelect = Pure.resolveSlot(data, 'Current')
check('Current takes the server slot', slot == 'Slot3', slot)
check('Current never fires SelectSlot', mustSelect == false)

slot, mustSelect = Pure.resolveSlot(data, nil)
check('nil behaves like Current', slot == 'Slot3' and mustSelect == false, slot)

slot, mustSelect = Pure.resolveSlot(data, '')
check('empty behaves like Current', slot == 'Slot3' and mustSelect == false, slot)

slot, mustSelect = Pure.resolveSlot(data, 'Slot3')
check('asking for the slot you are on fires nothing', slot == 'Slot3' and mustSelect == false)

slot, mustSelect = Pure.resolveSlot(data, 'Slot1')
check('asking for another slot resolves to it', slot == 'Slot1', slot)
check('asking for another slot does fire SelectSlot', mustSelect == true)

slot, mustSelect = Pure.resolveSlot(data, 'nonsense')
check('a bad name falls back to current', slot == 'Slot3' and mustSelect == false, slot)

slot, mustSelect = Pure.resolveSlot({}, 'Current')
check('no SelectedSlot means Slot1', slot == 'Slot1' and mustSelect == false, slot)

slot, mustSelect = Pure.resolveSlot(nil, 'Current')
check('no data at all still answers Slot1', slot == 'Slot1' and mustSelect == false, slot)

print('autoplay: the Play precondition')
local ok, why = Pure.slotReady(data, 'Slot3')
check('a populated slot is ready', ok == true, why)

ok, why = Pure.slotReady(data, 'Slot2')
check('an empty slot is refused', ok == false)
check('and it says which slot', type(why) == 'string' and string.find(why, 'Slot2', 1, true) ~= nil, why)

ok, why = Pure.slotReady(nil, 'Slot3')
check('no data is refused', ok == false, why)

ok, why = Pure.slotReady(data, nil)
check('no slot is refused', ok == false, why)

ok = Pure.slotReady({ SelectedSlot = 'Slot4', Slot4 = 'not a table' }, 'Slot4')
check('a non-table slot entry is refused', ok == false)

print('autoplay: the description line')
local text = Pure.describeSlot('Slot3', data.Slot3)
check('names the slot', string.find(text, 'Slot3', 1, true) ~= nil, text)
check('names the character', string.find(text, 'Ahmed', 1, true) ~= nil, text)
check('joins an "of the" title with a space',
    string.find(text, 'Ahmed of the Leaf', 1, true) ~= nil, text)
check('carries the bloodline', string.find(text, 'Hinata Byakugan', 1, true) ~= nil, text)
check('carries village and rank', string.find(text, 'Rogue S Rated', 1, true) ~= nil, text)
check('carries the age', string.find(text, 'age 41', 1, true) ~= nil, text)

local comma = Pure.describeSlot('Slot1', { Name = 'Delta', Title = 'the Quiet' })
check('any other title joins with a comma',
    string.find(comma, 'Delta, the Quiet', 1, true) ~= nil, comma)

local bare = Pure.describeSlot('Slot7', { })
check('a bare slot still describes', string.find(bare, 'Slot7', 1, true) ~= nil, bare)
check('a bare slot falls back to Neutral None',
    string.find(bare, 'Neutral None', 1, true) ~= nil, bare)

check('an empty slot says so',
    string.find(Pure.describeSlot('Slot9', nil), 'empty', 1, true) ~= nil)

print('autoplay: the retry schedule')
local function st(over)
    local base = { joinedAt = 0, tries = 0, lastTry = 0, accepted = false,
                   maxTries = 3, delay = 5, retry = 10 }
    for key, value in pairs(over or {}) do base[key] = value end
    return base
end

check('off when the toggle is off', Pure.playDecision(st(), false, 100) == 'off')
check('waits out the join delay', Pure.playDecision(st(), true, 3) == 'wait')
check('plays once the delay has passed', Pure.playDecision(st(), true, 5) == 'play')
check('plays well after the delay', Pure.playDecision(st(), true, 30) == 'play')
check('waits inside the retry gap',
    Pure.playDecision(st({ tries = 1, lastTry = 20 }), true, 25) == 'wait')
check('retries once the gap has passed',
    Pure.playDecision(st({ tries = 1, lastTry = 20 }), true, 30) == 'play')
check('gives up at the cap',
    Pure.playDecision(st({ tries = 3, lastTry = 0 }), true, 999) == 'giveup')
check('an accepted Play stops the loop',
    Pure.playDecision(st({ accepted = true, tries = 1 }), true, 999) == 'done')
check('accepted beats the try cap',
    Pure.playDecision(st({ accepted = true, tries = 99 }), true, 999) == 'done')
check('off beats everything',
    Pure.playDecision(st({ accepted = true }), false, 999) == 'off')
check('a zero delay plays immediately',
    Pure.playDecision(st({ delay = 0 }), true, 0) == 'play')

print('autoplay: the slot dropdown')
local choices = Pure.slotChoices({ 'Slot1', 'Slot2', 'Slot3' }, data)
check('Current is always first', choices[1] == 'Current', choices[1])
check('lists every slot the game names', #choices == 4, #choices)
check('in order', choices[2] == 'Slot1' and choices[4] == 'Slot3')

local extra = Pure.slotChoices({ 'Slot1' }, { Slot1 = {}, Slot5 = {}, Slot2 = {},
                                              SelectedSlot = 'Slot1', Tokens = 4 })
check('a saved slot the list missed is added', #extra == 4, #extra)
check('and sorted by number', extra[3] == 'Slot2' and extra[4] == 'Slot5',
    table.concat(extra, ','))
check('a non-slot key is not offered',
    string.find(table.concat(extra, ','), 'Tokens', 1, true) == nil)
check('no duplicates when both sources agree',
    #Pure.slotChoices({ 'Slot1', 'Slot1' }, { Slot1 = {} }) == 2)
check('no sources still offers Current',
    #Pure.slotChoices(nil, nil) == 1)

print('')
print(string.format('autoplay: %d passed, %d failed', pass, fail))
if fail > 0 then error('autoplay checks failed') end
