-- ================================================================
--  tests/watch_pure_checks.luau
--  The hookless recorder's sampling and teleport detection.
-- ================================================================

local pass, fail = 0, 0
local function check(name, ok, detail)
    if ok then pass = pass + 1 print('  ok   ' .. name)
    else fail = fail + 1 print('  FAIL ' .. name .. (detail and ('  -- ' .. tostring(detail)) or '')) end
end
local function near(a, b, tol)
    return type(a) == 'number' and math.abs(a - b) <= (tol or 0.05)
end

local Pure = WATCH_PURE
check('pure table loaded', type(Pure) == 'table')

print('watch: rounding')
check('one place by default', Pure.round(12.34) == 12.3, Pure.round(12.34))
check('three places on request', Pure.round(1.23456, 3) == 1.235, Pure.round(1.23456, 3))
check('nan becomes zero', Pure.round(0 / 0) == 0)
check('a string becomes zero', Pure.round('x') == 0)

print('watch: relative offset')
-- Facing +Z. A boss 50 ahead on +Z is ahead 50, right 0.
local ahead, right, up = Pure.relative(0, 1, 0, 0, 50)
check('straight ahead', near(ahead, 50), ahead)
check('nothing to the side', near(right, 0), right)
check('nothing above', near(up, 0), up)

-- Facing +Z, boss 50 along +X. Right-hand perpendicular of (0,1) is (-1,0),
-- so +X reads as 50 to the LEFT, which is -50 right.
ahead, right = Pure.relative(0, 1, 50, 0, 0)
check('square to the side is not ahead', near(ahead, 0), ahead)
check('side offset has the full magnitude', near(math.abs(right), 50), right)

ahead, right, up = Pure.relative(0, 1, 0, 30, 0)
check('height comes through', near(up, 30), up)

-- A zero look vector must not divide by zero.
ahead, right = Pure.relative(0, 0, 0, 0, 40)
check('a zero look vector still answers', type(ahead) == 'number' and type(right) == 'number')

print('watch: worth writing')
check('the first sample always writes', Pure.worthWriting(nil, 0, 0, 0, 0.5, 0, 1) == true)
local prev = { x = 0, y = 0, z = 0, t = 10 }
check('a small shuffle is skipped',
    Pure.worthWriting(prev, 0.2, 0, 0, 0.5, 10.1, 1) == false)
check('a real step writes',
    Pure.worthWriting(prev, 3, 0, 0, 0.5, 10.1, 1) == true)
check('standing still writes once the gap is up',
    Pure.worthWriting(prev, 0, 0, 0, 0.5, 11.5, 1) == true)
check('a zero threshold always writes',
    Pure.worthWriting(prev, 0, 0, 0, 0, 10.1, 1) == true)

print('watch: teleport detection')
check('no previous sample is not a teleport',
    Pure.looksTeleported(nil, 0, 0, 0, 1, 16) == false)
check('walking is not a teleport',
    Pure.looksTeleported({ x = 0, y = 0, z = 0, t = 10 }, 1.5, 0, 0, 10.1, 16) == false)
local jumped, moved = Pure.looksTeleported({ x = 0, y = 0, z = 0, t = 10 }, 0, 400, 0, 10.1, 16)
check('a 400 stud lift is a teleport', jumped == true)
check('and it reports the distance', near(moved, 400, 0.5), moved)
check('a long gap is not judged at all',
    Pure.looksTeleported({ x = 0, y = 0, z = 0, t = 10 }, 0, 900, 0, 12, 16) == false)
check('a small stutter stays under the floor',
    Pure.looksTeleported({ x = 0, y = 0, z = 0, t = 10 }, 8, 0, 0, 10.02, 16) == false)
-- A character on 300 walkspeed covers ground legitimately.
check('a fast character is given the benefit',
    Pure.looksTeleported({ x = 0, y = 0, z = 0, t = 10 }, 60, 0, 0, 10.1, 300) == false)

print('')
print(('watch checks: %d passed, %d failed'):format(pass, fail))
if fail > 0 then error('watch sweep failed', 0) end
print('watch sweep clean')
