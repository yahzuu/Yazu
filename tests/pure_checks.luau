-- ================================================================
--  features/bloodlines.lua
--  Re-verified against Universal_10266164381_1798425942.txt
--  (generated 2026-12-28T02:45:42Z, PlaceId 10266164381, PlaceVersion 1695,
--  executor Wave 1.6.6_RC6_2, 1381 script files, remote spy NOT started).
--  Earlier builds of this file targeted PlaceVersion 1669.
--
--  What the 1695 dump changed, with evidence:
--    * _G.v is the client's whole state table. The client sets it at
--      ClientGui.LocalScript L525 ("v = PerfectGuard; _G.v = v") and the
--      dump's env section shows all 165 fields. Everything this file used
--      to guess about local state now reads from there.
--    * v.Settings resolves to ReplicatedStorage.Settings.<PlayerName>
--      (env section, field "Settings": path ReplicatedStorage.Settings.lma_Hoare).
--      The old file marked that location UNVERIFIED.
--    * DataFunction "Block" no longer exists. The string appears nowhere in
--      any of the 1381 scripts; only "EndBlock" is still called
--      (ClientGui.LocalScript L1927 and L12706). Auto Parry can end a block
--      but can no longer raise one until the start call is recorded live.
--    * DataEvent "PickUp" no longer exists either. Harvest items now carry
--      their own Script named "PickUp" next to a ClickDetector named
--      "ItemDetector" and a NumberValue "SpawnTime" (tree section:
--      Sealing Bells, Training Bells, Seaweed, Gloweed).
--    * UnreliableRemoteEvent:FireServer("UpdateMousePosition", Mouse.Hit.p)
--      is sent every Heartbeat the mouse point changes (L16729-16743): the
--      server keeps the client's aim point, so it can be rewritten in flight.
--    * v.myFruits (18 entries) and v.myTrinkets (3) are live instance arrays
--      the game itself maintains; the harvest code no longer has to ask the
--      server what is nearby.
--
--  Every game-specific value lives in BUILD below with its source; anything
--  marked UNVERIFIED was copied from decompiled client code and has not been
--  run in game.
-- ================================================================

local Pure = {}

function Pure.isFinite(n)
    return type(n) == 'number' and n == n and n ~= math.huge and n ~= -math.huge
end

function Pure.nameMatches(name, filter)
    if filter == nil or filter == '' then return true end
    if string.find(filter, '[,;\n]') then return Pure.nameInList(name, filter) end
    return string.find(string.lower(name), string.lower(filter), 1, true) ~= nil
end

-- Does `name` contain any of the comma/semicolon separated entries of `text` (case-insensitive)? Empty text matches nothing.
function Pure.nameInList(name, text)
    local lowered = string.lower(tostring(name or ''))
    for token in string.gmatch(text or '', '[^,;\n]+') do
        local entry = string.match(token, '^%s*(.-)%s*$')
        if entry ~= '' and string.find(lowered, string.lower(entry), 1, true) then return true end
    end
    return false
end

-- 'Chakra 165/165' ; nil when the current value is missing. A missing max shows the current value alone.
function Pure.resourceText(label, current, maximum)
    if not (type(current) == 'number' and Pure.isFinite(current)) then return nil end
    if type(maximum) == 'number' and Pure.isFinite(maximum) and maximum > 0 then
        return string.format('%s %d / %d', label, math.floor(current + 0.5), math.floor(maximum + 0.5))
    end
    return string.format('%s %d', label, math.floor(current + 0.5))
end

-- candidates: array of { x = number, y = number, z = number, ... }
function Pure.pickNearest(candidates, ox, oy, oz)
    local best, bestSq
    for _, c in ipairs(candidates) do
        if Pure.isFinite(c.x) and Pure.isFinite(c.y) and Pure.isFinite(c.z) then
            local dx, dy, dz = c.x - ox, c.y - oy, c.z - oz
            local sq = dx * dx + dy * dy + dz * dz
            if not bestSq or sq < bestSq then
                best, bestSq = c, sq
            end
        end
    end
    if not best then return nil, nil end
    return best, math.sqrt(bestSq)
end

-- Position `distance` studs from the target along the line target -> origin
-- (planar), plus a vertical offset. Falls back to +Z when origin sits on target.
function Pure.standPosition(tx, ty, tz, ox, oz, distance, height)
    local dx, dz = ox - tx, oz - tz
    local len = math.sqrt(dx * dx + dz * dz)
    if len < 0.1 then
        dx, dz, len = 0, 1, 1
    end
    return tx + dx / len * distance, ty + height, tz + dz / len * distance
end

-- samples: array of { t, x, y, z, vx, vy, vz } in time order (seconds, studs, studs/second).
-- A "snap" is a frame whose position differs from where the previous frame's velocity
-- predicts it should be by more than snapThreshold studs: something other than
-- ordinary physics moved the character (server correction, teleport, direct CFrame write).
function Pure.analyzeTrack(samples, snapThreshold)
    local result = { frames = #samples, maxSpeed = 0, maxStep = 0, snaps = {} }
    for i = 1, #samples do
        local s = samples[i]
        local speed = math.sqrt(s.vx * s.vx + s.vy * s.vy + s.vz * s.vz)
        if Pure.isFinite(speed) and speed > result.maxSpeed then result.maxSpeed = speed end
        if i > 1 then
            local p = samples[i - 1]
            local dt = s.t - p.t
            if dt > 0 and dt < 0.5 then
                local step = math.sqrt((s.x - p.x) ^ 2 + (s.y - p.y) ^ 2 + (s.z - p.z) ^ 2)
                if Pure.isFinite(step) and step > result.maxStep then result.maxStep = step end
                local dx = s.x - (p.x + p.vx * dt)
                local dy = s.y - (p.y + p.vy * dt)
                local dz = s.z - (p.z + p.vz * dt)
                local err = math.sqrt(dx * dx + dy * dy + dz * dz)
                if Pure.isFinite(err) and err > snapThreshold then
                    result.snaps[#result.snaps + 1] = { t = s.t, err = err, dx = dx, dy = dy, dz = dz }
                end
            end
        end
    end
    return result
end

-- Stand position around a target. World space: Roblox, Y up, right-handed. (lx, lz) is the target's planar look
-- direction and its right vector is (-lz, lx). Modes: Behind, Front, Left, Right, Orbit (Orbit uses `angle`, radians).
-- An unknown mode means Behind. A degenerate look vector falls back to the line target -> origin.
function Pure.relativeStand(mode, tx, ty, tz, lx, lz, ox, oz, distance, height, angle)
    if mode == 'Orbit' then
        local a = angle or 0
        return tx + math.cos(a) * distance, ty + height, tz + math.sin(a) * distance
    end
    local len = math.sqrt(lx * lx + lz * lz)
    if not Pure.isFinite(len) or len < 0.01 then
        return Pure.standPosition(tx, ty, tz, ox, oz, distance, height)
    end
    lx, lz = lx / len, lz / len
    local rx, rz = -lz, lx
    local dx, dz
    if mode == 'Front' then dx, dz = lx, lz
    elseif mode == 'Left' then dx, dz = -rx, -rz
    elseif mode == 'Right' then dx, dz = rx, rz
    else dx, dz = -lx, -lz end
    return tx + dx * distance, ty + height, tz + dz * distance
end

-- One frame of constant-speed motion toward a goal. Returns x, y, z, arrived. Non-finite input leaves the point where it is.
function Pure.stepToward(cx, cy, cz, gx, gy, gz, maxStep)
    if not (Pure.isFinite(cx) and Pure.isFinite(cy) and Pure.isFinite(cz)
        and Pure.isFinite(gx) and Pure.isFinite(gy) and Pure.isFinite(gz) and Pure.isFinite(maxStep)) then
        return cx, cy, cz, false
    end
    local dx, dy, dz = gx - cx, gy - cy, gz - cz
    local d = math.sqrt(dx * dx + dy * dy + dz * dz)
    if d <= maxStep or d < 1e-6 then return gx, gy, gz, true end
    local k = maxStep / d
    return cx + dx * k, cy + dy * k, cz + dz * k, false
end

-- Source excerpts around lines that match any plain-text pattern (case-insensitive). Overlapping blocks merge.
-- Returns a list of { first = n, last = n, text = '...' }, at most maxBlocks.
function Pure.contextLines(source, patterns, radius, maxBlocks)
    local lines = {}
    for line in (tostring(source) .. '\n'):gmatch('(.-)\r?\n') do lines[#lines + 1] = line end
    local blocks = {}
    for i, line in ipairs(lines) do
        local lower = line:lower()
        local hit = false
        for _, pat in ipairs(patterns) do
            if lower:find(pat:lower(), 1, true) then hit = true break end
        end
        if hit then
            local first, last = math.max(1, i - radius), math.min(#lines, i + radius)
            local prev = blocks[#blocks]
            if prev and first <= prev.last + 1 then
                prev.last = last
            else
                if #blocks >= maxBlocks then break end
                blocks[#blocks + 1] = { first = first, last = last }
            end
        end
    end
    for _, b in ipairs(blocks) do
        local out = {}
        for n = b.first, b.last do out[#out + 1] = n .. ': ' .. lines[n] end
        b.text = table.concat(out, '\n')
    end
    return blocks
end

-- Offense 2E (game client script, dumped): airborne for over 5 s with nothing within 9 studs below the root (a ray that ignores only my
-- own character) and nothing in the 4-8 stud box below. groundDistance = how far below the goal the first part is (nil: nothing
-- found within the probe). The goal is lowered until the ground is within `maxAbove` studs; with no ground at all it drops to just
-- above the target's own root. This is what really limits hover height, whatever the slider says.
function Pure.hoverGoalY(goalY, targetY, groundDistance, maxAbove)
    if groundDistance == nil then return math.min(goalY, targetY + 1) end
    if groundDistance > maxAbove then return goalY - (groundDistance - maxAbove) end
    return goalY
end

-- Stand spot on the line from the target to me (so it never flips when the target turns), `offset` studs out and `height` up.
function Pure.hoverStand(tx, ty, tz, mx, mz, offset, height)
    local dx, dz = mx - tx, mz - tz
    local len = math.sqrt(dx * dx + dz * dz)
    if not Pure.isFinite(len) or len < 0.01 then return tx + offset, ty + height, tz end
    return tx + dx / len * offset, ty + height, tz + dz / len * offset
end

-- q in 0..1 of a list (linear interpolation).
function Pure.quantile(list, q)
    local n = #list
    if n == 0 then return nil end
    local copy = {}
    for i, v in ipairs(list) do copy[i] = v end
    table.sort(copy)
    local pos = 1 + (n - 1) * q
    local lo = math.floor(pos)
    local hi = math.min(n, lo + 1)
    return copy[lo] + (copy[hi] - copy[lo]) * (pos - lo)
end

-- history: array of { t, amount } of earlier damage to me (newest last). A hit whose amount equals a hit from the last `window`
-- seconds is a damage-over-time tick (poison, fire, lava: -3 every 0.13 s and -1 every 0.5 s in your recording), not a new attack.
function Pure.isDamageTick(history, now, amount, window)
    for i = #history, 1, -1 do
        local h = history[i]
        if now - h.t > window then break end
        if math.abs(h.amount - amount) < 0.01 then return true end
    end
    return false
end

-- ---------- Self-training parry model ----------
-- profile = { s = { seconds from the enemy animation's start to the moment a hit on me landed, newest last, max 20 },
--             lead = how early (s) before the expected impact Block is raised, h = hits, m = whiffs,
--             p = perfect guards, b = plain blocks (Block was up too early), l = hits taken with no block up (too late) }
function Pure.parryProfile(lead)
    return { s = {}, lead = lead or 0.3, h = 0, m = 0, p = 0, b = 0, l = 0, g = 0 }
end

function Pure.median(list)
    local n = #list
    if n == 0 then return nil end
    local copy = {}
    for i, v in ipairs(list) do copy[i] = v end
    table.sort(copy)
    if n % 2 == 1 then return copy[(n + 1) / 2] end
    return (copy[n / 2] + copy[n / 2 + 1]) / 2
end

function Pure.parryRecord(profile, age, cap)
    if not Pure.isFinite(age) or age < 0 then return false end
    profile.s[#profile.s + 1] = age
    while #profile.s > (cap or 20) do table.remove(profile.s, 1) end
    profile.h = profile.h + 1
    return true
end

function Pure.parryMiss(profile) profile.m = profile.m + 1 end

-- outcome: 'perfect' (guard landed inside the perfect window), 'blocked' (a block was up but the perfect window had ended: raised
-- too early), 'late' (hit with no block up: raised too late), 'broken' (guard broken, no timing information).
function Pure.parryAdjust(profile, outcome, cfg)
    if outcome == 'perfect' then profile.p = profile.p + 1
    elseif outcome == 'blocked' then
        profile.b = profile.b + 1
        profile.lead = math.max(cfg.minLead, profile.lead - cfg.stepEarly)
    elseif outcome == 'late' then
        profile.l = profile.l + 1
        profile.lead = math.min(cfg.maxLead, profile.lead + cfg.stepLate)
    elseif outcome == 'broken' then
        profile.g = profile.g + 1
    end
end

-- Straight-line prediction of a moving thing against me. p = its position, v = its velocity (studs/s), m = my position.
-- Returns seconds until it first comes within `radius` of me (0 when already inside), plus the closest-approach distance; or nil and
-- 'still' / 'away' / 'misses' / 'far' (more than `horizon` seconds off) / 'bad'.
function Pure.projectileHit(px, py, pz, vx, vy, vz, mx, my, mz, radius, horizon)
    for _, n in ipairs({ px, py, pz, vx, vy, vz, mx, my, mz }) do
        if type(n) ~= 'number' or not Pure.isFinite(n) then return nil, 'bad' end
    end
    local speed2 = vx * vx + vy * vy + vz * vz
    if speed2 < 1e-6 then return nil, 'still' end
    local dx, dy, dz = mx - px, my - py, mz - pz
    local r2 = radius * radius
    local tClosest = (dx * vx + dy * vy + dz * vz) / speed2
    if tClosest < 0 then
        if dx * dx + dy * dy + dz * dz <= r2 then return 0, 0 end
        return nil, 'away'
    end
    local cx, cy, cz = dx - vx * tClosest, dy - vy * tClosest, dz - vz * tClosest
    local miss2 = cx * cx + cy * cy + cz * cz
    if miss2 > r2 then return nil, 'misses' end
    local t = math.max(0, tClosest - math.sqrt((r2 - miss2) / speed2))
    if t > horizon then return nil, 'far' end
    return t, math.sqrt(miss2)
end

-- The name of a projectile in Workspace.Debris carries its owner ("SmallFireballJasonFrmESB"); the owner's name is cut out so the
-- same jutsu from different players is one kind.
function Pure.projectileKind(name, playerNames)
    local kind = tostring(name)
    for _, owner in ipairs(playerNames or {}) do
        if #owner >= 3 then
            local from, to = string.find(kind, owner, 1, true)
            if from then kind = string.sub(kind, 1, from - 1) .. string.sub(kind, to + 1) end
        end
    end
    return kind
end

-- A profile polluted by old attributions (a hit credited to the wrong animation gives a timing far from the real cluster). Keeps the
-- samples within max(0.25 s, 35 %) of the median, resets the lead that bad outcomes had pushed around, and returns the cleaned profile
-- plus how many samples were dropped; nil when fewer than 2 samples are left and no perfect guard backs the animation.
function Pure.parryClean(profile)
    local kept, dropped = {}, 0
    if #profile.s >= 4 then
        local med = Pure.median(profile.s)
        local tol = math.max(0.25, 0.35 * med)
        for _, v in ipairs(profile.s) do
            if math.abs(v - med) <= tol then kept[#kept + 1] = v else dropped = dropped + 1 end
        end
    else
        for _, v in ipairs(profile.s) do kept[#kept + 1] = v end
    end
    if #kept < 2 and (profile.p or 0) == 0 then return nil, dropped + #kept end
    local clean = Pure.parryProfile(0.3)
    clean.s, clean.h, clean.p, clean.g = kept, #kept, profile.p or 0, profile.g or 0
    return clean, dropped
end

-- Good outcomes teach the parry model; bad ones (hit taken, guard broken, hit seen with no block) never do when "good outcomes only" is on.
-- kind: the server's guard answers 'perfect' / 'blocked' for my own blocks, 'perfect' / 'regular' for blocks seen on other players.
function Pure.isGoodOutcome(kind)
    return kind == 'perfect' or kind == 'blocked' or kind == 'regular'
end

-- Returns startDelay, hold, 'plan' ; or nil, 'few' (not enough samples) ; 'rare' (rarely connects) ; 'breaker' (it breaks my guard).
-- startDelay counts from the animation's start: Block goes up `lead` before the earliest usual impact (25th percentile) and stays up
-- until the late end of the impacts (90th percentile), so a multi-hit move is covered and a plain block still takes less damage
-- when the perfect-guard timing is missed.
function Pure.parryPlan(profile, cfg)
    local n = #profile.s
    if n < cfg.minSamples then return nil, 'few' end
    local total = profile.h + profile.m
    if total >= cfg.rateAfter and profile.h / total < cfg.minRate then return nil, 'rare' end
    if (profile.g or 0) >= 2 and profile.g >= profile.h * 0.5 then return nil, 'breaker' end
    local first = Pure.quantile(profile.s, 0.25)
    local last = Pure.quantile(profile.s, 0.9)
    local lead = math.min(cfg.maxLead, math.max(cfg.minLead, profile.lead))
    return math.max(0, first - lead), math.min(cfg.maxHold, lead + (last - first) + cfg.tail), 'plan'
end

-- cands: newest first, { id, age, attack }. A candidate whose age matches a trained profile wins; otherwise the newest within
-- 0.9 s (the old rule); otherwise the newest one already known to be an attack, within `window`.
function Pure.pickAttacker(cands, profiles, tol, window)
    for _, c in ipairs(cands) do
        local prof = profiles[c.id]
        if prof and #prof.s >= 2 and math.abs(c.age - Pure.median(prof.s)) <= tol then return c end
    end
    for _, c in ipairs(cands) do
        if c.age <= 0.9 then return c end
    end
    for _, c in ipairs(cands) do
        if c.attack and c.age <= window then return c end
    end
    return nil
end

-- A hit landed on someone else (victim). cands: newest first, { id, age, who, dist, attack } with dist = attacker to victim now.
-- Attribution is only made when it is safe: an animation whose trained timing matches the age wins; otherwise exactly one attacker
-- must be in reach (several fighters at once make the guess unreliable). Returns { id, age, who } or nil, reason.
function Pure.worldPick(cands, victim, profiles, tol, window, reach)
    local usable, attackers, nAttackers = {}, {}, 0
    for _, c in ipairs(cands) do
        if c.who ~= victim and c.age <= window and c.dist <= reach then
            usable[#usable + 1] = c
            if not attackers[c.who] then attackers[c.who] = true nAttackers = nAttackers + 1 end
        end
    end
    if #usable == 0 then return nil, 'none' end
    local best, bestGap
    for _, c in ipairs(usable) do
        local prof = profiles[c.id]
        if prof and #prof.s >= 2 then
            local gap = math.abs(c.age - Pure.median(prof.s))
            if gap <= tol and (not bestGap or gap < bestGap) then best, bestGap = c, gap end
        end
    end
    if best then return best end
    if nAttackers > 1 then return nil, 'ambiguous' end
    for _, c in ipairs(usable) do
        if c.age <= 0.9 then return c end
    end
    for _, c in ipairs(usable) do
        if c.attack then return c end
    end
    return nil, 'none'
end

-- The Block call sets PBCooldown for about 0.62 s (recordings); a hit that lands inside it is a perfect guard, a later one a regular
-- block. `age` = seconds from the block start to the impact. No block start seen = 'unknown' (never guessed).
function Pure.worldClassifyBlock(age, window)
    if type(age) ~= 'number' or not Pure.isFinite(age) or age < 0 then return 'unknown' end
    if age <= window then return 'perfect' end
    return 'regular'
end

function Pure.knowledgeNew()
    return { byAnim = {}, kinds = {}, windows = {}, blockStarts = 0, impacts = 0 }
end

function Pure.knowledgeTally(k, id, kind, age)
    k.kinds[kind] = (k.kinds[kind] or 0) + 1
    k.impacts = k.impacts + 1
    if not id then return end
    local a = k.byAnim[id]
    if not a then a = { n = 0, ages = {}, kinds = {} } k.byAnim[id] = a end
    a.n = a.n + 1
    a.kinds[kind] = (a.kinds[kind] or 0) + 1
    if type(age) == 'number' and Pure.isFinite(age) and age >= 0 then
        a.ages[#a.ages + 1] = age
        while #a.ages > 30 do table.remove(a.ages, 1) end
    end
end

function Pure.knowledgeWindow(k, duration)
    if type(duration) ~= 'number' or not Pure.isFinite(duration) or duration <= 0 or duration > 10 then return false end
    k.windows[#k.windows + 1] = duration
    while #k.windows > 200 do table.remove(k.windows, 1) end
    return true
end

Pure.KIND_ORDER = { 'unblocked', 'regular', 'perfect', 'break', 'unknown' }
function Pure.knowledgeSummary(k, window)
    local out = {}
    local function add(s) out[#out + 1] = s end
    add('Parry knowledge (kinds are INFERRED from PBCooldown timing and broadcast events, not read from the server)')
    add(string.format('perfect window used: %.2fs; block starts seen: %d; impacts logged: %d', window, k.blockStarts, k.impacts))
    local parts = {}
    for _, kind in ipairs(Pure.KIND_ORDER) do parts[#parts + 1] = kind .. '=' .. tostring(k.kinds[kind] or 0) end
    add('totals: ' .. table.concat(parts, ' '))
    if #k.windows > 0 then
        local sorted = {}
        for i, v in ipairs(k.windows) do sorted[i] = v end
        table.sort(sorted)
        add(string.format('PBCooldown length over %d blocks: min %.3f median %.3f max %.3f', #sorted, sorted[1], Pure.median(sorted), sorted[#sorted]))
    else
        add('PBCooldown length: no completed blocks seen')
    end
    local ids = {}
    for id in pairs(k.byAnim) do ids[#ids + 1] = id end
    table.sort(ids, function(x, y)
        if k.byAnim[x].n ~= k.byAnim[y].n then return k.byAnim[x].n > k.byAnim[y].n end
        return x < y
    end)
    for _, id in ipairs(ids) do
        local a = k.byAnim[id]
        local kp = {}
        for _, kind in ipairs(Pure.KIND_ORDER) do if a.kinds[kind] then kp[#kp + 1] = kind .. '=' .. a.kinds[kind] end end
        local timing = 'no timing'
        if #a.ages > 0 then
            local sorted = {}
            for i, v in ipairs(a.ages) do sorted[i] = v end
            table.sort(sorted)
            timing = string.format('impact %.2fs after start (min %.2f max %.2f)', Pure.median(sorted), sorted[1], sorted[#sorted])
        end
        add(string.format('anim %s: %d impacts, %s, %s', id, a.n, table.concat(kp, ' '), timing))
    end
    return table.concat(out, '\n')
end

-- Accepts a decoded profile from the saved file; returns a clean profile or nil.
function Pure.parrySanitize(data, minLead, maxLead)
    if type(data) ~= 'table' or type(data.s) ~= 'table' then return nil end
    local profile = Pure.parryProfile(0.3)
    for _, v in ipairs(data.s) do
        if type(v) == 'number' and Pure.isFinite(v) and v >= 0 and v <= 6 and #profile.s < 20 then profile.s[#profile.s + 1] = v end
    end
    local lead = tonumber(data.lead)
    if lead and Pure.isFinite(lead) then profile.lead = math.min(maxLead, math.max(minLead, lead)) end
    for _, key in ipairs({ 'h', 'm', 'p', 'b', 'l', 'g' }) do
        local v = tonumber(data[key])
        if v and Pure.isFinite(v) and v >= 0 and v < 1e6 then profile[key] = math.floor(v) end
    end
    return profile
end

-- Hysteresis for the low-health retreat. Returns 'retreat', 'return', 'hold' or 'none'.
function Pure.safetyDecision(retreated, hpPct, enterPct, exitPct)
    if not Pure.isFinite(hpPct) then return 'hold' end
    if exitPct <= enterPct then exitPct = enterPct + 1 end
    if not retreated then
        if hpPct < enterPct then return 'retreat' end
        return 'none'
    end
    if hpPct >= exitPct then return 'return' end
    return 'hold'
end

-- Lower-cased, trimmed names from a comma / semicolon / newline list, as a set.
function Pure.parseNameSet(text)
    local set = {}
    for name in string.gmatch(tostring(text or ''), '[^,;\n]+') do
        local t = string.lower((string.gsub(name, '^%s*(.-)%s*$', '%1')))
        if t ~= '' then set[t] = true end
    end
    return set
end

function Pure.nameHasAny(name, set)
    local lower = string.lower(tostring(name or ''))
    for word in pairs(set) do
        if string.find(lower, word, 1, true) then return true end
    end
    return false
end

-- others: array of { name, alt, x, y, z }. Nearest one that is not in `ignore` (a set from parseNameSet), with its distance.
-- No candidate -> nil, math.huge.
function Pure.nearestOther(others, ox, oy, oz, ignore)
    local best, bestD
    for _, o in ipairs(others) do
        local skip = ignore and ((o.name and ignore[string.lower(o.name)]) or (o.alt and ignore[string.lower(o.alt)]))
        if not skip and Pure.isFinite(o.x) and Pure.isFinite(o.y) and Pure.isFinite(o.z) then
            local dx, dy, dz = o.x - ox, o.y - oy, o.z - oz
            local d = math.sqrt(dx * dx + dy * dy + dz * dz)
            if not bestD or d < bestD then best, bestD = o, d end
        end
    end
    if not best then return nil, math.huge end
    return best, bestD
end

-- Hysteresis for player avoidance. Returns 'flee', 'return', 'hold' or 'none'.
-- Leaving needs the player to be at least `exit` away AND `minAway` seconds spent away, so it cannot flicker.
function Pure.avoidDecision(active, dist, enter, exit, awaySeconds, minAway)
    if dist ~= dist then return active and 'hold' or 'none' end
    if exit <= enter then exit = enter + 1 end
    if not active then
        if dist <= enter then return 'flee' end
        return 'none'
    end
    if dist >= exit and awaySeconds >= minAway then return 'return' end
    return 'hold'
end

-- The game's own click handler (ClientGui L8185-8190): an item that carries a ClearedToPickUp string can only be taken by a player
-- whose name is inside that string. `value` is nil when the item has no such string.
function Pure.clearedToPickUp(value, playerName)
    if value == nil then return true end
    return string.find(tostring(value), tostring(playerName), 1, true) ~= nil
end

function Pure.spotKey(x, y, z)
    return string.format('%d,%d,%d', math.floor(x / 6), math.floor(y / 6), math.floor(z / 6))
end

-- spots: array of { x, y, z, visit }; visit is the clock of the last visit or nil. Nearest spot not visited within `respawn` seconds.
function Pure.pickFruitSpot(spots, now, ox, oy, oz, respawn)
    local ready = {}
    for _, s in ipairs(spots) do
        if s.visit == nil or now - s.visit >= respawn then ready[#ready + 1] = s end
    end
    return Pure.pickNearest(ready, ox, oy, oz)
end

-- servers: array of { id, playing, maxPlayers }. Ranked by population, lowest first (ties keep the order they were
-- fetched in). Never the current server, never a full one, never below `minPlayers`, never an id in `skipIds`.
function Pure.rankServers(servers, currentId, minPlayers, limit, skipIds)
    local pool = {}
    for index, s in ipairs(servers) do
        local playing, cap = s.playing, s.maxPlayers
        if type(s.id) == 'string' and s.id ~= currentId and not (skipIds and skipIds[s.id])
            and Pure.isFinite(playing) and playing >= (minPlayers or 0)
            and (not Pure.isFinite(cap) or playing < cap) then
            pool[#pool + 1] = { server = s, index = index }
        end
    end
    table.sort(pool, function(a, b)
        if a.server.playing ~= b.server.playing then return a.server.playing < b.server.playing end
        return a.index < b.index
    end)
    local ranked = {}
    for i = 1, math.min(limit or #pool, #pool) do ranked[i] = pool[i].server end
    return ranked
end

-- Lowest population that is not the current server and not full.
function Pure.pickServer(servers, currentId, minPlayers)
    return Pure.rankServers(servers, currentId, minPlayers, 1)[1]
end

-- set: { [id] = true }
function Pure.isRisky(set, id)
    return set[id] == true
end

-- Lower case, letters and digits only: "Life Force", "life_force" and "LifeForce" compare equal.
function Pure.normName(name)
    return (string.gsub(string.lower(tostring(name or '')), '[^%w]', ''))
end

-- attrs: a function name -> value (the character's GetAttribute). names: array of bloodline attribute names.
-- Returns the one that is true, 'A/B' when several are, or nil when none is.
function Pure.bloodlineOf(getAttribute, names)
    local found = {}
    for _, name in ipairs(names) do
        if getAttribute(name) == true then found[#found + 1] = name end
    end
    if #found == 0 then return nil end
    return table.concat(found, '/')
end

-- Known bloodline names that are true win. Otherwise every true boolean attribute that is not a known non-bloodline flag is
-- listed as `Name*` (unconfirmed: a bloodline this build has not shown before, or some other flag). nil when nothing is true.
function Pure.bloodlineFromAttrs(attrs, known, ignore)
    local out = {}
    for _, name in ipairs(known) do
        if attrs[name] == true then out[#out + 1] = name end
    end
    if #out > 0 then return table.concat(out, '/') end
    local skip = {}
    for _, name in ipairs(ignore) do skip[name] = true end
    local unknown = {}
    for name, value in pairs(attrs) do
        if value == true and not skip[name] then unknown[#unknown + 1] = name end
    end
    if #unknown == 0 then return nil end
    table.sort(unknown)
    return table.concat(unknown, '*/') .. '*'
end

-- rank: 1 = nearest. Highlights go to the nearest `limit` only; the engine renders a limited number of them.
function Pure.highlightAllowed(rank, limit)
    return rank >= 1 and rank <= limit
end

-- Colour class for a player line: 'friend', 'hurt' (below hurtFrac of max health) or 'normal'.
function Pure.playerClass(isFriend, hp, maxHp, hurtFrac)
    if isFriend then return 'friend' end
    if Pure.isFinite(hp) and Pure.isFinite(maxHp) and maxHp > 0 and hp / maxHp < hurtFrac then return 'hurt' end
    return 'normal'
end

-- list: the GetPlayerList answer (userId string -> entry). Returns a cleaned entry or nil; empty strings become nil.
function Pure.playerEntry(list, userId)
    if type(list) ~= 'table' or userId == nil then return nil end
    local e = list[tostring(userId)]
    if type(e) ~= 'table' then return nil end
    local function text(v) if type(v) == 'string' and v ~= '' then return v end return nil end
    return { clan = text(e.Clan), leader = text(e.ClanLeader), village = text(e.Village), rank = text(e.Rank),
        title = text(e.Title), gameName = text(e.GameName) }
end

-- 'Village . Rank' line, or nil when neither is known.
function Pure.villageLine(entry)
    if not entry then return nil end
    if entry.village and entry.rank then return entry.village .. ' - ' .. entry.rank end
    return entry.village or entry.rank
end

-- Quest statuses the game answers with: "Start", "Ongoing", "FinishedGood", ...; anything starting with prefix is finished.
function Pure.questFinished(status, prefix)
    return type(status) == 'string' and string.sub(status, 1, #prefix) == prefix
end

-- starts: array of os.clock stamps; keeps only those within the last `window` seconds and reports whether another start is allowed.
function Pure.startAllowed(starts, now, window, maxStarts)
    local kept = {}
    for _, t in ipairs(starts) do if now - t < window then kept[#kept + 1] = t end end
    for i = #starts, 1, -1 do starts[i] = nil end
    for i, t in ipairs(kept) do starts[i] = t end
    return #starts < maxStarts
end

function Pure.stripNumericSuffix(name)
    local stripped = string.gsub(name, '%d+$', '')
    stripped = string.gsub(stripped, '%s+$', '')
    return stripped
end

-- known: map key -> { name, x, y, z }. Returns an array of { key, name, x, y, z } whose name matches `filter`
-- and whose key is not in `skipKeys`.
function Pure.filterKnown(known, filter, skipKeys)
    local list = {}
    for key, e in pairs(known) do
        if Pure.nameMatches(e.name, filter) and not (skipKeys and skipKeys[key]) then
            list[#list + 1] = { key = key, name = e.name, x = e.x, y = e.y, z = e.z }
        end
    end
    return list
end

-- Digits of an animation asset id, from either 'rbxassetid://123' or 'http://www.roblox.com/asset/?id=123'.
function Pure.animId(id)
    return string.match(tostring(id or ''), '%d+')
end

-- Enum.AnimationPriority.Core (1000) is the engine's default-animation tier and ranks below Idle.
function Pure.priorityRank(value)
    if value == nil then return -1 end
    if value >= 1000 then return -1 end
    return value
end

-- info: { id, priority (EnumItem.Value), looped, length }
-- cfg:  { minRank, minLength, maxLength, include = {[id]=true}, exclude = {[id]=true}, learned = {[id]=true} }
-- Returns isAttack, reason.
function Pure.isAttackAnimation(info, cfg)
    local id = Pure.animId(info.id)
    if id and cfg.exclude and cfg.exclude[id] then return false, 'excluded' end
    if id and cfg.include and cfg.include[id] then return true, 'listed' end
    if id and cfg.learned and cfg.learned[id] then return true, 'learned' end
    if info.looped then return false, 'looped' end
    if not Pure.isFinite(info.length) or info.length < cfg.minLength or info.length > cfg.maxLength then return false, 'length' end
    if Pure.priorityRank(info.priority) < cfg.minRank then return false, 'priority' end
    return true, 'heuristic'
end

-- Counts one attributed hit for an animation id; true once it reaches `threshold`.
function Pure.learnAttack(counts, id, threshold)
    if not id then return false end
    counts[id] = (counts[id] or 0) + 1
    return counts[id] >= threshold
end

-- Is the enemy at (ex, ez) with planar look (lx, lz) pointing toward (tx, tz) within minCos of straight on?
function Pure.isFacing(ex, ez, lx, lz, tx, tz, minCos)
    local dx, dz = tx - ex, tz - ez
    local dl, ll = math.sqrt(dx * dx + dz * dz), math.sqrt(lx * lx + lz * lz)
    if dl < 0.01 or ll < 0.01 then return true end
    return (dx * lx + dz * lz) / (dl * ll) >= minCos
end

-- before/after: { present, transparency, active, y }. A pickup counts as done when the item is gone, hidden,
-- disabled or moved far away.
function Pure.itemChanged(before, after)
    if not after or not after.present then return true, 'gone' end
    if not before then return false end
    if (after.transparency or 0) - (before.transparency or 0) >= 0.5 then return true, 'hidden' end
    if before.active ~= false and after.active == false then return true, 'disabled' end
    if before.y and after.y and math.abs(after.y - before.y) > 20 then return true, 'moved' end
    return false
end

-- 'QuestA, QuestB@Npc Name' -> { { quest = 'QuestA' }, { quest = 'QuestB', npc = 'Npc Name' } }; separators , ; newline.
-- npcTable: the game's NPC table (name -> dialogue tree). Every string under a key `Quest` or `QuestName` is a quest offered by
-- that NPC. Returns an array of { quest, npc } sorted by quest name, one entry per quest (first NPC by name wins).
function Pure.questIndex(npcTable, maxNodes)
    local found, order = {}, {}
    local nodes = 0
    local names = {}
    for npcName in pairs(npcTable) do if type(npcName) == 'string' then names[#names + 1] = npcName end end
    table.sort(names)
    local function walk(value, npcName, depth, seen)
        if depth > 8 or nodes > maxNodes or seen[value] then return end
        seen[value] = true
        for k, v in pairs(value) do
            nodes = nodes + 1
            if (k == 'Quest' or k == 'QuestName') and type(v) == 'string' and v ~= '' and #v <= 60 and not found[v] then
                found[v] = npcName
                order[#order + 1] = v
            end
            if type(v) == 'table' then walk(v, npcName, depth + 1, seen) end
        end
    end
    for _, npcName in ipairs(names) do
        if type(npcTable[npcName]) == 'table' then walk(npcTable[npcName], npcName, 0, {}) end
    end
    table.sort(order)
    local list = {}
    for _, quest in ipairs(order) do list[#list + 1] = { quest = quest, npc = found[quest] } end
    return list
end

-- mode: 'Typed list' | 'Starter set' | 'All discovered'. typed = parseQuestList(...) entries (always kept, first, with their NPC);
-- starter = names; index = Pure.questIndex(...) entries (may be empty when the game could not be read).
function Pure.questPlan(mode, typed, starter, index)
    local out, seen = {}, {}
    local function add(quest, npc)
        if quest and not seen[quest] then
            seen[quest] = true
            out[#out + 1] = { quest = quest, npc = npc }
        end
    end
    local npcOf = {}
    for _, e in ipairs(index) do npcOf[e.quest] = e.npc end
    for _, e in ipairs(typed) do add(e.quest, e.npc or npcOf[e.quest]) end
    if mode == 'Starter set' then
        for _, name in ipairs(starter) do
            if #index == 0 or npcOf[name] then add(name, npcOf[name]) end
        end
    elseif mode == 'All discovered' then
        for _, e in ipairs(index) do
            if not string.find(e.quest, 'PROPOSAL', 1, true) then add(e.quest, e.npc) end
        end
    end
    return out
end

-- Value of a quest's reward table (GameManager.Quests[name].QuestGoodReward). Fragments weigh most, then reputation and Ryo; any
-- other positive number (scrolls, gems) counts a little; Sins is ignored. The weights are my ordering choice, not game data.
function Pure.questScore(reward)
    if type(reward) ~= 'table' then return 0 end
    local weight = { ChakraFragment = 100, ['Chakra Fragments'] = 100, ['Chakra Fragment'] = 100, Ryo = 0.2, Reputation = 3, Acumen = 0.5, Sins = 0 }
    local score = 0
    for key, value in pairs(reward) do
        if type(value) == 'number' then
            local w = weight[key]
            if w == nil then w = 5 end
            score = score + w * value
        end
    end
    return score
end

-- list: { { quest, npc } }; defs: name -> quest definition. Drops quests the game blocks from auto start (when dropBlocked), and
-- orders by reward (stable) when byReward.
function Pure.questOrder(list, defs, byReward, dropBlocked)
    local rows = {}
    for i, entry in ipairs(list) do
        local def = defs[entry.quest]
        if not (dropBlocked and type(def) == 'table' and def.BlockAutoStart == true) then
            rows[#rows + 1] = { entry = entry, i = i, score = byReward and Pure.questScore(type(def) == 'table' and def.QuestGoodReward or nil) or 0 }
        end
    end
    table.sort(rows, function(a, b)
        if a.score ~= b.score then return a.score > b.score end
        return a.i < b.i
    end)
    local out = {}
    for _, row in ipairs(rows) do out[#out + 1] = row.entry end
    return out
end

-- A followed quest that is still Ongoing after `limit` seconds is given up on (0 = never).
function Pure.questExpired(since, now, limit)
    return limit > 0 and since ~= nil and now - since >= limit
end

-- Mission board missions. Event names and texts are from recorder logs (bl_1796470318, bl_1796469555):
--   DataEvent 'addMissionMarker' (Vector3, Vector3) + Notification 'Mission Assigned. Please go to the marker!'
--   DataEvent 'clearMissionMarkers' (the marker goes away when you get near it)
--   Notification 'Mission Completed Successfully!' / 'Mission Failed!'
function Pure.missionClassify(kind, text)
    if kind == 'addMissionMarker' then return 'marker' end
    if kind == 'clearMissionMarkers' then return 'clear' end
    if kind == 'Notification' and type(text) == 'string' then
        local lower = string.lower(text)
        if string.find(lower, 'mission assigned', 1, true) then return 'assigned' end
        if string.find(lower, 'mission completed', 1, true) then return 'completed' end
        if string.find(lower, 'mission failed', 1, true) then return 'failed' end
        -- refusals, texts from bl_1796515563
        if string.find(lower, 'join the village', 1, true) then return 'wrongVillage' end
        if string.find(lower, 'already have a mission', 1, true) then return 'busy' end
        local amount, unit = string.match(lower, 'come back in (%d+) (%a+)')
        if amount then
            local minutes = tonumber(amount)
            if string.sub(unit, 1, 4) == 'hour' then minutes = minutes * 60 elseif string.sub(unit, 1, 3) == 'sec' then minutes = minutes / 60 end
            return 'cooldown', minutes
        end
    end
    return nil
end

-- m = { phase = 'clicked' | 'fight', since, marker, result, refusal }; cfg = { assignWait, maxSeconds }
-- Returns: 'wait' | 'travel' | 'refused' | 'noassign' | 'finish' | 'timeout' | 'fight'
function Pure.missionNext(m, now, cfg)
    if m.result then return 'finish' end
    if m.phase == 'clicked' then
        if m.marker then return 'travel' end
        if m.refusal then return 'refused' end
        if now - m.since >= cfg.assignWait then return 'noassign' end
        return 'wait'
    end
    if cfg.maxSeconds > 0 and now - m.since >= cfg.maxSeconds then return 'timeout' end
    return 'fight'
end

-- GetPlayerList answers a table keyed by user id (as text) whose entries carry Village (bl_1796515563).
function Pure.villageOf(list, userId)
    if type(list) ~= 'table' then return nil end
    local entry = list[tostring(userId)] or list[userId]
    if type(entry) == 'table' and type(entry.Village) == 'string' and entry.Village ~= '' then return entry.Village end
    return nil
end

function Pure.villageMatches(a, b)
    if type(a) ~= 'string' or type(b) ~= 'string' or a == '' or b == '' then return false end
    a, b = string.lower(a), string.lower(b)
    return a == b or string.find(a, b, 1, true) ~= nil or string.find(b, a, 1, true) ~= nil
end

-- Nearest board the script has not been refused by recently. With a village: boards of that village first, then boards that
-- state no village (the server decides), never a board that names another village. boards = { {id, x, y, z, village}, ... }
function Pure.pickBoard(boards, skip, now, ox, oy, oz, village)
    local best, bestD, bestRank
    for _, b in ipairs(boards) do
        if (skip[b.id] or 0) <= now then
            local rank
            if not village or village == '' then
                rank = 1
            elseif b.village and b.village ~= '' then
                rank = Pure.villageMatches(b.village, village) and 1 or nil
            else
                rank = 2
            end
            if rank then
                local d = (b.x - ox) ^ 2 + (b.y - oy) ^ 2 + (b.z - oz) ^ 2
                if not bestRank or rank < bestRank or (rank == bestRank and d < bestD) then best, bestD, bestRank = b, d, rank end
            end
        end
    end
    return best
end

function Pure.parseQuestList(text)
    local list, seen = {}, {}
    for token in string.gmatch(text or '', '[^,;\n]+') do
        local quest, npc = string.match(token, '^%s*(.-)%s*@%s*(.-)%s*$')
        if not quest then quest = string.match(token, '^%s*(.-)%s*$') end
        if quest and quest ~= '' and not seen[quest] then
            seen[quest] = true
            list[#list + 1] = { quest = quest, npc = (npc and npc ~= '') and npc or nil }
        end
    end
    return list
end

-- Pure.parseNameSet is defined once, above: the second copy this file used to
-- carry was identical except that it threw on a non-string argument.

-- '123, 456' -> { ['123'] = true, ['456'] = true }
function Pure.parseIdSet(text)
    local set = {}
    for id in string.gmatch(text or '', '%d+') do set[id] = true end
    return set
end

-- candidates: { x, y, z, hp }. priority 'Nearest' or 'Lowest Health'; maxDistance <= 0 or nil means any.
function Pure.pickTarget(candidates, priority, ox, oy, oz, maxDistance)
    local pool = candidates
    if maxDistance and maxDistance > 0 then
        pool = {}
        for _, c in ipairs(candidates) do
            if Pure.isFinite(c.x) and Pure.isFinite(c.y) and Pure.isFinite(c.z) then
                local dx, dy, dz = c.x - ox, c.y - oy, c.z - oz
                if math.sqrt(dx * dx + dy * dy + dz * dz) <= maxDistance then pool[#pool + 1] = c end
            end
        end
    end
    if priority == 'Lowest Health' then
        local best
        for _, c in ipairs(pool) do
            if Pure.isFinite(c.hp) and Pure.isFinite(c.x) and Pure.isFinite(c.y) and Pure.isFinite(c.z)
                and (not best or c.hp < best.hp) then
                best = c
            end
        end
        if best then return best end
    end
    return (Pure.pickNearest(pool, ox, oy, oz))
end

-- Angle in degrees between a look direction and the direction to a point.
-- Both vectors are given component-wise so this needs no Roblox types.
-- A degenerate vector answers 180: never inside a cone.
function Pure.angleBetween(lx, ly, lz, dx, dy, dz)
    local ll = math.sqrt(lx * lx + ly * ly + lz * lz)
    local dl = math.sqrt(dx * dx + dy * dy + dz * dz)
    if not (Pure.isFinite(ll) and Pure.isFinite(dl)) or ll < 1e-6 or dl < 1e-6 then return 180 end
    local cos = (lx * dx + ly * dy + lz * dz) / (ll * dl)
    if cos > 1 then cos = 1 elseif cos < -1 then cos = -1 end
    return math.deg(math.acos(cos))
end

-- Picks the entry closest to the centre of the cone. candidates carry x, y, z.
-- fovDeg is the half-angle allowed; range is in studs, measured from the eye.
-- Returns entry, angle, distance; nil when nothing qualifies.
function Pure.pickInCone(candidates, ex, ey, ez, lx, ly, lz, fovDeg, range)
    local best, bestAngle, bestDist
    for _, c in ipairs(candidates) do
        if Pure.isFinite(c.x) and Pure.isFinite(c.y) and Pure.isFinite(c.z) then
            local dx, dy, dz = c.x - ex, c.y - ey, c.z - ez
            local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
            if dist <= range then
                local angle = Pure.angleBetween(lx, ly, lz, dx, dy, dz)
                if angle <= fovDeg and (not bestAngle or angle < bestAngle) then
                    best, bestAngle, bestDist = c, angle, dist
                end
            end
        end
    end
    return best, bestAngle, bestDist
end

-- ================================================================
--  METHOD LEDGER, pure half
--  The ledger answers one question: of the several ways to make the game
--  do a thing, which one actually worked on this build. Every attempt is
--  one row: feature, method, tries, wins, the last reason it failed.
--  Nothing here guesses - a method with no tries is unknown, and unknown
--  is ranked above a method that is known to lose, so it still gets a turn.
-- ================================================================

-- When to press, given the game's own ActionTime for the move, the perfect
-- window and how long your input takes to reach the server. The press wants
-- to land in the middle of the window, so it goes up half a window before the
-- hit, and earlier still by the latency. Never negative: 0 means press now.
function Pure.seedDelay(actionTime, window, latency)
    if type(actionTime) ~= 'number' or actionTime ~= actionTime then return nil end
    local w = (type(window) == 'number' and window > 0) and window or 0.25
    local l = (type(latency) == 'number' and latency > 0) and latency or 0
    local delay = actionTime - (w / 2) - l
    if delay < 0 then return 0 end
    return delay
end

Pure.LEDGER_PRIOR = 0.45   -- the score an untried method carries: below a winner, above a loser

-- wins over tries, with the prior standing in while the sample is tiny.
function Pure.methodScore(entry)
    if type(entry) ~= 'table' then return Pure.LEDGER_PRIOR end
    local tries = tonumber(entry.tries) or 0
    local wins = tonumber(entry.wins) or 0
    if tries <= 0 then return Pure.LEDGER_PRIOR end
    -- two pseudo-tries at the prior, so one lucky win does not pin the order
    return (wins + Pure.LEDGER_PRIOR * 2) / (tries + 2)
end

-- Orders method names best-first. `names` keeps its own order for ties, so a
-- ladder written in a sensible order stays sensible until evidence moves it.
function Pure.rankMethods(feature, names, entries)
    local order = {}
    for i, name in ipairs(names) do
        local e = entries and entries[tostring(feature) .. '/' .. tostring(name)]
        order[i] = { name = name, index = i, score = Pure.methodScore(e),
                     tries = (e and tonumber(e.tries)) or 0 }
    end
    table.sort(order, function(a, b)
        if a.score ~= b.score then return a.score > b.score end
        return a.index < b.index
    end)
    local out = {}
    for i, row in ipairs(order) do out[i] = row.name end
    return out
end

-- One merged ledger from a loaded table and the live one. Counts add; the
-- newest reason wins. A row whose build differs is kept, marked, and not
-- counted, because a method that worked on 1669 says nothing about 1695.
function Pure.mergeLedger(loaded, live, build)
    local out = {}
    for _, source in ipairs({ loaded or {}, live or {} }) do
        for key, e in pairs(source) do
            if type(e) == 'table' then
                local row = out[key]
                if not row then
                    row = { feature = e.feature, method = e.method, tries = 0, wins = 0,
                            reason = e.reason, build = e.build, lastWin = e.lastWin, lastFail = e.lastFail }
                    out[key] = row
                end
                local sameBuild = (e.build == nil) or (build == nil) or (e.build == build)
                if sameBuild then
                    row.tries = row.tries + (tonumber(e.tries) or 0)
                    row.wins = row.wins + (tonumber(e.wins) or 0)
                    row.build = build or e.build
                else
                    row.stale = true
                end
                if e.reason ~= nil then row.reason = e.reason end
                if e.lastWin ~= nil then row.lastWin = e.lastWin end
                if e.lastFail ~= nil then row.lastFail = e.lastFail end
                row.feature = row.feature or e.feature
                row.method = row.method or e.method
            end
        end
    end
    return out
end

-- A readable table, newest evidence first within each feature.
function Pure.ledgerReport(entries, header)
    local byFeature = {}
    for _, e in pairs(entries or {}) do
        if type(e) == 'table' then
            local f = tostring(e.feature or '?')
            byFeature[f] = byFeature[f] or {}
            local list = byFeature[f]
            list[#list + 1] = e
        end
    end
    local features = {}
    for f in pairs(byFeature) do features[#features + 1] = f end
    table.sort(features)
    local lines = {}
    if header then lines[#lines + 1] = header end
    for _, f in ipairs(features) do
        local list = byFeature[f]
        table.sort(list, function(a, b)
            local sa, sb = Pure.methodScore(a), Pure.methodScore(b)
            if sa ~= sb then return sa > sb end
            return tostring(a.method) < tostring(b.method)
        end)
        lines[#lines + 1] = f
        for _, e in ipairs(list) do
            local tries = tonumber(e.tries) or 0
            local wins = tonumber(e.wins) or 0
            local verdict
            if tries == 0 then verdict = 'untried'
            elseif wins == 0 then verdict = 'never worked'
            elseif wins == tries then verdict = 'works'
            else verdict = string.format('%d of %d', wins, tries) end
            local note = e.reason and (' - ' .. tostring(e.reason)) or ''
            if e.stale then note = note .. ' [recorded on another build]' end
            lines[#lines + 1] = string.format('   %-26s %-13s%s', tostring(e.method), verdict, note)
        end
    end
    if #lines == (header and 1 or 0) then lines[#lines + 1] = 'nothing recorded yet' end
    return table.concat(lines, '\n')
end

-- The one-line verdict a feature shows: the method it is using, or that
-- every method it knows has been tried and none of them landed.
function Pure.ledgerVerdict(feature, names, entries)
    local tried, winner = 0, nil
    for _, name in ipairs(names or {}) do
        local e = entries and entries[tostring(feature) .. '/' .. tostring(name)]
        if e and (tonumber(e.tries) or 0) > 0 then
            tried = tried + 1
            if (tonumber(e.wins) or 0) > 0 and not winner then winner = name end
        end
    end
    if winner then return 'using ' .. winner, winner end
    if #(names or {}) > 0 and tried >= #names then
        return 'every method tried, none landed on this build', nil
    end
    return 'still finding a method', nil
end

-- ---------------- drop feed: pure parts ----------------
-- Diff two inventory-count snapshots (item name -> total held). Returns the
-- items whose total rose, as { name, gained, total }, biggest gain first.
function Pure.inventoryGains(before, after)
    local gains = {}
    for name, now in pairs(after) do
        local was = before[name] or 0
        if now > was then
            gains[#gains + 1] = { name = name, gained = now - was, total = now }
        end
    end
    table.sort(gains, function(a, b) return a.gained > b.gained end)
    return gains
end

-- Build the Discord embed for a batch of gains. info(name) -> { category, icon }
-- or nil. ctx carries the character and server lines. Mirrors the Zero Hub
-- layout: a title, the item lines, then Character / Server / Session fields.
function Pure.dropEmbed(gains, info, ctx)
    ctx = ctx or {}
    if #gains == 0 then return nil end
    local title
    if #gains == 1 then
        title = string.format('Got %s', gains[1].name)
    else
        local total = 0
        for _, g in ipairs(gains) do total = total + g.gained end
        title = string.format('Got %d items', total)
    end
    local lines = {}
    for _, g in ipairs(gains) do
        local meta = info and info(g.name) or nil
        local cat = meta and meta.category and (' · ' .. meta.category) or ''
        lines[#lines + 1] = string.format('**%s** x%d%s · you have %d', g.name, g.gained, cat, g.total)
    end
    local fields = {}
    if ctx.character then fields[#fields + 1] = { name = 'Character', value = ctx.character, inline = false } end
    if ctx.server then fields[#fields + 1] = { name = 'Server', value = ctx.server, inline = false } end
    if ctx.session then fields[#fields + 1] = { name = 'Session', value = ctx.session, inline = false } end
    -- the newest single gain carries the thumbnail, the way their feed shows the item art
    local thumb
    local firstMeta = info and info(gains[1].name) or nil
    if firstMeta and firstMeta.icon then thumb = { url = firstMeta.icon } end
    local embed = {
        title = title,
        description = (ctx.source and (ctx.source .. '\n\n') or '') .. table.concat(lines, '\n'),
        color = ctx.color or 3066993,
        fields = fields,
    }
    if thumb then embed.thumbnail = thumb end
    if ctx.footer then embed.footer = { text = ctx.footer } end
    return { embeds = { embed } }
end

-- ==== checks ====

assert(math.abs(Pure.angleBetween(0,0,-1, 0,0,-10)) < 1e-9, "straight ahead is 0 deg")
assert(math.abs(Pure.angleBetween(0,0,-1, 0,0,10) - 180) < 1e-9, "behind is 180 deg")
assert(math.abs(Pure.angleBetween(0,0,-1, 10,0,-10) - 45) < 1e-6, "45 deg")
assert(Pure.angleBetween(0,0,0, 1,0,0) == 180, "degenerate look is never in a cone")
assert(Pure.angleBetween(0,0,-1, 0,0,0) == 180, "degenerate direction is never in a cone")

local cands = {
    { name = "far ahead",  x = 0,  y = 0, z = -200 },
    { name = "near wide",  x = 40, y = 0, z = -40 },
    { name = "near ahead", x = 2,  y = 0, z = -30 },
    { name = "behind",     x = 0,  y = 0, z = 50 },
}
local pick, angle, dist = Pure.pickInCone(cands, 0,0,0, 0,0,-1, 40, 150)
assert(pick and pick.name == "near ahead", "closest to the cone centre wins, not the nearest")
assert(angle < 5 and math.abs(dist - math.sqrt(2*2+30*30)) < 1e-6, "angle and distance reported")
assert(Pure.pickInCone(cands, 0,0,0, 0,0,-1, 1, 150) == nil, "a cone tighter than every target picks nothing")
assert(Pure.pickInCone({ cands[1] }, 0,0,0, 0,0,-1, 40, 150) == nil, "out of range is skipped")
assert(Pure.pickInCone({}, 0,0,0, 0,0,-1, 40, 150) == nil, "empty list picks nothing")
assert(Pure.pickInCone({ { x = 0/0, y = 0, z = -10 } }, 0,0,0, 0,0,-1, 40, 150) == nil, "non-finite candidate is skipped")
assert(select(1, Pure.pickInCone(cands, 0,0,0, 0,0,1, 40, 150)).name == "behind", "looking the other way picks the one behind")

assert(Pure.parseNameSet(12) ~= nil, "parseNameSet tolerates a number")
local set = Pure.parseNameSet("Orange, Frosty Pear ; Gold Ring")
assert(set["orange"] and set["frosty pear"] and set["gold ring"], "names lowered and trimmed")
assert(Pure.nameHasAny("Frosty Pear 3", set) == true, "name match")
assert(Pure.nameHasAny("Apple", set) == false, "no false match")
-- ==== method ledger ====
assert(math.abs(Pure.methodScore(nil) - Pure.LEDGER_PRIOR) < 1e-9, "no row at all scores the prior")
assert(math.abs(Pure.methodScore({ tries = 0, wins = 0 }) - Pure.LEDGER_PRIOR) < 1e-9, "an untried method scores the prior")
assert(Pure.methodScore({ tries = 4, wins = 4 }) > Pure.LEDGER_PRIOR, "a method that always worked outranks an untried one")
assert(Pure.methodScore({ tries = 4, wins = 0 }) < Pure.LEDGER_PRIOR, "a method that never worked ranks below an untried one")
assert(Pure.methodScore({ tries = 1, wins = 1 }) < Pure.methodScore({ tries = 20, wins = 20 }), "one win is weaker evidence than twenty")

local entries = {
    ["pickup/click"]  = { feature = "pickup", method = "click",  tries = 6, wins = 6, build = 1695 },
    ["pickup/touch"]  = { feature = "pickup", method = "touch",  tries = 5, wins = 0, build = 1695, reason = "no change" },
}
local order = Pure.rankMethods("pickup", { "touch", "prompt", "click" }, entries)
assert(order[1] == "click" and order[2] == "prompt" and order[3] == "touch",
    "winner first, untried second, known loser last")
assert(Pure.rankMethods("pickup", { "a", "b", "c" }, {})[1] == "a", "with no evidence the written order stands")

local verdict, winner = Pure.ledgerVerdict("pickup", { "click", "touch" }, entries)
assert(winner == "click" and verdict:find("using click"), "the verdict names the method that works")
local v2 = Pure.ledgerVerdict("pickup", { "touch" }, entries)
assert(v2:find("none landed"), "all tried and all lost is reported as such")
assert(Pure.ledgerVerdict("pickup", { "click", "touch", "brand new" }, entries):find("using click"),
    "a winner still wins when an untried method is in the ladder")
assert(Pure.ledgerVerdict("quest", { "a" }, entries):find("still finding"), "an untouched feature says so")

local merged = Pure.mergeLedger(
    { ["pickup/click"] = { feature = "pickup", method = "click", tries = 3, wins = 3, build = 1695 },
      ["pickup/old"]   = { feature = "pickup", method = "old",   tries = 9, wins = 9, build = 1669 } },
    { ["pickup/click"] = { feature = "pickup", method = "click", tries = 2, wins = 1, build = 1695,
                           reason = "no change" } },
    1695)
assert(merged["pickup/click"].tries == 5 and merged["pickup/click"].wins == 4, "same-build counts add up")
assert(merged["pickup/click"].reason == "no change", "the newest reason is the one kept")
assert(merged["pickup/old"].tries == 0 and merged["pickup/old"].stale == true,
    "a row from another build is kept, marked, and not counted")

local report = Pure.ledgerReport(entries, "header line")
assert(report:find("header line") and report:find("pickup"), "the report carries the header and the feature")
assert(report:find("works") and report:find("never worked"), "the report says plainly which is which")
assert(Pure.ledgerReport({}, nil):find("nothing recorded yet"), "an empty ledger says so")
-- ==== the game's own hit timings ====
-- KunaiSlash1 carries ActionTime 0.12 (gm L43704) and the window is 0.25,
-- so with no latency the press goes up 5ms before the hit would land
assert(math.abs(Pure.seedDelay(0.12, 0.25, 0) - 0) < 1e-9, 'a hit inside half a window means press now')
assert(math.abs(Pure.seedDelay(0.5, 0.25, 0) - 0.375) < 1e-9, 'half a window before the hit')
assert(math.abs(Pure.seedDelay(0.5, 0.25, 0.08) - 0.295) < 1e-9, 'latency moves the press earlier')
assert(Pure.seedDelay(0.1, 0.25, 0.2) == 0, 'never negative: press now')
assert(Pure.seedDelay(nil, 0.25, 0) == nil, 'no ActionTime, no seed')
assert(Pure.seedDelay(0/0, 0.25, 0) == nil, 'a non-number ActionTime is refused')
assert(math.abs(Pure.seedDelay(0.5, nil, 0) - 0.375) < 1e-9, 'a missing window falls back to the dumped 0.25')
-- ==== drop feed ====
local before = { ['Spark Gem'] = 2, ['Kunai'] = 1 }
local after  = { ['Spark Gem'] = 5, ['Kunai'] = 1, ['Life Up Fruit'] = 1 }
local gains = Pure.inventoryGains(before, after)
assert(#gains == 2, 'two items rose')
assert(gains[1].name == 'Spark Gem' and gains[1].gained == 3 and gains[1].total == 5, 'biggest gain first, with totals')
assert(Pure.inventoryGains(after, after) == nil or #Pure.inventoryGains(after, after) == 0, 'no change, no gains')
local info = function(name)
    if name == 'Life Up Fruit' then return { category = 'Food', icon = 'https://img/9632' } end
    if name == 'Spark Gem' then return { category = 'Gems', icon = 'https://img/spark' } end
    return nil
end
local single = Pure.dropEmbed({ { name = 'Life Up Fruit', gained = 1, total = 1 } }, info, { source = 'From Yazu Farm', character = 'Ayrui · Age 22', server = '17/20 players' })
assert(single.embeds[1].title == 'Got Life Up Fruit', 'single title wrong')
assert(single.embeds[1].thumbnail.url == 'https://img/9632', 'single thumbnail missing')
assert(single.embeds[1].description:find('Food', 1, true), 'category missing from line')
assert(#single.embeds[1].fields == 2, 'character + server fields')
local multi = Pure.dropEmbed(gains, info, {})
assert(multi.embeds[1].title == 'Got 4 items', 'multi title should sum the gains (3+1)')
assert(multi.embeds[1].thumbnail.url == 'https://img/spark', 'multi thumbnail = newest/biggest gain')
assert(Pure.dropEmbed({}, info, {}) == nil, 'empty batch produces no embed')
print('drop feed pure checks passed')

print("bloodlines pure checks passed")


