-- ================================================================
--  tests/record_pure_checks.luau
--  The recorder's serialiser and its bookkeeping, checked without a game.
--  The headline case is the one that cost us a capture: a remote called with
--  a nil in the middle of its argument list used to be written to the dump as
--  the arguments before the nil and nothing else. playHitEffect reported seven
--  arguments and the dump held two.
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

local function count(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

local Pure = RECORD_PURE
check('pure table loaded', type(Pure) == 'table')

local LIM = { maxDepth = 4, maxKeys = 24, maxStr = 200 }
local function clean(v) return Pure.sanitize(v, nil, LIM) end

print('')
print('record: argument lists survive a nil in the middle')

do
    -- DataEvent:FireClient(player, "playHitEffect", part, nil, 12, nil, "Light", 3)
    -- is seven arguments with two holes. table.pack would report n = 7.
    local args = { 'playHitEffect', 'part', nil, 12, nil, 'Light', 3 }
    args.__argc = 7
    local out = clean(args)
    check('all seven slots come back', count(out) == 7, count(out))
    check('the action name is slot one', out[1] == 'playHitEffect')
    check('the value after the first hole survives', out[4] == 12, tostring(out[4]))
    check('the value after the second hole survives', out[6] == 'Light', tostring(out[6]))
    check('the last argument survives', out[7] == 3, tostring(out[7]))
    check('a hole is written as a hole, not dropped', out[3] == '<nil>', tostring(out[3]))
    check('the second hole too', out[5] == '<nil>', tostring(out[5]))
    check('__argc itself is not written into the dump', out.__argc == nil)
end

do
    -- Stun(seconds, something, nil): the old code stopped at argument two.
    local args = { 'Stun', 1.089, nil }
    args.__argc = 3
    local out = clean(args)
    check('Stun keeps its length', count(out) == 3, count(out))
    check('Stun keeps its number', out[2] == 1.089)
end

do
    local args = { 'CheckMeleeHit', nil, nil, nil, nil }
    args.__argc = 5
    local out = clean(args)
    check('a list that is nil after slot one still reports five', count(out) == 5, count(out))
    check('and names the action', out[1] == 'CheckMeleeHit')
end

do
    local args = {}
    args.__argc = 0
    check('a no-argument call cleans to nothing', count(clean(args)) == 0)
end

do
    local args = { __argc = 40 }
    for i = 1, 40 do args[i] = i end
    check('__argc is still capped by maxKeys', count(clean(args)) == LIM.maxKeys, count(clean(args)))
end

do
    local args = { 'ShockRing', { l = 1, p = 2 }, nil, 8 }
    args.__argc = 4
    local out = clean(args)
    check('a table argument is still walked', type(out[2]) == 'table' and out[2].p == 2)
    check('and the slot past the hole still arrives', out[4] == 8)
end

print('')
print('record: the plain paths are unchanged')

do
    local out = clean({ 'a', 'b', 'c' })
    check('a list with no __argc is still a list', count(out) == 3 and out[3] == 'c')
end

do
    local out = clean({ name = 'Hyuga Boss', hp = 100 })
    check('a map is still a map', out.name == 'Hyuga Boss' and out.hp == 100)
end

do
    local out = clean({ n = 7, who = 'npc' })
    check('a game table with a field called n is not read as a length',
        out.n == 7 and out.who == 'npc', tostring(out.who))
end

do
    check('nan is named', clean({ v = 0 / 0 }).v == 'NaN')
    check('inf is named', clean({ v = math.huge }).v == 'inf')
    check('negative inf is named', clean({ v = -math.huge }).v == '-inf')
    check('a real number passes', clean({ v = -119.25 }).v == -119.25)
    check('a boolean passes', clean({ v = false }).v == false)
end

do
    local long = string.rep('x', 260)
    local out = clean({ s = long })
    check('a long string is cut and says by how much',
        type(out.s) == 'string' and #out.s < 260 and out.s:find('%(%+60%)') ~= nil, out.s)
end

do
    local deep = { a = { b = { c = { d = { e = 1 } } } } }
    local out = clean(deep)
    check('depth is bounded', out.a.b.c.d == '<depth>', tostring(out.a.b.c.d))
end

print('')
print('record: the geometry of a fight')

do
    -- Standing on the ground, ten studs in front of a boss that is facing me.
    local g = Pure.engagement({ x = 10, y = 0, z = 0 }, { x = 0, y = 0, z = 0 }, { x = 1, y = 0, z = 0 })
    check('flat distance is the horizontal one', g.flat == 10, g.flat)
    check('no height difference on the ground', g.dy == 0, g.dy)
    check('3D distance matches when flat', g.d == 10, g.d)
    check('turned straight at me reads 1', g.facing == 1, g.facing)
end

do
    -- The same, with the boss turned the other way.
    local g = Pure.engagement({ x = 10, y = 0, z = 0 }, { x = 0, y = 0, z = 0 }, { x = -1, y = 0, z = 0 })
    check('turned away reads -1', g.facing == -1, g.facing)
end

do
    local g = Pure.engagement({ x = 0, y = 0, z = 10 }, { x = 0, y = 0, z = 0 }, { x = 1, y = 0, z = 0 })
    check('side on reads about zero', math.abs(g.facing) < 0.001, g.facing)
end

do
    -- What the auto farm actually does: hovering 40 studs above, 3 studs out.
    local g = Pure.engagement({ x = 3, y = 40, z = 0 }, { x = 0, y = 0, z = 0 }, { x = 1, y = 0, z = 0 })
    check('hovering is 3 studs of reach', g.flat == 3, g.flat)
    check('and 40 studs of height', g.dy == 40, g.dy)
    check('while the true distance is much larger', g.d == 40.1, g.d)
    check('a melee swing that cannot reach is still aimed at me', g.facing == 1, g.facing)
end

do
    local g = Pure.engagement({ x = 0, y = -20, z = 0 }, { x = 0, y = 0, z = 0 }, nil)
    check('being below reads negative', g.dy == -20, g.dy)
    check('no look vector means no facing', g.facing == nil)
end

do
    local g = Pure.engagement({ x = 0, y = 5, z = 0 }, { x = 0, y = 0, z = 0 }, { x = 1, y = 0, z = 0 })
    check('standing on its head has no facing to read', g.facing == nil, tostring(g.facing))
    check('but the height still reads', g.dy == 5)
end

do
    local g = Pure.engagement({ x = 3, y = 4, z = 0 }, { x = 0, y = 0, z = 0 }, { x = 0, y = 1, z = 0 })
    check('a look vector straight up gives no facing', g.facing == nil, tostring(g.facing))
    check('a 3-4-5 triangle comes out at 5', g.d == 5, g.d)
end

do
    check('nan in my position is refused',
        Pure.engagement({ x = 0 / 0, y = 0, z = 0 }, { x = 0, y = 0, z = 0 }, nil) == nil)
    check('nan in theirs is refused',
        Pure.engagement({ x = 0, y = 0, z = 0 }, { x = 0, y = 0 / 0, z = 0 }, nil) == nil)
    check('inf is refused',
        Pure.engagement({ x = math.huge, y = 0, z = 0 }, { x = 0, y = 0, z = 0 }, nil) == nil)
    check('a missing position is refused', Pure.engagement(nil, { x = 0, y = 0, z = 0 }, nil) == nil)
    check('a missing field is refused',
        Pure.engagement({ x = 0, z = 0 }, { x = 0, y = 0, z = 0 }, nil) == nil)
    check('a nan look vector does not poison the rest', (function()
        local g = Pure.engagement({ x = 10, y = 0, z = 0 }, { x = 0, y = 0, z = 0 }, { x = 0 / 0, y = 0, z = 1 })
        return g ~= nil and g.flat == 10 and g.facing == nil
    end)())
end

do
    -- 410 studs out: still a valid reading, the caller is what bounds it.
    local g = Pure.engagement({ x = 410, y = 0, z = 0 }, { x = 0, y = 0, z = 0 }, { x = 1, y = 0, z = 0 })
    check('a long range still reads', g.flat == 410)
    check('facing is clamped into range', g.facing <= 1 and g.facing >= -1)
end

print('')
print('record: signatures and throttling')

do
    local args = { 'playHitEffect', 'part' }
    args.__argc = 7
    check('signature reads the action name', Pure.signature('DataEvent', args) == 'DataEvent|playHitEffect')
    check('signature ignores __argc', Pure.signature('DataEvent', args):find('argc') == nil)
    check('signature of a table-first call', Pure.signature('X', { { 'inner' } }) == 'X|{inner}')
    check('signature with nothing usable', Pure.signature('X', { 42 }) == 'X')
    check('signature with no args at all', Pure.signature('X', nil) == 'X')
    check('an over-long first argument is not a signature',
        Pure.signature('X', { string.rep('y', 40) }) == 'X')
end

do
    local counts = {}
    local logged = 0
    for _ = 1, 60 do
        local ok = Pure.shouldLog(counts, 'in:Stun', 5, 20)
        if ok then logged = logged + 1 end
    end
    -- first five, then the 20th, 40th and 60th
    check('first N then every Kth', logged == 8, logged)
    check('the counter is kept', counts['in:Stun'] == 60, counts['in:Stun'])
end

do
    local state = { sec = 0, n = 0 }
    local allowed = 0
    for _ = 1, 500 do
        if Pure.rateOk(state, 10.5, 300) then allowed = allowed + 1 end
    end
    check('the per-second cap holds', allowed == 300, allowed)
    check('the next second starts clean', Pure.rateOk(state, 11.0, 300) == true)
end

do
    local top = Pure.topCounts({ a = 3, b = 9, c = 3, d = 1 }, 3)
    check('top counts are ordered by count', top[1].k == 'b' and top[1].n == 9)
    check('a tie breaks on the name', top[2].k == 'a' and top[3].k == 'c')
    check('the limit holds', #top == 3)
    check('asking for more than there is does not pad', #Pure.topCounts({ a = 1 }, 9) == 1)
end

print('')
print('record: files and paths')

do
    check('part one keeps the plain name', Pure.fileName(1798499576, 1) == 'bl_1798499576.jsonl')
    check('no part keeps the plain name', Pure.fileName(1798499576, nil) == 'bl_1798499576.jsonl')
    check('part two is suffixed', Pure.fileName(1798499576, 2) == 'bl_1798499576_p2.jsonl')
    check('a fractional time is floored', Pure.fileName(1798499576.9, 1) == 'bl_1798499576.jsonl')
    check('megabytes round to two places', Pure.megabytes(1048576 * 3 + 5000) == 3.0)
    check('a small file is not zero', Pure.megabytes(104857) == 0.1)
    check('relative path strips the root',
        Pure.relativePath('Workspace.Hyuga Boss', 'Workspace.Hyuga Boss.Torso') == 'Torso')
    check('a path outside the root is kept whole',
        Pure.relativePath('Workspace.A', 'Workspace.B.C') == 'Workspace.B.C')
    check('the root itself is not stripped to nothing',
        Pure.relativePath('Workspace.A', 'Workspace.A') == 'Workspace.A')
end

do
    local list = {
        { name = 'far', distance = 400 },
        { name = 'near', distance = 12 },
        { name = 'unknown' },
        { name = 'mid', distance = 90 },
    }
    local out = Pure.nearest(list, 2)
    check('nearest sorts by distance', out[1].name == 'near' and out[2].name == 'mid')
    check('nearest does not modify its input', list[1].name == 'far')
    check('a missing distance sorts last', Pure.nearest(list, 4)[4].name == 'unknown')
    check('a limit past the end is fine', #Pure.nearest(list, 50) == 4)
end

print('')
print(('record checks: %d passed, %d failed'):format(pass, fail))
if fail > 0 then
    error('record sweep failed', 0)
end
print('record sweep clean')
