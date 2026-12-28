-- ================================================================
--  tests/recovery_pure_checks.luau
--  The recovery state machine, checked without a game. Everything here is
--  pure: room matching, staleness, the return decision and the hold window.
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

local Pure = RECOVERY_PURE
check('pure table loaded', type(Pure) == 'table')

print('recovery: finiteness')
check('a number is finite', Pure.isFinite(12.5) == true)
check('nan is not', Pure.isFinite(0 / 0) == false)
check('inf is not', Pure.isFinite(math.huge) == false)
check('a string is not', Pure.isFinite('12') == false)

print('recovery: nearest room')

-- The real coordinates, as Zero Hub recorded them.
local rooms = {
    ['Isobu'] = { -3574.0, -389.5, -767.1 },
    ['Manda'] = { 1527.2, -536.9, 727.3 },
    ['LavaSnake'] = { 2396.2, -549.9, -13982.2 },
    ['Shukaku'] = { 1945.7, -126.4, -1212.7 },
}

local name, dist = Pure.nearestRoom(rooms, -3574.0, -389.5, -767.1, 220)
check('standing on Isobu matches Isobu', name == 'Isobu', name)
check('distance is zero', dist ~= nil and dist < 0.01, dist)

name, dist = Pure.nearestRoom(rooms, -3500.0, -389.5, -767.1, 220)
check('74 studs away still matches', name == 'Isobu', name)

name, dist = Pure.nearestRoom(rooms, -3000.0, -389.5, -767.1, 220)
check('574 studs away does not match', name == nil, name)
check('but the distance is still reported', dist ~= nil and dist > 500, dist)

name = Pure.nearestRoom(rooms, 1945.7, -126.4, -1212.7, 220)
check('Shukaku and Manda do not get confused', name == 'Shukaku', name)

check('no rooms gives nothing', Pure.nearestRoom(nil, 0, 0, 0, 220) == nil)
check('a nan position gives nothing', Pure.nearestRoom(rooms, 0 / 0, 0, 0, 220) == nil)

-- Shukaku and ChakraKnight sit 60 studs apart in the real data, which is
-- inside the default radius. The nearer one has to win.
local close = {
    ['ChakraKnight'] = { 2831.3, -126.4, -1153.3 },
    ['Shukaku'] = { 1945.7, -126.4, -1212.7 },
}
name = Pure.nearestRoom(close, 2800.0, -126.4, -1153.3, 900)
check('the nearer of two in range wins', name == 'ChakraKnight', name)

print('recovery: staleness')
check('fresh entry is not stale', Pure.isStale(1000, 1060, 30) == false)
check('old entry is stale', Pure.isStale(1000, 1000 + 31 * 60, 30) == true)
check('zero minutes never goes stale', Pure.isStale(1000, 1000 + 99999, 0) == false)
check('a missing timestamp is stale', Pure.isStale(nil, 1000, 30) == true)
check('exactly at the limit is not yet stale', Pure.isStale(1000, 1000 + 30 * 60, 30) == false)

print('recovery: the return decision')
check('nothing parked', Pure.returnDecision(false, false, nil, 8, 100) == 'none')
check('parked and still sensed', Pure.returnDecision(true, true, nil, 8, 100) == 'wait')
check('sensed wins even with a cleared time',
    Pure.returnDecision(true, true, 90, 8, 100) == 'wait')
check('cleared, hold not yet elapsed', Pure.returnDecision(true, false, 95, 8, 100) == 'hold')
check('cleared, hold elapsed', Pure.returnDecision(true, false, 90, 8, 100) == 'return')
check('cleared exactly on the boundary returns',
    Pure.returnDecision(true, false, 92, 8, 100) == 'return')
check('no cleared time at all returns', Pure.returnDecision(true, false, nil, 8, 100) == 'return')
check('a zero hold returns straight away',
    Pure.returnDecision(true, false, 100, 0, 100) == 'return')

print('recovery: collect window')
check('a sane window passes through', Pure.collectWindow(20) == 20)
check('zero is floored to one', Pure.collectWindow(0) == 1)
check('negative is floored to one', Pure.collectWindow(-5) == 1)
check('nil is floored to one', Pure.collectWindow(nil) == 1)

print('')
print(('recovery checks: %d passed, %d failed'):format(pass, fail))
if fail > 0 then
    error('recovery sweep failed', 0)
end
print('recovery sweep clean')
