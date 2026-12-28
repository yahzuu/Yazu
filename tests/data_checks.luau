-- the data module is pure: it needs Vector3 and typeof from the stub, nothing else
local D = FEATURE({}, {}, {}, {})

print('== counts ==')
local c = D.counts()
print(string.format('  rooms %d bosses %d items %d npcs %d fruit %d shops %d staff %d',
    c.rooms, c.bosses, c.items, c.npcs, c.fruit, c.shops, c.staff))
assert(c.rooms == 14, 'expected 14 reward rooms')
assert(c.bosses == 10, 'expected 10 bosses')
assert(c.npcs == 137, 'expected 137 npc spots')
assert(c.fruit == 175, 'expected 175 fruit trees')
assert(c.shops == 76, 'expected 76 shop entries')
assert(c.staff == 119, 'expected 119 staff ids')

print('== the spelling mismatch between their own files ==')
-- loot calls it "Lava Snake", the reward room is filed as "LavaSnake"
local room, key = D.rewardRoomFor('Lava Snake')
print('  Lava Snake -> ' .. tostring(key) .. ' ' .. tostring(room))
assert(room and key == 'LavaSnake', 'the spaced boss name did not reach the unspaced room')
assert(D.rewardRoomFor('The Ringed Samurai'), 'the long name did not reach the Samurai room')
assert(D.rewardRoomFor('Barbarit The Rose'), 'the long name did not reach the Barbarit room')
assert(D.rewardRoomFor('Wooden Golem'), 'Wooden Golem has no room')
assert(D.rewardRoomFor('') == nil, 'an empty name matched something')
assert(D.rewardRoomFor('Totally Not A Boss') == nil, 'a nonsense name matched something')

print('== the three beasts have rooms ==')
for _, beast in ipairs({ 'Shukaku', 'Isobu', 'Matatabi' }) do
    local at = D.rewardRoomFor(beast)
    assert(at, beast .. ' has no reward room')
    print(string.format('  %-9s %.0f, %.0f, %.0f', beast, at.X, at.Y, at.Z))
end

print('== which boss for which item ==')
local best = D.bestBossFor('sharingan')
print(string.format('  sharingan -> %s %s %.1f%% over %d kills', best.boss, best.item, best.rate * 100, best.kills))
assert(best.boss == 'Manda', 'Manda has the better Sharingan rate (1/20 vs 1/76)')
local favor = D.bestBossFor('Ring Of Favor')
assert(favor.boss == 'Lava Snake' and favor.count == 1, 'Ring Of Favor is a single Lava Snake drop')
assert(favor.thin == false, '76 kills is not a thin sample')
assert(D.bestBossFor('unobtainium') == nil, 'a made-up item matched')
assert(D.bestBossFor('') == nil, 'an empty needle matched')

print('== yield order, thin samples last ==')
local yield = D.bossesByYield()
print('  best: ' .. yield[1].boss .. ' at ' .. string.format('%.1f', yield[1].perKill) .. ' items/kill')
assert(yield[1].boss == 'Wooden Golem', 'Wooden Golem pays the most per kill of the solid samples')
assert(yield[#yield].thin == true, 'a thin sample must sort to the bottom')
for i = 2, #yield do
    if not yield[i].thin and not yield[i - 1].thin then
        assert(yield[i - 1].perKill >= yield[i].perKill, 'yield order broke')
    end
end

print('== reach heights ==')
local ok, drops = D.reachOk('Manda', 'Fist')
assert(ok == true and drops == 0, 'Manda with fists was recorded working')
local bad = D.reachOk('OldLava Snake', 'Greatsword')
assert(bad == false, 'the demoted entry must read false')
assert(D.reachOk('Manda', 'Kunai') == nil, 'an unrecorded pairing must be unknown, not false')

print('== staff ==')
assert(D.isStaff(1) == false, 'user 1 is not staff')
local anyId
for id in pairs(D.StaffIds) do anyId = id break end
assert(D.isStaff(anyId) == true, 'a listed id must read as staff')

print('== geometry ==')
local here = Vector3.new(-1665, 98, -1520)
local near = D.nearest(D.FruitTrees, here, 3)
print(string.format('  nearest fruit %.0f studs, third %.0f studs', near[1].dist, near[3].dist))
assert(#near == 3, 'asked for three fruit trees')
assert(near[1].dist == 0, 'that coordinate is itself a fruit tree')
assert(near[1].dist <= near[2].dist and near[2].dist <= near[3].dist, 'fruit not sorted by distance')
local namedNear = D.nearestNamed(D.NpcSpots, here, 2)
assert(#namedNear == 2 and namedNear[1].name, 'named lookup lost its names')
-- a shop maps to a list of points; every point must be offered separately
local shopNear = D.nearestNamed(D.ShopSpots, here, 5)
assert(#shopNear == 5 and shopNear[1].point, 'the multi-point map was not flattened')
assert(#D.nearest(D.FruitTrees, 'not a vector', 3) == 0, 'a bad origin must return nothing')
assert(D.within(here, here, 10) == true and D.within(here, Vector3.new(0, 0, 0), 10) == false, 'within is wrong')

print('== summary line ==')
print('  ' .. D.summary())
assert(D.summary():find('not verified'), 'the summary must keep saying it is unverified')
assert(D.VERIFIED == false, 'nothing here is verified')

print('data checks passed')
