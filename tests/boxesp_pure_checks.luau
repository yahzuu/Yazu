-- ================================================================
--  tests/boxesp_pure_checks.luau
--  The player box ESP: true values, rail fills, box geometry and
--  which players get drawn at all.
-- ================================================================

local pass, fail = 0, 0
local function check(name, ok, detail)
    if ok then pass = pass + 1 print('  ok   ' .. name)
    else fail = fail + 1 print('  FAIL ' .. name .. (detail and ('  -- ' .. tostring(detail)) or '')) end
end

local Pure = BOXESP_PURE
check('pure table loaded', type(Pure) == 'table')

print('box esp: true values, not percentages')
check('current over maximum', Pure.valueText(847, 1200) == '847 / 1200', Pure.valueText(847, 1200))
check('rounded to whole numbers', Pure.valueText(846.6, 1200.4) == '847 / 1200', Pure.valueText(846.6, 1200.4))
check('no maximum prints the value alone', Pure.valueText(34, nil) == '34', Pure.valueText(34, nil))
check('a zero maximum prints the value alone', Pure.valueText(34, 0) == '34')
check('zero is printed, not hidden', Pure.valueText(0, 100) == '0 / 100')
check('negative health reads as zero', Pure.valueText(-5, 100) == '0 / 100')
check('no current value draws nothing', Pure.valueText(nil, 100) == nil)
check('nan draws nothing', Pure.valueText(0 / 0, 100) == nil)

print('box esp: rail fill')
check('half full', Pure.fillOf(50, 100) == 0.5)
check('full', Pure.fillOf(100, 100) == 1)
check('empty', Pure.fillOf(0, 100) == 0)
check('negative is empty', Pure.fillOf(-10, 100) == 0)
check('over the maximum is clamped', Pure.fillOf(150, 100) == 1)
check('no maximum reads as full, not empty', Pure.fillOf(34, nil) == 1)
check('a zero maximum reads as full', Pure.fillOf(34, 0) == 1)
check('no current value is empty', Pure.fillOf(nil, 100) == 0)

print('box esp: box geometry')
local left, top, width, height = Pure.boxFrom(500, 100, 300, 0.52)
check('height spans the two points', height == 200, height)
check('width follows the ratio', width == 104, width)
check('centred on the head', left == 448, left)
check('top is the top', top == 100)

local _, _, w2, h2 = Pure.boxFrom(500, 299, 300, 0.52)
check('a distant player still gets a box', h2 == 6 and w2 >= 4, h2 .. 'x' .. w2)

local _, _, w3 = Pure.boxFrom(500, 0, 200, 0.02)
check('a silly ratio still gives a drawable width', w3 == 4, w3)

print('box esp: health colour')
local r, g, b = Pure.healthColour(1)
check('full health is green', r == 63 and g == 224 and b == 125, r .. ',' .. g .. ',' .. b)
r, g, b = Pure.healthColour(0.5)
check('half is amber', r == 255 and g == 180 and b == 77, r .. ',' .. g .. ',' .. b)
r, g = Pure.healthColour(0)
check('empty is red', r == 255 and g == 0, r .. ',' .. g)
r = Pure.healthColour(2)
check('over one is clamped', r == 63)
r = Pure.healthColour('x')
check('nonsense is grey', r == 160)

print('box esp: the side lines')
check('village and rank join', Pure.villageText({ village = 'Rogue', rank = 'S Rated' }) == 'Rogue - S Rated')
check('village alone', Pure.villageText({ village = 'Rogue' }) == 'Rogue')
check('rank alone', Pure.villageText({ rank = 'S Rated' }) == 'S Rated')
check('neither draws nothing', Pure.villageText({}) == nil)
check('no entry draws nothing', Pure.villageText(nil) == nil)

print('box esp: the bottom line')
check('distance then held', Pure.bottomText(796, 'Silver Zabunagi') == '796m  -  Silver Zabunagi',
    Pure.bottomText(796, 'Silver Zabunagi'))
check('distance alone', Pure.bottomText(320, nil) == '320m')
check('held alone', Pure.bottomText(nil, 'Kunai') == 'Kunai')
check('empty hands are not a blank entry', Pure.bottomText(12, '') == '12m')
check('neither draws nothing', Pure.bottomText(nil, nil) == nil)
check('distance is rounded', Pure.bottomText(796.6, nil) == '797m')

print('box esp: bloodline from the character attributes')
local LIST = { 'Haruno', 'Uzumaki', 'Hyuga', 'Otsutsuki' }
local IGNORE = { 'isRaining', 'Jumped' }
check('finds the one that is true',
    Pure.bloodlineOf({ Hyuga = true, Jumped = true }, LIST, IGNORE) == 'Hyuga')
check('a flag that is not a bloodline is not returned',
    Pure.bloodlineOf({ isRaining = true, Jumped = true }, LIST, IGNORE) == nil)
check('false does not count', Pure.bloodlineOf({ Hyuga = false }, LIST, IGNORE) == nil)
check('a truthy non-true does not count', Pure.bloodlineOf({ Hyuga = 1 }, LIST, IGNORE) == nil)
check('no attributes is nil', Pure.bloodlineOf(nil, LIST, IGNORE) == nil)
check('no list is nil', Pure.bloodlineOf({ Hyuga = true }, nil, IGNORE) == nil)
check('list order decides when two are set',
    Pure.bloodlineOf({ Uzumaki = true, Hyuga = true }, LIST, IGNORE) == 'Uzumaki')

print('box esp: who gets drawn')
local people = {
    { player = 'a', d = 400 }, { player = 'b', d = 50 },
    { player = 'c', d = 3000 }, { player = 'd', d = 120 },
}
local drawn = Pure.pickDrawn(people, 2000, 12)
check('out of range is dropped', #drawn == 3, #drawn)
check('nearest first', drawn[1].player == 'b' and drawn[3].player == 'a',
    drawn[1].player .. drawn[3].player)
check('the cap is honoured', #Pure.pickDrawn(people, 2000, 2) == 2)
check('the cap keeps the nearest', Pure.pickDrawn(people, 2000, 1)[1].player == 'b')
check('nobody in range is an empty list', #Pure.pickDrawn(people, 10, 12) == 0)
check('an empty list stays empty', #Pure.pickDrawn({}, 2000, 12) == 0)
check('an entry with no distance is dropped',
    #Pure.pickDrawn({ { player = 'x' } }, 2000, 12) == 0)

print('box: a player standing in the camera')
do
    local left, top, width, height = Pure.boxFrom(500, 100, 99999, 0.52)
    check('a runaway box is capped in height', height == 1600, height)
    check('and in width', width <= 900, width)
    check('and stays centred on the head', left == 500 - width / 2, left)

    local l2, t2, w2, h2 = Pure.boxFrom(500, 100, 0 / 0, 0.52)
    check('a nan foot point does not make a nan box', h2 == h2 and w2 == w2, h2)
    check('it falls back to the floor height', h2 == 6, h2)

    local _, _, w3 = Pure.boxFrom(500, 100, 101, 0 / 0)
    check('a nan ratio does not make a nan width', w3 == w3 and w3 >= 4, w3)
end

print('')
print('esp: the Zero Hub readout')

check('a full bar reads 100%', Pure.percentText(100, 100) == '100%', Pure.percentText(100, 100))
check('half reads 50%', Pure.percentText(50, 100) == '50%')
check('it rounds rather than truncates', Pure.percentText(2, 3) == '67%', Pure.percentText(2, 3))
check('empty reads 0%', Pure.percentText(0, 100) == '0%')
check('negative health is floored at 0%', Pure.percentText(-20, 100) == '0%')
check('overheal is capped at 100%', Pure.percentText(300, 100) == '100%')
check('no space before the sign', Pure.percentText(100, 100):find(' ') == nil)
check('no maximum means no percentage', Pure.percentText(50, nil) == nil)
check('a zero maximum means no percentage', Pure.percentText(50, 0) == nil)
check('a negative maximum means no percentage', Pure.percentText(50, -5) == nil)
check('nan current is refused', Pure.percentText(0 / 0, 100) == nil)
check('nan maximum is refused', Pure.percentText(50, 0 / 0) == nil)
check('a string is refused', Pure.percentText('50', 100) == nil)

check('percent style gives a percentage', Pure.railText('Percent', 50, 100) == '50%')
check('exact style gives the values', Pure.railText('Exact', 50, 100) == '50 / 100')
check('percent style falls back when there is no maximum',
    Pure.railText('Percent', 50, nil) == '50', Pure.railText('Percent', 50, nil))
check('an unknown style is treated as exact', Pure.railText('Wat', 50, 100) == '50 / 100')
check('nil style is treated as exact', Pure.railText(nil, 50, 100) == '50 / 100')

print('')
print(string.format('box esp: %d passed, %d failed', pass, fail))
if fail > 0 then error('box esp checks failed') end
