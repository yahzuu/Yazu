-- ================================================================
--  tests/dodge_pure_checks.luau
--  The dodge geometry and the reaction gate, checked without a game.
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

local function near(a, b, tol)
    return type(a) == 'number' and math.abs(a - b) <= (tol or 0.01)
end

local Pure = DODGE_PURE
check('pure table loaded', type(Pure) == 'table')

print('dodge: lift')
local x, y, z = Pure.liftPoint(100, 50, -200, 120)
check('x unchanged', near(x, 100))
check('y raised', near(y, 170), y)
check('z unchanged', near(z, -200))
check('a nan position gives nothing', Pure.liftPoint(0 / 0, 0, 0, 10) == nil)

print('dodge: leash')
-- The Ringed Samurai: MaxDistanceFromSpawn 450, so 450 + 80 margin from the boss.
x, y, z = Pure.leashPoint(0, 0, 0, 100, 0, 450, 80, 120)
check('pushed to leash plus margin on x', near(x, 530), x)
check('height applied', near(y, 120), y)
check('stayed on the axis', near(z, 0), z)

local d = math.sqrt(x * x + z * z)
check('ends up outside the leash', d > 450, d)

-- The Wooden Golem cannot be escaped: 1000000 studs is not a real leash.
check('an unescapable leash returns nothing',
    Pure.leashPoint(0, 0, 0, 10, 0, 1000000, 80, 120) == nil)
check('a zero leash returns nothing', Pure.leashPoint(0, 0, 0, 10, 0, 0, 80, 120) == nil)

-- Standing exactly on the boss still has to produce a direction.
x = Pure.leashPoint(0, 0, 0, 0, 0, 450, 80, 0)
check('standing on the boss still picks a direction', near(x, 530), x)

print('dodge: quadrants')
x, y, z = Pure.quadrantPoint(0, 10, 0, 100, 1, 12)
check('quadrant 1 is +x +z', x > 0 and z > 0, string.format('%s,%s', tostring(x), tostring(z)))
check('height added', near(y, 22), y)
check('radius respected', near(math.sqrt(x * x + z * z), 100, 0.5), math.sqrt(x * x + z * z))

x, _, z = Pure.quadrantPoint(0, 0, 0, 100, 3, 0)
check('quadrant 3 is -x -z', x < 0 and z < 0, string.format('%s,%s', tostring(x), tostring(z)))
x, _, z = Pure.quadrantPoint(0, 0, 0, 100, 5, 0)
check('quadrant 5 wraps to 1', x > 0 and z > 0)

check('boss in +x +z sends you to the opposite pair',
    Pure.oppositeQuadrant(0, 0, 50, 50) == 3, Pure.oppositeQuadrant(0, 0, 50, 50))
check('boss in -x -z sends you back across',
    Pure.oppositeQuadrant(0, 0, -50, -50) == 1, Pure.oppositeQuadrant(0, 0, -50, -50))
check('every opposite is a valid quadrant', (function()
    for _, pair in ipairs({ { 50, 50 }, { 50, -50 }, { -50, -50 }, { -50, 50 } }) do
        local q = Pure.oppositeQuadrant(0, 0, pair[1], pair[2])
        if type(q) ~= 'number' or q < 1 or q > 4 then return false end
    end
    return true
end)())

print('dodge: sidestep')
x, y, z = Pure.sidestepPoint(0, 0, 100, 20, 0, 30)
check('height is kept', near(y, 20), y)
check('moved perpendicular, not away', near(x, 100), x)
check('stepped sideways by the amount', near(math.abs(z), 30), z)
check('a nan position gives nothing', Pure.sidestepPoint(0, 0, 0 / 0, 0, 0, 30) == nil)

print('dodge: the reaction gate')
local entry = { kind = 'lift', hold = 2 }
check('disabled does nothing', Pure.reactionVerdict(entry, false, nil, 100, 1) == 'off')
check('an unmapped id does nothing', Pure.reactionVerdict(nil, true, nil, 100, 1) == 'unmapped')
check('an entry with no kind does nothing',
    Pure.reactionVerdict({ move = 'x' }, true, nil, 100, 1) == 'unmapped')
check('an entry switched off does nothing',
    Pure.reactionVerdict({ kind = 'lift', off = true }, true, nil, 100, 1) == 'off')
check('mapped and enabled fires', Pure.reactionVerdict(entry, true, nil, 100, 1) == 'fire')
check('inside the cooldown it holds', Pure.reactionVerdict(entry, true, 99.5, 100, 1) == 'cooldown')
check('past the cooldown it fires again', Pure.reactionVerdict(entry, true, 98, 100, 1) == 'fire')
check('a zero cooldown always fires', Pure.reactionVerdict(entry, true, 100, 100, 0) == 'fire')

print('dodge: hold time')
check('the entry wins', Pure.holdFor({ kind = 'lift', hold = 3 }, 1.5) == 3)
check('the fallback is used', Pure.holdFor({ kind = 'lift' }, 1.5) == 1.5)
check('nothing at all still gives a default', Pure.holdFor(nil, nil) == 1.5)
check('too short is floored', Pure.holdFor({ kind = 'lift', hold = 0 }, 1.5) == 0.3)

print('')
print(('dodge checks: %d passed, %d failed'):format(pass, fail))
if fail > 0 then
    error('dodge sweep failed', 0)
end
print('dodge sweep clean')
