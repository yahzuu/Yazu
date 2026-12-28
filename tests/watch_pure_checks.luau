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

print('watch sweep clean')

print('watch: quadrants, named from the boss')
check('front right', Pure.quadrantOf(50, 30) == 'front-right', Pure.quadrantOf(50, 30))
check('front left', Pure.quadrantOf(50, -30) == 'front-left')
check('back right', Pure.quadrantOf(-50, 30) == 'back-right')
check('back left', Pure.quadrantOf(-50, -30) == 'back-left')
check('standing on it', Pure.quadrantOf(0.2, -0.4) == 'on top')
check('exactly ahead counts as front-right', Pure.quadrantOf(50, 0) == 'front-right')
check('nonsense answers ?', Pure.quadrantOf('x', 1) == '?')

print('watch: animation candidates')
local ring = {
    { t = 10.0, who = 'Manda', id = 'rbxassetid://1', d = 60 },
    { t = 11.5, who = 'Manda', id = 'rbxassetid://2', d = 58 },
    { t = 12.4, who = 'Manda', id = 'rbxassetid://3', d = 55 },
    { t = 12.9, who = 'yazu',  id = 'rbxassetid://4', d = 0 },
}
local cands = Pure.animCandidates(ring, 13.0, 2.5, 5)
check('newest first', cands[1].id == 'rbxassetid://4', cands[1] and cands[1].id)
check('inside the window only', #cands == 3, #cands)
check('ages are measured back from the event', cands[2].age == 0.6, cands[2] and cands[2].age)
check('distance comes along', cands[2].d == 55)
check('the limit is honoured', #Pure.animCandidates(ring, 13.0, 100, 2) == 2)
check('nothing in the window is an empty list', #Pure.animCandidates(ring, 99, 2, 5) == 0)
check('an animation after the event is ignored', #Pure.animCandidates(ring, 9, 2, 5) == 0)
check('no ring is an empty list', #Pure.animCandidates(nil, 10, 2, 5) == 0)

print('watch: the jump')
-- facing +Z, lifted 120 studs straight up
local up = Pure.jumpVector(0, 10, 0, 0, 130, 0, 0, 1)
check('a lift is named', up.kind == 'lifted', up.kind)
check('and measured', up.d == 120, up.d)
check('with no flat movement', up.flat == 0, up.flat)

local down = Pure.jumpVector(0, 200, 0, 0, 10, 0, 0, 1)
check('a drop is named', down.kind == 'dropped', down.kind)

local far = Pure.jumpVector(0, 10, 0, 0, 10, 900, 0, 1)
check('a long one is a leash', far.kind == 'leashed', far.kind)
check('and reads as straight ahead', far.ahead == 900, far.ahead)

local side = Pure.jumpVector(0, 10, 0, 40, 10, 0, 0, 1)
check('a short one is a sidestep', side.kind == 'sidestep', side.kind)
-- same convention as Pure.relative above: facing +Z, a step onto +X is to the
-- LEFT, so it reads as negative right.
check('and reads as to the left', side.right == -40, side.right)

local tiny = Pure.jumpVector(0, 10, 0, 3, 10, 0, 0, 1)
check('a nudge is small', tiny.kind == 'small', tiny.kind)

print('watch: the verdict')
check('untouched is clean', Pure.dodgeOutcome(500, 500) == 'clean')
check('rounding noise is still clean', Pure.dodgeOutcome(500, 499.7) == 'clean')
check('real damage is a hit', Pure.dodgeOutcome(500, 380) == 'hit')
check('zero health is death', Pure.dodgeOutcome(500, 0) == 'died')
check('healing is clean', Pure.dodgeOutcome(400, 500) == 'clean')
check('missing readings are unknown', Pure.dodgeOutcome(nil, 500) == 'unknown')

print('')
print(('watch checks: %d passed, %d failed'):format(pass, fail))
if fail > 0 then error('watch sweep failed', 0) end
