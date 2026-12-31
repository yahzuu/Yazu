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

--- A name filter as a comma string, whatever shape the control gave it.
--- A text input hands over a string; a multi-select dropdown hands over an
--- array of strings, and some builds hand over a { [name] = true } set. All
--- three have to reach Pure.nameMatches as one comma list. Pure.
function Pure.asFilter(value)
    if value == nil then return '' end
    if type(value) == 'string' then return value end
    if type(value) ~= 'table' then return tostring(value) end
    local out = {}
    for key, entry in pairs(value) do
        if type(key) == 'number' then
            if type(entry) == 'string' and entry ~= '' then out[#out + 1] = entry end
        elseif entry == true and type(key) == 'string' and key ~= '' then
            out[#out + 1] = key
        end
    end
    table.sort(out)
    return table.concat(out, ', ')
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


-- The periodic session report. Zero Hub keeps the same shape in its own
-- webhook_session file: counters plus an item-by-name tally, which is what
-- makes the report readable as "what did this session actually earn".
-- @param stats { minutes, items, itemsBy, deaths, bosses, ageGained, lifeGained }
-- @param info  itemInfo(name) -> { category, icon } or nil
-- @param ctx   same context table the drop embed uses
function Pure.sessionEmbed(stats, info, ctx)
    stats = stats or {}
    ctx = ctx or {}
    local rows = {}
    for name, count in pairs(stats.itemsBy or {}) do
        rows[#rows + 1] = { name = name, count = count }
    end
    table.sort(rows, function(a, b)
        if a.count == b.count then return a.name < b.name end
        return a.count > b.count
    end)

    local shown, lines = 0, {}
    for _, row in ipairs(rows) do
        shown = shown + 1
        if shown > 24 then break end
        local meta = info and info(row.name) or nil
        local cat = meta and meta.category and (' · ' .. meta.category) or ''
        lines[#lines + 1] = string.format('**%s** x%d%s', row.name, row.count, cat)
    end
    if #rows > 24 then
        lines[#lines + 1] = string.format('_and %d more_', #rows - 24)
    end
    if #lines == 0 then
        lines[1] = '_Nothing picked up yet._'
    end

    local fields = {}
    local function field(name, value)
        if value ~= nil and value ~= '' then
            fields[#fields + 1] = { name = name, value = tostring(value), inline = true }
        end
    end
    field('Running', string.format('%dm', math.floor(tonumber(stats.minutes) or 0)))
    field('Items', tostring(math.floor(tonumber(stats.items) or 0)))
    field('Kinds', tostring(#rows))
    field('Deaths', tostring(math.floor(tonumber(stats.deaths) or 0)))
    if stats.ageGained then field('Age gained', string.format('%+d', stats.ageGained)) end
    if stats.lifeGained then field('Life Force', string.format('%+d', stats.lifeGained)) end

    local bosses = {}
    for name, count in pairs(stats.bosses or {}) do
        bosses[#bosses + 1] = string.format('%s x%d', name, count)
    end
    table.sort(bosses)
    if #bosses > 0 then
        fields[#fields + 1] = { name = 'Bosses', value = table.concat(bosses, ', '), inline = false }
    end
    if ctx.character then fields[#fields + 1] = { name = 'Character', value = ctx.character, inline = false } end
    if ctx.server then fields[#fields + 1] = { name = 'Server', value = ctx.server, inline = false } end

    local embed = {
        title = 'Session report',
        description = table.concat(lines, '\n'),
        color = ctx.color or 5793266,
        fields = fields,
    }
    if ctx.footer then embed.footer = { text = ctx.footer } end
    return { embeds = { embed } }
end

return function(State, Tabs, Services, Library)

State.BloodlinesPure = Pure

local Players          = Services.Players
local RunService       = Services.RunService
local UserInputService = Services.UserInputService
local ReplicatedStorage = Services.ReplicatedStorage
local LocalPlayer      = Services.LocalPlayer
local Lighting         = game:GetService('Lighting')
local CoreGui          = game:GetService('CoreGui')
local HttpService       = game:GetService('HttpService')


-- ================================================================
--  BUILD CONFIG
--  Source for every entry: user dump unless stated. Instance names and
--  string arguments only; this game exposes no addresses to a Lua client.
-- ================================================================

local BUILD = {
    StateCache = nil,                      -- runtime scratch, see clientState
    StateFrom = 'not looked for yet',      -- runtime scratch, see clientState
    PlaceId      = 10266164381,   -- dump header; also old MAIN_PLACE_ID
    PlaceVersion = 1695,          -- dump header; informational check only

    EventsFolder = 'Events',      -- ReplicatedStorage.Events (dump remotes section)
    DataEvent    = 'DataEvent',   -- RemoteEvent (dump remotes section)
    UnreliableEvent = 'UnreliableRemoteEvent', -- UnreliableRemoteEvent, same folder (1695 remotes section)

    -- The client's own state table and the player's data table, both in the
    -- executor-visible global environment. CONFIRMED in the 1695 env section.
    ClientGlobal = 'v',           -- _G.v, 165 fields, set at ClientGui.LocalScript L525
    DataGlobal   = 'Data',        -- _G.Data, 235 fields (Bloodline, Village, Ryo, Chakra, mastery XP, ...)
    SettingsRoot = 'Settings',    -- ReplicatedStorage.Settings.<PlayerName>, from _G.v.Settings' dumped path

    -- Aim point. The client sends this every Heartbeat its mouse point moves;
    -- the server keeps it, so skills that read the stored point follow it.
    -- Call site: ClientGui.LocalScript L16743.
    MouseAction = 'UpdateMousePosition',

    NPCValueName = 'NPC',         -- StringValue child of every NPC model (dump mobs section)
    NPCCombat    = 'Combat',      -- seen on Barbarit The Rose and Lavarossa
    NPCDialog    = 'Dialog',      -- seen on town NPCs

    ChakraPoints  = 'ChakraPoints',  -- Workspace Model, 24 children (dump oldrefs); PointName StringValue per child (old file, UNVERIFIED)
    MissionBoards = 'Mission Boards',-- Workspace folder; Mission Board model has Mission.ClickDetector (dump interactables)
    KillBrickNames = { 'LavarossaVoid', 'Void' }, -- Workspace parts, FOUND in dump oldrefs

    BanMeAction      = 'banme',      -- DataEvent:FireServer("BanMe", reason); client anti-cheat, call sites L9731 L13643 L18476 L19711 L19897 L21789
    FallDamageAction = 'takedamage', -- DataEvent:FireServer("TakeDamage", amount); client-reported, call site L7462

    WalkSpeedBanThreshold = 110,     -- client reports BanMe "Offense 1C" at WalkSpeed >= 110 (call site L18475)

    -- Melee call as it appears at call sites L7869 and L7950:
    --   DataEvent:FireServer("CheckMeleeHit", nil, "NormalAttack", v.Running, 4)
    -- UNVERIFIED in game. The meaning of the trailing 4 and whether the server
    -- also needs an equipped weapon or animation is unknown.
    MeleeAction = 'CheckMeleeHit',
    MeleeType   = 'NormalAttack',
    MeleeTrailing = 4,

    -- Block remotes, call sites L9275 and L1643/L11002 (dump 2). UNVERIFIED: the meaning of the 3,
    -- the timing of the perfect-block window, and what the server needs besides this call.
    DataFunction   = 'DataFunction',   -- RemoteFunction (dump remotes section)
    -- DEAD in 1695: the literal "Block" is in none of the 1381 dumped scripts.
    -- Kept so the parry spy can still recognise it if the name comes back, but
    -- nothing calls it: BlockStartKnown is what gates raising a block.
    BlockAction      = 'Block',
    BlockArg         = 3,
    BlockStartKnown  = false,          -- set true again only when a live recording shows the real start call
    EndBlockAction   = 'EndBlock',     -- DataFunction:InvokeServer("EndBlock"), L1927 and L12706 (CONFIRMED 1695)
    -- Chakra points. CONFIRMED from rin's own captured traffic in the
    -- 2026-12-28 attack-table session: both are InvokeServer, both took
    -- the ChakraPoint model itself as their only argument, and both
    -- answered true.
    --     ChakraPointUnlock("<Model Workspace.ChakraPoints.ChakraPoint>") -> true
    --     ChakraPointSit("<Model Workspace.ChakraPoints.ChakraPoint>")    -> true
    ChakraUnlockAction = 'ChakraPointUnlock',
    ChakraSitAction    = 'ChakraPointSit',
    -- The client's own block state, for the parry logic to read instead of guessing.
    ClientBlocking       = 'Blocking',          -- _G.v.Blocking
    ClientBlockCooldown  = 'BlockCooldown',     -- _G.v.BlockCooldown
    ClientBlockStartCd   = 'BlockStartCooldown',-- _G.v.BlockStartCooldown

    -- Replicated per-NPC state (dump 2 tree): Workspace NPC model -> Settings folder.
    SettingsFolder        = 'Settings',
    SettingsMeleeCooldown = 'MeleeCooldown',   -- BoolValue
    SettingsCurrentSkill  = 'CurrentSkill',    -- StringValue
    SettingsStatusFlags   = { 'Stunned', 'Blocking', 'Knocked', 'Invincible', 'HyperArmour', 'canPerfectBlock', 'ParryStun' }, -- BoolValues

    ItemDetectorName = 'ItemDetector', -- ClickDetector, MaxActivationDistance 12. 1695 tree: Seaweed x4, Gloweed, Sealing Bells, Training Bells, Frosty Cratos.Bracelet uses "Detector" instead
    MissionModelName = 'Mission',      -- Mission Boards.<board>.Mission, attributes Mission and Village (dump 2 tree)
    MissionAssignWait = 8,            -- seconds to wait for addMissionMarker after clicking the board (assumption; the log shows ~0.1-0.3 s)
    MissionStayRadius = 90,           -- studs from the marker before the script goes back (assumption)

    -- Grip / carry: DataEvent:FireServer("Grip") L7219 and ("Carry") L7234, no arguments. The client precondition at L7218
    -- reads the LOCAL player's Settings (MeleeCooldown false, Gripping "None", Stunned false, ...); where that folder lives is UNVERIFIED.
    GripAction           = 'Grip',
    GripNone             = 'None',          -- Settings.Gripping is "None" when idle (dump 2 tree)
    SettingsGripping     = 'Gripping',      -- StringValue (dump 2 tree)
    SettingsBeingGripped = 'BeingGripped',  -- BoolValue (dump 2 tree)
    SettingsKnocked      = 'Knocked',       -- BoolValue (dump 2 tree)

    -- Quests: DataFunction:InvokeServer("GetQuestProgress", name[, "DontComplete"]) L6827 / L8810 returns (status, extra);
    -- status "Start" leads to InvokeServer("StartQuest", name, 2) at L6831-6832. Other statuses are UNKNOWN (logged at run time).
    -- SEEN in recordings bl_1796469555 (PlaceVersion 1672): the game asks GetQuestProgress(name, "DontComplete") first, about 4 s later
    -- GetQuestProgress(name), and for a startable quest StartQuest(name, 2) right after; one quest at a time. Answers seen:
    -- "Start" (can be started), "Ongoing", "FinishedGood" (extra "Initial"). Quests seen: Flower Bouquet, Combat Training, Parkour Training.
    QuestProbeArg       = 'DontComplete',
    QuestStatusOngoing  = 'Ongoing',
    QuestFinishedPrefix = 'Finished',
    QuestPaceSeconds    = 4,      -- the game's own gap between the probe and the start (4.2 s in the recording)
    QuestRepeatAfter    = 120,    -- seconds before a finished quest may be looked at again (uncalibrated)
    QuestMaxStartsPerHour = 12,   -- uncalibrated safety cap
    -- Starter set. Names are quest names from your GameManager dumps (BL_Quests_*.txt); which ones to include comes from the study
    -- notes: quests the hubs repeat (Wraps, Sharkman, InnKeeper, Slowcoach, Avalanche, Chakra Crops, Samurai's Retribution,
    -- Damsel, Flower Bouquet, Training Bells = Parkour Training) and the repeatable NPCs in B12 (Jobless Farmer, Notorious
    -- Negotiator, Sword Of Mello, Frosty Facilitator). Each name is checked against the live game before it is used.
    StarterQuests = { 'Combat Training', 'Parkour Training', 'Flower Bouquet', 'Bracelet Retrieval', 'Wraps Retrieval',
        'Quenching Thirst', "InnKeeper's Reunion", 'A Run For Your Life', 'Avalanche', 'Search For The Chakra Crops',
        "Samurai's Retribution", 'Hostage Retrieval', 'Hostage Retrieval 2' },
    QuestProgressAction = 'GetQuestProgress',
    QuestStartAction    = 'StartQuest',
    QuestStartArg       = 2,
    QuestStatusStart    = 'Start',

    -- Loot. DataEvent "PickUp" is DEAD in 1695: the string appears in no script.
    -- What the 1695 tree shows instead, on every harvest item, is a Script of
    -- its own named "PickUp" sitting next to a ClickDetector named
    -- "ItemDetector" and a NumberValue "SpawnTime" (seen on Sealing Bells,
    -- Training Bells, Seaweed, Gloweed). So a pickup is a click, not a call.
    PickUpAction      = nil,
    PickUpArg         = nil,
    ItemPickupScript  = 'PickUp',      -- Script child; its presence marks a pickable item
    ItemSpawnTimeName = 'SpawnTime',   -- NumberValue, os.time() when the item spawned
    LootIdName        = 'ID',
    LootActiveName    = 'Active',

    -- Player list: DataFunction:InvokeServer("GetPlayerList") with no further arguments, called by the game's own
    -- ClientGui.LocalScript about every 11 s. SEEN in recordings bl_1796469555 / bl_1796470318 (PlaceVersion 1672): the answer is a
    -- table keyed by the UserId as a string, each entry { ID, RealName (Roblox name), GameName, Clan, ClanLeader, Village, Rank, Title,
    -- Ironline }; Clan is "" for players without one. Rank is missing for some entries. The script only reads the game's own answer.
    PlayerListAction = 'GetPlayerList',

    -- Bloodline of a player: one boolean attribute on the CHARACTER, true for exactly one of these names. SEEN in recordings
    -- bl_1796469555 / bl_1796470318 (PlaceVersion 1672): 40 players over 333 snapshots, never more than one of them true at once, and your own
    -- bloodline (Uzumaki) among them. Only these eight were seen; a bloodline not in the list shows as "?" until its name is added.
    -- Character attributes that were true in your recordings/probes: Haruno, Uzumaki, Zetsu, Senju, Chinoike, Lee, Gaara,
    -- Otsutsuki (recordings), Hyuga (player probe). Hoshigaki comes from the client script (u5.Bloodline == "Hoshigaki"),
    -- not from an attribute seen on a player: UNVERIFIED as an attribute name.
    Bloodlines = { 'Haruno', 'Uzumaki', 'Zetsu', 'Senju', 'Chinoike', 'Lee', 'Gaara', 'Otsutsuki', 'Hyuga', 'Hoshigaki' },
    -- Boolean character attributes seen that are NOT bloodlines (probes, client script). Any other true boolean is shown as Name*.
    NonBloodlineFlags = { 'isRaining', 'Jumped', 'otsuAnimations', 'NightGuy' },

    FruitsFunction   = 'NearbyFruitsPlease',   -- DataFunction:InvokeServer, L15336 in 1695; returns instances or false
    TrinketsFunction = 'NearbyTrinketsPlease', -- same shape, L15392 in 1695
    -- The game keeps both answers in its own state table, so they can be read
    -- without sending anything. CONFIRMED in the 1695 env section:
    -- v.myFruits held 18 MeshParts (Orange, Frosty Pear, ...), v.myTrinkets 3
    -- (Gold Ring, Workspace.Gold Bracelet, Workspace.Silver Bracelet).
    ClientFruits   = 'myFruits',
    ClientTrinkets = 'myTrinkets',

    -- Client-side cooldown flags in _G.v (1695 env section). Clearing them only
    -- changes what this client will let you ask for; the server keeps its own.
    CooldownFields = { 'pickUpCooldown', 'DropCooldown', 'GripCooldown', 'DashCooldown', 'KeyCooldown',
        'RingCooldown', 'AccessoryCooldown', 'ShortCooldown', 'AilmentCooldown', 'CarryCooldown',
        'ExtractionCooldown', 'DebrisCooldown', 'ChakraFeetCooldown', 'commandCooldown' },

    -- Multi-jump fields in _G.v, with the values the client starts them at
    -- (L510-515): JumpInterval 0.6, DoubleJumpMultiplier 1.6, TripleJumpMultiplier 1.6.
    JumpFields = { canDoubleJump = 'canDoubleJump', hasDoubleJumped = 'hasDoubleJumped',
        canTripleJump = 'canTripleJump', hasTripleJumped = 'hasTripleJumped' },

    -- Fall damage is computed on the client and reported with TakeDamage, so
    -- these two fields decide whether it happens at all (1695 env section).
    FallBeginField = 'Fall_Damage_Begin',
    FallScaleField = 'Fall_Damage_Scale',

    -- Walk speed is restored from v.OriginSpeed by the client itself in several
    -- places (for example L3942 and L12702), which is why a speed feature has to
    -- write that field as well as the Humanoid. OriginSpeed was 16 in the dump,
    -- OriginJump 50.
    OriginSpeedField = 'OriginSpeed',
    OriginJumpField  = 'OriginJump',

    -- The client's own precondition for a melee swing, copied from L4693 and
    -- L11825. Every one of these must hold or the game itself would not swing.
    AttackGate = { skill = 'CurrentSkill', melee = 'MeleeCooldown', heavy = 'HeavyCooldown',
        stunned = 'Stunned', blocking = 'Blocking', gripping = 'Gripping' },
    MeleeHeavyType = 'HeavyAttack',   -- L4718: FireServer("CheckMeleeHit", "Ground", "HeavyAttack", nil, 4)
    MeleeStanceGround = 'Ground',
    MeleeStanceAir    = 'Air',
    MeditateAction      = 'meditate',      -- L13864
    ReleaseSkillAction  = 'ReleaseSkill',  -- L12557 / L12610
    StopChargingAction  = 'StopCharging',  -- L12700
    StartSkillAction    = 'startSkill',    -- L4715
    FallKillAction = 'killme',             -- DataEvent:FireServer("KillMe"), single call site L7467 inside the fall damage branch

    StreamingMinRadius = 128,              -- StreamingEnabled true, min 128, target 1024 (dump session section)

    ServerListBase  = 'https://games.roblox.com/v1/games/',       -- UNVERIFIED, written from memory
    ServerListQuery = '/servers/Public?sortOrder=Asc&excludeFullGames=true&limit=100',  -- UNVERIFIED, written from memory
    ReexecUrl       = 'https://raw.githubusercontent.com/yahzuu/Yazu/main/main.lua', -- repo base is main.lua line 6; the file name main.lua is assumed

    -- Positions copied from the dump. Combat and item entries are where the object was when dumped; they only
    -- seed the travel-back list until the real positions are seen. Dialog NPCs come from the mobs section.
    Seeds = {
        items = {
            { name = 'Gloweed', x = -1404.81591796875, y = -192.75, z = -1067.6673583984375 },       -- dump 2 interactables
            { name = 'Seaweed', x = -391.6672668457031, y = -241.01541137695312, z = -892.29736328125 }, -- dump 2 interactables (1 of 4)
        },
        combat = {
            { name = 'Tairock', x = -147.7118377685547, y = -216.09707641601562, z = -1020.145751953125 }, -- dump 2 mobs section
        },
        npcs = {
        { name = 'Chakra Man', x = 468.4013977050781, y = 27.499998092651367, z = -314.6583557128906 },
        { name = 'Chef', x = -66.23486328125, y = -37.24994659423828, z = -257.8305969238281 },
        { name = 'Choji', x = 554.0623779296875, y = -48.500003814697266, z = -297.2560729980469 },
        { name = 'Crabuto', x = 194.83700561523438, y = -277.9159851074219, z = 243.39999389648438 },
        { name = 'Eldest Elder', x = -671.4281616210938, y = -101.30406188964844, z = -669.37158203125 },
        { name = 'Food Merchant', x = 181.0169219970703, y = -29.526845932006836, z = -424.2516174316406 },
        { name = 'Hyuga Boss', x = -674.8930053710938, y = -358.9648132324219, z = -773 },
        { name = 'Hyuga Elder', x = -703.6235961914062, y = 238.587890625, z = -694.7876586914062 },
        { name = 'InnKeeper', x = -607.9999389648438, y = -188.45001220703125, z = -514 },
        { name = 'Ino', x = -320, y = 91.05500030517578, z = -475.4949951171875 },
        { name = 'Konan, Sorythia\'s Protector', x = 7.533304691314697, y = 4.22499942779541, z = -394.9700012207031 },
        { name = 'Lady Chef', x = -323.4000244140625, y = 107.69999694824219, z = 203.02001953125 },
        { name = 'Lavaroldy', x = -143.3772430419922, y = -115.58303833007812, z = 209.61236572265625 },
        { name = 'Medic', x = -700.9999389648438, y = 238.39598083496094, z = -762.4999389648438 },
        { name = 'Merchant', x = -658.0000610351562, y = -188.4499969482422, z = -423 },
        { name = 'Sorythia Sensei', x = -1.511680006980896, y = 2.0250039100646973, z = -393.9010314941406 },
        { name = 'The Banker', x = -695.07763671875, y = -189.00001525878906, z = -484.9206848144531 },
        { name = 'The Barbarian', x = -598.6497802734375, y = -127.486328125, z = -93.17329406738281 },
        { name = 'The Cunning Collector', x = -630.5000610351562, y = -173.79876708984375, z = -427.5754089355469 },
        { name = 'The Dazzling Dyer', x = 103.510009765625, y = -45.14500427246094, z = -761.5999755859375 },
        { name = 'The Deprived Damsel', x = -893.7832641601562, y = -40.97800827026367, z = 381.4665832519531 },
        { name = 'The Judicious Jailor', x = 126.53296661376953, y = -216.00001525878906, z = 298.4554748535156 },
        { name = 'The Mysterious Man', x = -756.4995727539062, y = 189.34481811523438, z = -786.0000610351562 },
        { name = 'The Poorly Traveller', x = -158.01727294921875, y = 85.80760192871094, z = -807.913330078125 },
        { name = 'The Scarlet Slowcoach', x = 217.11813354492188, y = -45.094017028808594, z = -809.723876953125 },
        { name = 'The Slithering Sannin', x = 87, y = -245.95001220703125, z = 352.71844482421875 },
        { name = 'The Spinebreaker', x = -702.9596557617188, y = -245.9752197265625, z = -214.2881622314453 },
        { name = 'The Stranded Sharkman', x = -93.31368255615234, y = -38.79499053955078, z = -234.1453094482422 },
        { name = 'The Stunning Stylist', x = 103.48999786376953, y = -45.14500427246094, z = -902.4000244140625 },
        { name = 'The Summoner', x = -549.393310546875, y = -223.65000915527344, z = -689.5000610351562 },
        { name = 'The Tempest Tutor', x = -633.9370727539062, y = -120.47472381591797, z = -1154.9969482421875 },
        { name = 'The True Sharkman', x = -1178.31689453125, y = -300.9523010253906, z = 634.732666015625 },
        { name = 'The Useless Kunoichi', x = -580.7518920898438, y = -215.9739990234375, z = 336.0435791015625 },
        { name = 'Undead Cook', x = 35.75, y = -41.80000686645508, z = -249.75 },
        },
    },
}

local MAX_SPEED = BUILD.WalkSpeedBanThreshold - 10

-- ================================================================
--  PLACE AND REMOTE VALIDATION
-- ================================================================

if game.PlaceId ~= BUILD.PlaceId then return end

if game.PlaceVersion ~= BUILD.PlaceVersion then
    Library:Notify('Bloodlines: built for PlaceVersion ' .. BUILD.PlaceVersion .. ', this server is ' .. tostring(game.PlaceVersion) .. '. Re-run the dumper if features misbehave.', 8)
end

local Tab = Tabs.bloodlines
if not Tab then
    warn('[Yazu] bloodlines tab missing')
    return
end

local function resolveDataEvent()
    local folder = ReplicatedStorage:FindFirstChild(BUILD.EventsFolder)
    local remote = folder and folder:FindFirstChild(BUILD.DataEvent)
    if remote and remote:IsA('RemoteEvent') then return remote end
    return nil
end

local DataEvent = resolveDataEvent()
if not DataEvent then
    Library:Notify('Bloodlines: ReplicatedStorage.Events.DataEvent not found; remote features are disabled', 8)
end

local function resolveDataFunction()
    local folder = ReplicatedStorage:FindFirstChild(BUILD.EventsFolder)
    local remote = folder and folder:FindFirstChild(BUILD.DataFunction)
    if remote and remote:IsA('RemoteFunction') then return remote end
    return nil
end

local DataFunction = resolveDataFunction()
if not DataFunction then
    Library:Notify('Bloodlines: ReplicatedStorage.Events.DataFunction not found; Auto Parry is disabled', 8)
end

-- The aim point goes out on its own UnreliableRemoteEvent in the same folder.
local function resolveUnreliable()
    local folder = ReplicatedStorage:FindFirstChild(BUILD.EventsFolder)
    local remote = folder and folder:FindFirstChild(BUILD.UnreliableEvent)
    if remote and remote:IsA('UnreliableRemoteEvent') then return remote end
    return nil
end

local Unreliable = resolveUnreliable()
if not Unreliable then
    Library:Notify('Bloodlines: ReplicatedStorage.Events.UnreliableRemoteEvent not found; Aim Point is disabled', 8)
end

-- ================================================================
--  CLEANUP REGISTRY (one path for failed init and Unload)
-- ================================================================

local cleanups = {}
local function onCleanup(fn) cleanups[#cleanups + 1] = fn end
local function runCleanups()
    for i = #cleanups, 1, -1 do pcall(cleanups[i]) end
    cleanups = {}
end
if type(Library.OnUnload) == 'function' then
    Library:OnUnload(runCleanups)
end

local function connect(signal, fn)
    local conn = signal:Connect(fn)
    onCleanup(function() conn:Disconnect() end)
    return conn
end

-- ================================================================
--  NAMECALL HOOK (BanMe and fall damage gates, passive Block spy)
--  State lives in getgenv so a re-run reuses the one installed hook.
-- ================================================================

local genv = (type(getgenv) == 'function' and getgenv()) or _G
local hook = genv.__YazuBloodlinesHook
if not hook then
    hook = { installed = false, blockBan = false, blockFall = false, blockedBans = 0, remote = nil }
    genv.__YazuBloodlinesHook = hook
end
hook.remote = DataEvent
hook.func = DataFunction
hook.unreliable = Unreliable
hook.aim = nil                         -- Vector3 to send in place of the real mouse point, or nil to pass it through
hook.aimSent = hook.aimSent or 0
hook.aimOwner = nil                    -- which feature put that Vector3 there, so no feature clears another's
hook.spy = nil                         -- set by the parry log; called as spy(action, ...) for the game's own InvokeServer calls
hook.playerList, hook.playerListAt = hook.playerList, hook.playerListAt   -- last GetPlayerList answer and when it arrived
hook.reasons = hook.reasons or {}      -- BanMe reason string -> times dropped (at most 20 distinct reasons kept)
hook.reasonKinds = hook.reasonKinds or 0

local function installHook()
    if hook.installed then return true end
    if not DataEvent then return false end
    if type(hookmetamethod) ~= 'function' or type(getnamecallmethod) ~= 'function' then
        Library:Notify('Bloodlines: hookmetamethod/getnamecallmethod missing; BanMe block unavailable', 6)
        return false
    end
    local oldNamecall
    local handler = function(self, ...)
        local method = getnamecallmethod()
        if self == hook.remote and (method == 'FireServer' or method == 'fireServer') then
            local action = ...
            if type(action) == 'string' then
                local lowered = string.lower(action)
                if lowered == BUILD.BanMeAction and hook.blockBan then
                    hook.blockedBans = hook.blockedBans + 1
                    local reason = select(2, ...)
                    local key = type(reason) == 'string' and reason or '(no reason)'
                    if hook.reasons[key] == nil and hook.reasonKinds < 20 then
                        hook.reasons[key] = 0
                        hook.reasonKinds = hook.reasonKinds + 1
                    end
                    if hook.reasons[key] then hook.reasons[key] = hook.reasons[key] + 1 end
                    return nil
                end
                if hook.blockFall and (lowered == BUILD.FallDamageAction or lowered == BUILD.FallKillAction) then
                    return nil
                end
            end
        elseif self == hook.unreliable and (method == 'FireServer' or method == 'fireServer') then
            local action = ...
            if action == BUILD.MouseAction and typeof(hook.aim) == 'Vector3' then
                -- The game sends this every Heartbeat its mouse point moves; the
                -- server keeps the last one. Replacing the argument moves the
                -- stored point without sending anything extra.
                hook.aimSent = hook.aimSent + 1
                if type(setnamecallmethod) == 'function' then pcall(setnamecallmethod, method) end
                return oldNamecall(self, action, hook.aim)
            end
        elseif self == hook.func and (method == 'InvokeServer' or method == 'invokeServer') then
            local action = ...
            if type(action) == 'string' then
                if hook.spy and not (type(checkcaller) == 'function' and checkcaller()) then pcall(hook.spy, ...) end
                if action == BUILD.PlayerListAction then
                    -- keep the game's own answer for the ESP; no extra traffic is sent
                    if type(setnamecallmethod) == 'function' then pcall(setnamecallmethod, method) end
                    local ret = table.pack(oldNamecall(self, ...))
                    if type(ret[1]) == 'table' then hook.playerList, hook.playerListAt = ret[1], os.clock() end
                    return table.unpack(ret, 1, ret.n)
                end
            end
        end
        return oldNamecall(self, ...)
    end
    if type(newcclosure) == 'function' then handler = newcclosure(handler) end
    local ok, result = pcall(hookmetamethod, game, '__namecall', handler)
    if not ok or not result then
        Library:Notify('Bloodlines: namecall hook failed: ' .. tostring(result), 6)
        return false
    end
    oldNamecall = result
    hook.installed = true
    return true
end

onCleanup(function()
    hook.blockBan, hook.blockFall, hook.spy = false, false, nil
    if hook.aimOwner == 'bloodlines' then hook.aim, hook.aimOwner = nil, nil end
end)

-- ================================================================
--  METHOD LEDGER, runtime half
--  Every feature that can be done more than one way goes through here.
--  A method is tried, the result is observed, and the row is written down:
--  feature, method, tries, wins, the last reason. The ledger survives the
--  session in Yazu/bloodlines_methods.json and orders the next run's ladder
--  best-first, so a feature that broke on a game update finds the way that
--  still works instead of repeating the one that stopped.
--
--  Nothing in here decides whether a method "should" work. The game answers
--  that, and the answer is written down as it came.
-- ================================================================

local LEDGER_FOLDER = 'Yazu'
local LEDGER_FILE   = 'Yazu/bloodlines_methods.json'
local LEDGER_TEXT   = 'Yazu/bloodlines_methods.txt'

local ledger = {
    entries = {},            -- "feature/method" -> row
    loaded  = false,
    dirty   = false,
    trail   = {},            -- the running narrative, newest last
    autosave = true,
}

local function ledgerTrail(text)
    local trail = ledger.trail
    trail[#trail + 1] = string.format('[%s] %s', os.date('%H:%M:%S'), tostring(text))
    if #trail > 600 then table.remove(trail, 1) end
end

local function ledgerRow(feature, method)
    local key = tostring(feature) .. '/' .. tostring(method)
    local row = ledger.entries[key]
    if not row then
        row = { feature = tostring(feature), method = tostring(method), tries = 0, wins = 0,
                build = BUILD.PlaceVersion }
        ledger.entries[key] = row
    end
    return row
end

-- The only way a row ever changes.
local function ledgerRecord(feature, method, ok, reason)
    local row = ledgerRow(feature, method)
    row.tries = row.tries + 1
    if ok then
        row.wins = row.wins + 1
        row.lastWin = os.time()
    else
        row.lastFail = os.time()
    end
    row.reason = reason and tostring(reason) or (ok and 'worked' or 'no change')
    row.build = BUILD.PlaceVersion
    ledger.dirty = true
    ledgerTrail(string.format('%s / %s -> %s (%s)', tostring(feature), tostring(method),
        ok and 'WORKED' or 'failed', row.reason))
    return ok
end

-- Executor capability, recorded once per name so the log says plainly which
-- of these the executor even has. A missing function is not a failed method.
local capabilityState = {}

-- An executor's functions are not always in this script's own environment
-- table: some sit in getgenv(), some are only reachable through the
-- environment's __index chain. rawget sees through none of that and would
-- call a function missing on an executor that has it, so read the name the
-- ordinary way and look in getgenv() and _G as well.
local function lookupGlobal(name)
    local value
    pcall(function() value = (getfenv and getfenv() or _G)[name] end)
    if value == nil and type(getgenv) == 'function' then
        pcall(function()
            local genv = getgenv()
            if type(genv) == 'table' then value = genv[name] end
        end)
    end
    if value == nil then pcall(function() value = _G[name] end) end
    return value
end

local function capability(name)
    local fn = lookupGlobal(name)
    if type(fn) ~= 'function' then fn = nil end
    if capabilityState[name] == nil then
        capabilityState[name] = fn ~= nil
        ledgerTrail(string.format('executor: %s %s', name, fn and 'present' or 'MISSING'))
    end
    return fn
end

local function ledgerSave(quiet)
    if type(writefile) ~= 'function' then
        if not quiet then Library:Notify('writefile missing on this executor') end
        return false, 'writefile missing'
    end
    pcall(function()
        if type(isfolder) == 'function' and type(makefolder) == 'function' and not isfolder(LEDGER_FOLDER) then
            makefolder(LEDGER_FOLDER)
        end
    end)
    local payload = { build = BUILD.PlaceVersion, saved = os.time(), entries = ledger.entries }
    local encoded, body = pcall(function() return HttpService:JSONEncode(payload) end)
    if not encoded then
        if not quiet then Library:Notify('JSON encode failed: ' .. tostring(body)) end
        return false, tostring(body)
    end
    local okJson, errJson = pcall(writefile, LEDGER_FILE, body)
    local header = string.format('Bloodlines method log - build %s, saved %s',
        tostring(BUILD.PlaceVersion), os.date('%Y-%m-%d %H:%M:%S'))
    local text = Pure.ledgerReport(ledger.entries, header) .. '\n\n--- what happened, in order ---\n'
        .. table.concat(ledger.trail, '\n')
    local okText = pcall(writefile, LEDGER_TEXT, text)
    if okJson then ledger.dirty = false end
    if not quiet then
        Library:Notify(okJson and ('Saved ' .. LEDGER_FILE .. (okText and ' and the readable log' or ''))
            or ('Write error: ' .. tostring(errJson)))
    end
    return okJson, errJson
end

local function ledgerLoad(quiet)
    if type(readfile) ~= 'function' or type(isfile) ~= 'function' then
        if not quiet then Library:Notify('readfile missing on this executor') end
        return false
    end
    if not isfile(LEDGER_FILE) then
        ledger.loaded = true
        ledgerTrail('no saved ledger yet; starting fresh')
        return false
    end
    local okRead, body = pcall(readfile, LEDGER_FILE)
    if not okRead then
        if not quiet then Library:Notify('Read error: ' .. tostring(body)) end
        return false
    end
    local okJson, decoded = pcall(function() return HttpService:JSONDecode(body) end)
    if not okJson or type(decoded) ~= 'table' then
        if not quiet then Library:Notify('The saved ledger is not readable JSON') end
        return false
    end
    local loadedEntries = type(decoded.entries) == 'table' and decoded.entries or {}
    ledger.entries = Pure.mergeLedger(loadedEntries, ledger.entries, BUILD.PlaceVersion)
    ledger.loaded = true
    local n = 0
    for _ in pairs(ledger.entries) do n = n + 1 end
    ledgerTrail(string.format('loaded %d rows from %s (saved build %s)', n, LEDGER_FILE,
        tostring(decoded.build)))
    if not quiet then Library:Notify(string.format('Loaded %d method rows', n)) end
    return true
end

-- Runs a ladder of methods best-first until one of them is observed to work.
--
--   feature  a name for the log, e.g. 'pickup'
--   methods  array of { name = , available = function()->fn|nil, run = function(ctx) }
--            `available` returning nil means the executor cannot do it; that is
--            recorded as a capability gap, not as a lost attempt.
--   verify   function() -> ok, why   observed after each method
--   ctx      passed to run
--
-- Returns ok, methodName, reason. Yields, because verify waits on the game.
local function runLadder(feature, methods, verify, ctx)
    local names = {}
    for i, m in ipairs(methods) do names[i] = m.name end
    local order = Pure.rankMethods(feature, names, ledger.entries)
    local byName = {}
    for _, m in ipairs(methods) do byName[m.name] = m end
    local lastReason = 'nothing tried'
    for _, name in ipairs(order) do
        local method = byName[name]
        if method then
            local fn = method.available and method.available() or nil
            if method.available and not fn then
                local row = ledgerRow(feature, name)
                if row.reason ~= 'not on this executor' then
                    row.reason = 'not on this executor'
                    row.build = BUILD.PlaceVersion
                    ledger.dirty = true
                    ledgerTrail(string.format('%s / %s -> skipped (not on this executor)', feature, name))
                end
                lastReason = 'not on this executor'
            else
                local okCall, errCall = pcall(method.run, ctx, fn)
                if not okCall then
                    ledgerRecord(feature, name, false, 'threw: ' .. tostring(errCall))
                    lastReason = 'threw'
                else
                    local ok, why = verify()
                    ledgerRecord(feature, name, ok and true or false, why)
                    lastReason = why or (ok and 'worked' or 'no change')
                    if ok then
                        if ledger.autosave then pcall(ledgerSave, true) end
                        return true, name, lastReason
                    end
                end
            end
        end
    end
    if ledger.autosave then pcall(ledgerSave, true) end
    return false, nil, lastReason
end

-- Remote calls, recorded. A DataFunction answer is observable, so it is worth
-- a row: which of the game's actions still answer on this build. A DataEvent
-- send is not observable, so it is only written to the trail.
local function remoteInvoke(action, ...)
    if not DataFunction then
        ledgerTrail('DataFunction missing: ' .. tostring(action))
        return nil, 'no DataFunction'
    end
    local ok, result = pcall(function(...) return DataFunction:InvokeServer(action, ...) end, ...)
    if not ok then
        ledgerRecord('datafunction', tostring(action), false, 'error: ' .. tostring(result))
        return nil, tostring(result)
    end
    local answered = result ~= nil and result ~= false
    ledgerRecord('datafunction', tostring(action), answered,
        answered and ('answered ' .. typeof(result)) or ('answered ' .. tostring(result)))
    return result
end

local function remoteFire(action, ...)
    if not DataEvent then
        ledgerTrail('DataEvent missing: ' .. tostring(action))
        return false
    end
    local ok, err = pcall(function(...) DataEvent:FireServer(action, ...) end, ...)
    ledgerTrail(string.format('dataevent %s -> %s', tostring(action), ok and 'sent' or tostring(err)))
    return ok
end

onCleanup(function()
    if ledger.dirty then pcall(ledgerSave, true) end
end)

-- Shared with features/bloodlines_combat.lua, so the combat features write
-- into the same ledger instead of keeping a second one.
State.BloodlinesLedger = {
    ledger = ledger,
    record = ledgerRecord,
    trail = ledgerTrail,
    row = ledgerRow,
    capability = capability,
    runLadder = runLadder,
    save = ledgerSave,
    load = ledgerLoad,
}

-- ================================================================
--  CHARACTER, WORLD AND MOVEMENT HELPERS
-- ================================================================

local STREAM_NEAR = BUILD.StreamingMinRadius - 28   -- inside this distance the client already has the area loaded
local KNOWN_CAP = 400
local MOVER_TIMEOUT = 10

local function getCharacter()
    local char = LocalPlayer.Character
    if not char then return nil end
    local hum  = char:FindFirstChildOfClass('Humanoid')
    local root = char:FindFirstChild('HumanoidRootPart')
    if hum and root and hum.Health > 0 then return char, hum, root end
    return nil
end

local function zeroVelocity(root)
    root.AssemblyLinearVelocity = Vector3.new(0, 0, 0)
end

local function pivotOf(inst)
    if inst:IsA('BasePart') then return inst.CFrame end
    if inst:IsA('Model') then return inst:GetPivot() end
    local part = inst:FindFirstChildWhichIsA('BasePart', true)
    if part then return part.CFrame end
    return nil
end

-- ================================================================
--  CLIENT STATE (_G.v and _G.Data)
--  The game publishes both tables into the executor-visible environment:
--  ClientGui.LocalScript L525 does "v = PerfectGuard; _G.v = v", and the
--  data table is assigned alongside it. Reading them costs nothing and sends
--  nothing. Everything below returns nil when a field is absent, so a build
--  that stops publishing them only switches these features off.
--
--  Action inventory recovered from the 1695 client (for later work, so it does
--  not have to be derived again). DataEvent:FireServer(<name>, ...):
--    ActivatePoisonGlass ActivateSecretStepPlate ActivateStepPlate BanMe Carry
--    ChatCommand CheckMeleeHit CreateClan DropItem EquipTitle Grip ImplantArm
--    ImplantEyes InflictBlackFire InflictBlueFire InflictFire InflictGreenFire
--    InflictPoison InflictPurpleFire Item JoinClan KillMe LeaveClan LoadedIn
--    MainMenu Matchmaking ModCommand NewGame ReleaseSkill RemoveFireAilment
--    Rift RollTrait SaveSlots SetLastChakraPoint SetRainAbove SetSnowAbove
--    StopCharging StopSound SwapMasteredJutsu TakeChakra TakeDamage TestTeleport
--    UpdateItems UpdateSettings UpgradeButterfly activateBarbarit activateLavaSnake
--    activateLavarossa activateManda activateSamurai buyEventCollectionShopItem
--    buyGamepass buyHalloweenShopItem buyValentineShopItem buyWipeShopItem
--    buyXmasShopItem closeBank equipSkin meditate newArea observe playEmoteSounds
--    queueIronline setChakraColor startBlueGatesQuest startRedGatesQuest startSkill
--    stopEmoteSounds unequipSkin useJumpCounter voidDamage voidPath
--  DataFunction:InvokeServer(<name>, ...):
--    1FragmentExchange AllStarCheck AmIModerator AmITester ArmorUpgrade Awaken
--    BloodbiteCheck BuyBasalt ChakraPointStand CheckClanName CheckInviteCode
--    "Crate Delivery" DestroyChakraPoint EndBlock ExtractionSpoonCheck FilterClanName
--    FlawCheck FlawReshuffle FreshwaterBowl GetData GetPlayerList GetQuestProgress
--    GetWeapon ItachiSusanooCheck LoadedIn LockCriminal LockMeUp MasterJutsu
--    ModShopData NearbyFruitsPlease NearbyTrinketsPlease NewFace OpenSnowGate Pay
--    PlaceType Reanimation RequestReincarnation ResetPlayer RingUpgrade
--    SasukeSusanooCheck SaunaLeafCheck SellFood SellTrinket SellingBulk
--    StabilizeRift StartQuest TraitCheck TraitReshuffle TraitReshuffle2 Travel
--    UnlockSkill WaterBowl WaterLetter WaterTorch buyFlowerBouquet depositRyo
--    enterMirrorRealm getSkillInformation getVillageData goldDustMasteryRyo
--    hasGoldDustMasteryRequirements hasGourdMasteryRequirements
--    hasIronSandMasteryRequirements insertToBank joinSlotClan joinSlotClanPrompt
--    leaveMirrorRealm loadAppearance myCodeUsage removeFromBank rollTitle
--    showColoredBone trickOrTreat withdrawRyo
--  Dialogue NPCs dispatch with the NPC's own type as the action name
--  (L6471: InvokeServer(v.NPCModule.Type, v.NPCModule.ExtraInfo)), so that
--  list is open-ended and not enumerable from the dump.
-- ================================================================

local clientEnv = (type(getgenv) == 'function' and getgenv()) or _G

-- _G.v, the client's state table. nil if the game stopped publishing it.
-- BUILD.StateCache and BUILD.StateFrom are runtime scratch on the config
-- table, not provenance. clientState runs before rt exists and this chunk is
-- on Luau's 200-register ceiling, so a local of its own costs a CompileError
-- and rt is nil at that point. BUILD is the only table already in scope.
--- The client's own state table. _G.v is the hub's first guess and it is
--- empty on this build: the module keeps its `v` as a local, not a global, so
--- rawget finds a different table with the same name and no contents. That is
--- why the inventory read had to go through the GUI at all.
---
--- d32 then showed the GUI is no better: Candy Cane was harvested twice, each
--- verified gone from the world, and the count stayed at x136. LoadInventory
--- at bl_source.txt:444261 repopulates those slots when the bag is OPENED, so
--- the frame holds whatever it held the last time he looked at it.
---
--- So walk the heap for the real one. A match carries Inventory and Loadout,
--- both keyed by number-strings whose entries carry an Item field -- the
--- shape the client writes at bl_source.txt:455596-455600. Cached, because
--- getgc over a live client is not a per-tick operation.
local function clientState()
    if type(BUILD.StateCache) == 'table' then return BUILD.StateCache end
    local t = rawget(clientEnv, BUILD.ClientGlobal)
    if type(t) == 'table' and type(rawget(t, 'Inventory')) == 'table'
        and type(rawget(t, 'InventorySlotCount')) == 'number' then
        BUILD.StateCache = t
        BUILD.StateFrom = '_G.v in the executor environment'
        return t
    end
    local fallback = type(t) == 'table' and t or nil
    t = rawget(_G, BUILD.ClientGlobal)
    if type(t) == 'table' and type(rawget(t, 'Inventory')) == 'table'
        and type(rawget(t, 'InventorySlotCount')) == 'number' then
        BUILD.StateCache = t
        BUILD.StateFrom = '_G.v'
        return t
    end
    fallback = fallback or (type(t) == 'table' and t or nil)
    if type(getgc) == 'function' then
        local ok, heap = pcall(getgc, true)
        if ok and type(heap) == 'table' then
            for _, value in ipairs(heap) do
                if type(value) == 'table' then
                    local okRead, hit = pcall(function()
                        local inv, load = rawget(value, 'Inventory'), rawget(value, 'Loadout')
                        if type(inv) ~= 'table' or type(load) ~= 'table' then return false end
                        local entry = rawget(inv, '1')
                        if type(entry) ~= 'table' then return false end
                        if rawget(entry, 'Item') == nil then return false end
                        -- Inventory and Loadout alone are not enough. The
                        -- server's data payload carries both (bl_source.txt
                        -- :442458 does v.Inventory = Value.Inventory), and
                        -- d34 picked one up: the deposit went through, the
                        -- server confirmed it, and the count did not move,
                        -- because a payload is written once and never again.
                        --
                        -- UpdateItems at 446934 then REPLACES v.Inventory
                        -- with a fresh table, so the live reader has to hold
                        -- the outer table and read the field each time.
                        -- InventorySlotCount and SelectedSlot are fields the
                        -- state table carries at 441111-441112 and a payload
                        -- does not.
                        return type(rawget(value, 'InventorySlotCount')) == 'number'
                            or rawget(value, 'SelectedSlot') ~= nil
                    end)
                    if okRead and hit then
                        BUILD.StateCache = value
                        BUILD.StateFrom = 'the heap, by shape (getgc)'
                        return value
                    end
                end
            end
        end
        BUILD.StateFrom = 'not found: getgc ran and no table carried the shape'
    else
        BUILD.StateFrom = 'not found: this executor has no getgc'
    end
    if fallback then
        BUILD.StateFrom = 'the empty _G.v, which is not the module\'s own'
    end
    return fallback
end

-- _G.Data, the player's saved data as this client last read it.
local function playerData()
    local t = rawget(clientEnv, BUILD.DataGlobal)
    if type(t) == 'table' then return t end
    t = rawget(_G, BUILD.DataGlobal)
    if type(t) == 'table' then return t end
    return nil
end

-- Reads one field of _G.v, with a type check. Returns nil when absent.
local function clientField(name, wanted)
    local v = clientState()
    if not v then return nil end
    local value = v[name]
    if wanted and type(value) ~= wanted then return nil end
    return value
end

-- The local player's replicated Settings folder. _G.v.Settings is the folder
-- itself in this build; ReplicatedStorage.Settings.<name> is the same object
-- and is the fallback when the state table is gone.
local function mySettingsFolder()
    local v = clientState()
    local folder = v and v[BUILD.SettingsRoot]
    if typeof(folder) == 'Instance' and folder:IsA('Folder') then return folder end
    local root = ReplicatedStorage:FindFirstChild(BUILD.SettingsRoot)
    local mine = root and root:FindFirstChild(LocalPlayer.Name)
    if mine then return mine end
    local char = LocalPlayer.Character
    return (char and char:FindFirstChild(BUILD.SettingsRoot)) or LocalPlayer:FindFirstChild(BUILD.SettingsRoot)
end

-- One value out of that folder.
local function settingValue(name)
    local folder = mySettingsFolder()
    local value = folder and folder:FindFirstChild(name)
    if value and value:IsA('ValueBase') then return value.Value end
    return nil
end

-- The game's own precondition for a melee swing, copied from the client at
-- L4693 and L11825. Returns true, nil when a swing would be allowed, or
-- false and the first reason it would not. Unknown state answers true: a
-- missing field must not silently stop the feature.
local function canAttackNow()
    local v = clientState()
    if not v then return true, nil end
    if v.Occupied == true then return false, 'occupied' end
    if v.Knocked == true then return false, 'knocked' end
    if v.Dashing == true then return false, 'dashing' end
    if v.Consuming == true then return false, 'consuming' end
    if v.Broken == true then return false, 'armour broken' end
    if type(v.skillInUse) == 'string' and v.skillInUse ~= '' then return false, 'skill ' .. v.skillInUse end
    if type(v.MeleeCooldown) == 'number' and (tick() - v.MeleeCooldown) <= 0.1 then return false, 'melee cooldown' end
    local gate = BUILD.AttackGate
    local skill = settingValue(gate.skill)
    if type(skill) == 'string' and skill ~= '' then return false, 'casting ' .. skill end
    if settingValue(gate.melee) == true then return false, 'Settings.MeleeCooldown' end
    if settingValue(gate.heavy) == true then return false, 'Settings.HeavyCooldown' end
    if settingValue(gate.stunned) == true then return false, 'stunned' end
    if settingValue(gate.blocking) == true then return false, 'blocking' end
    local grip = settingValue(gate.gripping)
    if type(grip) == 'string' and grip ~= BUILD.GripNone then return false, 'gripping' end
    local char = LocalPlayer.Character
    if char and char:FindFirstChild('ForceField') then return false, 'forcefield' end
    return true, nil
end

-- Shared runtime. mover: which feature currently owns character movement (one at a time).
-- known: positions remembered while an object was loaded, so features can travel back to it after
-- StreamingEnabled unloads it. safety: the low-health retreat; while active nothing else may move the character.
local rt = {
    mover = nil, moverAt = 0,
    known = { combat = {}, items = {} },   -- key -> { name, x, y, z }
    knownCount = 0,
    safety = { active = false },
    anchor = nil,                          -- Vector3 saved by "Set Farm Anchor Here"
    fruits = {},
    -- Item names whose harvest landed and granted nothing, measured rather
    -- than guessed. Two strikes each; see harvestOnce.
    barren = {}, barrenStrikes = {}, unitsNow = 0, sawAnyGain = false,
}

local parry = {
    blocking = false, holdUntil = 0,
    watched = {}, log = {},
    learned = {}, counts = {},             -- animation id -> true / attributed hit count
    recent = {},                           -- enemy animations seen in the last few seconds
    model = {},                            -- animation id -> self-training profile (Pure.parryProfile)
    pending = {},                          -- planned parries still waiting to see whether a hit follows
    plan = nil, lastHit = nil, damageHistory = {},
}

-- Quest assist: while Auto Quest runs with 'Quest assist' on, the grip and loot loops run even if their own toggles are off.
function rt.assistOn()
    local quest, assist = Toggles.BL_AutoQuest, Toggles.BL_QuestAssist
    return quest ~= nil and assist ~= nil and quest.Value == true and assist.Value == true
end

function rt.streaming()
    local ok, value = pcall(function() return workspace.StreamingEnabled end)
    return ok and value == true
end

-- Yields. Loads the area around `pos` so the character does not fall through unloaded ground.
function rt.streamAround(pos, timeout)
    if not rt.streaming() then return true end
    local ok = pcall(function() LocalPlayer:RequestStreamAroundAsync(pos, timeout or 3) end)
    return ok
end

function rt.tryMove(owner)
    if rt.safety.active and owner ~= 'safety' and owner ~= 'manual' then return false end
    -- rin, going to sleep: "I just want to be safe in the open." The idle
    -- shelter in bloodlines_guard.lua raises this while he is parked under a
    -- force field, and the game's own damage handler skips a character that
    -- carries one. Nothing here is UNKNOWN about what REMOVES the field, which
    -- is exactly why this refuses to move him: if movement is what loses it,
    -- then no mover of this hub's is what loses it. 'manual' and 'shelter'
    -- still pass, so a button he presses himself always works.
    if State.BL_ShelterHold and owner ~= 'manual' and owner ~= 'shelter'
        and owner ~= 'safety' then
        return false
    end
    local now = os.clock()
    if rt.mover == nil or rt.mover == owner or now - rt.moverAt > MOVER_TIMEOUT then
        rt.mover, rt.moverAt = owner, now
        return true
    end
    return false
end

function rt.releaseMove(owner)
    if rt.mover == owner then rt.mover = nil end
end

local function placeRoot(owner, cf)
    if rt.safety.active and owner ~= 'safety' and owner ~= 'manual' then return false end
    local _, _, root = getCharacter()
    if not root or not cf then return false end
    local p = cf.Position
    if not (Pure.isFinite(p.X) and Pure.isFinite(p.Y) and Pure.isFinite(p.Z)) then return false end
    root.CFrame = cf
    zeroVelocity(root)
    return true
end

-- Yields when the destination is far enough that the client may not have it loaded.
local function travelTo(owner, cf)
    local _, _, root = getCharacter()
    if not root or not cf then return false end
    local p = cf.Position
    if rt.streaming() and (p - root.Position).Magnitude > STREAM_NEAR then
        rt.streamAround(p, 3)
    end
    return placeRoot(owner, cf)
end

-- Manual teleports (Teleport tab) are risky features: they only run while "Unlock risky features" is on.
local function teleportTo(cf)
    if not cf then return false end
    local gate = Toggles.BL_UnlockRisky
    if not (gate and gate.Value == true) then
        Library:Notify('Teleports are locked: turn on "Unlock risky features" first', 5)
        return false
    end
    return travelTo('manual', cf + Vector3.new(0, 3, 0))
end

local function remember(bucket, key, name, x, y, z)
    local map = rt.known[bucket]
    local e = map[key]
    if e then
        e.x, e.y, e.z = x, y, z
        return
    end
    if rt.knownCount >= KNOWN_CAP then return end
    rt.knownCount = rt.knownCount + 1
    map[key] = { name = name, x = x, y = y, z = z }
end

for _, seed in ipairs(BUILD.Seeds.items) do
    rt.known.items['seed:' .. seed.name] = { name = seed.name, x = seed.x, y = seed.y, z = seed.z }
end
for _, seed in ipairs(BUILD.Seeds.combat) do
    rt.known.combat['seed:' .. seed.name] = { name = seed.name, x = seed.x, y = seed.y, z = seed.z }
end

local function cellKey(name, x, z)
    return name .. '@' .. math.floor(x / 4) .. ',' .. math.floor(z / 4)
end

local function npcKind(model)
    local value = model:FindFirstChild(BUILD.NPCValueName)
    if value and value:IsA('StringValue') then return value.Value end
    return nil
end

local function eachNpc(fn)
    for _, child in ipairs(workspace:GetChildren()) do
        if child:IsA('Model') then
            local kind = npcKind(child)
            if kind then fn(child, kind) end
        end
    end
end

local function flagOf(model, name)
    local settings = model:FindFirstChild(BUILD.SettingsFolder)
    local value = settings and settings:FindFirstChild(name)
    if value and value:IsA('BoolValue') then return value.Value end
    return nil
end

-- Living Combat NPCs matching `filter`. Also remembers each one's spawn position.
local function collectTargets(filter)
    local list = {}
    eachNpc(function(model, kind)
        if kind ~= BUILD.NPCCombat or not Pure.nameMatches(model.Name, filter) then return end
        local hum  = model:FindFirstChildOfClass('Humanoid')
        local root = model:FindFirstChild('HumanoidRootPart')
        if not hum or not root or hum.Health <= 0 then return end
        local p = root.Position
        local spawn = model:GetAttribute('SpawnCF')
        local sp = (typeof(spawn) == 'CFrame') and spawn.Position or p
        local base = Pure.stripNumericSuffix(model.Name)
        remember('combat', cellKey(base, sp.X, sp.Z), base, sp.X, sp.Y, sp.Z)
        list[#list + 1] = { model = model, hum = hum, root = root, x = p.X, y = p.Y, z = p.Z, hp = hum.Health, name = model.Name, kind = 'npc' }
    end)
    return list
end

local friendCache = {}   -- UserId -> { value, at }; refreshed after a minute
local function isFriend(player)
    local uid = player.UserId
    if not uid then return false end
    local now = os.clock()
    local cached = friendCache[uid]
    if not cached or now - cached.at > 60 then
        local ok, result = pcall(function() return LocalPlayer:IsFriendsWith(uid) end)
        cached = { value = ok and result == true, at = now }
        friendCache[uid] = cached
    end
    return cached.value
end

-- Living other players, minus the ignore list (and friends when asked).
local function collectPlayers()
    local ignore = Pure.parseNameSet(Options.BL_PlayerIgnore.Value)
    local skipFriends = Toggles.BL_PlayerSkipFriends.Value
    local list = {}
    for _, player in ipairs(Players:GetPlayers()) do
        if player ~= LocalPlayer and not ignore[string.lower(player.Name)] then
            local char = player.Character
            local hum  = char and char:FindFirstChildOfClass('Humanoid')
            local root = char and char:FindFirstChild('HumanoidRootPart')
            if hum and root and hum.Health > 0 and not (skipFriends and isFriend(player)) then
                local p = root.Position
                list[#list + 1] = { model = char, hum = hum, root = root, x = p.X, y = p.Y, z = p.Z, hp = hum.Health, name = player.Name, kind = 'player', player = player }
            end
        end
    end
    return list
end

-- The game's two melee calls, exactly as the client sends them:
--   normal: FireServer("CheckMeleeHit", nil, "NormalAttack", v.Running, 4)   (L11876, L12195)
--   heavy : FireServer("CheckMeleeHit", "Ground", "HeavyAttack", nil, 4)     (L4718)
-- `running` is the client's own v.Running, not a guess. The gate is the
-- client's own precondition chain; skipGate is for when you want the call
-- sent anyway. Returns sent, reason.
-- Why the last swing was refused, for the status line.
local lastMeleeReason = nil
local function meleeRefusedReason() return lastMeleeReason end
-- ================================================================
--  WEAPON SELECT
--
--  The game maps keybind text to a KeyCode at ClientGui L3100 (Data4):
--  "1".."9" -> One..Nine, "0" -> Zero, "-" -> Minus, "=" -> Equals, and
--  Block = F. Your per-slot bind is Data.LoadoutKeybinds["Slot<N>"].Keybind,
--  and _G.v.Loadout[<N>].Item is what sits in that slot. Pressing the bound
--  key makes the game's own SlotDown run (L4391, L15147) and equip it.
--
--  If the weapon is not on the hotbar, SelectNewItem (L4391) scans v.Inventory
--  and presses an InvSlot button, which is a GUI click rather than a key, so
--  that path can only be driven by firing the slot's MouseButton1Down. The
--  ladder tries the hotbar key first, then the inventory click, then reports
--  which worked. Equip is only ever a convenience: a wrong or missing weapon
--  still farms, it just does less damage.
-- ================================================================

local SLOT_KEYCODE = {
    ['1'] = Enum.KeyCode.One,   ['2'] = Enum.KeyCode.Two,   ['3'] = Enum.KeyCode.Three,
    ['4'] = Enum.KeyCode.Four,  ['5'] = Enum.KeyCode.Five,  ['6'] = Enum.KeyCode.Six,
    ['7'] = Enum.KeyCode.Seven, ['8'] = Enum.KeyCode.Eight, ['9'] = Enum.KeyCode.Nine,
    ['0'] = Enum.KeyCode.Zero,  ['-'] = Enum.KeyCode.Minus, ['='] = Enum.KeyCode.Equals,
}

local function keycodeForBind(text)
    if type(text) ~= 'string' or text == '' then return nil end
    if SLOT_KEYCODE[text] then return SLOT_KEYCODE[text] end
    local ok, code = pcall(function() return Enum.KeyCode[text:upper()] end)
    if ok then return code end
    return nil
end

-- What is equipped right now, from Settings.CurrentWeapon (gm reads it the
-- same way, L379587).
local function currentWeapon()
    local w = settingValue('CurrentWeapon')
    if type(w) == 'string' and w ~= '' then return w end
    return nil
end

-- { [slotKey] = itemName } for the hotbar. _G.v.Loadout first, then the
-- Loadout GUI, which is the reader that actually works on this build: d24 read
-- "0 distinct item(s)" out of _G.v while the bank listed eight off the GUI in
-- the same run. Every consumer of this wants the slot key, so the key is taken
-- from the digits in the GUI slot's own name rather than from its order.
local function loadoutItems()
    local v = clientState()
    local out = {}
    local loadout = v and rawget(v, 'Loadout')
    if type(loadout) == 'table' then
        for key, entry in pairs(loadout) do
            local item = type(entry) == 'table' and rawget(entry, 'Item') or nil
            if type(item) == 'string' then out[tostring(key)] = item end
        end
    end
    if next(out) ~= nil then return out end
    local gui = LocalPlayer:FindFirstChild('PlayerGui')
    gui = gui and gui:FindFirstChild('ClientGui')
    local mainframe = gui and gui:FindFirstChild('Mainframe')
    local panel = mainframe and mainframe:FindFirstChild('Loadout')
    if panel == nil then return out end
    for _, child in ipairs(panel:GetChildren()) do
        if string.find(child.Name, 'Slot', 1, true) then
            local label = child:FindFirstChild('SlotText')
            local text = label and tostring(label.Text) or ''
            local key = string.match(child.Name, '(%d+)')
            if text ~= '' and key ~= nil then out[key] = text end
        end
    end
    return out
end

local function bindForSlot(slotKey)
    local v = clientState()
    local binds = v and rawget(v, 'LoadoutKeybinds')
    local entry = type(binds) == 'table' and rawget(binds, 'Slot' .. slotKey) or nil
    local bind = type(entry) == 'table' and rawget(entry, 'Keybind') or nil
    if type(bind) == 'string' and bind ~= '' then return bind end
    -- the slot number itself is the default bind
    return slotKey
end

local function pressSlotKey(slotKey)
    local code = keycodeForBind(bindForSlot(slotKey))
    if not code then return false, 'no keycode for slot ' .. slotKey end
    local vim = Services.VirtualInputManager
    if not vim then pcall(function() vim = game:GetService('VirtualInputManager') end) end
    if not vim then return false, 'no VirtualInputManager' end
    local ok = pcall(function()
        vim:SendKeyEvent(true, code, false, game)
        task.wait()
        vim:SendKeyEvent(false, code, false, game)
    end)
    return ok, ok and nil or 'SendKeyEvent failed'
end

-- Fire the GUI button for an inventory slot the game built, for a weapon that
-- is not on the hotbar.
-- UNVERIFIED on this build. This needs the BAG's slot keys, and the only
-- inventory reader proven here is the hotbar's Loadout panel, which is a
-- different part of the GUI. Rather than guess at an InvSlot path, this still
-- asks _G.v and reports plainly when that answers nothing, so a failure names
-- itself instead of looking like "the weapon is not on you".
local function clickInventorySlot(itemName)
    local v = clientState()
    local inv = v and rawget(v, 'Inventory')
    -- The third return says "this name is simply not here, try the next one",
    -- as against "something went wrong". The caller used to tell those apart
    -- by matching the reason string, which broke the moment this message was
    -- reworded: the bench caught the priority list no longer falling through
    -- to the weapon actually held. A flag cannot be reworded.
    if type(inv) ~= 'table' or next(inv) == nil then
        return false, 'the client state carries no bag on this build; hotbar only', true
    end
    local slotKey
    for key, entry in pairs(inv) do
        if type(entry) == 'table' and rawget(entry, 'Item') == itemName then slotKey = tostring(key); break end
    end
    if not slotKey then return false, 'not in inventory', true end
    local gui = LocalPlayer:FindFirstChild('PlayerGui')
    local frame = gui and gui:FindFirstChild('ClientGui')
    local slot = frame and frame:FindFirstChild('InvSlot' .. slotKey, true)
    local button = slot and (slot:FindFirstChildWhichIsA('ImageButton', true) or slot:FindFirstChildWhichIsA('TextButton', true))
    if not button then return false, 'no InvSlot button' end
    local fired = pcall(function()
        for _, conn in ipairs(getconnections(button.MouseButton1Down)) do conn:Fire() end
    end)
    return fired, fired and nil or 'could not fire the slot button'
end

-- Equip the first weapon from `wanted` (a comma list) that exists on the
-- hotbar or in the inventory. Returns true, itemName, method or false, reason.
local function equipPreferred(wanted)
    local current = currentWeapon()
    local loadout = loadoutItems()
    local names = {}
    for name in string.gmatch(tostring(wanted or ''), '[^,]+') do
        local trimmed = name:gsub('^%s+', ''):gsub('%s+$', '')
        if trimmed ~= '' then names[#names + 1] = trimmed end
    end
    for _, want in ipairs(names) do
        local lower = want:lower()
        if current and current:lower() == lower then return true, current, 'already held' end
        for slotKey, item in pairs(loadout) do
            if item:lower() == lower then
                local ok, why = pressSlotKey(slotKey)
                if ok then return true, item, 'hotbar key' end
                return false, why or 'hotbar press failed'
            end
        end
        local clicked, why, keepLooking = clickInventorySlot(want)
        if clicked then return true, want, 'inventory click' end
        if not keepLooking then
            return false, why
        end
    end
    return false, 'none of those weapons are on you'
end

State.BloodlinesEquip = equipPreferred

local function sendMelee(heavy, skipGate)
    if not DataEvent then return false, 'no DataEvent' end
    if not skipGate and not (Toggles.BL_IgnoreAttackGate and Toggles.BL_IgnoreAttackGate.Value) then
        local ok, why = canAttackNow()
        lastMeleeReason = why
        if not ok then return false, why end
    end
    lastMeleeReason = nil
    if heavy then
        DataEvent:FireServer(BUILD.MeleeAction, BUILD.MeleeStanceGround, BUILD.MeleeHeavyType, nil, BUILD.MeleeTrailing)
    else
        local running = clientField('Running', 'boolean')
        DataEvent:FireServer(BUILD.MeleeAction, nil, BUILD.MeleeType, running == true, BUILD.MeleeTrailing)
    end
    return true, nil
end

-- Mixes heavy attacks into the combo. The client's own heavy branch (L4693)
-- shares the same preconditions as the normal one, so the gate is the same;
-- what differs is only which arguments go out. `every` of 0 means never.
local swingCount = 0
local function swing()
    swingCount = swingCount + 1
    local every = (Options.BL_HeavyEvery and Options.BL_HeavyEvery.Value) or 0
    local heavy = every > 0 and (swingCount % every == 0)
    local sent, why = sendMelee(heavy, false)
    if not sent and heavy then
        -- a refused heavy should not cost the swing
        swingCount = swingCount - 1
    end
    return sent, why
end

-- ================================================================
--  UI GROUPS
-- ================================================================

-- Layout. Left column = regular features (progression, combat aid, information). Right column = safety on top,
-- then the unlock switch, then the risky features (movement and teleport exploits) behind it.
-- Combat first: Auto Parry sits at the top of the tab, then the farm and the
-- rest of Progression, then the read-only Information panels.
-- Flat. These used to be four tabboxes on one tab, which put a control like
-- the auto farm at Overview > Progression > Farm, three levels down with
-- nothing on screen saying where you were. Each groupbox now sits directly
-- on the page named after what it does, and the page is one click from the
-- rail. The `or Tab` fallback keeps every one of these alive if a page was
-- not created, which is what happens in another place or in the lobby.
local ParryGrp   = (Tabs.blParry or Tabs.combat or Tab):AddLeftGroupbox('Auto Parry')
-- The Parry page was one card carrying forty-seven controls, the worst in
-- the hub by a wide margin. rin: "it looks a little messy." Four more cards
-- take the settings that tune it, the projectile work, the learning and the
-- fourteen buttons, leaving the switches that matter on the first card.
--
-- One table rather than four locals: this file sits at Luau's 200 local
-- register ceiling at file scope and four more names will not fit.
local ParryBox = {
    tune  = (Tabs.blParry or Tabs.combat or Tab):AddLeftGroupbox('Timing'),
    proj  = (Tabs.blParry or Tabs.combat or Tab):AddRightGroupbox('Projectiles'),
    learn = (Tabs.blParry or Tabs.combat or Tab):AddRightGroupbox('Learning'),
    tools = (Tabs.blParry or Tabs.combat or Tab):AddRightGroupbox('Parry Tools'),
}
local FarmGrp    = (Tabs.blBossFarm or Tab):AddLeftGroupbox('Boss Farm')
local TargetGrp  = (Tabs.blBossFarm or Tab):AddRightGroupbox('Target')
-- Everything that tunes the farm rather than aiming it. rin could not read
-- the Boss Farm card with thirty-seven controls in it; it has seven now and
-- the rest sit here, in the same place, one column over.
-- Advanced carried twenty-eight controls covering three separate jobs:
-- how the swing lands, where the character stands, and what it does with
-- the kill. One table rather than three locals, for the register ceiling.
local FarmAdv    = (Tabs.blBossFarm or Tab):AddRightGroupbox('Attack')
local FarmBox = {
    stand = (Tabs.blBossFarm or Tab):AddRightGroupbox('Positioning'),
    -- Where to stand and how you get there are two jobs. Positioning holds the
    -- spot; Approach holds the travel to it and the follower that keeps you on
    -- it once the fight starts.
    approach = (Tabs.blBossFarm or Tab):AddRightGroupbox('Approach'),
    after = (Tabs.blBossFarm or Tab):AddRightGroupbox('After The Kill'),
}
-- The page is Item Farm and so is its master toggle, so the card is too.
-- It was called Harvest and carried twenty-six controls covering four
-- separate jobs: harvesting, looting, fruit and the session webhook.
-- One table rather than four locals: this file is at Luau's 200 local
-- register ceiling at file scope.
local UtilGrp    = (Tabs.blItemFarm or Tab):AddLeftGroupbox('Item Farm')
local UtilBox = {
    harvest = (Tabs.blItemFarm or Tab):AddLeftGroupbox('Harvest'),
    loot    = (Tabs.blItemFarm or Tab):AddRightGroupbox('Loot'),
    fruit   = (Tabs.blItemFarm or Tab):AddRightGroupbox('Fruit'),
    session = (Tabs.blItemFarm or Tab):AddRightGroupbox('Session'),
}
local QuestGrp   = (Tabs.blProgress or Tab):AddLeftGroupbox('Quests')
-- ================================================================
--  LOAD IN
--
--  rin: "when I load in I have to press something and then press
--  continue, and then that's when I actually spawn in."
--
--  CONFIRMED from a screenshot of his client, 2026-12-29 05:40. On
--  arriving in the main game a column of buttons sits bottom left:
--
--      New Game | Continue | Customize | Server List | Codes
--      Controls | Main Menu
--
--  The labels are what the screenshot shows. The GUI path is NOT known:
--  the 1695 dump covers modules and ReplicatedStorage, not PlayerGui,
--  and the recorder's tree only names the top-level ScreenGuis, of
--  which LoadingGui is the enabled candidate. So this finds the button
--  by its own text rather than by a path invented here, and it prints
--  the full path the first time it fires, which is how the path gets
--  recorded for good.
--
--  "Continue" and nothing else. New Game would start a fresh character
--  over the top of a real one, so the match is exact rather than a
--  substring, and every other label is ignored.
-- ================================================================

-- Wrapped in a do block: bloodlines.lua sits at Luau's 200 local
-- register ceiling at file scope, and a block frees its names on exit.
do
    -- ================================================================
    --  LOAD IN
    --
    --  rin: "when I load in I have to press something and then press
    --  continue." Then: "it fails at pressing anything to continue."
    --
    --  Both screens are now CONFIRMED from the 1798523326 dump, so
    --  nothing below is guessed.
    --
    --  STAGE 1, the tap screen. LoadingGui.Text.Tap fades in when the
    --  place has loaded, and the screen waits on
    --  UserInputService.InputBegan, not on a button:
    --
    --      Data.Connections["1"] = UserInputService.InputBegan:Connect(
    --          ...
    --          if Input.UserInputType == Enum.UserInputType.MouseButton1
    --              then Data:tap() end
    --      [LoadingGui module | dump 1798523326 L423408-L423432]
    --
    --  MouseButton1 and gamepad only. No keyboard branch, so a key does
    --  nothing. Firing that connection blind is not possible either: the
    --  callback indexes Input.UserInputType and would error on nil. So
    --  this sends a real click through VirtualInputManager, which is
    --  the one thing that screen is listening for.
    --
    --  Gate: Tap's TextTransparency reaches 0 when loaded and tweens
    --  back to 1 on tap [L423405, L423452], so the click only goes out
    --  while that label is actually showing.
    --
    --  STAGE 2, the menu. Confirmed path and signal:
    --
    --      PlayerGui.ClientGui.MenuScreen.Menu.Continue
    --      [GUI = PlayerGui.ClientGui | L403]
    --      [MenuScreen = GUI.MenuScreen | L576]
    --      [Menu = MenuScreen.Menu | L579]
    --      Menu.Continue.MouseButton1Down:Connect(function()
    --          LoadIntoGame(true) end)                        [L1221]
    --
    --  The first attempt looked for a button whose own Text read
    --  "continue" and found none, which is why it is now found by its
    --  path first, then by its Name, then by its text. Siblings on that
    --  same Menu are NewGame, MainMenu, ServerList, Controls and
    --  Testing [L1224-L1283]; NewGame would start a fresh character
    --  over a real one, so only Continue is ever pressed.
    --
    --  LoadIntoGame is itself gated on `Flag == false` [L1153], so a
    --  second press is a no-op rather than a second load.
    -- ================================================================

    local CONTINUE_TEXT = 'continue'
    -- Bumped by hand whenever this section changes. raw.githubusercontent
    -- caches for minutes, so without a stamp there is no way to tell from a
    -- screenshot whether the client fetched the build that was just merged
    -- or the one before it.
    local LOADIN_BUILD = 'b5'
    local continueState = { fired = false, path = nil, looked = 0, taps = 0, seen = 0 }

    --- Trim, strip rich-text tags, lower. Pure.
    local function cleanText(text)
        if type(text) ~= 'string' then return '' end
        text = string.gsub(text, '<[^>]->', '')
        text = string.gsub(text, '%s+', ' ')
        text = string.gsub(text, '^%s*(.-)%s*$', '%1')
        return string.lower(text)
    end

    --- The word on a button: its own Text, or the first non-empty one
    --- in its descendants, which is the shape the first attempt missed.
    local function buttonText(instance)
        local own
        pcall(function() own = cleanText(instance.Text) end)
        if own and own ~= '' then return own end
        local kids
        local ok = pcall(function() kids = instance:GetDescendants() end)
        if not ok or type(kids) ~= 'table' then return '' end
        for _, node in ipairs(kids) do
            local text
            pcall(function()
                if node:IsA('TextLabel') or node:IsA('TextButton') then
                    text = cleanText(node.Text)
                end
            end)
            if text and text ~= '' then return text end
        end
        return ''
    end

    --- On screen and pressable? A button inside a hidden frame is not,
    --- so every ancestor is checked too.
    local function buttonShowing(instance)
        local ok, visible = pcall(function() return instance.Visible end)
        if not ok or visible == false then return false end
        local node = instance.Parent
        while node and node ~= game do
            local okVis, vis = pcall(function() return node.Visible end)
            if okVis and vis == false then return false end
            local okEn, enabled = pcall(function() return node.Enabled end)
            if okEn and enabled == false then return false end
            node = node.Parent
        end
        return true
    end

    --- Where to look. PlayerGui always; the executor's hidden container
    --- and CoreGui when this executor exposes them.
    local function guiRoots()
        local roots = {}
        local gui = LocalPlayer:FindFirstChildOfClass('PlayerGui')
        if gui then roots[#roots + 1] = gui end
        -- The bare global, not rawget(getfenv(), ...). getfenv() reaches
        -- the executor's globals through __index, and rawget steps over
        -- __index, so that read came back nil every time: no
        -- getconnections, no writefile, nothing. The rest of this
        -- repository reads these the plain way and works.
        if type(gethui) == 'function' then
            local ok, container = pcall(gethui)
            if ok and container then roots[#roots + 1] = container end
        end
        pcall(function()
            local core = game:GetService('CoreGui')
            if core then roots[#roots + 1] = core end
        end)
        return roots
    end

    --- Every showing button, as { instance, name, text, path, size }.
    --- Buttons with no text are kept: Show Me The Buttons has to list
    --- them, and Continue may well be one of them.
    local function showingButtons()
        local out = {}
        for _, root in ipairs(guiRoots()) do
            local kids
            local ok = pcall(function() kids = root:GetDescendants() end)
            if ok and type(kids) == 'table' then
                for _, node in ipairs(kids) do
                    local isButton = false
                    pcall(function()
                        isButton = node:IsA('TextButton') or node:IsA('ImageButton')
                    end)
                    if isButton and buttonShowing(node) then
                        local path, size
                        pcall(function() path = node:GetFullName() end)
                        pcall(function() size = node.AbsoluteSize end)
                        out[#out + 1] = {
                            instance = node,
                            name = node.Name,
                            text = buttonText(node),
                            path = path or node.Name,
                            size = size,
                        }
                    end
                end
            end
        end
        return out
    end

    --- The Continue button at its confirmed path, or nil.
    local function continueAtPath()
        local found
        pcall(function()
            local gui = LocalPlayer:FindFirstChildOfClass('PlayerGui')
            if not gui then return end
            local client = gui:FindFirstChild('ClientGui')
            if not client then return end
            local screen = client:FindFirstChild('MenuScreen')
            if not screen then return end
            local menu = screen:FindFirstChild('Menu')
            if not menu then return end
            found = menu:FindFirstChild('Continue')
        end)
        return found
    end

    --- Press a button the way the game's own click would. The menu
    --- listens on MouseButton1Down, so that comes first.
    local function pressButton(instance)
        if type(getconnections) ~= 'function' then
            return false, 'this executor has no getconnections'
        end
        local connections = getconnections
        for _, signalName in ipairs({ 'MouseButton1Down', 'MouseButton1Click', 'Activated' }) do
            local ok, list = pcall(function() return connections(instance[signalName]) end)
            if ok and type(list) == 'table' and #list > 0 then
                local fired = false
                for _, connection in ipairs(list) do
                    -- Fire first, then the connection's own function.
                    -- Executors disagree about which of the two a
                    -- connection object carries.
                    if pcall(function() connection:Fire() end) then
                        fired = true
                    elseif type(connection.Function) == 'function'
                        and pcall(connection.Function) then
                        fired = true
                    end
                end
                if fired then return true, signalName end
            end
        end
        return false, 'no connections on that button'
    end

    --- Is the tap screen asking for a click right now? Tap's
    --- TextTransparency is 0 while it is, 1 once it has been tapped.
    local function tapShowing()
        local showing = false
        pcall(function()
            local gui = LocalPlayer:FindFirstChildOfClass('PlayerGui')
            if not gui then return end
            local loading = gui:FindFirstChild('LoadingGui')
            if not loading or loading.Enabled == false then return end
            local text = loading:FindFirstChild('Text')
            local tap = text and text:FindFirstChild('Tap')
            if not tap then return end
            showing = tap.TextTransparency < 0.9
        end)
        return showing
    end

    --- Stage 1. A real MouseButton1 click, which is the only thing that
    --- screen's InputBegan handler acts on.
    local function pressAnything()
        local vim = nil
        pcall(function() vim = game:GetService('VirtualInputManager') end)
        if not vim then return false, 'no VirtualInputManager on this executor' end
        local camera = workspace.CurrentCamera
        local view = camera and camera.ViewportSize or Vector2.new(800, 600)
        local x, y = view.X / 2, view.Y / 2
        local sent = pcall(function() vim:SendMouseButtonEvent(x, y, 0, true, game, 1) end)
        if not sent then return false, 'VirtualInputManager refused the input' end
        pcall(function() vim:SendMouseButtonEvent(x, y, 0, false, game, 1) end)
        continueState.taps = continueState.taps + 1
        return true, 'a click in the middle of the screen'
    end

    --- Find Continue and press it. Path first, then Name, then text.
    local function pressContinue()
        continueState.looked = continueState.looked + 1
        local direct = continueAtPath()
        if direct and buttonShowing(direct) then
            local ok, how = pressButton(direct)
            if ok then
                continueState.fired = true
                continueState.path = direct:GetFullName()
                print('[yazu] Continue pressed via ' .. tostring(how) .. ' at ' .. tostring(continueState.path))
            end
            return ok, how
        end
        local found = showingButtons()
        continueState.seen = #found
        for _, entry in ipairs(found) do
            if cleanText(entry.name) == CONTINUE_TEXT or entry.text == CONTINUE_TEXT then
                local ok, how = pressButton(entry.instance)
                if ok then
                    continueState.fired = true
                    continueState.path = entry.path
                    print('[yazu] Continue pressed via ' .. tostring(how) .. ' at ' .. tostring(entry.path))
                end
                return ok, how
            end
        end
        return false, 'no Continue on screen (' .. #found .. ' buttons showing)'
    end

    --- Write every showing button to disk, once, so the bench can read
    --- the real tree without rin pressing anything. The console is not
    --- reachable from here: Wave runs elevated, so the file is the only
    --- way a run reports back.
    local function writeButtonReport(note)
        if type(writefile) ~= 'function' then return false end
        local lines = { '[yazu] load-in ' .. LOADIN_BUILD .. ': ' .. tostring(note) }
        local gui = LocalPlayer:FindFirstChildOfClass('PlayerGui')
        if gui then
            local ok, kids = pcall(function() return gui:GetChildren() end)
            if ok and type(kids) == 'table' then
                for _, node in ipairs(kids) do
                    local enabled = 'n/a'
                    pcall(function() enabled = tostring(node.Enabled) end)
                    -- tostring on every part of it: a diagnostic report that
                    -- throws while describing the screen is worse than one
                    -- that prints 'nil' for a field an object does not carry.
                    lines[#lines + 1] = 'root  ' .. tostring(node.Name)
                        .. '  ' .. tostring(node.ClassName)
                        .. '  enabled=' .. tostring(enabled)
                end
            end
        end
        local client = gui and gui:FindFirstChild('ClientGui')
        lines[#lines + 1] = 'ClientGui found: ' .. tostring(client ~= nil)
        local screen = client and client:FindFirstChild('MenuScreen')
        lines[#lines + 1] = 'MenuScreen found: ' .. tostring(screen ~= nil)
        if screen then
            local vis = 'n/a'
            pcall(function() vis = tostring(screen.Visible) end)
            lines[#lines + 1] = 'MenuScreen.Visible: ' .. vis
            local ok, kids = pcall(function() return screen:GetChildren() end)
            if ok and type(kids) == 'table' then
                for _, node in ipairs(kids) do
                    local nvis = 'n/a'
                    pcall(function() nvis = tostring(node.Visible) end)
                    lines[#lines + 1] = '  MenuScreen.' .. node.Name .. '  '
                        .. node.ClassName .. '  visible=' .. nvis
                end
            end
        end
        local menu = screen and screen:FindFirstChild('Menu')
        lines[#lines + 1] = 'Menu found: ' .. tostring(menu ~= nil)
        if menu then
            local ok, kids = pcall(function() return menu:GetChildren() end)
            if ok and type(kids) == 'table' then
                for _, node in ipairs(kids) do
                    local nvis, ntext = 'n/a', ''
                    pcall(function() nvis = tostring(node.Visible) end)
                    pcall(function() ntext = tostring(node.Text) end)
                    lines[#lines + 1] = '  Menu.' .. node.Name .. '  ' .. node.ClassName
                        .. '  visible=' .. nvis .. '  text="' .. ntext .. '"'
                end
            end
        end
        local found = showingButtons()
        lines[#lines + 1] = 'showing buttons: ' .. #found
        for _, entry in ipairs(found) do
            lines[#lines + 1] = '  ' .. entry.name .. '  "' .. entry.text .. '"  ' .. entry.path
        end
        local connections = type(getconnections) == 'function' and getconnections or nil
        lines[#lines + 1] = 'getconnections: ' .. tostring(type(getconnections))
        if menu and connections then
            local target = menu:FindFirstChild('Continue')
            lines[#lines + 1] = 'Menu.Continue: ' .. tostring(target ~= nil)
            if target then
                for _, signalName in ipairs({ 'MouseButton1Down', 'MouseButton1Click', 'Activated' }) do
                    local okSig, list = pcall(function() return connections(target[signalName]) end)
                    lines[#lines + 1] = '  ' .. signalName .. ': '
                        .. (okSig and tostring(type(list) == 'table' and #list or list) or 'error')
                end
            end
        end
        pcall(writefile, 'Yazu/loadin_report.txt', table.concat(lines, '\n'))
        return true
    end

    State.BloodlinesButtonReport = writeButtonReport
    State.BloodlinesPressContinue = pressContinue
    State.BloodlinesShowingButtons = showingButtons
    State.BloodlinesPressAnything = pressAnything
    State.BloodlinesTapShowing = tapShowing

    local LoadGrp = (Tabs.blHome or Tab):AddLeftGroupbox('Load In')

    LoadGrp:AddToggle('BL_PressAnything', { Text = 'Tap To Start', Default = true,
        -- Only while LoadingGui.Text.Tap is actually showing, so the
        -- click cannot land on anything else.
        Tooltip = 'Click through the tap screen for you' })
    LoadGrp:AddToggle('BL_AutoContinue', { Text = 'Auto Continue', Default = true,
        Tooltip = 'Press Continue on the menu for you' })
    LoadGrp:AddSlider('BL_ContinueDelay', { Text = 'Wait First', Default = 2, Min = 0, Max = 15, Rounding = 0,
        Tooltip = 'Seconds to let the screen settle before pressing' })
    LoadGrp:AddButton({ Text = 'Press Continue Now', Func = function()
        local ok, why = pressContinue()
        Library:Notify(ok and 'Pressed Continue' or tostring(why), 4)
    end })
    LoadGrp:AddButton({ Text = 'Tap Now', Func = function()
        local ok, why = pressAnything()
        Library:Notify(ok and ('Sent ' .. why) or tostring(why), 4)
    end })
    LoadGrp:AddButton({ Text = 'Show Me The Buttons', Func = function()
        local found = showingButtons()
        if #found == 0 then
            Library:Notify('No buttons showing', 4)
            print('[yazu] no showing buttons in PlayerGui, gethui or CoreGui')
            return
        end
        print('[yazu] ' .. #found .. ' showing buttons:')
        for _, entry in ipairs(found) do
            local size = entry.size and (math.floor(entry.size.X) .. 'x' .. math.floor(entry.size.Y)) or '?'
            print(string.format('  %-20s %-24s %-10s %s', entry.name, '"' .. entry.text .. '"', size, entry.path))
        end
        Library:Notify(#found .. ' buttons listed in the console', 5)
    end })
    local ContinueStatus = LoadGrp:AddLabel('Idle.', true)

    local reported = false

    task.spawn(function()
        local startedAt = os.clock()
        while not Library.Unloaded do
            task.wait(0.5)
            if not continueState.fired then
                local wait_ = Options.BL_ContinueDelay and Options.BL_ContinueDelay.Value or 2
                if os.clock() - startedAt >= wait_ then
                    -- Stage 1 only while the tap label is up. Once it is
                    -- gone the menu is next, and nothing else gets clicked.
                    if Toggles.BL_PressAnything and Toggles.BL_PressAnything.Value and tapShowing() then
                        pressAnything()
                    elseif Toggles.BL_AutoContinue and Toggles.BL_AutoContinue.Value then
                        local pressed, why = pressContinue()
                        -- One report every run, pressed or not, because
                        -- the console is not reachable on an elevated
                        -- executor and a run that worked is worth as much
                        -- evidence as one that did not.
                        -- The first run reported "not pressed after 3
                        -- passes" while the menu had simply not appeared
                        -- yet: at that point MenuScreen.Menu.Visible is
                        -- still false. Report when it is pressed, or once
                        -- forty passes have gone by without it.
                        if not reported and (pressed or continueState.looked >= 40) then
                            reported = true
                            local note = pressed
                                and ('pressed on pass ' .. continueState.looked)
                                or ('not pressed after ' .. continueState.looked
                                    .. ' passes: ' .. tostring(why))
                            pcall(writeButtonReport, note)
                        end
                    end
                end
            end
        end
    end)

    task.spawn(function()
        while not Library.Unloaded do
            task.wait(2)
            local text
            if continueState.fired then
                text = 'Pressed Continue at ' .. tostring(continueState.path)
            elseif continueState.looked == 0 and continueState.taps == 0 then
                text = LOADIN_BUILD .. ' idle.'
            elseif tapShowing() then
                text = 'Tap screen is up. ' .. continueState.taps .. ' clicks sent.'
            else
                text = LOADIN_BUILD .. ': ' .. continueState.looked .. ' passes, '
                    .. continueState.seen .. ' buttons on screen, '
                    .. continueState.taps .. ' clicks sent.'
            end
            pcall(function() ContinueStatus:SetText(text) end)
        end
    end)
end

local CharGrp    = (Tabs.blHome or Tab):AddLeftGroupbox('Character')
local EspGrp     = (Tabs.blItemsMobs or Tab):AddLeftGroupbox('Item ESP')
local VisualGrp  = (Tabs.blOverlays or Tab):AddLeftGroupbox('Visual')
local ServerGrp  = (Tabs.blServers or Tab):AddLeftGroupbox('Server')
local MethodGrp  = (Tabs.blMisc or Tab):AddLeftGroupbox('Methods')

local SafeGrp    = (Tabs.blSafety or Tab):AddLeftGroupbox('Protect')
local RetreatGrp = (Tabs.blSafety or Tab):AddRightGroupbox('Retreat')
-- Avoiding players and retreating on low health share a mechanism and nothing
-- else: one is about other people, the other about your health bar. Six
-- controls each, on their own cards.
local AvoidGrp = (Tabs.blSafety or Tab):AddRightGroupbox('Avoid Players')
local DiagGrp    = (Tabs.blReports or Tab):AddLeftGroupbox('Reports')
local RecGrp     = (Tabs.blRecorder or Tab):AddLeftGroupbox('Recorder')
local GateGrp    = (Tabs.blSafety or Tab):AddRightGroupbox('Risky Features')
local LocalGrp   = (Tabs.blMovement or Tab):AddLeftGroupbox('Movement')
local AimGrp     = (Tabs.blCombat or Tab):AddRightGroupbox('Aim')
local TpGrp      = (Tabs.blTeleport or Tab):AddLeftGroupbox('Teleport')
local AutoGrp    = QuestGrp

State.BloodlinesUI = { Recorder = RecGrp, Reports = DiagGrp }

-- ================================================================
--  RISK GATE
--  Risky = features that move the character outside normal play (speed, fly, noclip, kill-brick removal) or
--  teleport it on demand. They stay locked until "Unlock risky features" is switched on, the switch is never
--  saved with a config, and switching it off turns every risky toggle off again. Progression features
--  (quests, farm, harvest, loot, parry) are not gated; the retreat from Auto Safety pauses them when HP is low.
-- ================================================================

local RISKY_IDS = { 'BL_Speed', 'BL_Fly', 'BL_Noclip', 'BL_NoKillBricks', 'BL_MultiJump', 'BL_NoCooldowns', 'BL_SilentAim' }
State.BloodlinesRiskyIds = RISKY_IDS

GateGrp:AddToggle('BL_UnlockRisky', { Text = 'Risky Features', Default = false,
    -- Speed, Fly, No Clip, No Kill Bricks and the Teleport tab stay locked until
    -- this is on. Off again turns them all off. Never saved with a config.
    Tooltip = 'Unlock speed, fly, noclip and teleport' })
GateGrp:AddLabel('Locked: Speed, Fly, No Clip, No Kill Bricks, Multi Jump, Clear client cooldowns, Aim Point, Teleport tab.', true)

-- ================================================================
--  SAFETY: BanMe gate, fall damage, instant log
-- ================================================================

local inDanger = false
local dangerSince = nil
local dangerSignal = nil   -- set below, once the safety block exists
if DataEvent then
    -- CONFIRMED on 1695: both arrive on DataEvent.OnClientEvent as the first
    -- argument, recorded in the 2026-12-28 captures. The server sends them; we
    -- only listen, so nothing here is detectable.
    connect(DataEvent.OnClientEvent, function(eventType)
        if eventType == 'InDanger' then
            inDanger = true
            dangerSince = os.clock()
            if dangerSignal then dangerSignal(true) end
        elseif eventType == 'OutOfDanger' then
            inDanger = false
            dangerSince = nil
            if dangerSignal then dangerSignal(false) end
        end
    end)
end

SafeGrp:AddToggle('BL_BlockBan', {
    Text = 'Block BanMe', Default = true,
    Tooltip = 'Drops DataEvent:FireServer("BanMe", ...) from the client anti-cheat. Server-side checks are not visible from the client.',
    Callback = function(state)
        if state and not installHook() then
            if Toggles.BL_BlockBan then Toggles.BL_BlockBan:SetValue(false) end
            return
        end
        hook.blockBan = state
    end,
})
SafeGrp:AddToggle('BL_NoFall', {
    Text = 'No Fall Damage', Default = true,
    -- Two layers. The fall damage is worked out on this client, so the scale it
    -- multiplies by is set to zero and the height it starts at is pushed out of
    -- reach; the namecall hook still drops the TakeDamage and KillMe calls as a
    -- backstop.
    Tooltip = 'Never take fall damage',
    Callback = function(state)
        if state and not installHook() then
            if Toggles.BL_NoFall then Toggles.BL_NoFall:SetValue(false) end
            return
        end
        hook.blockFall = state
    end,
})
do
    -- v.Fall_Damage_Begin is the height the client starts counting from and
    -- v.Fall_Damage_Scale the multiplier it applies (1695 env section). With the
    -- scale at zero nothing is reported in the first place, which is quieter
    -- than dropping the call after the client has already decided to send it.
    local savedBegin, savedScale
    local function restore()
        local v = clientState()
        if v then
            if savedBegin ~= nil then v[BUILD.FallBeginField] = savedBegin end
            if savedScale ~= nil then v[BUILD.FallScaleField] = savedScale end
        end
        savedBegin, savedScale = nil, nil
    end
    connect(RunService.Heartbeat, function()
        if not Toggles.BL_NoFall.Value then return end
        local v = clientState()
        if not v then return end
        if type(v[BUILD.FallScaleField]) == 'number' then
            if savedScale == nil then savedScale = v[BUILD.FallScaleField] end
            v[BUILD.FallScaleField] = 0
        end
        if type(v[BUILD.FallBeginField]) == 'number' then
            if savedBegin == nil then savedBegin = v[BUILD.FallBeginField] end
            v[BUILD.FallBeginField] = 1e9
        end
    end)
    Toggles.BL_NoFall:OnChanged(function()
        if not Toggles.BL_NoFall.Value then restore() end
    end)
    onCleanup(restore)
end
local function banReasonsText()
    local keys = {}
    for key in pairs(hook.reasons) do keys[#keys + 1] = key end
    table.sort(keys)
    local parts = {}
    for _, key in ipairs(keys) do parts[#parts + 1] = key .. ' x' .. tostring(hook.reasons[key]) end
    return #parts > 0 and table.concat(parts, ', ') or '(none)'
end

SafeGrp:AddButton({ Text = 'Print Blocked BanMe Count', Func = function()
    Library:Notify('Blocked BanMe reports: ' .. tostring(hook.blockedBans) .. ' | ' .. banReasonsText(), 10)
end })
SafeGrp:AddButton({ Text = 'Reset Character', Func = function()
    LocalPlayer:Kick('')
    task.wait(2.5)
    game:Shutdown()
end })
SafeGrp:AddButton({ Text = 'Instant Log', Func = function()
    if inDanger then
        Library:Notify('In danger: not logging out')
        return
    end
    LocalPlayer:Kick('')
    task.wait(2.5)
    game:Shutdown()
end })

task.defer(function()
    if Toggles.BL_BlockBan.Value or Toggles.BL_NoFall.Value then
        if installHook() then
            hook.blockBan = Toggles.BL_BlockBan.Value
            hook.blockFall = Toggles.BL_NoFall.Value
        end
    end
end)

-- Other players that have a loaded character. Used by player avoidance and by the movers that pick destinations.
function rt.otherPlayers()
    local out = {}
    for _, player in ipairs(Players:GetPlayers()) do
        if player ~= LocalPlayer then
            local character = player.Character
            local root = character and character:FindFirstChild('HumanoidRootPart')
            if root then
                local pos = root.Position
                out[#out + 1] = { name = player.Name, alt = player.DisplayName, x = pos.X, y = pos.Y, z = pos.Z }
            end
        end
    end
    return out
end

function rt.nearestOtherTo(pos)
    local ignoreOption = Options.BL_AvoidIgnore
    local ignore = Pure.parseNameSet(ignoreOption and ignoreOption.Value or '')
    return Pure.nearestOther(rt.otherPlayers(), pos.X, pos.Y, pos.Z, ignore)
end

-- True when avoidance is on and a (non-ignored) player is within `radius` of `pos`. Also returns who and how far.
function rt.playerNear(pos, radius)
    local toggle = Toggles.BL_AvoidPlayers
    if not (toggle and toggle.Value) then return false end
    local who, dist = rt.nearestOtherTo(pos)
    return who ~= nil and dist <= radius, who and who.name, dist
end

-- ================================================================
--  AUTO SAFETY
--  Below the retreat HP the character is moved to a platform far from the fight; once HP is back at the
--  return threshold it is moved back to where it was. While retreated, no other feature may move the
--  character (rt.tryMove / placeRoot refuse). The platform is a local part, invisible to other players.
--  UNVERIFIED in game: whether health regenerates on its own at the safe spot, and whether the server
--  accepts the position jump (BanMe reports are dropped by the hook while Block BanMe Reports is on).
-- ================================================================

RetreatGrp:AddToggle('BL_AutoSafety', { Text = 'Retreat', Default = true,
    Tooltip = 'Teleports to a far platform below the retreat HP and back once healed. Pauses every other mover meanwhile.' })
RetreatGrp:AddSlider('BL_SafeEnterHP', { Text = 'Retreat Below HP %', Default = 50, Min = 5, Max = 90, Rounding = 0 })
RetreatGrp:AddSlider('BL_SafeExitHP', { Text = 'Return At HP %', Default = 90, Min = 20, Max = 100, Rounding = 0 })
-- rin asked for the sensei rather than a part in the sky, so that is the
-- default now. The old modes stay for anyone who wants them.
RetreatGrp:AddDropdown('BL_SafeMode', { Text = 'Safe Spot', Default = 'Village sensei',
    Values = { 'Village sensei', 'Sky above you', 'Far away', 'Saved spot' },
    Tooltip = 'Where to go when HP is low' })
RetreatGrp:AddSlider('BL_SenseiBusy', { Text = 'Sensei Busy Range', Default = 60, Min = 10, Max = 300, Rounding = 0,
    Tooltip = 'Another player this close counts as the sensei being taken' })
RetreatGrp:AddSlider('BL_SafeDistance', { Text = 'Safe Spot Distance (studs)', Default = 3000, Min = 500, Max = 20000, Rounding = 0 })
AvoidGrp:AddToggle('BL_AvoidPlayers', { Text = 'Avoid Players', Default = false,
    -- When another player gets within range, you go to the Safe Spot and every
    -- mover pauses. You come back once they are clear and the minimum time has
    -- passed. Fruit and quest trips also skip places with a player near.
    --
    -- This was on by default at 150 studs, which on a populated server means a
    -- farm that parks on the first passer-by and holds there while its toggle
    -- stays lit, because the avoidance retreat blocks every other mover. The
    -- feature is right for hiding; it is wrong as the default state of a farm,
    -- so it is now something you reach for.
    Tooltip = 'Hide at the safe spot when someone is near. Holds every farm while it is up.' })
AvoidGrp:AddSlider('BL_AvoidRange', { Text = 'Avoid Range (studs)', Default = 150, Min = 30, Max = 600, Rounding = 0,
    Tooltip = 'Uncalibrated. Players farther than the game streams to are not loaded and cannot be seen at all.' })
AvoidGrp:AddDropdown('BL_AvoidMode', { Text = 'When Someone Is Near',
    Default = 'Move to another boss',
    Values = { 'Move to another boss', 'Hide at the safe spot' },
    -- Hiding parks the farm: the retreat it raises refuses every other mover
    -- until the player leaves, so the farm waits with its toggle lit and
    -- nothing to show for it. Moving on keeps the farm running and simply
    -- treats a crowded boss as one that is busy, which is what it is.
    Tooltip = 'Moving on keeps farming. Hiding parks everything until they leave.' })
AvoidGrp:AddSlider('BL_AvoidMinAway', { Text = 'Minimum Time Away (s)', Default = 8, Min = 2, Max = 90, Rounding = 0 })
AvoidGrp:AddSlider('BL_AvoidGiveUp', { Text = 'Stop Hiding After (s)', Default = 120, Min = 0, Max = 900, Rounding = 0,
    Tooltip = 'A player who parks on your safe spot cannot hold the farm forever. 0 waits as long as it takes.' })
AvoidGrp:AddInput('BL_AvoidIgnore', { Default = '', Text = 'Never avoid (names)', Placeholder = 'friend1, friend2' })
RetreatGrp:AddSlider('BL_SafeMaxAway', { Text = 'Max Time Away', Default = 0, Min = 0, Max = 600, Rounding = 0 })

do
    local safety = rt.safety
    local savedSpot

    -- ── the senseis ───────────────────────────────────────────
    --
    --  rin: "instead of the safe spot being really high up in the air on
    --  a random part, can you make it in front of the Snow Village
    --  sensei? And the second spot, if someone is near the Snow Village
    --  sensei, is the Durana Village sensei."
    --
    --  CONFIRMED. The dump's npcGroups lists one NPC named "Snow Sensei"
    --  parented straight to Workspace:
    --
    --      Snow Sensei | Workspace | count 1
    --      SpawnCF (-3213.6985, -41.2733, -5037.3188), yawed 180
    --      [npcGroups | dump 1798523326 | this bench has not walked there]
    --
    --  UNKNOWN. The Durana Village sensei is not in that dump. Streaming
    --  was on and the client was standing in the Snow village, so only
    --  that village's NPCs were loaded and listed. No coordinate for it
    --  is invented here. It is looked up by name at runtime, and when it
    --  is not loaded the retreat says so and stays at the Snow one rather
    --  than flying to a number nobody measured.
    local SNOW_SENSEI_CF = CFrame.new(-3213.6985, -41.2733, -5037.3188)
        * CFrame.Angles(0, math.pi, 0)
    local SNOW_SENSEI_NAME = 'Snow Sensei'
    --  CONFIRMED, and it is no longer a guess. The world save taken on
    --  rin's machine on 2026-12-29 carries 18.1 MB of the game's own
    --  decompiled source, and the NPC dialog table in it names all four:
    --
    --      Data1063["Sorythia Sensei"] = { BodyType = "Humanoid", ... }
    --      Data1063["Durana Sensei"]   = { BodyType = "Humanoid", ... }
    --      Data1063["Rain Sensei"]     = { BodyType = "Humanoid", ... }
    --      Data1063["Snow Sensei"]     = { BodyType = "Humanoid", ... }
    --
    --  [world_1798533195.rbxlx | place 10266164381 | 2026-12-29]
    --
    --  The spelling that was guessed here, "Durana Village Sensei", is
    --  not one of them, so it is gone.
    local DURANA_SENSEI_NAMES = { 'Durana Sensei' }
    --  The other two are real senseis in the same table and serve as
    --  further fallbacks if neither of the first two is loaded.
    local OTHER_SENSEI_NAMES = { 'Sorythia Sensei', 'Rain Sensei' }

    --  CONFIRMED, measured rather than guessed. The hub walked the
    --  character to Durana Village and took a second world save there.
    --  "Durana Sensei" streamed in after five seconds, and this is its
    --  Model's own PrimaryPart, read out of that file:
    --
    --      PrimaryPart referent 18663, HumanoidRootPart
    --        X 2079.7900390625
    --        Y  -11.749000549316406
    --        Z 1172.5560302734375
    --        R00 -0.7071342  R02 -0.7070793   -> yaw -135.002 degrees
    --
    --  [world_1798534348.rbxlx | place 10266164381 | 2026-12-29]
    local DURANA_SENSEI_CF = CFrame.new(2079.79004, -11.74900, 1172.55603)
        * CFrame.Angles(0, math.rad(-135.002), 0)

    --  The village itself, from the game's own map table. Kept because a
    --  later survey starts from it, not because anything retreats to it.
    --      PointName part at 1887.2225, -128.1394, 1020.4687
    --  [world_1798533195.rbxlx | place 10266164381 | 2026-12-29]
    local DURANA_VILLAGE = Vector3.new(1887.2225, -128.1394, 1020.4687)

    --- A model's own CFrame, whatever part it keeps it on.
    local function modelCF(model)
        if not model then return nil end
        local part = model.PrimaryPart
            or model:FindFirstChild('HumanoidRootPart')
            or model:FindFirstChild('Torso')
            or model:FindFirstChildWhichIsA('BasePart')
        return part and part.CFrame or nil
    end

    --- Standing in front of someone, facing them. Four studs out along
    --- their look direction, which is where a player queuing for a
    --- sensei actually stands.
    local function inFrontOf(cf)
        local front = (cf * CFrame.new(0, 0, -4)).Position
        return CFrame.new(front, cf.Position)
    end

    local function senseiCF(name)
        local node = workspace:FindFirstChild(name)
        if not node then return nil end
        return modelCF(node)
    end

    --- The live model if it is streamed in, the measured CFrame if it is
    --- not. Same shape as the Snow one: a measurement stands in for a
    --- model that is simply out of range, never for one nobody measured.
    local function duranaSenseiCF()
        for _, name in ipairs(DURANA_SENSEI_NAMES) do
            local cf = senseiCF(name)
            if cf then return cf end
        end
        return DURANA_SENSEI_CF
    end

    --- Any other sensei the game knows about, if neither of the first
    --- two is loaded. Named, never guessed: the four names come from the
    --- game's own NPC table.
    local function otherSenseiCF()
        for _, name in ipairs(OTHER_SENSEI_NAMES) do
            local cf = senseiCF(name)
            if cf then return cf, name end
        end
        return nil
    end

    --- Anyone but us standing within `range` of `position`. Returns a name.
    local function someoneNear(position, range)
        for _, player in ipairs(Players:GetPlayers()) do
            if player ~= LocalPlayer then
                local character = player.Character
                local root = character and character:FindFirstChild('HumanoidRootPart')
                if root and (root.Position - position).Magnitude <= range then
                    return player.Name
                end
            end
        end
        return nil
    end

    --- Which sensei to stand at, and why. Returns CFrame, reason.
    local function senseiSpot()
        local snow = senseiCF(SNOW_SENSEI_NAME) or SNOW_SENSEI_CF
        local range = Options.BL_SenseiBusy and Options.BL_SenseiBusy.Value or 60
        local who = someoneNear(snow.Position, range)
        if not who then
            return inFrontOf(snow), 'the Snow Village sensei'
        end
        local durana = duranaSenseiCF()
        if durana then
            return inFrontOf(durana), 'the Durana Village sensei, ' .. who .. ' is at the Snow one'
        end
        local other, otherName = otherSenseiCF()
        if other then
            return inFrontOf(other), 'the ' .. tostring(otherName)
                .. ', ' .. who .. ' is at the Snow one and the Durana one is not loaded'
        end
        -- Standing beside a busy sensei is still better than standing on a
        -- coordinate nobody has measured, so the village is not used as a
        -- destination here. It is reported instead, because knowing which
        -- village to walk to is the whole of what is missing.
        return inFrontOf(snow),
            'the Snow Village sensei anyway: no other sensei is loaded. '
            .. 'Durana Village is at '
            .. string.format('%.1f, %.1f, %.1f',
                DURANA_VILLAGE.X, DURANA_VILLAGE.Y, DURANA_VILLAGE.Z)
    end

    --- Every model in the world whose name carries "sensei", with where
    --- it stands. This is how the Durana one gets its real name: by
    --- reading rin's running game rather than by guessing here.
    local function senseiCensus()
        local out = {}
        local ok, kids = pcall(function() return workspace:GetChildren() end)
        if not ok or type(kids) ~= 'table' then return out end
        for _, node in ipairs(kids) do
            if string.find(string.lower(node.Name), 'sensei', 1, true) then
                local cf = modelCF(node)
                out[#out + 1] = {
                    name = node.Name,
                    class = node.ClassName,
                    position = cf and cf.Position or nil,
                }
            end
        end
        return out
    end

    State.BloodlinesSenseiCensus = senseiCensus
    State.BloodlinesSenseiSpot = senseiSpot

    -- One file, once, a little after load. The executor's console is not
    -- readable from the bench, and the Durana sensei's name is the one
    -- thing about this feature that is still a guess.
    task.spawn(function()
        task.wait(20)
        if type(writefile) ~= 'function' then return end
        local lines = { '[yazu] senseis in this world' }
        local census = senseiCensus()
        lines[#lines + 1] = 'models matching "sensei": ' .. #census
        for _, entry in ipairs(census) do
            lines[#lines + 1] = '  ' .. entry.name .. '  ' .. entry.class
                .. '  ' .. tostring(entry.position)
        end
        local snowLive = senseiCF(SNOW_SENSEI_NAME)
        lines[#lines + 1] = 'Snow Sensei loaded: ' .. tostring(snowLive ~= nil)
        if snowLive then
            lines[#lines + 1] = '  live at ' .. tostring(snowLive.Position)
            lines[#lines + 1] = '  dump had ' .. tostring(SNOW_SENSEI_CF.Position)
        end
        lines[#lines + 1] = 'Durana sensei loaded: ' .. tostring(duranaSenseiCF() ~= nil)
        local cf, why = senseiSpot()
        lines[#lines + 1] = 'retreat would go to ' .. tostring(why)
        lines[#lines + 1] = '  standing at ' .. tostring(cf.Position)
        pcall(writefile, 'Yazu/sensei_report.txt', table.concat(lines, '\n'))
    end)

    --- Where a retreat goes. A CFrame for the sensei modes, a Vector3 for
    --- the rest, so the character can be turned to face the sensei.
    local function spotFor(origin)
        local mode = Options.BL_SafeMode.Value
        local distance = Options.BL_SafeDistance.Value
        if mode == 'Village sensei' then
            local cf, why = senseiSpot()
            return cf, why
        end
        if mode == 'Saved spot' and savedSpot then return savedSpot end
        if mode == 'Far away' then return Vector3.new(origin.X + distance, origin.Y + 200, origin.Z) end
        return Vector3.new(origin.X, origin.Y + distance, origin.Z)
    end

    local function makePlatform(pos)
        local part = Instance.new('Part')
        part.Name = 'YazuSafe'
        part.Anchored = true
        part.CanCollide = true
        part.Size = Vector3.new(80, 2, 80)
        part.Transparency = 0.6
        part.CFrame = CFrame.new(pos - Vector3.new(0, 1.5, 0))
        part.Parent = workspace
        return part
    end

    local function clearPlatform()
        if safety.platform then safety.platform:Destroy() end
        safety.platform = nil
    end

    local function reset()
        clearPlatform()
        safety.active, safety.returning, safety.returnCF, safety.spot, safety.manual = false, false, nil, nil, false
        safety.spotCF = nil
        safety.avoid, safety.avoidWho = false, nil
    end

    --- Which farms are running right now, by the name rin sees on the card.
    -- While the retreat is active, placeRoot and tryMove refuse every owner
    -- but 'safety' and 'manual', so a farm that is on simply stops moving.
    -- It used to do that without a word, and a farm standing still with its
    -- toggle lit looks broken rather than held.
    local function farmsRunning()
        local names = {}
        local watched = {
            { flag = 'BL_AutoFarm', label = 'Boss Farm' },
            { flag = 'BL_AutoHarvest', label = 'Item Farm' },
            { flag = 'BL_AutoLoot', label = 'Auto Loot' },
            { flag = 'BL_AutoFruits', label = 'Auto Fruits' },
            { flag = 'BL_AutoQuest', label = 'Auto Quest' },
        }
        for _, entry in ipairs(watched) do
            local toggle = Toggles[entry.flag]
            if toggle and toggle.Value then names[#names + 1] = entry.label end
        end
        return names
    end

    local function sayItIsHolding()
        local names = farmsRunning()
        if #names == 0 then return end
        Library:Notify('Retreat is holding ' .. table.concat(names, ' and ')
            .. '. Nothing else can move you while it is up; it lets go when'
            .. ' the danger passes.', 7)
    end

    local function retreat()
        local _, _, root = getCharacter()
        if not root or safety.active then return end
        local spot, why = spotFor(root.Position)
        safety.returnCF = root.CFrame
        safety.spot = spot
        safety.since = os.clock()
        safety.active = true
        -- A sensei stands on the village floor. The spawned platform is
        -- for the sky and far-away spots, which have nothing underfoot.
        if typeof(spot) == 'CFrame' then
            -- The drift check below works in positions, so the spot stays
            -- a Vector3 and the facing rides alongside it.
            safety.spot = spot.Position
            safety.spotCF = spot
            safety.platform = nil
            placeRoot('safety', spot)
            Library:Notify('Retreated to ' .. tostring(why), 5)
            sayItIsHolding()
            return
        end
        safety.spotCF = nil
        safety.platform = makePlatform(spot)
        placeRoot('safety', CFrame.new(spot + Vector3.new(0, 3, 0)))
        Library:Notify('Auto Safety: retreated')
        sayItIsHolding()
    end

    local function comeBack()
        if not safety.active or safety.returning then return end
        safety.returning = true
        local cf = safety.returnCF
        if cf then travelTo('safety', cf) end
        reset()
        Library:Notify('Auto Safety: back at the saved position')
    end

    connect(RunService.Heartbeat, function()
        if safety.avoid then return end   -- a player-avoidance retreat is held by its own loop below
        if not Toggles.BL_AutoSafety.Value and not safety.active then return end
        local _, hum, root = getCharacter()
        if not hum then return end
        if hum.MaxHealth <= 0 then return end
        local pct = hum.Health / hum.MaxHealth * 100
        if not Toggles.BL_AutoSafety.Value then
            if safety.active and not safety.returning and not safety.manual then task.spawn(comeBack) end
            return
        end
        if safety.forced and pct >= Options.BL_SafeExitHP.Value then safety.forced = false end
        local verdict = Pure.safetyDecision(safety.active, pct, Options.BL_SafeEnterHP.Value, Options.BL_SafeExitHP.Value)
        if verdict == 'retreat' then
            if not safety.forced then retreat() end   -- after a timed-out stay, do not bounce straight back until healed
        elseif verdict == 'return' then
            task.spawn(comeBack)
        elseif safety.active and not safety.returning then
            local maxAway = Options.BL_SafeMaxAway.Value
            if maxAway > 0 and os.clock() - safety.since >= maxAway then
                safety.forced = true
                task.spawn(comeBack)
            elseif safety.spot and (root.Position - safety.spot).Magnitude > 40 then
                placeRoot('safety', safety.spotCF
                    or CFrame.new(safety.spot + Vector3.new(0, 3, 0)))
            end
        end
    end)

    -- Player avoidance: 4 checks a second. Distance is measured from where you would come back to while away.
    do
        local acc, lastText = 0, nil
        connect(RunService.Heartbeat, function(dt)
            acc = acc + dt
            if acc < 0.25 then return end
            acc = 0
            local toggle = Toggles.BL_AvoidPlayers
            if not toggle or not rt.status then return end
            if safety.avoid and not toggle.Value then
                task.spawn(comeBack)
                return
            end
            if not toggle.Value then
                rt.status.avoid = 'off'
                return
            end
            local _, _, root = getCharacter()
            if not root then return end
            if safety.active and not safety.avoid then
                rt.status.avoid = 'idle (low-HP retreat active)'
                return
            end
            local origin = (safety.avoid and safety.returnCF) and safety.returnCF.Position or root.Position
            local who, dist = rt.nearestOtherTo(origin)
            local range = Options.BL_AvoidRange.Value
            local away = safety.avoid and (os.clock() - (safety.since or os.clock())) or 0
            local verdict = Pure.avoidDecision(safety.avoid == true, dist, range, range * 1.25 + 10, away, Options.BL_AvoidMinAway.Value)
            if verdict == 'flee' and rt.avoidHold and os.clock() < rt.avoidHold then
                -- Just gave up on hiding from this one. Re-fleeing immediately
                -- would be the same wait again under a new name.
                rt.status.avoid = string.format('%s is near; carrying on anyway for %ds',
                    tostring(who and who.name), math.floor(rt.avoidHold - os.clock()))
            elseif verdict == 'flee' then
                -- Moving on is the default. The farm's own target picking skips
                -- a boss with somebody standing on it, so there is nothing to
                -- hold here: flagging the avoidance is enough, and the farm
                -- routes to the next clear boss by itself. Only hiding raises
                -- the retreat, because only hiding needs everything stopped.
                if (Options.BL_AvoidMode and Options.BL_AvoidMode.Value) ~= 'Hide at the safe spot' then
                    if not rt.avoidMovedOn or os.clock() - rt.avoidMovedOn > 20 then
                        rt.avoidMovedOn = os.clock()
                        Library:Notify('Avoid players: ' .. tostring(who and who.name) .. ' is '
                            .. math.floor(dist) .. ' studs away; moving on to another boss', 5)
                    end
                else
                    retreat()
                    if safety.active then
                        safety.avoid, safety.avoidWho = true, who and who.name
                        Library:Notify('Avoid players: ' .. tostring(safety.avoidWho) .. ' is ' .. math.floor(dist) .. ' studs away; moved to the safe spot')
                    end
                end
            elseif safety.avoid and not safety.returning
                and Options.BL_AvoidGiveUp.Value > 0
                and away >= Options.BL_AvoidGiveUp.Value then
                -- Hiding has outlasted its worth. Come back, and do not flee
                -- from the same spot again until the hold is up.
                rt.avoidHold = os.clock() + math.max(30, Options.BL_AvoidGiveUp.Value)
                Library:Notify('Avoid players: hid for ' .. math.floor(away)
                    .. 's and they have not left; going back to work', 6)
                task.spawn(comeBack)
            elseif verdict == 'return' and not safety.returning then
                task.spawn(comeBack)
            elseif safety.avoid and safety.spot and (root.Position - safety.spot).Magnitude > 40 and not safety.returning then
                placeRoot('safety', safety.spotCF
                    or CFrame.new(safety.spot + Vector3.new(0, 3, 0)))
            end
            local text
            if safety.avoid then
                text = string.format('hiding from %s (%s studs, %ds away)', tostring(safety.avoidWho), dist == math.huge and 'clear' or tostring(math.floor(dist)), math.floor(away))
            else
                text = (who and dist ~= math.huge) and string.format('watching: %s at %d studs', who.name, math.floor(dist)) or 'nobody near'
            end
            if text ~= lastText then lastText = text rt.status.avoid = text end
        end)
    end

    -- A new character has no meaningful return position.
    connect(LocalPlayer.CharacterAdded, function()
        safety.forced = false
        if safety.active then reset() end
    end)

    RetreatGrp:AddButton({ Text = 'Save Safe Spot Here', Func = function()
        local _, _, root = getCharacter()
        if not root then Library:Notify('No living character') return end
        savedSpot = root.Position
        Library:Notify('Safe spot saved (used when Safe Spot is "Saved spot")')
    end })
    RetreatGrp:AddButton({ Text = 'Retreat Now', Func = function()
        retreat()
        if safety.active then safety.manual = true end
    end })
    RetreatGrp:AddButton({ Text = 'Return Now', Func = function() task.spawn(comeBack) end })

    -- Shared with features/bloodlines_recovery.lua, which drives the retreat
    -- from the game's own danger signal and owns the pending-pickup ledger.
    -- Everything it needs is here: force a retreat, ask whether one is running,
    -- and be told when the character is back.
    local returnWatchers = {}
    -- The feature check could see how far the character walked and nothing
    -- about why. The farm writes its own reason into rt.status every pass, and
    -- that string is the difference between "0.0 studs" and "0.0 studs because
    -- no boss is loaded".
    State.BloodlinesStatus = function()
        local out = {}
        for key, value in pairs(rt.status or {}) do
            if type(value) == 'string' then out[key] = value end
        end
        return out
    end
    -- Read by the feature check. BloodlinesStatus carries strings only, and
    -- these are counts, so they need their own door.
    State.BloodlinesGripLog = function()
        local out = {}
        for key, value in pairs(rt.gripLog or {}) do out[key] = value end
        return out
    end
    State.BloodlinesSafety = {
        force = function(why)
            if safety.active then return false end
            retreat()
            if safety.active then
                safety.manual = true   -- do not bounce back on the HP rule alone
                if why then rt.status.safety = tostring(why) end
                return true
            end
            return false
        end,
        release = function()
            if not safety.active then return false end
            safety.manual = false
            task.spawn(comeBack)
            return true
        end,
        isActive = function() return safety.active == true end,
        isReturning = function() return safety.returning == true end,
        returnPosition = function() return safety.returnCF end,
        onReturn = function(fn)
            if type(fn) == 'function' then returnWatchers[#returnWatchers + 1] = fn end
        end,
        inDanger = function() return inDanger end,
        dangerSince = function() return dangerSince end,
        onDanger = function(fn)
            if type(fn) ~= 'function' then return end
            local previous = dangerSignal
            dangerSignal = function(state)
                if previous then pcall(previous, state) end
                pcall(fn, state)
            end
        end,
    }

    do
        local wasActive = false
        connect(RunService.Heartbeat, function()
            local now = safety.active == true
            if wasActive and not now then
                for index = 1, #returnWatchers do pcall(returnWatchers[index]) end
            end
            wasActive = now
        end)
    end

    onCleanup(function()
        if safety.active and safety.returnCF then placeRoot('safety', safety.returnCF) end
        reset()
    end)
end

-- ================================================================
--  LOCAL: speed, fly, noclip, kill bricks
-- ================================================================

LocalGrp:AddToggle('BL_Speed', { Text = 'Speed', Default = false })
LocalGrp:AddSlider('BL_SpeedValue', {
    Text = 'Move Speed', Default = 50, Min = 16, Max = MAX_SPEED, Rounding = 0,
    Tooltip = 'Capped below ' .. BUILD.WalkSpeedBanThreshold .. ': the client reports BanMe at WalkSpeed >= ' .. BUILD.WalkSpeedBanThreshold .. '.',
})
do
    -- The client writes Humanoid.WalkSpeed = v.OriginSpeed of its own accord
    -- whenever a stun, a block, an animation or a page change ends (L3942,
    -- L12702 and others), so setting the Humanoid alone gets undone within a
    -- second. v.OriginSpeed is what it restores from, so both are written and
    -- both are put back on the way out. OriginSpeed was 16 in the dump.
    local saved, savedOrigin
    local function restore()
        local _, hum = getCharacter()
        if hum and saved then hum.WalkSpeed = saved end
        local v = clientState()
        if v and savedOrigin then v[BUILD.OriginSpeedField] = savedOrigin end
        saved, savedOrigin = nil, nil
    end
    connect(RunService.Heartbeat, function()
        if not Toggles.BL_Speed.Value then return end
        local _, hum = getCharacter()
        if not hum then return end
        if not saved then saved = hum.WalkSpeed end
        local want = math.min(Options.BL_SpeedValue.Value, MAX_SPEED)
        hum.WalkSpeed = want
        local v = clientState()
        if v and type(v[BUILD.OriginSpeedField]) == 'number' then
            if not savedOrigin then savedOrigin = v[BUILD.OriginSpeedField] end
            v[BUILD.OriginSpeedField] = want
        end
    end)
    Toggles.BL_Speed:OnChanged(function()
        if not Toggles.BL_Speed.Value then restore() end
    end)
    onCleanup(restore)
end

LocalGrp:AddToggle('BL_Fly', { Text = 'Fly', Default = false,
    Tooltip = 'CFrame movement; no BodyMovers (the client reports BanMe when one is added).' })
LocalGrp:AddSlider('BL_FlySpeed', { Text = 'Fly Speed', Default = 60, Min = 10, Max = 200, Rounding = 0 })
connect(RunService.RenderStepped, function(dt)
    if not Toggles.BL_Fly.Value then return end
    if UserInputService:GetFocusedTextBox() then return end
    local char, hum, root = getCharacter()
    if not char then return end
    local cam = workspace.CurrentCamera
    local move = Vector3.new(0, 0, 0)
    if UserInputService:IsKeyDown(Enum.KeyCode.W) then move = move + cam.CFrame.LookVector end
    if UserInputService:IsKeyDown(Enum.KeyCode.S) then move = move - cam.CFrame.LookVector end
    if UserInputService:IsKeyDown(Enum.KeyCode.D) then move = move + cam.CFrame.RightVector end
    if UserInputService:IsKeyDown(Enum.KeyCode.A) then move = move - cam.CFrame.RightVector end
    if UserInputService:IsKeyDown(Enum.KeyCode.Space) then move = move + Vector3.new(0, 1, 0) end
    if UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) then move = move - Vector3.new(0, 1, 0) end
    if move.Magnitude > 0 then
        root.CFrame = root.CFrame + move.Unit * Options.BL_FlySpeed.Value * dt
    end
    zeroVelocity(root)
end)

LocalGrp:AddToggle('BL_Noclip', { Text = 'No Clip', Default = false })
do
    local original = setmetatable({}, { __mode = 'k' })
    local function restore()
        for part, value in pairs(original) do
            if part.Parent then part.CanCollide = value end
            original[part] = nil
        end
    end
    connect(RunService.Stepped, function()
        if not Toggles.BL_Noclip.Value then return end
        local char = LocalPlayer.Character
        if not char then return end
        for _, part in ipairs(char:GetDescendants()) do
            if part:IsA('BasePart') then
                if original[part] == nil then original[part] = part.CanCollide end
                part.CanCollide = false
            end
        end
    end)
    Toggles.BL_Noclip:OnChanged(function()
        if not Toggles.BL_Noclip.Value then restore() end
    end)
    onCleanup(restore)
end

LocalGrp:AddToggle('BL_NoKillBricks', { Text = 'No Kill Bricks', Default = false,
    Tooltip = 'Disables touch events on parts named ' .. table.concat(BUILD.KillBrickNames, ', ') .. ' (client side).' })
do
    local original = setmetatable({}, { __mode = 'k' })
    local isBrick = {}
    for _, name in ipairs(BUILD.KillBrickNames) do isBrick[name] = true end
    local function apply(inst)
        if isBrick[inst.Name] and inst:IsA('BasePart') then
            if original[inst] == nil then original[inst] = inst.CanTouch end
            inst.CanTouch = false
        end
    end
    local function restore()
        for part, value in pairs(original) do
            if part.Parent then part.CanTouch = value end
            original[part] = nil
        end
    end
    connect(workspace.ChildAdded, function(inst)
        if Toggles.BL_NoKillBricks.Value then apply(inst) end
    end)
    Toggles.BL_NoKillBricks:OnChanged(function()
        if Toggles.BL_NoKillBricks.Value then
            for _, inst in ipairs(workspace:GetChildren()) do apply(inst) end
        else
            restore()
        end
    end)
    onCleanup(restore)
end

LocalGrp:AddToggle('BL_MultiJump', { Text = 'Multi Jump', Default = false,
    Tooltip = 'Keeps the client\'s own double and triple jump available instead of spent. Fields from the 1695 env section: canDoubleJump, hasDoubleJumped, canTripleJump, hasTripleJumped.' })
do
    -- The client grants a double and a triple jump and marks them spent. Holding
    -- the two "can" flags true and the two "has" flags false leaves them unspent,
    -- which is the same path the game itself uses rather than a new velocity.
    local touched = false
    local function restore()
        local v = clientState()
        if v and touched then
            v[BUILD.JumpFields.hasDoubleJumped] = true
            v[BUILD.JumpFields.hasTripleJumped] = true
        end
        touched = false
    end
    connect(RunService.Heartbeat, function()
        if not Toggles.BL_MultiJump.Value then return end
        local v = clientState()
        if not v then return end
        touched = true
        v[BUILD.JumpFields.canDoubleJump] = true
        v[BUILD.JumpFields.canTripleJump] = true
        v[BUILD.JumpFields.hasDoubleJumped] = false
        v[BUILD.JumpFields.hasTripleJumped] = false
    end)
    Toggles.BL_MultiJump:OnChanged(function()
        if not Toggles.BL_MultiJump.Value then restore() end
    end)
    onCleanup(restore)
end

LocalGrp:AddToggle('BL_NoCooldowns', { Text = 'Clear client cooldowns', Default = false,
    -- Clears the cooldown flags this client keeps for itself (pickup, drop,
    -- grip, dash, keys, rings, accessories, ailments, carry, extraction, debris,
    -- chakra feet, commands). The server keeps its own: this only stops your
    -- client refusing to ask.
    Tooltip = 'Clear the client-side cooldown flags' })
do
    local snapshot = {}
    local function restore()
        local v = clientState()
        if v then
            for field, value in pairs(snapshot) do v[field] = value end
        end
        snapshot = {}
    end
    connect(RunService.Heartbeat, function()
        if not Toggles.BL_NoCooldowns.Value then return end
        local v = clientState()
        if not v then return end
        for _, field in ipairs(BUILD.CooldownFields) do
            local current = v[field]
            if current ~= nil and current ~= false then
                if snapshot[field] == nil then snapshot[field] = current end
                v[field] = false
            end
        end
    end)
    Toggles.BL_NoCooldowns:OnChanged(function()
        if not Toggles.BL_NoCooldowns.Value then restore() end
    end)
    onCleanup(restore)
end

-- ================================================================
--  CHARACTER
--  Everything here is read out of the two tables the client publishes:
--  _G.Data (235 fields, the player's saved data as this client last read it)
--  and _G.v (165 fields, the client's live state). Nothing is sent and
--  nothing is written. A field that is missing simply does not appear.
-- ================================================================

local CharStatus = CharGrp:AddLabel('No data read yet.', true)
local CharSkills = CharGrp:AddLabel('', true)
CharGrp:AddLabel('Read from the game\'s own _G.Data and _G.v. Nothing is sent.', true)

do
    -- field -> label, in the order they are shown. Names are as the 1695 env
    -- section spells them; a name the build drops is skipped, not guessed at.
    local SHOW = {
        { 'Name', 'Name' }, { 'Bloodline', 'Bloodline' }, { 'Village', 'Village' }, { 'Clan', 'Clan' },
        { 'Title', 'Title' }, { 'Age', 'Age' }, { 'Ryo', 'Ryo' }, { 'Chakra', 'Chakra' },
        { 'LifeForce', 'Life Force' }, { 'Reputation', 'Reputation' }, { 'WarPoints', 'War Points' },
        { 'BloodlineShards', 'Shards' }, { 'BloodlineTokens', 'Tokens' }, { 'Acumen', 'Acumen' },
        { 'CurrentWeapon', 'Weapon' }, { 'AwakeningLevel', 'Awakening' }, { 'CurrentArea', 'Area' },
    }
    local XP = { 'FireXP', 'WaterXP', 'EarthXP', 'WindXP', 'LightningXP', 'WoodXP', 'SealingXP',
        'GenjutsuXP', 'RinneganXP', 'ChakraXP', 'TitleXP', 'CloneXP' }

    local lastMain, lastSkills = '', ''
    local function refresh()
        local data = playerData()
        if not data then
            if lastMain ~= 'none' then
                lastMain = 'none'
                pcall(function() CharStatus:SetText('_G.Data is not published by this build.') end)
                pcall(function() CharSkills:SetText('') end)
            end
            return
        end
        local lines = {}
        for _, pair in ipairs(SHOW) do
            local value = data[pair[1]]
            local t = type(value)
            if t == 'string' and value ~= '' then
                lines[#lines + 1] = pair[2] .. ': ' .. value
            elseif t == 'number' then
                lines[#lines + 1] = pair[2] .. ': ' .. string.format('%.0f', value)
            elseif t == 'boolean' then
                lines[#lines + 1] = pair[2] .. ': ' .. tostring(value)
            end
        end
        local quest = clientField('CurrentQuest')
        if type(quest) == 'string' and quest ~= '' then lines[#lines + 1] = 'Quest: ' .. quest
        elseif type(quest) == 'table' and type(quest.Name) == 'string' then lines[#lines + 1] = 'Quest: ' .. quest.Name end
        local allowed, why = canAttackNow()
        lines[#lines + 1] = 'Can swing: ' .. (allowed and 'yes' or ('no - ' .. tostring(why)))
        local main = table.concat(lines, '\n')
        if main ~= lastMain then
            lastMain = main
            pcall(function() CharStatus:SetText(main) end)
        end

        local parts = {}
        for _, field in ipairs(XP) do
            local value = data[field]
            if type(value) == 'number' and value > 0 then
                parts[#parts + 1] = string.gsub(field, 'XP$', '') .. ' ' .. string.format('%.0f', value)
            end
        end
        local mastered = data.MasteredJutsus
        if type(mastered) == 'table' then
            local count = 0
            for _ in pairs(mastered) do count = count + 1 end
            if count > 0 then parts[#parts + 1] = 'mastered ' .. count end
        end
        local unlocked = data.UnlockedSkills
        if type(unlocked) == 'table' then
            local count = 0
            for _ in pairs(unlocked) do count = count + 1 end
            if count > 0 then parts[#parts + 1] = 'skills ' .. count end
        end
        local skills = #parts > 0 and table.concat(parts, '  ') or ''
        if skills ~= lastSkills then
            lastSkills = skills
            pcall(function() CharSkills:SetText(skills) end)
        end
    end

    local running = true
    onCleanup(function() running = false end)
    task.spawn(function()
        while running do
            pcall(refresh)
            task.wait(2)
        end
    end)
end

-- ================================================================
--  AIM POINT
--  The client reports where it is pointing: every Heartbeat its mouse point
--  changes it sends UnreliableRemoteEvent:FireServer("UpdateMousePosition",
--  Mouse.Hit.p) (ClientGui.LocalScript L16729-16743) and the server keeps the
--  last one. Nothing extra is sent here: the argument of the call the game is
--  already making is replaced on the way out.
--
--  UNVERIFIED in game: which skills read the stored point, and whether the
--  server bounds how far it may be from the character. Nothing in the dump
--  answers either. Watch the hit count in the status line to see whether a
--  given skill followed the point.
-- ================================================================

AimGrp:AddToggle('BL_SilentAim', { Text = 'Aim Point', Default = false,
    Tooltip = 'Replaces the aim point this client reports with a point on the chosen target. Your camera and cursor do not move.' })
AimGrp:AddDropdown('BL_AimTargets', { Text = 'Aim at', Default = 'Players', Values = { 'Players', 'Combat NPCs', 'Both' } })
AimGrp:AddDropdown('BL_AimPart', { Text = 'Aim part', Default = 'HumanoidRootPart', Values = { 'HumanoidRootPart', 'Head', 'Torso' },
    Tooltip = 'Falls back to the root part when the chosen part is missing.' })
AimGrp:AddSlider('BL_AimFov', { Text = 'Field Of View', Default = 40, Min = 5, Max = 180, Rounding = 0 })
AimGrp:AddSlider('BL_AimRange', { Text = 'Range (studs)', Default = 150, Min = 20, Max = 600, Rounding = 0 })
AimGrp:AddSlider('BL_AimLead', { Text = 'Lead The Target', Default = 0, Min = 0, Max = 400, Rounding = 0,
    -- Aims where the target is heading instead of where it is. 0 = no lead.
    -- Uncalibrated: the right value depends on the skill, and nothing in the
    -- dump gives projectile speeds.
    Tooltip = 'Lead the target. Uncalibrated' })
AimGrp:AddToggle('BL_AimKnocked', { Text = 'Skip knocked targets', Default = true,
    Tooltip = 'Reads the target\'s own Settings.Knocked flag.' })
local AimStatus = AimGrp:AddLabel('Aim: off', true)

do
    local function aimCandidates()
        local which = Options.BL_AimTargets.Value
        local list = {}
        if which == 'Players' or which == 'Both' then
            for _, entry in ipairs(collectPlayers()) do list[#list + 1] = entry end
        end
        if which == 'Combat NPCs' or which == 'Both' then
            for _, entry in ipairs(collectTargets('')) do list[#list + 1] = entry end
        end
        if Toggles.BL_AimKnocked.Value then
            local kept = {}
            for _, entry in ipairs(list) do
                if flagOf(entry.model, BUILD.SettingsKnocked) ~= true then kept[#kept + 1] = entry end
            end
            list = kept
        end
        return list
    end

    -- The point on the target this aims at, with the chosen part and lead.
    local function aimPoint(entry)
        local part = entry.root
        local wanted = Options.BL_AimPart.Value
        if wanted ~= 'HumanoidRootPart' then
            local other = entry.model and entry.model:FindFirstChild(wanted)
            if other and other:IsA('BasePart') then part = other end
        end
        local point = part.Position
        local lead = Options.BL_AimLead.Value / 1000
        if lead > 0 then
            local ok, velocity = pcall(function() return part.AssemblyLinearVelocity end)
            if ok and typeof(velocity) == 'Vector3' then point = point + velocity * lead end
        end
        return point, part.Name
    end

    local shown = ''
    local function setStatus(text)
        if text == shown then return end
        shown = text
        pcall(function() AimStatus:SetText('Aim: ' .. text) end)
    end

    connect(RunService.Heartbeat, function()
        -- Only this feature's own aim is cleared here. features/bloodlines_combat.lua
        -- drives the same field for jutsu casts, and clearing that would undo it
        -- a frame after it was set.
        local function release()
            if hook.aimOwner == 'bloodlines' then hook.aim, hook.aimOwner = nil, nil end
        end
        if not Toggles.BL_SilentAim.Value then
            release()
            setStatus('off')
            return
        end
        if not Unreliable then
            setStatus('no UnreliableRemoteEvent')
            return
        end
        if not hook.installed and not installHook() then
            release()
            setStatus('hook unavailable')
            return
        end
        local camera = workspace.CurrentCamera
        if not camera then
            release()
            setStatus('no camera')
            return
        end
        local eye = camera.CFrame.Position
        local look = camera.CFrame.LookVector
        local entry, angle, dist = Pure.pickInCone(aimCandidates(), eye.X, eye.Y, eye.Z, look.X, look.Y, look.Z,
            Options.BL_AimFov.Value, Options.BL_AimRange.Value)
        if not entry then
            release()
            setStatus('no target in cone')
            return
        end
        local point, partName = aimPoint(entry)
        hook.aim, hook.aimOwner = point, 'bloodlines'
        setStatus(string.format('%s %s  %.0f studs, %.0f deg, %d sent', entry.name, partName, dist or 0, angle or 0, hook.aimSent))
    end)

    Toggles.BL_SilentAim:OnChanged(function()
        if not Toggles.BL_SilentAim.Value and hook.aimOwner == 'bloodlines' then
            hook.aim, hook.aimOwner = nil, nil
        end
    end)
    onCleanup(function()
        if hook.aimOwner == 'bloodlines' then hook.aim, hook.aimOwner = nil, nil end
    end)
end

-- ================================================================
--  THE GAME'S OWN NPC NUMBERS
--
--  GameManager.NPC[name] carries, for every NPC in the game: MaxHealth,
--  NPCType, AcumenReward, DropItem with DropChance, and a Combat table with
--  AggroRange, AttackRange, MaxDistanceFromSpawn, CanBeGripped, GripImmunity,
--  OriginSpeed and every named attack with its Damage and Blockable flag.
--
--  Confirmed on 1695: Lava Snake (gm L410343) MaxHealth 1700, AggroRange 300,
--  AttackRange 60, AcumenReward 45, StopRange 30, CanBeGripped true;
--  Shukaku (gm L410380) MaxHealth 3500, TailedBeast true, GripImmunity true,
--  AcumenReward 200, DieAfter 15.
--
--  This matters because a perch height and an engage range are not guesses
--  once the game says how far the thing can reach. A slider stays, as the
--  floor: the derived value is used when it is larger.
-- ================================================================

local gmCache, gmTried
local function gmData()
    if gmTried then return gmCache end
    gmTried = true
    local gm = ReplicatedStorage:FindFirstChild('GameManager')
    local ok, data = pcall(function() return gm and require(gm) or nil end)
    if ok and type(data) == 'table' then gmCache = data end
    return gmCache
end

-- getNPCName, gm L11046: the Settings value wins over the model name, because
-- a randomly named bandit still has to find its own entry.
-- GameManager.Items[name], the client's own item table (gm L396237 = Data15):
-- ID is the icon asset id, Type is the category the webhook prints beside it.
-- The thumbnail URL is the standard Roblox render endpoint; Discord fetches it
-- itself, so it does not depend on this executor's HTTP.
local itemInfoCache = {}
local function itemInfo(name)
    if type(name) ~= 'string' or name == '' then return nil end
    local hit = itemInfoCache[name]
    if hit ~= nil then
        if hit == false then return nil end
        return hit
    end
    local data = gmData()
    local items = data and rawget(data, 'Items')
    local entry = type(items) == 'table' and rawget(items, name) or nil
    if type(entry) ~= 'table' then itemInfoCache[name] = false return nil end
    local id = rawget(entry, 'ID')
    local info = {
        name     = name,
        id       = type(id) == 'string' and id or (type(id) == 'number' and tostring(id) or nil),
        category = rawget(entry, 'Type'),
        desc     = rawget(entry, 'Description'),
    }
    if info.id and info.id ~= '' then
        info.icon = 'https://www.roblox.com/asset-thumbnail/image?assetId=' .. info.id .. '&width=150&height=150&format=png'
    end
    itemInfoCache[name] = info
    return info
end
State.BloodlinesItemInfo = itemInfo

-- ================================================================
--  DROP FEED
--
--  Watches the player's held item totals (_G.v Inventory + Loadout, each entry
--  { Item, Quantity }, ClientGui L4547) and posts to the webhook when a total
--  rises, the way Zero Hub's "Got <item>" messages do. Batched over a short
--  window so a multi-drop becomes one "Got N items" embed instead of a flood.
--  The icon and category come from GameManager.Items (itemInfo). The webhook
--  URL is shared with the sniper's Alert tab; this never invents a URL.
--
--  Discord POST needs an executor request function; the same lookup the sniper
--  uses finds it under request / http_request / <exploit>.request.
-- ================================================================

local function httpEncode(t)
    local svc = Services.HttpService or game:GetService('HttpService')
    return svc:JSONEncode(t)
end

-- NO WEBHOOK URL LIVES IN THIS REPO. 2026-12-30: the hard-coded one was
-- scraped out of the public repository by a bot within two days of being
-- pushed and used to spam the server it pointed at. A webhook URL is a
-- password, and raw.githubusercontent serves this file to the whole internet.
--
-- The drop feed reads the same file the sniper writes, Yazu/webhook.txt, so
-- one paste covers both. Empty means the feed stays off rather than posting
-- nowhere. This local stays an unassigned constant and the read is cached on
-- rt: a local that is written to anywhere needs a register of its own, and
-- this chunk is on Luau's ceiling of 200. Both shapes were tried; both threw
-- CompileError: Out of local registers.
local DROP_WEBHOOK_DEFAULT = ''

local function dropRequestFn()
    local names = { 'request', 'http_request', 'httprequest' }
    for _, name in ipairs(names) do
        local fn = lookupGlobal(name)
        if type(fn) == 'function' then return fn end
    end
    for _, holder in ipairs({ 'syn', 'http', 'fluxus', 'krnl' }) do
        local tbl = lookupGlobal(holder)
        if type(tbl) == 'table' and type(rawget(tbl, 'request')) == 'function' then return tbl.request end
    end
    return nil
end

local function dropWebhookUrl()
    local fromSniper = Options.BLS_WebhookUrl and Options.BLS_WebhookUrl.Value
    if type(fromSniper) == 'string' and fromSniper:find('discord', 1, true) then return fromSniper end
    -- Read once and keep it on rt, a miss included, so a missing file is not
    -- reopened on every drop.
    if rt.webhookUrl ~= nil then return rt.webhookUrl end
    rt.webhookUrl = DROP_WEBHOOK_DEFAULT
    if type(readfile) ~= 'function' or type(isfile) ~= 'function' then return rt.webhookUrl end
    local okF, exists = pcall(isfile, 'Yazu/webhook.txt')
    if not okF or not exists then return rt.webhookUrl end
    local okR, text = pcall(readfile, 'Yazu/webhook.txt')
    if okR and type(text) == 'string' then rt.webhookUrl = text:match('^%s*(.-)%s*$') or '' end
    return rt.webhookUrl
end

-- item name -> total held, summed across Inventory and Loadout
-- rt.inventorySource records which door the last snapshot came through. It
-- lives on rt rather than in a local of its own because this chunk sits on
-- Luau's 200-register ceiling: two more file-level names here cost a
-- CompileError, which is how this edit announced itself the first time.
local function inventorySnapshot()
    --- The inventory off the Loadout GUI, the way the bank reads it. The hub
    --- had two readers of the same thing and only one worked: the bank got
    --- eight items off his client while _G.v.Inventory gave none, which is
    --- why four verified harvests counted as zero. Quantity is the real
    --- stack size: the game reads its own label the same way at
    --- bl_source.txt:455581, taking tonumber(ItemNumber.Number.Text:sub(2)).
    local function fromGui()
        local client = LocalPlayer:FindFirstChild('PlayerGui')
        client = client and client:FindFirstChild('ClientGui')
        local mainframe = client and client:FindFirstChild('Mainframe')
        local loadout = mainframe and mainframe:FindFirstChild('Loadout')
        if not loadout then return nil end
        local found, seen, stacked = {}, 0, false
        -- The bag is a child of the hotbar, not a sibling: the client does
        -- Loadout:WaitForChild("Inventory") at bl_source.txt:440935. Reading
        -- Loadout's own children alone saw the ten hotbar slots and none of
        -- the twelve bag slots, so a Candy Cane picked up off the floor went
        -- somewhere this snapshot could not see, the unit count never moved,
        -- and d30 put Candy Cane on the barren list. It is not barren. The
        -- reader was half blind.
        local slots = {}
        for _, child in ipairs(loadout:GetChildren()) do
            slots[#slots + 1] = child
        end
        -- The bag's slots are two frames further down and named InvSlot<N>.
        -- The client walks them at bl_source.txt:444268 and builds the path at
        -- 440935-440936:
        --   Loadout.Inventory.InventoryScroll.Frame.InvSlot<N>
        -- d31 added Loadout.Inventory alone and the count did not move,
        -- because the slots are not its children.
        local bag = loadout:FindFirstChild('Inventory')
        bag = bag and bag:FindFirstChild('InventoryScroll')
        bag = bag and bag:FindFirstChild('Frame')
        if bag then
            for _, child in ipairs(bag:GetChildren()) do
                slots[#slots + 1] = child
            end
        end
        for _, child in ipairs(slots) do
            if string.find(child.Name, 'Slot', 1, true) then
                local label = child:FindFirstChild('SlotText')
                if label and type(label.Text) == 'string' and label.Text ~= '' then
                    -- The slot's stack size. The game reads its own label the same
                    -- way at bl_source.txt:455581 -- ItemNumber.Number.Text is 'xN'
                    -- and it takes tonumber(Text:sub(2)). A slot with no number
                    -- label, or a hidden one, holds exactly one.
                    local qty = 1
                    local number = child:FindFirstChild('ItemNumber')
                    number = number and number:FindFirstChild('Number')
                    if number and type(number.Text) == 'string' then
                        local n = tonumber(string.sub(number.Text, 2))
                        if n and n > 0 then qty = n end
                    end
                    found[label.Text] = (found[label.Text] or 0) + qty
                    seen = seen + 1
                    stacked = stacked or (qty > 1)
                end
            end
        end
        if seen == 0 then return nil end
        rt.inventoryStacked = stacked
        return found
    end
    local v = clientState()
    local snap = {}
    if type(v) ~= 'table' then
        local gui = fromGui()
        if gui then
            rt.inventorySource = 'the Loadout GUI (slot names and stack sizes)'
            return gui
        end
        rt.inventorySource = 'nothing: no client state and no Loadout GUI'
        return snap
    end
    for _, holder in ipairs({ 'Inventory', 'Loadout' }) do
        local tbl = rawget(v, holder)
        if type(tbl) == 'table' then
            for _, entry in pairs(tbl) do
                if type(entry) == 'table' then
                    local item = rawget(entry, 'Item')
                    local qty = tonumber(rawget(entry, 'Quantity')) or (type(item) == 'string' and 1 or 0)
                    if type(item) == 'string' and item ~= '' then
                        snap[item] = (snap[item] or 0) + qty
                    end
                end
            end
        end
    end
    if next(snap) == nil then
        -- _G.v exists on this build and carries no inventory: d24 read "0
        -- distinct item(s), armed true, snapshot taken true" while the bank,
        -- two sections earlier in the same run, listed eight. Fall through to
        -- the door that works rather than reporting a blind zero as a fact.
        local gui = fromGui()
        if gui then
            rt.inventorySource = 'the Loadout GUI (slot names and stack sizes)'
            return gui
        end
        rt.inventorySource = 'empty: client state has no inventory and the GUI has no slots'
        return snap
    end
    rt.inventorySource = 'the client state table'
    return snap
end

-- the character and server context lines for the embed, each field only when
-- its value is actually readable
-- How little health a target must have had, as a fraction of its maximum, for
-- its disappearance from the world to be read as a kill rather than as the
-- engine streaming it out. UNCALIBRATED: a judgement, not a value from the
-- game. d20 saw targets vanish at 4/180 and 2/180, which is 0.02.
local KILL_HEALTH_FRACTION = 0.25

local dropSession = {
    started = os.time(),
    items = 0,
    itemsBy = {},      -- item name -> count gained this session
    deaths = 0,
    bosses = {},       -- boss name -> kills seen this session
    ageStart = nil,    -- filled on the first read, so the report can show the delta
    lifeStart = nil,
    lastReport = 0,
}
local function dropContext()
    local ctx = { source = 'From Yazu Farm', color = 3066993, footer = 'Yazu · Bloodlines' }
    local data = playerData()
    local parts = {}
    local name = settingValue('Bloodline')
    if type(name) == 'string' and name ~= '' then parts[#parts + 1] = name end
    if data then
        local age = tonumber(rawget(data, 'Age'))
        if age then parts[#parts + 1] = 'Age ' .. age end
        local lf = tonumber(rawget(data, 'LifeForce'))
        if lf then parts[#parts + 1] = 'Life Force ' .. lf end
    end
    if #parts > 0 then ctx.character = table.concat(parts, ' · ') end
    local playing = #Services.Players:GetPlayers()
    local max = tonumber(Services.Players.MaxPlayers)
    if max then ctx.server = string.format('%d/%d players', playing, max) end
    local mins = math.floor((os.time() - dropSession.started) / 60)
    ctx.session = string.format('%dm running · %d items this session', mins, dropSession.items)
    return ctx
end

do
    local lastSnap = nil
    local pending = {}       -- item name -> gained count, batched
    local batchUntil = 0
    local armed = false

    local function postBatch()
        local gains = {}
        for name, gained in pairs(pending) do
            gains[#gains + 1] = { name = name, gained = gained, total = (lastSnap and lastSnap[name]) or gained }
        end
        pending = {}
        if #gains == 0 then return end
        table.sort(gains, function(a, b) return a.gained > b.gained end)
        local payload = Pure.dropEmbed(gains, itemInfo, dropContext())
        if not payload then return end
        local request = dropRequestFn()
        if not request then
            ledgerRecord('dropfeed', 'post', false, 'no executor request function')
            return
        end
        local url = dropWebhookUrl()
        local ok, err = pcall(function()
            return request({ Url = url, Method = 'POST',
                Headers = { ['Content-Type'] = 'application/json' },
                Body = httpEncode(payload) })
        end)
        ledgerRecord('dropfeed', 'post', ok and true or false,
            ok and ('posted ' .. #gains .. ' item(s)') or tostring(err))
    end

    local function dropTick()
        -- The session item tally used to sit behind this toggle, so d22
        -- harvested Training Bells and Sealing Bells, logged "3 succeeded, 0
        -- failed", and still reported "items picked up: 0" -- because the
        -- Discord drop feed was off and the only line that counted an item was
        -- inside the feed. Counting an item is not a notification feature.
        -- The snapshot and the tally run whatever the toggle says; the toggle
        -- now gates the posting alone, which is all it ever named.
        local feeding = Toggles.BL_DropFeed and Toggles.BL_DropFeed.Value or false
        local snap = inventorySnapshot()
        if lastSnap == nil then lastSnap = snap armed = true return end
        if armed then
            local gains = Pure.inventoryGains(lastSnap, snap)
            for _, g in ipairs(gains) do
                rt.sawAnyGain = true
                dropSession.items = dropSession.items + g.gained
                dropSession.itemsBy[g.name] = (dropSession.itemsBy[g.name] or 0) + g.gained
                if feeding then
                    pending[g.name] = (pending[g.name] or 0) + g.gained
                    batchUntil = os.clock() + 2  -- gather a multi-drop into one post
                end
            end
        end
        lastSnap = snap
        if feeding and batchUntil > 0 and os.clock() >= batchUntil and next(pending) then
            batchUntil = 0
            postBatch()
        end
    end

    --- Total units held right now, stacks included. On rt because this chunk
    --- sits on Luau's 200-register ceiling and a file-level name costs a
    --- CompileError.
    rt.inventoryUnits = function()
        local total = 0
        for _, quantity in pairs(inventorySnapshot()) do
            total = total + (tonumber(quantity) or 0)
        end
        return total
    end

    rt.dropFeedTick = dropTick
    State.BloodlinesDropTick = dropTick

    -- d23 harvested Training Bells, Sealing Bells and a Ghostly Bracelet, each
    -- verified gone from the world, and still reported "items picked up: 0"
    -- after the tally was taken out from behind the feed toggle. So either the
    -- snapshot this tally is built on does not see the inventory, or those
    -- objects grant no inventory item at all. Those are different problems and
    -- the report could not tell them apart. This says which: how many distinct
    -- items the snapshot holds right now, a handful of them by name, and what
    -- the session has actually recorded.
    State.BloodlinesInventoryRead = function()
        local snap = inventorySnapshot()
        local names, count, units = {}, 0, 0
        for name, quantity in pairs(snap) do
            count = count + 1
            units = units + (tonumber(quantity) or 0)
            if #names < 6 then names[#names + 1] = name .. ' x' .. tostring(quantity) end
        end
        local gained = {}
        for name, quantity in pairs(dropSession.itemsBy or {}) do
            gained[#gained + 1] = name .. ' x' .. tostring(quantity)
        end
        return {
            sawAnyGain = rt.sawAnyGain and true or false,
            stateFrom = tostring(BUILD.StateFrom),
            barren = (function()
                local out = {}
                for name in pairs(rt.barren) do out[#out + 1] = name end
                table.sort(out)
                return out
            end)(),
            -- Computed from the snapshot, not from the GUI reader: d33 read
            -- 148 units across 10 names off the client state table and still
            -- reported stacked false, because that flag was only ever set on
            -- the GUI path and the GUI path no longer runs.
            distinct = count, units = units, stacked = units > count,
            some = names, source = rt.inventorySource or 'not read yet',
            armed = armed, haveSnapshot = lastSnap ~= nil,
            sessionItems = dropSession.items, sessionBy = gained,
        }
    end
end


local function npcNameOf(model)
    if typeof(model) ~= 'Instance' then return nil end
    local settings = model:FindFirstChild('Settings')
    local named = settings and settings:FindFirstChild('NPCName')
    if named and type(named.Value) == 'string' and named.Value ~= '' then return named.Value end
    return model.Name
end

local profileCache = {}
local function profileForName(name)
    if type(name) ~= 'string' or name == '' then return nil end
    local hit = profileCache[name]
    if hit ~= nil then
        if hit == false then return nil end
        return hit
    end
    local data = gmData()
    local entry = data and rawget(data, 'NPC')
    entry = type(entry) == 'table' and rawget(entry, name) or nil
    if type(entry) ~= 'table' then
        profileCache[name] = false
        return nil
    end
    local combat = rawget(entry, 'Combat')
    if type(combat) ~= 'table' then combat = {} end
    local attacks = {}
    for _, key in ipairs({ 'CloseRangeAttacks', 'FarRangeAttacks' }) do
        local list = rawget(combat, key)
        if type(list) == 'table' then
            for moveName, move in pairs(list) do
                if type(move) == 'table' then
                    attacks[#attacks + 1] = {
                        name      = tostring(moveName),
                        damage    = tonumber(rawget(move, 'Damage')),
                        blockable = rawget(move, 'Blockable') == true,
                        far       = key == 'FarRangeAttacks',
                    }
                end
            end
        end
    end
    table.sort(attacks, function(a, b) return (a.damage or 0) > (b.damage or 0) end)
    local profile = {
        name       = name,
        health     = tonumber(rawget(entry, 'MaxHealth')),
        kind       = rawget(entry, 'NPCType'),
        acumen     = tonumber(rawget(entry, 'AcumenReward')),
        drop       = rawget(entry, 'DropItem'),
        dropChance = tonumber(rawget(entry, 'DropChance')),
        beast      = rawget(entry, 'TailedBeast') == true,
        big        = rawget(entry, 'BigChar') == true,
        dieAfter   = tonumber(rawget(entry, 'DieAfter')),
        stopRange  = tonumber(rawget(entry, 'StopRange')),
        aggro      = tonumber(rawget(combat, 'AggroRange')),
        attack     = tonumber(rawget(combat, 'AttackRange')),
        leash      = tonumber(rawget(combat, 'MaxDistanceFromSpawn')),
        speed      = tonumber(rawget(combat, 'OriginSpeed')),
        alwaysAggro = rawget(combat, 'AlwaysAggro') == true,
        knockproof = rawget(combat, 'KnockbackResistance') == true,
        hyperarmour = rawget(combat, 'PermenantHyperarmour') == true,
        -- GripImmunity sits on the NPC, CanBeGripped inside Combat; a beast
        -- carries the first and still says true to the second.
        grippable  = rawget(combat, 'CanBeGripped') == true and rawget(entry, 'GripImmunity') ~= true,
        carryable  = rawget(combat, 'CanBeCarried') == true,
        attacks    = attacks,
    }
    profileCache[name] = profile
    return profile
end

local function profileFor(model)
    return profileForName(npcNameOf(model))
end

-- How high above a target is out of its reach. AttackRange is how far it can
-- hit from, so the perch sits a margin above that, and never below the slider.
local PERCH_MARGIN = 15
local function perchFor(model, floor)
    floor = tonumber(floor) or 60
    if not Toggles.BL_UseGameRanges or not Toggles.BL_UseGameRanges.Value then return floor end
    local profile = profileFor(model)
    if not (profile and profile.attack) then return floor end
    return math.max(floor, profile.attack + PERCH_MARGIN)
end

-- How close is close enough to send a swing. My own reach is what decides
-- this, so the game's number for the target is only used when it is bigger
-- than the slider: a Lava Snake with AttackRange 60 is a big model and its
-- root sits further from its surface than a bandit's does.
local function engageFor(model, floor)
    floor = tonumber(floor) or 30
    if not Toggles.BL_UseGameRanges or not Toggles.BL_UseGameRanges.Value then return floor end
    local profile = profileFor(model)
    if not profile then return floor end
    if profile.big and profile.attack then return math.max(floor, profile.attack * 0.6) end
    return floor
end

-- A tailed beast says CanBeGripped true and carries GripImmunity, so asking
-- the Combat table alone would have the farm stand there gripping nothing.
local function grippable(model)
    local profile = profileFor(model)
    if not profile then return true end  -- unknown NPC: let the attempt decide
    return profile.grippable
end

local function profileLine(model)
    local profile = profileFor(model)
    if not profile then return (npcNameOf(model) or 'unknown') .. ': not in GameManager.NPC' end
    local bits = { profile.name }
    if profile.health then bits[#bits + 1] = string.format('%d hp', profile.health) end
    if profile.attack then bits[#bits + 1] = string.format('reach %d', profile.attack) end
    if profile.aggro then bits[#bits + 1] = string.format('aggro %d', profile.aggro) end
    if profile.leash then bits[#bits + 1] = string.format('leash %d', profile.leash) end
    if profile.acumen then bits[#bits + 1] = string.format('%d acumen', profile.acumen) end
    if profile.drop then
        bits[#bits + 1] = string.format('drops %s%s', tostring(profile.drop),
            profile.dropChance and string.format(' %d%%', profile.dropChance) or '')
    end
    bits[#bits + 1] = profile.grippable and 'grippable' or 'no grip'
    if profile.beast then bits[#bits + 1] = 'tailed beast' end
    return table.concat(bits, ', ')
end

State.BloodlinesNpcProfile = profileFor

-- ================================================================
--  COMBAT: Auto Attack, Auto Farm (Combat NPCs), Auto Target (players), Auto Grip
--  Melee call UNVERIFIED in game; timings uncalibrated. One feature moves the character at a time
--  (rt.tryMove); a retreat from Auto Safety pauses all of them without turning them off.
-- ================================================================

-- ================================================================
--  LISTS THE GAME FILLS IN
--
--  rin: "I don't need to type in like my weapons I want to choose, it
--  detects my inventory already." Both lists exist in the client and both
--  were already being read elsewhere in this file, they were just never
--  put in front of a dropdown.
--
--  Weapons come from _G.v.Loadout (the hotbar, slot -> { Item = name }) and
--  _G.v.Inventory (everything else, same shape). The game's own SelectNewItem
--  at ClientGui L4391 scans v.Inventory that way, so the SHAPE is confirmed.
--  Whether either table is POPULATED on this build is a separate question and
--  the answer is no: d24 read nothing out of both while the bank listed eight
--  items off the Loadout GUI in the same run. The GUI is the fallback, and it
--  is where these numbers come from in practice.
--
--  Bosses come from GameManager.NPC, which carries every NPC in the game.
--  An entry with a Combat table is something that fights, which is exactly
--  what the farm targets. Confirmed at gm L410343 (Lava Snake) and L410380
--  (Shukaku), both read by profileForName above.
--
--  Neither list can be invented, so when the client has not handed it over
--  yet the dropdown stays empty and the refresh button says so.
-- ================================================================

--- Every weapon name on the hotbar or in the inventory, sorted, deduped.
-- @return table names, number fromLoadout, number fromInventory
local function weaponNames()
    local v = clientState()
    local seen, out = {}, {}
    local counts = { loadout = 0, inventory = 0 }
    local function take(tableName, key)
        local source = v and rawget(v, tableName)
        if type(source) ~= 'table' then return end
        for _, entry in pairs(source) do
            local item = type(entry) == 'table' and rawget(entry, 'Item') or nil
            if type(item) == 'string' and item ~= '' then
                counts[key] = counts[key] + 1
                if not seen[item] then
                    seen[item] = true
                    out[#out + 1] = item
                end
            end
        end
    end
    take('Loadout', 'loadout')
    take('Inventory', 'inventory')
    -- The header above says both tables are confirmed because "the equip
    -- ladder above walks them". The equip ladder was reading the same empty
    -- tables, so that was one unverified reader vouching for another. On this
    -- build _G.v carries no inventory at all, which is why the weapon dropdown
    -- has always been empty and the farm has never equipped anything.
    if #out == 0 then
        for key, item in pairs(loadoutItems()) do
            if not seen[item] then
                seen[item] = true
                out[#out + 1] = item
            end
            counts.loadout = counts.loadout + 1
        end
    end
    table.sort(out)
    return out, counts.loadout, counts.inventory
end

--- Every NPC in GameManager that has a Combat table, sorted.
-- @return table names
local function combatNpcNames()
    local data = gmData()
    local npc = data and rawget(data, 'NPC')
    if type(npc) ~= 'table' then return {} end
    local out = {}
    for name, entry in pairs(npc) do
        if type(name) == 'string' and type(entry) == 'table'
            and type(rawget(entry, 'Combat')) == 'table' then
            out[#out + 1] = name
        end
    end
    table.sort(out)
    return out
end

-- Filled in once the controls below exist, then again whenever rin presses
-- Refresh Lists or the farm is switched on.
local function refreshFarmLists(quiet)
    local weapons, onBar, inBag = weaponNames()
    local bosses = combatNpcNames()
    -- The board by default, the whole fighter list when rin asks for it. The
    -- board is declared further down the file, so it is read through State at
    -- call time rather than captured here.
    local everything = Toggles.BL_EveryFighter and Toggles.BL_EveryFighter.Value
    if not everything and type(State.BloodlinesBossBoard) == 'function' then
        local board = State.BloodlinesBossBoard()
        if type(board) == 'table' and #board > 0 then
            -- Only the ones the game actually has, so a renamed boss drops out
            -- of the list instead of sitting there doing nothing.
            local have = {}
            for _, name in ipairs(bosses) do have[name] = true end
            local kept, dropped = {}, {}
            for _, name in ipairs(board) do
                if have[name] then kept[#kept + 1] = name else dropped[#dropped + 1] = name end
            end
            if #kept > 0 then
                bosses = kept
                if #dropped > 0 then
                    print('[yazu] board names GameManager does not have: ' .. table.concat(dropped, ', '))
                end
            end
        end
    end
    if Options.BL_Weapon then Options.BL_Weapon:SetValues(weapons) end
    if Options.BL_TargetFilter then Options.BL_TargetFilter:SetValues(bosses) end
    if Options.BL_PriorityNames then Options.BL_PriorityNames:SetValues(bosses) end
    if not quiet then
        if #weapons == 0 and #bosses == 0 then
            Library:Notify('No lists yet. Load into the game first.', 5)
        else
            Library:Notify(string.format('%d weapons, %d bosses', #weapons, #bosses), 4)
        end
    end
    print(string.format('[yazu] lists: %d weapons (%d on the hotbar, %d in the bag), %d combat NPCs',
        #weapons, onBar, inBag, #bosses))
    return #weapons, #bosses
end

State.BloodlinesRefreshLists = refreshFarmLists

-- The master switch goes first, named after the card, which is named after
-- the page. rin could not find this: it was called "Auto Farm (Combat NPCs)"
-- and sat twenty-second in the card, under every setting that tunes it.
FarmGrp:AddToggle('BL_AutoFarm', { Text = 'Boss Farm', Default = false,
    Tooltip = 'Fight Combat NPCs on a loop' })
FarmGrp:AddDropdown('BL_Weapon', { Text = 'Weapon', Values = {}, Default = nil, AllowNull = true,
    -- Filled from your own hotbar and bag, not typed. Nothing picked = the
    -- farm leaves whatever is in your hand alone.
    Tooltip = 'Weapon to hold while farming' })
FarmGrp:AddDropdown('BL_TargetFilter', { Text = 'Boss', Values = {}, Multi = true, AllowNull = true,
    -- Every NPC in GameManager that has a Combat table. Nothing picked =
    -- whichever Combat NPC is nearest.
    Tooltip = 'Which bosses to fight. None = the nearest one' })
FarmGrp:AddToggle('BL_EveryFighter', { Text = 'Show Every Fighter', Default = false,
    -- Off = Zero Hub's board. On = every NPC in GameManager with a Combat
    -- table, trash mobs included.
    Tooltip = 'List every fighter, not just the bosses' })
FarmGrp:AddButton({ Text = 'Refresh Lists', Func = function() refreshFarmLists(false) end })
FarmGrp:AddButton({ Text = 'Save This Spot', Func = function()
    -- For the board entries Zero Hub's scan never saw. Standing at the boss
    -- and pressing this is the only way to get a real coordinate.
    local picked = Pure.asFilter(Options.BL_TargetFilter and Options.BL_TargetFilter.Value)
    local name = string.match(picked, '^%s*([^,;\n]-)%s*$') or string.match(picked, '^%s*([^,;\n]+)')
    if not name or name == '' then
        Library:Notify('Pick a boss first', 4)
        return
    end
    local _, _, root = getCharacter()
    if not root then
        Library:Notify('No character', 4)
        return
    end
    local spots = State.BloodlinesBossSpots
    if type(spots) ~= 'table' then
        Library:Notify('Spots are not ready yet', 4)
        return
    end
    spots[name] = root.Position
    Library:Notify('Saved ' .. name, 4)
    print(string.format('[yazu] saved spot for %s: %.1f, %.1f, %.1f',
        name, root.Position.X, root.Position.Y, root.Position.Z))
end })
FarmAdv:AddButton({ Text = "Identify the nearest enemy", Func = function()
    local _, _, root = getCharacter()
    local best, bestDist
    if root then
        for _, entry in ipairs(collectTargets('')) do
            local d = (Vector3.new(entry.x, entry.y, entry.z) - root.Position).Magnitude
            if not bestDist or d < bestDist then best, bestDist = entry.model, d end
        end
    end
    if best then
        Library:Notify(profileLine(best), 10)
    else
        Library:Notify('No Combat NPC loaded near you.', 4)
    end
end })
FarmAdv:AddToggle('BL_UseGameRanges', { Text = 'Use Game Reach', Default = true,
    Tooltip = "Reads AttackRange and MaxDistanceFromSpawn out of GameManager.NPC so the perch height and engage range fit each enemy. Your sliders stay as the floor; the derived value is used only when it is larger." })
FarmGrp:AddToggle('BL_Platform', { Text = 'Hidden Platform', Default = true,
    Tooltip = "The game bans a rising character with nothing under it for five seconds (Offense 2E). A thin invisible part spawned below you is 'something under you', so the timer never starts. Removed when the farm stops." })
FarmGrp:AddDropdown('BL_PriorityNames', { Text = 'Quest Targets', Values = {}, Multi = true, AllowNull = true,
    -- The Combat NPCs your quests ask for. Whenever one of them is loaded it
    -- is picked before any other mob.
    Tooltip = 'Kill these first when they are loaded' })
FarmGrp:AddToggle('BL_PriorityOnly', { Text = 'Quest Targets Only', Default = true,
    Tooltip = 'Only used when "My quest targets" is not empty. Off = fall back to the nearest Combat NPC.' })
FarmAdv:AddSlider('BL_AttackInterval', { Text = 'Attack Interval', Default = 0.4, Min = 0.1, Max = 2, Rounding = 2 })
FarmAdv:AddSlider('BL_HeavyEvery', { Text = 'Heavy Every N Swings', Default = 5, Min = 0, Max = 10, Rounding = 0,
    Tooltip = 'A heavy swing is the same call with "Ground" and "HeavyAttack" instead of "NormalAttack" (client L4718). 0 keeps every swing normal.' })
FarmAdv:AddToggle('BL_IgnoreAttackGate', { Text = 'Ignore Attack Gate', Default = false,
    -- Off (recommended): a swing is only sent when the game itself would allow
    -- one - no skill running, no melee or heavy cooldown, not stunned, blocking,
    -- gripping, knocked, dashing or occupied. On: send regardless.
    Tooltip = 'Swing even when the game would refuse' })
FarmBox.stand:AddSlider('BL_StandDistance', { Text = 'Stand Distance', Default = 5, Min = 2, Max = 15, Rounding = 1 })
FarmBox.stand:AddSlider('BL_StandHeight', { Text = 'Stand Height Offset', Default = 0, Min = -5, Max = 10, Rounding = 1 })
FarmBox.stand:AddDropdown('BL_StandMode', { Text = 'Stand Position', Default = 'Hover', Values = { 'Behind', 'Front', 'Left', 'Right', 'Orbit', 'Hover' },
    -- Relative to the way the target faces. Behind is the way past a held block,
    -- if the block is directional (UNVERIFIED). Hover floats above and behind
    -- the target, facing it. The game bans (Offense 2E) for being airborne over
    -- 5 s with no ground within 9 studs below, so Hover keeps ground under you
    -- (see the Anti-Cheat dump).
    Tooltip = 'Where to stand relative to the target' })
FarmBox.approach:AddToggle('BL_ApproachTeleport', { Text = 'Teleport To The Target', Default = true,
    Tooltip = 'Getting to a boss is a straight teleport. Only once you are inside its reach does the follower take over.' })
FarmBox.approach:AddToggle('BL_SmoothFollow', { Text = 'Smooth Follow', Default = true,
    Tooltip = 'Moves a little every frame to stay on the target during a fight. Off = old behaviour: one teleport per interval.' })
FarmBox.approach:AddSlider('BL_FollowSpeed', { Text = 'Follow Speed', Default = 60, Min = 10, Max = 200, Rounding = 0 })
FarmGrp:AddSlider('BL_HoverHeight', { Text = 'Hover Height', Default = 3, Min = 1, Max = 12, Rounding = 1,
    -- What you asked for. The game bans (2E) when nothing is within 9 studs
    -- below you for 5 s, so the follower measures the ground under the hover
    -- spot every frame and lowers it until the ground is within 7.5 studs.
    -- Directly above a mob counts as ground.
    Tooltip = 'Keep ground under you so 2E never fires' })
FarmBox.stand:AddToggle('BL_HoverAim', { Text = 'Tilt To Aim', Default = true,
    Tooltip = 'Faces the target\'s body, not just its direction on the ground. Off = turns left/right only.' })
FarmBox.stand:AddToggle('BL_IdleHigh', { Text = 'Float When Idle', Default = true,
    -- While Auto Farm / Auto Target is on and there is no target to hit (between
    -- mobs, waiting, nothing loaded), you are lifted this high above the ground.
    -- You come down to the stand spot only when a target is picked, and swings
    -- are only sent from inside the attack reach. Turning Auto Farm off lowers
    -- you to the ground first. The game's airborne check (Offense 2E) is dropped
    -- on the way out by Block BanMe Reports, which this switches on; whether the
    -- server also checks height is UNVERIFIED.
    Tooltip = 'How high you float with no target' })
FarmBox.stand:AddSlider('BL_IdleHeight', { Text = 'Idle Height', Default = 120, Min = 20, Max = 400, Rounding = 0 })
FarmBox.stand:AddSlider('BL_PerchHeight', { Text = 'Perch Height', Default = 60, Min = 15, Max = 200, Rounding = 0,
    Tooltip = 'Between swings you wait this high above the enemy (and PerchOffset to the side) and drop onto it only to swing.' })
FarmBox.stand:AddSlider('BL_PerchOffset', { Text = 'Perch sideways offset (studs)', Default = 14, Min = 0, Max = 40, Rounding = 0,
    Tooltip = 'Keeps you off the spot where a jumping enemy lands for its ground slam.' })
FarmBox.approach:AddSlider('BL_StrikeSpeed', { Text = 'Strike Speed', Default = 250, Min = 60, Max = 600, Rounding = 0 })
FarmBox.approach:AddToggle('BL_FarmNoclip', { Text = 'No Enemy Collision', Default = true,
    -- Turns off collision on your character while Auto Farm / Auto Target runs,
    -- so a jumping enemy cannot land on you and treat you as ground. Whether the
    -- game still counts you as standing there is UNVERIFIED.
    Tooltip = 'Enemies cannot land on you while farming' })
FarmAdv:AddSlider('BL_IdleEngageRange', { Text = 'Swing only within (studs) while floating', Default = 30, Min = 8, Max = 80, Rounding = 0 })
FarmBox.stand:AddSlider('BL_HoverOffset', { Text = 'Hover Horizontal Offset (studs)', Default = 2, Min = 0, Max = 10, Rounding = 1 })
FarmBox.stand:AddSlider('BL_OrbitSpeed', { Text = 'Orbit Speed (deg/s)', Default = 180, Min = 30, Max = 720, Rounding = 0 })
FarmAdv:AddDropdown('BL_TargetPriority', { Text = 'Target Priority', Default = 'Nearest', Values = { 'Nearest', 'Lowest Health' } })
FarmAdv:AddSlider('BL_MaxTargetDistance', { Text = 'Max Target Distance', Default = 0, Min = 0, Max = 3000, Rounding = 0 })

FarmAdv:AddToggle('BL_AutoAttack', { Text = 'Auto Attack', Default = false })
FarmBox.after:AddToggle('BL_FinishKnocked', { Text = 'Finish And Collect', Default = true,
    -- When the Auto Farm target is knocked, grips it; when it is gone (gripped,
    -- killed or despawned), collects loose items nearby before the next target.
    Tooltip = 'Grip the target, then collect its drops' })
FarmBox.after:AddSlider('BL_DropWait', { Text = 'Wait For Drops', Default = 3, Min = 0.5, Max = 8, Rounding = 1 })
FarmBox.after:AddSlider('BL_DropRange', { Text = 'Pickup Range', Default = 60, Min = 10, Max = 200, Rounding = 0 })
FarmGrp:AddButton({ Text = 'Only Manda', Func = function()
    Options.BL_TargetFilter:SetValue({ 'Manda' })
    Library:Notify('Auto Farm now only targets Combat NPCs with "Manda" in the name')
end })
FarmGrp:AddButton({ Text = 'Any Boss', Func = function() Options.BL_TargetFilter:SetValue({}) end })

-- Fill the lists once now and again a few seconds in. The second pass is for
-- the case where the client has not finished handing the inventory over yet:
-- v.Inventory exists before UpdateItems has populated it.
task.spawn(function()
    pcall(refreshFarmLists, true)
    task.wait(6)
    pcall(refreshFarmLists, true)
end)
FarmBox.after:AddButton({ Text = 'Set Farm Anchor Here', Func = function()
    local _, _, root = getCharacter()
    if not root then Library:Notify('No living character') return end
    rt.anchor = root.Position
    Library:Notify('Farm anchor saved')
end })
FarmBox.after:AddButton({ Text = 'Clear Farm Anchor', Func = function() rt.anchor = nil end })

TargetGrp:AddToggle('BL_AutoTarget', { Text = 'Auto Target Player', Default = false,
    Tooltip = 'Same engine as Auto Farm, but the targets are other players. Turns Auto Farm off. Untested in game.' })
TargetGrp:AddInput('BL_PlayerIgnore', { Default = '', Text = 'Ignore player names', Placeholder = 'name, name' })
TargetGrp:AddToggle('BL_PlayerSkipFriends', { Text = 'Skip Friends', Default = true })
TargetGrp:AddToggle('BL_AutoGrip', { Text = 'Auto Grip', Default = false,
    Tooltip = 'Moves next to a knocked target and fires Grip. NPCs: Settings.Knocked. Players: unknown flag, see the HP setting.' })
TargetGrp:AddToggle('BL_GripAnyNpc', { Text = 'Grip Any NPC', Default = true,
    Tooltip = 'Quest targets are not always Combat NPCs. Only NPCs whose Settings.Knocked is true are considered.' })
TargetGrp:AddToggle('BL_GripNpcs', { Text = 'Grip Combat NPCs', Default = true })
TargetGrp:AddToggle('BL_GripPlayers', { Text = 'Grip Players', Default = true })
TargetGrp:AddSlider('BL_GripRange', { Text = 'Grip Search Range (studs)', Default = 80, Min = 10, Max = 500, Rounding = 0 })
TargetGrp:AddSlider('BL_GripDistance', { Text = 'Grip Stand Distance (studs) - uncalibrated', Default = 4, Min = 1, Max = 10, Rounding = 1 })
TargetGrp:AddSlider('BL_GripPlayerHP', { Text = 'Knocked Below HP %', Default = 15, Min = 1, Max = 50, Rounding = 0 })

do
    local combatRun = { npc = 0, player = 0 }
    rt.combatStates = rt.combatStates or {}
    local attackRun, gripRun = 0, 0

    local function swingAllowed()
        return os.clock() >= parry.holdUntil
    end

    local function isKnocked(entry)
        return flagOf(entry.model, BUILD.SettingsKnocked) == true
    end

    local function notifyOnce(state, message)
        if state.warned[message] then return end
        state.warned[message] = true
        Library:Notify(message)
    end

    -- ============================================================
    --  THE BOSS BOARD
    --
    --  rin: "the boss drop-down list, can you just copy Zero Hub's boss
    --  board, it shows 12, go ahead and copy those."
    --
    --  These names are lifted from the Zero Hub workspace folder rin handed
    --  over on 2026-12-28: boss_loot.json carries ten of them as its own
    --  keys, and reach_heights.json adds Frostarossa. Frostrock shares
    --  Tairock's coordinate, so it is the same arena under another model
    --  name. That is eleven; rin counted twelve on their board, so one is
    --  still missing and the dropdown can show the whole fighter list
    --  instead until it is named.
    --
    --  The coordinates come from the same folder's npc_spots.json, which is
    --  Zero Hub's own scan of where each one stood. Only five of the eleven
    --  have one: the rest were never seen by that scan, so they are left
    --  nil rather than guessed, and Travel To Boss stays gated for them
    --  until rin stands there once and presses Save This Spot.
    -- ============================================================
    local BOSS_BOARD = {
        'Barbarit The Rose',
        'Chakra Knight',
        'Frostarossa',
        'Frostrock',
        'Haku Boss',
        'Hyuga Boss',
        'Lava Snake',
        'Lavarossa',
        'Manda',
        'Tairock',
        'The Ringed Samurai',
        'Wooden Golem',
    }

    -- [npc_spots.json | Zero Hub workspace | handed over 2026-12-28 | not
    -- verified live by this bench]. nil means the scan never saw it.
    --
    -- Manda is the exception and carries its own provenance: it was read
    -- out of rin's own world save, taken from his client while the model
    -- was streamed in. Model with a Humanoid, MaxHealth 1000, PrimaryPart
    -- referent 22343 named HumanoidRootPart:
    --
    --     X 1564.816162109375
    --     Y -533.500244140625
    --     Z  720.9486083984375   yaw -65.384
    --
    --     [world_1798534348.rbxlx | place 10266164381 | 2026-12-29]
    --
    -- That is a stronger source than the scan the rest came from, because
    -- it is this build, this client and this week.
    local BOSS_SPOT = {
        ['Chakra Knight'] = Vector3.new(2659.5, -118.7, -1057.8),
        ['Frostrock']     = Vector3.new(-121, -207, -1071.4),
        ['Haku Boss']     = Vector3.new(-3827.5, -228, -9704),
        ['Hyuga Boss']    = Vector3.new(-674.9, -359, -773),
        ['Manda']         = Vector3.new(1564.8162, -533.5002, 720.9486),
        ['Tairock']       = Vector3.new(-121, -207, -1071.4),
        ['Wooden Golem']  = Vector3.new(-4679.5, 364.2, -2935.5),
    }

    -- Spots rin saves himself, which outrank the table above because they
    -- were measured on this build rather than lifted from someone's scan.
    local savedSpots = {}
    State.BloodlinesBossSpots = savedSpots

    --- Where a named boss stands, or nil when nothing knows. Pure except for
    --- the two tables it reads.
    local function bossSpot(name)
        if type(name) ~= 'string' or name == '' then return nil end
        return savedSpots[name] or BOSS_SPOT[name]
    end

    --- The first picked boss that has a spot, and the first that has none.
    local function pickedBossSpot()
        local picked = Pure.asFilter(Options.BL_TargetFilter and Options.BL_TargetFilter.Value)
        local missing
        for token in string.gmatch(picked, '[^,;\n]+') do
            local name = string.match(token, '^%s*(.-)%s*$')
            if name ~= '' then
                local spot = bossSpot(name)
                if spot then return spot, name end
                missing = missing or name
            end
        end
        return nil, nil, missing
    end

    State.BloodlinesBossBoard = function() return BOSS_BOARD end

    -- Nothing living is loaded: go back to a remembered spawn, else to the farm anchor.
    local function fallbackTravel(state, owner)
        local _, _, root = getCharacter()
        local origin = root.Position
        local now = os.clock()
        local skip = {}
        for key, at in pairs(state.visited) do
            if now - at < 25 then skip[key] = true end
        end
        -- Same rule for the remembered spawns: walking to a spawn somebody is
        -- already farming only to turn round again is the eternal wait by
        -- another route.
        if (Options.BL_AvoidMode and Options.BL_AvoidMode.Value) ~= 'Hide at the safe spot' then
            -- rt.known.combat is keyed by cell, not an array, and its rows
            -- carry no key field: ipairs over it reads nothing at all.
            for key, entry in pairs(rt.known.combat) do
                if not skip[key]
                    and rt.playerNear(Vector3.new(entry.x, entry.y, entry.z), Options.BL_AvoidRange.Value) then
                    skip[key] = true
                end
            end
        end
        local pick = Pure.pickNearest(Pure.filterKnown(rt.known.combat, Pure.asFilter(Options.BL_TargetFilter.Value), skip), origin.X, origin.Y, origin.Z)
        if pick then
            state.visited[pick.key] = now
            if (Vector3.new(pick.x, pick.y, pick.z) - origin).Magnitude > 20 then
                notifyOnce(state, 'Auto Farm: no Combat NPC loaded, going to remembered spawn: ' .. pick.name)
                travelTo(owner, CFrame.new(Vector3.new(pick.x, pick.y + 3, pick.z)))
                return 1.5
            end
            return 0.3
        end
        if rt.anchor and (rt.anchor - origin).Magnitude > 40 then
            notifyOnce(state, 'Auto Farm: nothing loaded, returning to the farm anchor')
            travelTo(owner, CFrame.new(rt.anchor))
            return 1.5
        end
        -- Nothing remembered either. This is the case rin hit: he picked a
        -- boss he had never stood next to, so rt.known.combat was empty and
        -- the farm just said "walk to a mob area once". The board's own
        -- coordinate covers it.
        local spot, named, missing = pickedBossSpot()
        if spot then
            if (spot - origin).Magnitude > 20 then
                notifyOnce(state, 'Going to ' .. named)
                travelTo(owner, CFrame.new(spot + Vector3.new(0, 3, 0)))
                return 1.5
            end
            return 0.3
        end
        if missing then
            notifyOnce(state, 'No spot saved for ' .. missing .. '. Stand there and press Save This Spot.')
            return 3
        end
        notifyOnce(state, 'Nothing loaded. Pick a boss, or set a farm anchor.')
        return 1
    end

    local HOVER_PROBE_STUDS = 60      -- how far down the ground is looked for
    local HOVER_MAX_ABOVE = 7.5       -- the game's own ground check reaches 9 studs below the root (Offense 2E); 1.5 studs of margin
    local FOLLOW_JUMP_DISTANCE = 40   -- farther than this the follower would take seconds; jump once instead

    -- Stand spot for the current mode. Hover = Behind, raised by the hover height and pulled in to the hover offset.
    local function standGoal(orbit, tp, look, origin)
        local mode = Options.BL_StandMode.Value
        if mode == 'Hover' then
            return Pure.hoverStand(tp.X, tp.Y, tp.Z, origin.X, origin.Z, Options.BL_HoverOffset.Value, Options.BL_HoverHeight.Value)
        end
        return Pure.relativeStand(mode, tp.X, tp.Y, tp.Z, look.X, look.Z, origin.X, origin.Z,
            Options.BL_StandDistance.Value, Options.BL_StandHeight.Value, orbit)
    end

    -- While following, the game's own turning must not fight the facing: Humanoid.AutoRotate off, and the game's FaceBG BodyGyro (it
    -- turns the character toward the mouse while CharFacing is set, client script L19759) given no torque. Both are handed back.
    local function holdFacing(state)
        local _, hum, root = getCharacter()
        if not hum then return end
        if hum.AutoRotate then state.autoRotateWas = true hum.AutoRotate = false end
        local bg = root and root:FindFirstChild('FaceBG')
        if bg and bg.MaxTorque.Magnitude > 0 then
            state.faceBG, state.faceTorque = bg, bg.MaxTorque
            bg.MaxTorque = Vector3.new(0, 0, 0)
        end
    end
    local function releaseFacing(state)
        if state.autoRotateWas then
            state.autoRotateWas = nil
            local _, hum = getCharacter()
            if hum then hum.AutoRotate = true end
        end
        if state.faceBG then
            if state.faceBG.Parent then state.faceBG.MaxTorque = state.faceTorque end
            state.faceBG, state.faceTorque = nil, nil
        end
    end

    local function targetAirborne(target)
        local ok, air = pcall(function()
            return target.hum.FloorMaterial == Enum.Material.Air or target.root.AssemblyLinearVelocity.Y > 15
        end)
        return ok and air == true
    end

    -- One frame of smooth follow. Returns false when nothing was moved.
    local function followFrame(state, owner, dt)
        if not state.following or rt.mover ~= owner then return false end
        if rt.safety.active then return false end
        local target = state.target
        if not (target and target.model.Parent and target.root.Parent) then return false end
        rt.engageModel = target.model
        local _, _, root = getCharacter()
        if not root then return false end
        dt = math.min(dt, 0.1)
        state.orbit = state.orbit + math.rad(Options.BL_OrbitSpeed.Value) * dt
        local pos, tp = root.Position, target.root.Position
        local sx, sy, sz = standGoal(state.orbit, tp, target.root.CFrame.LookVector, pos)
        local hover = Options.BL_StandMode.Value == 'Hover'
        local floatMode = Toggles.BL_IdleHigh.Value
        local perching = floatMode and os.clock() >= (state.strikeUntil or 0)
        if perching then
            -- waiting between swings: high above and to the side of the enemy (a jumping enemy lands on its own spot, not on mine)
            local perchH = perchFor(target.model, Options.BL_PerchHeight.Value)
            sx, sy, sz = Pure.hoverStand(tp.X, tp.Y, tp.Z, pos.X, pos.Z, Options.BL_PerchOffset.Value, perchH)
        elseif hover then
            local char = getCharacter()
            local ok, hit = pcall(function()
                local params = RaycastParams.new()
                params.FilterType = Enum.RaycastFilterType.Exclude
                params.FilterDescendantsInstances = { char }
                return workspace:Raycast(Vector3.new(sx, sy, sz), Vector3.new(0, -HOVER_PROBE_STUDS, 0), params)
            end)
            local distance = nil
            if ok and hit then distance = hit.Distance end
            sy = Pure.hoverGoalY(sy, tp.Y, distance, HOVER_MAX_ABOVE)
        end
        local speed = floatMode and Options.BL_StrikeSpeed.Value or Options.BL_FollowSpeed.Value
        local nx, ny, nz = Pure.stepToward(pos.X, pos.Y, pos.Z, sx, sy, sz, speed * dt)
        if not (Pure.isFinite(nx) and Pure.isFinite(ny) and Pure.isFinite(nz)) then return false end
        local here = Vector3.new(nx, ny, nz)
        local aimY = ((hover or perching) and Toggles.BL_HoverAim.Value) and tp.Y or ny
        holdFacing(state)
        root.CFrame = CFrame.new(here, Vector3.new(tp.X, aimY, tp.Z))
        zeroVelocity(root)
        rt.moverAt = os.clock()
        return true
    end

    -- While floating high, a swing is only sent once the descent has brought me within reach of the target.
    local function inSwingReach(tp)
        if not Toggles.BL_IdleHigh.Value then return true end
        local _, _, root = getCharacter()
        if root == nil then return false end
        local reach = Options.BL_IdleEngageRange.Value
        if rt.engageModel then reach = engageFor(rt.engageModel, reach) end
        return (tp - root.Position).Magnitude <= reach
    end

    local finishTarget   -- assigned after the grip functions

    local function combatTick(kind, state, owner)
        local char, hum, root = getCharacter()
        if not char then return 0.5 end
        -- rin's life force is his to spend, not this hub's. When the guard
        -- below has raised a hold the farm stops taking swings rather than
        -- trading the last of it for one more boss. The hold is set by the
        -- LIFE FORCE block further down the file and is nil until it runs,
        -- and nil means nothing is holding.
        if State.BL_LifeHold then
            rt.status.farm = State.BL_LifeHold
            return 1
        end
        local origin = root.Position
        local now = os.clock()
        local interval = Options.BL_AttackInterval.Value

        local target = state.target
        if target and (not target.model.Parent or target.hum.Health <= 0 or isKnocked(target)) then
            local ended = target
            -- dropSession.bosses was declared, published, carried into the
            -- webhook embed and read by the feature check, and nothing in this
            -- file ever wrote to it: every run reported 0 kills whatever
            -- happened. d19 took Frostarossa from 683 HP to 29 and still said
            -- 0. Counted here, where the hub's own target ends, so the figure
            -- means "a boss this hub was fighting went down" and nothing
            -- wider. A knocked boss is not counted as killed, because it is
            -- not dead; the finisher counters cover that case separately.
            if kind == 'npc' and ended.name then
                -- d20 fought five Bandits down -- 143 HP to 4, then a new
                -- target -- and the tally still read zero, because "health at
                -- or below zero" never happens on this build. The client's
                -- cached Health stops at whatever it last replicated and the
                -- model is simply removed from the world. So a kill here is:
                -- the model has gone, it was not merely knocked, and the last
                -- health this client saw was a small fraction of its maximum.
                -- The fraction is what keeps a boss streamed out by distance
                -- from being counted as a kill, since that one leaves at full
                -- health. KILL_HEALTH_FRACTION is uncalibrated: it is a
                -- judgement about what "nearly dead" means, not a value read
                -- out of the game.
                local hum = ended.hum
                local maxHealth = hum.MaxHealth
                local fraction = (maxHealth > 0) and (hum.Health / maxHealth) or 1
                local gone = not ended.model.Parent
                rt.gripLog.endedGone = rt.gripLog.endedGone + (gone and 1 or 0)
                rt.gripLog.lastEndedAt = string.format('%s at %.0f/%.0f HP, %s',
                    tostring(ended.name), hum.Health, maxHealth,
                    gone and 'gone from the world' or 'still in the world')
                if hum.Health <= 0
                    or (gone and not isKnocked(ended) and fraction <= KILL_HEALTH_FRACTION) then
                    dropSession.bosses[ended.name] = (dropSession.bosses[ended.name] or 0) + 1
                    rt.gripLog.counted = rt.gripLog.counted + 1
                end
            end
            state.target = nil
            target = nil
            if kind == 'npc' and Toggles.BL_FinishKnocked.Value and finishTarget then
                finishTarget(ended, owner)
                return interval
            end
        end
        if target and Options.BL_TargetPriority.Value == 'Lowest Health' and now - state.pickedAt > 1 then target = nil end
        if target and kind == 'npc' and not Pure.nameMatches(target.name, Pure.asFilter(Options.BL_TargetFilter.Value)) then target = nil end
        if target then
            local maxDistance = Options.BL_MaxTargetDistance.Value
            if maxDistance > 0 and (target.root.Position - origin).Magnitude > maxDistance then target = nil end
        end
        if not target then
            local list = (kind == 'npc') and collectTargets(Pure.asFilter(Options.BL_TargetFilter.Value)) or collectPlayers()
            local usable = {}
            for _, entry in ipairs(list) do
                if not isKnocked(entry) then usable[#usable + 1] = entry end
            end
            local mine = Pure.asFilter(Options.BL_PriorityNames.Value)
            if kind == 'npc' and mine ~= '' and not rt.missionActive then
                local first = {}
                for _, entry in ipairs(usable) do
                    if Pure.nameInList(entry.name, mine) then first[#first + 1] = entry end
                end
                if #first > 0 then
                    usable = first
                elseif Toggles.BL_PriorityOnly.Value then
                    usable = {}
                    state.skipMsg = 'none of my quest targets is loaded; skipping other mobs'
                end
            end
            -- Avoid Players, set to move on, means a boss with somebody
            -- standing on it is a busy boss, not a reason to stop. Crowded
            -- targets drop out of the pick so the farm walks to a clear one.
            -- If every single one is crowded there is nothing to route to, so
            -- the unfiltered list is used rather than idling with the toggle
            -- lit, and the status line says which it was.
            if kind == 'npc' and #usable > 0
                and (Options.BL_AvoidMode and Options.BL_AvoidMode.Value) ~= 'Hide at the safe spot' then
                local clear, crowded = {}, 0
                for _, entry in ipairs(usable) do
                    if rt.playerNear(Vector3.new(entry.x, entry.y, entry.z), Options.BL_AvoidRange.Value) then
                        crowded = crowded + 1
                    else
                        clear[#clear + 1] = entry
                    end
                end
                if crowded > 0 then
                    if #clear > 0 then
                        usable = clear
                        state.skipMsg = string.format('%d boss(es) have players on them; taking a clear one', crowded)
                    else
                        state.skipMsg = string.format('all %d loaded boss(es) have players on them; fighting anyway', crowded)
                    end
                end
            end
            target = Pure.pickTarget(usable, Options.BL_TargetPriority.Value, origin.X, origin.Y, origin.Z, Options.BL_MaxTargetDistance.Value)
            state.pickedAt = now
        end
        state.target = target
        rt.status.farm = target and string.format('%s (%d / %d HP)%s', target.name, math.floor(target.hum.Health), math.floor(target.hum.MaxHealth),
            meleeRefusedReason() and ('  [held: ' .. meleeRefusedReason() .. ']') or '')
            or state.skipMsg or 'no target loaded'
        state.skipMsg = nil
        if not target then
            if kind == 'npc' then return fallbackTravel(state, owner) end
            notifyOnce(state, 'Auto Target: no eligible player loaded')
            return interval
        end

        local smooth = Toggles.BL_SmoothFollow.Value
        local tp = target.root.Position
        if smooth then
            -- The Heartbeat follower does the moving. Only a far target needs a one-off jump (streaming-aware).
            state.following = true
            -- rin, watching it on his screen: "it should teleport me to the
            -- bosses or the entities I want to auto-farm. But during the
            -- fight, you can do whatever. I don't recommend teleporting
            -- during the fight."
            --
            -- So the two cases are split. Getting there is a teleport; staying
            -- on it is the follower. The line between them is the game's own
            -- engage reach rather than a number somebody picked: inside it you
            -- are fighting, outside it you are travelling. The old fixed 40
            -- studs is the fallback for when the reach cannot be read, and it
            -- is what made the approach look like a glide -- 40 studs at
            -- Follow Speed 60 is most of a second of visible drifting.
            local jumpBeyond = FOLLOW_JUMP_DISTANCE
            if Toggles.BL_ApproachTeleport.Value then
                local reach = Options.BL_IdleEngageRange and Options.BL_IdleEngageRange.Value or nil
                if rt.engageModel and reach then reach = engageFor(rt.engageModel, reach) end
                if type(reach) == 'number' and reach > 0 then jumpBeyond = reach end
            end
            if math.sqrt((tp.X - origin.X) ^ 2 + (tp.Z - origin.Z) ^ 2) > jumpBeyond then
                if not travelTo(owner, CFrame.new(tp + Vector3.new(0, 3, 0))) then return interval, true end
            end
            local ready = swingAllowed() and not (Toggles.BL_IdleHigh.Value and targetAirborne(target))
            if ready and Toggles.BL_IdleHigh.Value then state.strikeUntil = now + 0.3 end   -- drop onto it for this swing, then back up
            if ready and inSwingReach(tp) then swing() end
            return interval, true
        end
        state.following = false
        state.orbit = state.orbit + math.rad(Options.BL_OrbitSpeed.Value) * interval
        local look = target.root.CFrame.LookVector
        local sx, sy, sz = standGoal(state.orbit, tp, look, origin)
        local dest = Vector3.new(sx, sy, sz)
        if not travelTo(owner, CFrame.new(dest, Vector3.new(tp.X, dest.Y, tp.Z))) then return interval end
        if swingAllowed() and inSwingReach(tp) then swing() end
        return interval
    end

    local function startCombat(kind, toggle)
        combatRun[kind] = combatRun[kind] + 1
        local mine = combatRun[kind]
        if not toggle.Value then return end
        if not DataEvent then
            Library:Notify('Combat unavailable: DataEvent missing')
            toggle:SetValue(false)
            return
        end
        local owner = 'combat-' .. kind
        local state = { orbit = 0, pickedAt = 0, warned = {}, visited = {} }
        rt.combatStates[kind] = state
        local follower = RunService.Heartbeat:Connect(function(dt)
            if combatRun[kind] ~= mine then return end
            pcall(followFrame, state, owner, dt)
            if not state.following then pcall(releaseFacing, state) end
        end)
        task.spawn(function()
            while combatRun[kind] == mine and toggle.Value do
                local wait = 0.2
                if rt.tryMove(owner) then
                    local ok, result, hold = pcall(combatTick, kind, state, owner)
                    if not (ok and hold) then
                        state.following = false
                        rt.releaseMove(owner)
                    end
                    if ok then
                        wait = result or Options.BL_AttackInterval.Value
                    else
                        wait = 1
                        notifyOnce(state, 'Combat error: ' .. tostring(result))
                    end
                end
                task.wait(wait)
            end
            state.following = false
            state.target = nil
            pcall(releaseFacing, state)
            follower:Disconnect()
            rt.releaseMove(owner)
        end)
    end

    -- ---------------- the hidden platform (Offense 2E) ----------------
    -- Offense 2E (ClientGui L17282) bans a character whose Y is rising while a
    -- region 4-8 studs below it holds no part belonging to anyone else, for
    -- five seconds. A thin anchored part kept a few studs under the character
    -- is such a part, so the timer never reaches five. It is this client's own
    -- part in Workspace, which 1J (Backpack) and 1E (movers on the root) do not
    -- touch, and it is removed the moment floating stops.
    local platform = { part = nil, conn = nil }
    local function clearPlatform()
        if platform.conn then platform.conn:Disconnect() platform.conn = nil end
        if platform.part then platform.part:Destroy() platform.part = nil end
    end
    local function ensurePlatform()
        if not (Toggles.BL_Platform and Toggles.BL_Platform.Value) then clearPlatform() return end
        if not (Toggles.BL_IdleHigh and Toggles.BL_IdleHigh.Value and (Toggles.BL_AutoFarm.Value or Toggles.BL_AutoTarget.Value)) then
            clearPlatform()
            return
        end
        local _, _, root = getCharacter()
        if not root then clearPlatform() return end
        if not (platform.part and platform.part.Parent) then
            local ok, part = pcall(function()
                local p = Instance.new('Part')
                p.Name = 'YazuRest'
                p.Size = Vector3.new(8, 1, 8)
                p.Transparency = 1
                p.CanCollide = false
                p.CanTouch = false
                p.CanQuery = false
                p.Anchored = true
                p.Parent = workspace
                return p
            end)
            platform.part = ok and part or nil
        end
        if platform.part then
            -- six studs down keeps it inside the 4-8 stud band the check scans
            platform.part.CFrame = CFrame.new(root.Position - Vector3.new(0, 6, 0))
        end
    end
    onCleanup(clearPlatform)

    Toggles.BL_EveryFighter:OnChanged(function() pcall(refreshFarmLists, true) end)

    Toggles.BL_AutoFarm:OnChanged(function()
        if Toggles.BL_AutoFarm.Value and Toggles.BL_AutoTarget.Value then Toggles.BL_AutoTarget:SetValue(false) end
        -- Switching the farm on is the moment the boss list has to be right,
        -- so it refills quietly here rather than waiting for the button.
        if Toggles.BL_AutoFarm.Value then pcall(refreshFarmLists, true) end
        startCombat('npc', Toggles.BL_AutoFarm)
    end)
    Toggles.BL_AutoTarget:OnChanged(function()
        if Toggles.BL_AutoTarget.Value and Toggles.BL_AutoFarm.Value then Toggles.BL_AutoFarm:SetValue(false) end
        startCombat('player', Toggles.BL_AutoTarget)
    end)

    -- ---------------- float high while not attacking ----------------
    -- Idle = a combat feature is on and no state has a living target. Lifts straight up (x and z untouched) at the follow speed;
    -- the combat follower takes over the moment a target exists. Switching the combat features or this toggle off lands me first,
    -- because a drop from this height would be fall damage.
    do
        local lift = { high = false, groundY = nil, probeAt = 0 }
        rt.lift = lift
        local function groundBelow(root)
            local ok, hit = pcall(function()
                local params = RaycastParams.new()
                params.FilterType = Enum.RaycastFilterType.Exclude
                params.FilterDescendantsInstances = { LocalPlayer.Character }
                return workspace:Raycast(root.Position, Vector3.new(0, -3000, 0), params)
            end)
            if ok and hit and hit.Position and Pure.isFinite(hit.Position.Y) then return hit.Position.Y end
            return nil
        end
        local function engaged()
            for _, st in pairs(rt.combatStates) do
                local t = st.target
                if t and t.model.Parent and t.hum.Health > 0 then return true end
            end
            return false
        end
        local function combatOn() return Toggles.BL_AutoFarm.Value or Toggles.BL_AutoTarget.Value end
        lift.states = rt.combatStates
        getgenv().__YazuLift = lift
        function lift.step(dt)
            local _, _, root = getCharacter()
            if not root then lift.high, lift.groundY = false, nil return end
            local wanted = Toggles.BL_IdleHigh.Value and combatOn()
            if not wanted then
                if lift.high then
                    -- land: straight down to just above the ground, then stop owning the height
                    local g = groundBelow(root)
                    if g then root.CFrame = root.CFrame + Vector3.new(0, g + 3 - root.Position.Y, 0) zeroVelocity(root) end
                    lift.high, lift.groundY = false, nil
                end
                return
            end
            if engaged() then lift.high = false lift.groundY = nil return end
            if rt.safety.active then return end
            if rt.mover and string.sub(tostring(rt.mover), 1, 7) ~= 'combat-' then return end
            local now = os.clock()
            if not lift.groundY or now - lift.probeAt > 0.5 then
                local g = groundBelow(root)
                if g then lift.groundY = g end
                lift.probeAt = now
            end
            if not lift.groundY then return end
            local goalY = lift.groundY + Options.BL_IdleHeight.Value
            local dy = goalY - root.Position.Y
            if math.abs(dy) < 0.5 then lift.high = true return end
            local step = math.min(math.abs(dy), Options.BL_FollowSpeed.Value * math.min(dt, 0.1)) * (dy > 0 and 1 or -1)
            root.CFrame = root.CFrame + Vector3.new(0, step, 0)
            zeroVelocity(root)
            lift.high = true
        end
        connect(RunService.Heartbeat, function(dt) pcall(lift.step, dt) end)
        -- keep the 2E platform under the character whenever it is floating
        connect(RunService.Heartbeat, function() pcall(ensurePlatform) end)
        -- The inventory tally runs on this clock and the Discord feed posts off
        -- the same snapshot when it is turned on. With the feed off the tick
        -- used to return on its first line; now it always does the accounting,
        -- so the throttle lives here rather than inside it. Twice a second is
        -- plenty for an item tally, and walking the inventory sixty times a
        -- second is the shape of fault 10. It is here and not in dropTick
        -- because the bench harness drives dropTick three times in a row and
        -- is entitled to have all three do their work.
        do
            local lastTally = 0
            connect(RunService.Heartbeat, function()
                local now = os.clock()
                if now - lastTally < 0.5 then return end
                lastTally = now
                if rt.dropFeedTick then pcall(rt.dropFeedTick) end
            end)
        end
        -- hold the chosen weapon while farming: checked slowly, and only acted
        -- on when the wrong thing is in hand, so no key is spammed
        do
            local lastEquip = 0
            connect(RunService.Heartbeat, function()
                if not (Toggles.BL_AutoFarm.Value or Toggles.BL_AutoTarget.Value) then return end
                local wanted = Pure.asFilter(Options.BL_Weapon and Options.BL_Weapon.Value)
                if wanted == '' then return end
                if os.clock() - lastEquip < 1.5 then return end
                lastEquip = os.clock()
                pcall(function()
                    local ok, item, method = equipPreferred(wanted)
                    if ok and method ~= 'already held' then
                        ledgerRecord('equip', method, true, 'equipped ' .. tostring(item))
                    end
                end)
            end)
        end
        -- no collision with enemies while farming: set every Stepped, because the Humanoid turns collision back on each physics step
        connect(RunService.Stepped, function()
            if not (Toggles.BL_FarmNoclip.Value and combatOn()) then return end
            local char = LocalPlayer.Character
            if not char then return end
            for _, part in ipairs(char:GetDescendants()) do
                if part:IsA('BasePart') and part.CanCollide then part.CanCollide = false end
            end
        end)
        onCleanup(function()
            local _, _, root = getCharacter()
            if root and lift.high then
                local g = groundBelow(root)
                if g then root.CFrame = root.CFrame + Vector3.new(0, g + 3 - root.Position.Y, 0) end
            end
            lift.high = false
        end)
        Toggles.BL_IdleHigh:OnChanged(function()
            if Toggles.BL_IdleHigh.Value and Toggles.BL_BlockBan and not Toggles.BL_BlockBan.Value then
                Toggles.BL_BlockBan:SetValue(true)
                Library:Notify('Float high: Block BanMe Reports switched on so the airborne check (2E) is dropped')
            end
        end)
    end

    Toggles.BL_AutoAttack:OnChanged(function()
        attackRun = attackRun + 1
        local mine = attackRun
        if not Toggles.BL_AutoAttack.Value then return end
        if not DataEvent then
            Library:Notify('Auto Attack unavailable: DataEvent missing')
            Toggles.BL_AutoAttack:SetValue(false)
            return
        end
        task.spawn(function()
            while attackRun == mine and Toggles.BL_AutoAttack.Value do
                if getCharacter() and swingAllowed() then swing() end
                task.wait(Options.BL_AttackInterval.Value)
            end
        end)
    end)

    -- ---------------- Auto Grip ----------------
    -- Preconditions are read from the local player's Settings when that folder can be found (candidates below);
    -- UNVERIFIED where it lives. Success is read from the target's BeingGripped flag or my own Gripping value.
    -- This used to keep its own lookup, covering the character and the player
    -- and not the other two homes, which is why d19 answered "my own
    -- Settings.Gripping last read as: not reported" while the sit check two
    -- sections earlier read Knocked and Stunned out of the same folder
    -- without trouble. That is fault 6 again, in a second place: a settings
    -- lookup with half the homes. There is one lookup in this file that knows
    -- all four, so it is the one that gets called.
    local function mySettings()
        return mySettingsFolder()
    end

    local function myGripping()
        local folder = mySettings()
        local value = folder and folder:FindFirstChild(BUILD.SettingsGripping)
        if value and value:IsA('StringValue') then return value.Value end
        return nil
    end

    local function gripCandidates(origin)
        local range = Options.BL_GripRange.Value
        local list = {}
        local function consider(entry, knocked)
            local dx, dy, dz = entry.x - origin.X, entry.y - origin.Y, entry.z - origin.Z
            if knocked and math.sqrt(dx * dx + dy * dy + dz * dz) <= range
                and flagOf(entry.model, BUILD.SettingsBeingGripped) ~= true
                and grippable(entry.model) then
                -- GameManager.NPC says a tailed beast carries GripImmunity even
                -- though its Combat table says CanBeGripped; skip it so the farm
                -- does not stand there gripping nothing.
                list[#list + 1] = entry
            end
        end
        if Toggles.BL_GripNpcs.Value then
            for _, entry in ipairs(collectTargets('')) do consider(entry, isKnocked(entry)) end
        end
        if Toggles.BL_GripAnyNpc.Value then
            eachNpc(function(model, kind)
                if kind == BUILD.NPCCombat then return end
                local hum = model:FindFirstChildOfClass('Humanoid')
                local root = model:FindFirstChild('HumanoidRootPart')
                if not hum or not root or flagOf(model, BUILD.SettingsKnocked) ~= true then return end
                local p = root.Position
                consider({ model = model, hum = hum, root = root, x = p.X, y = p.Y, z = p.Z, hp = hum.Health, name = model.Name, kind = 'npc' }, true)
            end)
        end
        if Toggles.BL_GripPlayers.Value then
            local hpLimit = Options.BL_GripPlayerHP.Value
            for _, entry in ipairs(collectPlayers()) do
                local flag = flagOf(entry.model, BUILD.SettingsKnocked)
                local knocked = flag
                if flag == nil then knocked = entry.hum.MaxHealth > 0 and entry.hum.Health / entry.hum.MaxHealth * 100 <= hpLimit end
                consider(entry, knocked)
            end
        end
        return list
    end

    local gripped = setmetatable({}, { __mode = 'k' })

    -- Every boss the d18 run beat ended at 1 HP, knocked, and then left the
    -- world: 'Frostarossa 1 / 750 HP, knocked', 'Frostrock 1 / 900 HP,
    -- knocked', and the farm logged 0 kills over 120 seconds. A knocked boss
    -- is not a dead boss. Finish And Collect is on by default and the path to
    -- Grip is there, so either the grip is refused or it is sent and does not
    -- land, and nothing here counted which. These do. Each refusal point gets
    -- its own name so the next run says the reason rather than leaving it to
    -- be guessed at.
    rt.gripLog = {
        finishCalled = 0, notKnocked = 0, deduped = 0,
        tried = 0, noCharacter = 0, alreadyGripping = 0, couldNotReach = 0,
        fired = 0, confirmed = 0, lastGripping = nil,
        endedGone = 0, counted = 0, lastEndedAt = nil,
    }

    -- The caller holds the move slot as `owner`. Returns true when a Grip was sent.
    local function gripTarget(target, owner)
        rt.gripLog.tried = rt.gripLog.tried + 1
        local _, _, root = getCharacter()
        if not root then
            rt.gripLog.noCharacter = rt.gripLog.noCharacter + 1
            return false
        end
        local mine = myGripping()
        rt.gripLog.lastGripping = mine == nil and 'not reported' or tostring(mine)
        if mine ~= nil and mine ~= BUILD.GripNone then
            rt.gripLog.alreadyGripping = rt.gripLog.alreadyGripping + 1
            return false
        end
        local origin = root.Position
        local tp = target.root.Position
        local sx, sy, sz = Pure.standPosition(tp.X, tp.Y, tp.Z, origin.X, origin.Z, Options.BL_GripDistance.Value, 0)
        if not travelTo(owner, CFrame.new(Vector3.new(sx, sy, sz), Vector3.new(tp.X, sy, tp.Z))) then
            rt.gripLog.couldNotReach = rt.gripLog.couldNotReach + 1
            return false
        end
        local landed = false
        for _ = 1, 3 do
            if not (target.model.Parent and getCharacter()) then break end
            DataEvent:FireServer(BUILD.GripAction)
            rt.gripLog.fired = rt.gripLog.fired + 1
            task.wait(0.35)
            local mineNow = myGripping()
            if flagOf(target.model, BUILD.SettingsBeingGripped) == true or (mineNow ~= nil and mineNow ~= BUILD.GripNone) then
                landed = true
                break
            end
        end
        if landed then rt.gripLog.confirmed = rt.gripLog.confirmed + 1 end
        gripped[target.model] = os.clock()
        return true
    end

    local function gripOnce()
        local _, _, root = getCharacter()
        if not root then return false end
        local origin = root.Position
        local now = os.clock()
        local fresh = {}
        for _, entry in ipairs(gripCandidates(origin)) do
            if not (gripped[entry.model] and now - gripped[entry.model] < 8) then fresh[#fresh + 1] = entry end
        end
        local target = Pure.pickNearest(fresh, origin.X, origin.Y, origin.Z)
        if not target then return false end
        if not rt.tryMove('grip') then return false end
        local acted = gripTarget(target, 'grip')
        rt.releaseMove('grip')
        return acted
    end

    -- After a farm target ends: grip it if it was knocked, then collect loose items near where it fell. The caller holds the
    -- move slot as `owner`; it is released here because the loot pass takes its own.
    function finishTarget(target, owner)
        rt.gripLog.finishCalled = rt.gripLog.finishCalled + 1
        local knocked = target.model.Parent and target.hum.Health > 0 and isKnocked(target)
        if not knocked then
            rt.gripLog.notKnocked = rt.gripLog.notKnocked + 1
        elseif gripped[target.model] and os.clock() - gripped[target.model] < 8 then
            rt.gripLog.deduped = rt.gripLog.deduped + 1
        else
            pcall(gripTarget, target, owner)
        end
        rt.releaseMove(owner)
        if not rt.lootOnce then return end
        local deadline = os.clock() + Options.BL_DropWait.Value
        local looted, idleSince = 0, nil
        while os.clock() < deadline and looted < 8 and getCharacter() and not rt.safety.active do
            local ok, did = pcall(rt.lootOnce, Options.BL_DropRange.Value)
            if ok and did then
                looted = looted + 1
                idleSince = nil
            else
                idleSince = idleSince or os.clock()
                if looted > 0 and os.clock() - idleSince > 0.8 then break end
                task.wait(0.3)
            end
        end
    end

    local function startGripLoop()
        gripRun = gripRun + 1
        local mine = gripRun
        local function wanted() return Toggles.BL_AutoGrip.Value or rt.assistOn() end
        if not wanted() then return end
        if not DataEvent then
            Library:Notify('Auto Grip unavailable: DataEvent missing')
            if Toggles.BL_AutoGrip.Value then Toggles.BL_AutoGrip:SetValue(false) end
            return
        end
        task.spawn(function()
            local warned = false
            while gripRun == mine and wanted() do
                local wait = 0.5
                if getCharacter() and not rt.safety.active then
                    local ok, acted = pcall(gripOnce)
                    if not ok and not warned then
                        warned = true
                        Library:Notify('Auto Grip error: ' .. tostring(acted))
                    end
                    if ok and acted then wait = 0.2 end
                end
                task.wait(wait)
            end
        end)
    end
    rt.restartGrip = startGripLoop
    Toggles.BL_AutoGrip:OnChanged(startGripLoop)

    onCleanup(function()
        combatRun.npc, combatRun.player = combatRun.npc + 1, combatRun.player + 1
        attackRun, gripRun = attackRun + 1, gripRun + 1
    end)
end

-- ================================================================
--  AUTO PARRY
--  Evidence (BL_ParryLog_1795480783.txt): during enemy attacks Settings.MeleeCooldown and Settings.CurrentSkill
--  never changed, only animations played. The trigger is therefore the enemy's AnimationTrack: a non-looped
--  track at or above the chosen priority and within a length window, from an enemy in range that is facing me.
--  UNVERIFIED: that this game's attack animations use such a priority and length (the log now records priority,
--  length and the animation that preceded each hit I take, and the game's own Block calls, so it can be tuned).
--  "Learn" adds an animation id to the trigger list after it was the latest enemy animation before two of my hits.
-- ================================================================
--  THE GAME'S OWN HIT TIMINGS
--  GameManager carries, for every combo step and every heavy, the animation
--  name and an ActionTime: how long after the animation starts the hit is
--  applied. gm L43704 is one of 172 of them:
--      Combo = { ["1"] = { Animation = "KunaiSlash1", ActionTime = 0.12 }, ... }
--  Those entries also carry Point1 and Point2, which are the corners the
--  server's own hitBoxCreate uses, and CooldownTime, StunTime, ComboLength
--  and BlockCount beside them.
--
--  So the timing a parry needs is in the game, readable, and does not have to
--  be learned. What still has to be measured live is your latency, because
--  ActionTime is counted on the server's side of the wire.
-- ================================================================
local actionTimeCache
local function actionTimes()
    if actionTimeCache then return actionTimeCache end
    local byName, count = {}, 0
    local gm = ReplicatedStorage:FindFirstChild('GameManager')
    local ok, data = pcall(function() return gm and require(gm) or nil end)
    if ok and type(data) == 'table' then
        local function take(entry)
            if type(entry) ~= 'table' then return end
            local anim = rawget(entry, 'Animation')
            local at = tonumber(rawget(entry, 'ActionTime'))
            if type(anim) == 'string' and at then
                byName[anim] = { actionTime = at,
                                 point1 = rawget(entry, 'Point1'), point2 = rawget(entry, 'Point2'),
                                 cooldown = tonumber(rawget(entry, 'Cooldown')) }
                count = count + 1
            end
            for _, child in pairs(entry) do
                if type(child) == 'table' then take(child) end
            end
        end
        for _, section in ipairs({ 'Combat', 'Skills' }) do
            local tbl = rawget(data, section)
            if type(tbl) == 'table' then
                for _, entry in pairs(tbl) do take(entry) end
            end
        end
    end
    -- animation name -> id, so a playing track can be matched by either
    local byId = {}
    local okAnim, anims = pcall(function()
        local gm2 = ReplicatedStorage:FindFirstChild('GameManager')
        local mod = gm2 and require(gm2) or nil
        return type(mod) == 'table' and rawget(mod, 'Animations') or nil
    end)
    if okAnim and type(anims) == 'table' then
        for name, value in pairs(anims) do
            local id = type(value) == 'table' and rawget(value, 'ID') or value
            id = tostring(id or ''):match('%d+')
            if id and byName[name] then byId[id] = byName[name] end
        end
    end
    actionTimeCache = { byName = byName, byId = byId, count = count }
    return actionTimeCache
end

-- The perfect block window as the game states it, with the dumped value as
-- the fallback (GameManager.Settings.PerfectBlockWindow = 0.25 on 1695).
local function timingValue(key, fallback)
    local gm = ReplicatedStorage:FindFirstChild('GameManager')
    local ok, data = pcall(function() return gm and require(gm) or nil end)
    if ok and type(data) == 'table' then
        local settings = rawget(data, 'Settings')
        local value = type(settings) == 'table' and tonumber(rawget(settings, key)) or nil
        if value then return value end
    end
    return fallback
end

-- Half the round trip, which is how long your key press takes to reach the
-- server. Roblox publishes it as a Stats item; absent, nothing is subtracted.
local function latencySeconds()
    local ok, value = pcall(function()
        return game:GetService('Stats').Network.ServerStatsItem['Data Ping']:GetValue()
    end)
    if ok and type(value) == 'number' and value > 0 and value < 2000 then return value / 2000 end
    return 0
end

-- The game's ActionTime for a playing track, by animation id or by name.
local function actionTimeFor(id, name)
    local table_ = actionTimes()
    local entry = (id and table_.byId[tostring(id)]) or (name and table_.byName[name]) or nil
    return entry and entry.actionTime or nil, entry
end

-- ================================================================

ParryGrp:AddLabel('Trigger: enemy attack animation (see tooltip). Combat NPCs; players optional.', true)
ParryGrp:AddToggle('BL_AutoParry', { Text = 'Auto Parry', Default = false,
    Tooltip = 'Calls Block when a nearby enemy starts an attack animation, holds, then EndBlock. Pauses your own swings while held. Untested in game.' })
ParryBox.tune:AddToggle('BL_ParryOnAnim', { Text = 'Trigger: enemy attack animation', Default = true })
ParryBox.tune:AddDropdown('BL_ParryMinPriority', { Text = 'Min Animation Priority', Default = 'Action', Values = { 'Idle', 'Movement', 'Action', 'Action2', 'Action3', 'Action4' },
    Tooltip = 'Animations below this priority, looped ones, and the engine default (Core) ones are not treated as attacks.' })
ParryBox.tune:AddSlider('BL_ParryMinLen', { Text = 'Min Animation Length (s)', Default = 0.2, Min = 0.05, Max = 2, Rounding = 2 })
ParryBox.tune:AddSlider('BL_ParryMaxLen', { Text = 'Max Animation Length (s)', Default = 3, Min = 0.5, Max = 10, Rounding = 1 })
ParryGrp:AddSlider('BL_ParryRange', { Text = 'Trigger Range (studs)', Default = 18, Min = 5, Max = 60, Rounding = 0 })
ParryBox.tune:AddToggle('BL_ParryFacing', { Text = 'Only when the enemy faces me', Default = true })
ParryBox.tune:AddSlider('BL_ParryDelay', { Text = 'Delay After Trigger (s) - uncalibrated', Default = 0, Min = 0, Max = 1, Rounding = 2 })
ParryBox.tune:AddSlider('BL_ParryHold', { Text = 'Hold Block (s) - uncalibrated', Default = 0.45, Min = 0.1, Max = 3.5, Rounding = 2 })
ParryBox.tune:AddToggle('BL_ParryHoldAnim', { Text = 'Hold Until It Ends', Default = true,
    -- Recording: Manda's hits land 1.2 to 2.9 s after its attack animation
    -- starts, so a 0.45 s block is over before they arrive.
    Tooltip = 'Measured: Manda hits 1.2 to 2.9 s after the animation' })
ParryGrp:AddToggle('BL_ParryPlayers', { Text = 'Parry Players', Default = false })
ParryBox.learn:AddToggle('BL_ParryLearn', { Text = 'Learn From My Hits', Default = true })
ParryBox.tune:AddInput('BL_ParryInclude', { Default = '', Text = 'Always parry animation ids', Placeholder = '123456, 789012' })
ParryBox.tune:AddInput('BL_ParryExclude', { Default = '', Text = 'Never parry animation ids', Placeholder = '123456, 789012' })
local PARRY_MODE_SMART, PARRY_MODE_PERFECT, PARRY_MODE_REGULAR = 'Smart (perfect, else regular)', 'Perfect only', 'Regular only'
ParryGrp:AddDropdown('BL_ParryMode', { Text = 'Block Type', Default = PARRY_MODE_SMART,
    Values = { PARRY_MODE_SMART, PARRY_MODE_PERFECT, PARRY_MODE_REGULAR },
    -- Regular block: held up around the attack, takes less damage. Perfect
    -- block: Block raised just before the hit lands (inside about 0.6 s of the
    -- call), which stuns the attacker. Smart: perfect once it knows that
    -- animation's timing (learned from the hits and guards you take, saved
    -- between sessions), a regular block until then. Perfect only: skips
    -- animations whose timing is not learned yet. Regular only: never uses
    -- timing.
    Tooltip = 'Regular block, or the tighter perfect block' })
ParryBox.tune:AddToggle('BL_ParryFace', { Text = 'Face the attacker when blocking', Default = true,
    -- The study notes say blocks only work when you face the attacker. Turns
    -- your character toward the enemy (no movement) as the block goes up.
    Tooltip = 'Turn to face the attacker when blocking' })
ParryBox.tune:AddToggle('BL_ParryOnMelee', { Text = 'Trigger On MeleeCooldown', Default = false })
ParryBox.tune:AddToggle('BL_ParryOnSkill', { Text = 'Trigger: enemy CurrentSkill set', Default = true })
ParryBox.tune:AddToggle('BL_ParryLog', { Text = 'Log animations, hits and my blocks', Default = true })
ParryGrp:AddToggle('BL_ParryProjectiles', { Text = 'Parry Projectiles', Default = true,
    -- Watches moving things in Workspace.Debris (where the server puts
    -- projectiles, e.g. SmallFireball<owner>, <owner>Hirudora, WaterDragonHead).
    -- When one is on course for you it raises Block so the hit lands about
    -- "lead" seconds after the call, inside the perfect window. The game's own
    -- skill code lets the perfect block work on projectiles that carry the
    -- CanBePerfectBlocked flag. Needs Auto Parry on. Untested in game.
    Tooltip = 'Parry thrown projectiles, not just melee' })
ParryBox.proj:AddSlider('BL_ProjLead', { Text = 'Projectile Lead', Default = 0.3, Min = 0.1, Max = 0.55, Rounding = 2 })
ParryBox.proj:AddSlider('BL_ProjLatency', { Text = 'Projectile: network allowance (s)', Default = 0.08, Min = 0, Max = 0.4, Rounding = 2,
    Tooltip = 'The Block call takes about this long to reach the server, so it is sent this much earlier. Uncalibrated.' })
ParryBox.proj:AddSlider('BL_ProjRadius', { Text = 'Projectile Radius', Default = 6, Min = 2, Max = 20, Rounding = 0 })
ParryBox.proj:AddSlider('BL_ProjMinSpeed', { Text = 'Projectile: ignore slower than (studs/s)', Default = 25, Min = 5, Max = 120, Rounding = 0 })
ParryBox.proj:AddInput('BL_ProjExclude', { Default = '', Text = 'Projectile names to ignore', Placeholder = 'Rock, Debris' })
ParryBox.learn:AddToggle('BL_ParryGoodOnly', { Text = 'Train only from good outcomes', Default = true,
    -- Timing samples and lead changes come only from blocks that worked (perfect
    -- or regular guard), mine and other players'. Hits taken with no block,
    -- broken guards and unblocked hits seen on others are never trained on.
    -- Trade-off: an animation whose block keeps failing stops improving.
    Tooltip = 'Only learn from blocks that worked' })
ParryBox.learn:AddToggle('BL_ParryWorld', { Text = 'Learn From Everyone', Default = true,
    -- Watches the animations of other players and NPCs around you and the hits
    -- that land on other players, and adds their timing to the same model as
    -- your own hits. Skips a hit when several fighters are close together.
    -- Untested in game.
    Tooltip = 'Learn timings from everyone, not just you' })
ParryBox.learn:AddSlider('BL_ParryWorldRange', { Text = 'Learning Range', Default = 0, Min = 0, Max = 3000, Rounding = 0,
    Tooltip = 'The server only streams characters near you (StreamingEnabled), so "everyone" means everyone your client currently has loaded, nearest first, up to 150.' })
ParryBox.learn:AddSlider('BL_ParryWorldReach', { Text = 'Attacker to victim reach (studs)', Default = 30, Min = 8, Max = 80, Rounding = 0,
    Tooltip = 'How far an attacker may be from the victim when a hit is credited to its animation. Smaller = fewer wrong guesses.' })
ParryBox.learn:AddToggle('BL_ParryKnowledge', { Text = 'Log Everyone', Default = true,
    -- Records block starts (PBCooldown), perfect/regular/broken guards and
    -- unblocked hits for every watched character, per animation. Saved to
    -- YazuDumper/BL_ParryKnowledge_latest.txt every 2 minutes. Perfect vs
    -- regular is inferred from timing.
    Tooltip = 'Record every block and hit for learning' })
ParryGrp:AddToggle('BL_FireDash', { Text = 'Dash Out Of Fire', Default = true,
    -- When ReplicatedStorage.Ailments[me].Fire exists, presses the game's own
    -- dash (Q, holding W if you are standing still); the game then sends
    -- RemoveFireAilment itself. Untested in game.
    Tooltip = 'Dash to put out a fire' })
ParryGrp:AddDropdown('BL_FireDashMode', { Text = 'Fire put-out method', Default = 'Real dash, then remove ailment',
    Values = { 'Real dash, then remove ailment', 'Remove-ailment remote only' } })

-- Recordings (bl_1796469555, bl_1796470318, PlaceVersion 1672): every Block call sets the character attribute PBCooldown for about
-- 0.6 s (0.53 to 0.62 s in 20 calls); a hit inside that window answers PerfectGuarded, a later one BlockedAttack. Block answers
-- {true}; once, shortly after Knocked, it answered {} and the call 0.5 s later was accepted.
local PARRY_MAX_HOLD = 3.5
local PARRY_REFUSED_BACKOFF = 0.5
-- Uncalibrated starting values. 0.3 s lead = the middle of the ~0.6 s PBCooldown window seen after Block (recordings).
local PARRY_PLAN = { minSamples = 2, rateAfter = 6, minRate = 0.3, minLead = 0.05, maxLead = 0.55, stepEarly = 0.07, stepLate = 0.12,
    tail = 0.2, maxHold = PARRY_MAX_HOLD }
local PARRY_ATTRIBUTE_WINDOW = 3.6     -- Manda's hits land up to ~2.9 s after the animation starts (recordings)
local PARRY_PENDING_WINDOW = 4
local PARRY_MODEL_FILE = 'Yazu/bloodlines_parry_model.json'
parry.stats = { perfect = 0, blocked = 0, broken = 0, refused = 0 }
parry.noBlockUntil = 0

do
    local function logParry(text)
        if not Toggles.BL_ParryLog.Value then return end
        local log = parry.log
        log[#log + 1] = string.format('%.3f %s', os.clock(), text)
        if #log > 5000 then table.remove(log, 1) end
    end

    local function endBlock()
        parry.blocking = false
        parry.holdUntil = 0
        if not DataFunction then return end
        local ok, result = pcall(function() return DataFunction:InvokeServer(BUILD.EndBlockAction) end)
        logParry('EndBlock -> ' .. tostring(ok) .. ' ' .. tostring(result))
    end

    -- Extends the hold if a block is already up, otherwise raises one.
    --
    -- The client's own key handler is the way in. ClientGui.LocalScript L12532
    -- gates block on Input.KeyCode == Enum.KeyCode.F (CONFIRMED 1695), and the
    -- handler that acts on it is the one the decompiler refused, which is why
    -- the remote call it makes is still unknown. Sending the key makes the
    -- game's own code do whatever that is, so the unknown name stops mattering.
    --
    -- Whether it worked is observable: the character's own Settings.Blocking
    -- flips. So each way of sending the key is a method in the ledger, tried
    -- best-first, and the game answers which one works.
    local BLOCK_KEY = Enum.KeyCode.F

    local function blockingNow()
        local value = settingValue('Blocking')
        return value == true
    end

    local function sendKey(down)
        local vim = Services.VirtualInputManager
        if not vim then pcall(function() vim = game:GetService('VirtualInputManager') end) end
        if not vim then return false, 'no VirtualInputManager' end
        local ok, err = pcall(function() vim:SendKeyEvent(down, BLOCK_KEY, false, game) end)
        return ok, ok and nil or tostring(err)
    end

    local BLOCK_METHODS = {
        {   -- the ordinary one: the game's own handler sees a real key event
            name = 'key F (VirtualInputManager)',
            available = function()
                local vim = Services.VirtualInputManager
                if not vim then pcall(function() vim = game:GetService('VirtualInputManager') end) end
                return vim and function() return vim end or nil
            end,
            run = function()
                local ok, why = sendKey(true)
                if not ok then error(tostring(why), 0) end
            end,
        },
        {   -- executors that expose their own key input
            name = 'key F (keypress)',
            available = function() return capability('keypress') end,
            run = function(_, keypress) keypress(BLOCK_KEY.Value) end,
        },
        {   -- the remote, if a recording ever names the real start call
            name = 'Block remote',
            available = function()
                if not (BUILD.BlockStartKnown and BUILD.BlockAction and DataFunction) then return nil end
                return function() return true end
            end,
            run = function()
                local ok, result = pcall(function()
                    return DataFunction:InvokeServer(BUILD.BlockAction, BUILD.BlockArg)
                end)
                if not ok then error(tostring(result), 0) end
                if result ~= true then error('the server answered ' .. tostring(result), 0) end
            end,
        },
    }
    local BLOCK_METHOD_NAMES = {}
    for i, m in ipairs(BLOCK_METHODS) do BLOCK_METHOD_NAMES[i] = m.name end

    local function releaseBlockKey()
        sendKey(false)
        local release = capability('keyrelease')
        if release then pcall(release, BLOCK_KEY.Value) end
    end

    local function requestBlock(duration)
        parry.holdUntil = math.max(parry.holdUntil, os.clock() + duration)
        if parry.blocking or not getCharacter() or os.clock() < parry.noBlockUntil then return end
        if UserInputService:GetFocusedTextBox() then return end
        parry.blocking = true
        task.spawn(function()
            local ok, method, why = runLadder('block', BLOCK_METHODS, function()
                -- the guard is up when the character's own Settings say so
                local waited = 0
                while waited < 0.25 do
                    if blockingNow() then return true, 'Settings.Blocking went true' end
                    task.wait(0.03)
                    waited = waited + 0.03
                end
                return false, 'Settings.Blocking stayed false'
            end, {})
            logParry(string.format('block -> %s via %s (%s)', ok and 'UP' or 'refused',
                tostring(method or 'nothing'), tostring(why)))
            if not ok then
                releaseBlockKey()
                parry.blocking = false
                parry.holdUntil = 0
                parry.stats.refused = parry.stats.refused + 1
                parry.noBlockUntil = os.clock() + PARRY_REFUSED_BACKOFF
                return
            end
            while os.clock() < parry.holdUntil do task.wait(0.03) end
            releaseBlockKey()
            endBlock()
        end)
    end

    local function minRank()
        local name = Options.BL_ParryMinPriority.Value
        local ok, value = pcall(function() return Enum.AnimationPriority[name].Value end)
        if ok and type(value) == 'number' then return value end
        return ({ Idle = 0, Movement = 1, Action = 2, Action2 = 3, Action3 = 4, Action4 = 5 })[name] or 2
    end

    local function parryConfig()
        return {
            minRank = minRank(), minLength = Options.BL_ParryMinLen.Value, maxLength = Options.BL_ParryMaxLen.Value,
            include = Pure.parseIdSet(Options.BL_ParryInclude.Value), exclude = Pure.parseIdSet(Options.BL_ParryExclude.Value),
            learned = parry.learned,
        }
    end

    local function trigger(model, why, length, id)
        local _, _, myRoot = getCharacter()
        local root = model:FindFirstChild('HumanoidRootPart')
        if not myRoot or not root then return end
        local distance = (root.Position - myRoot.Position).Magnitude
        if distance > Options.BL_ParryRange.Value then
            logParry(string.format('skip %s %s: %dm out of range', model.Name, why, math.floor(distance)))
            return
        end
        if Toggles.BL_ParryFacing.Value then
            local look = root.CFrame.LookVector
            if not Pure.isFacing(root.Position.X, root.Position.Z, look.X, look.Z, myRoot.Position.X, myRoot.Position.Z, 0.2) then
                logParry(string.format('skip %s %s: not facing me', model.Name, why))
                return
            end
        end
        if id then
            -- a parry that was triggered: did a hit follow within the window? Counted as a whiff when not.
            local token = { id = id, hit = false }
            parry.pending[#parry.pending + 1] = token
            task.delay(PARRY_PENDING_WINDOW, function()
                for i, t in ipairs(parry.pending) do
                    if t == token then table.remove(parry.pending, i) break end
                end
                local profile = parry.model[id]
                if not token.hit and profile then Pure.parryMiss(profile) parry.markDirty() end
            end)
        end
        local delay = Options.BL_ParryDelay.Value
        local hold = Options.BL_ParryHold.Value
        local planned = false
        local mode = Options.BL_ParryMode.Value
        local profile = (mode ~= PARRY_MODE_REGULAR) and id and parry.model[id] or nil
        if mode == PARRY_MODE_PERFECT and not (profile and #profile.s >= PARRY_PLAN.minSamples) then
            logParry(string.format('skip %s %s: perfect only, timing of this animation not learned yet (it learns from hits)', model.Name, why))
            return
        end
        if profile then
            local startDelay, planHold, state = Pure.parryPlan(profile, PARRY_PLAN)
            if startDelay then
                delay, hold, planned = startDelay, planHold, true
                if mode == PARRY_MODE_PERFECT then hold = math.min(hold, math.max(profile.lead, 0.05) + PARRY_PLAN.tail + 0.15) end
                parry.plan = { id = id, at = os.clock() }
            elseif planHold == 'rare' or state == 'rare' then
                logParry(string.format('skip %s %s: this animation rarely connects (%d hits, %d whiffs)', model.Name, why, profile.h, profile.m))
                return
            elseif planHold == 'breaker' or state == 'breaker' then
                logParry(string.format('skip %s %s: it breaks my guard (%d times), blocking does not help', model.Name, why, profile.g))
                return
            end
        end
        if not planned then
            -- Nothing learned for this animation yet, but the game itself says
            -- when the hit lands: GameManager carries an ActionTime beside every
            -- combo step and heavy. Press half a perfect window before it, minus
            -- your latency, so the first sighting of a move is already timed.
            local actionTime = actionTimeFor(id, why)
            if actionTime then
                local window = timingValue('PerfectBlockWindow', 0.25)
                local seed = Pure.seedDelay(actionTime, window, latencySeconds())
                if seed then
                    delay, planned = seed, true
                    logParry(string.format('seed %s: ActionTime %.3f, window %.3f, latency %.3f -> delay %.3f',
                        tostring(why), actionTime, window, latencySeconds(), seed))
                end
            end
        end
        if not planned and Toggles.BL_ParryHoldAnim.Value and length then hold = math.max(hold, math.min(length + 0.15 - delay, PARRY_MAX_HOLD)) end
        logParry(string.format('PARRY %s %s (%dm) %s delay=%.2f hold=%.2f', model.Name, why, math.floor(distance),
            planned and 'PLANNED' or 'default', delay, hold))
        local function raise()
            if Toggles.BL_ParryFace.Value and model.Parent and root.Parent then
                local _, _, me = getCharacter()
                if me and not rt.safety.active then
                    local e = root.Position
                    local here = me.Position
                    if (e.X - here.X) ^ 2 + (e.Z - here.Z) ^ 2 > 1 then
                        me.CFrame = CFrame.new(here, Vector3.new(e.X, here.Y, e.Z))
                    end
                end
            end
            requestBlock(hold)
        end
        if delay <= 0 then
            raise()
        else
            task.delay(delay, function()
                if Toggles.BL_AutoParry.Value then raise() end
            end)
        end
    end

    local function onEnemyAnimation(model, track)
        local anim = track.Animation
        local info = {
            id = anim and anim.AnimationId, looped = track.Looped, length = track.Length,
            priority = track.Priority and track.Priority.Value,
        }
        local isAttack, why = Pure.isAttackAnimation(info, parryConfig())
        local _, _, myRoot = getCharacter()
        local root = model:FindFirstChild('HumanoidRootPart')
        local distance = (myRoot and root) and (root.Position - myRoot.Position).Magnitude or math.huge
        local now = os.clock()
        local recent = parry.recent
        recent[#recent + 1] = { t = now, id = Pure.animId(info.id), name = model.Name, length = info.length, looped = info.looped,
            rank = Pure.priorityRank(info.priority), dist = distance, attack = isAttack }
        while #recent > 0 and now - recent[1].t > PARRY_ATTRIBUTE_WINDOW do table.remove(recent, 1) end
        logParry(string.format('enemy %s: anim id=%s prio=%s looped=%s len=%.2f dist=%d -> %s (%s)', model.Name,
            tostring(Pure.animId(info.id)), tostring(info.priority), tostring(info.looped), tonumber(info.length) or -1,
            distance == math.huge and -1 or math.floor(distance), isAttack and 'ATTACK' or 'ignore', why))
        if isAttack and Toggles.BL_AutoParry.Value and Toggles.BL_ParryOnAnim.Value then
            trigger(model, 'anim ' .. tostring(Pure.animId(info.id)), info.length, Pure.animId(info.id))
        end
    end

    local function onSettingsTrigger(model, what, enabled)
        if not enabled or not Toggles.BL_AutoParry.Value then
            logParry(string.format('enemy %s: %s [trigger off]', model.Name, what))
            return
        end
        trigger(model, what, nil)
    end

    local function unwatch(model)
        local entry = parry.watched[model]
        if not entry then return end
        for _, conn in ipairs(entry) do conn:Disconnect() end
        parry.watched[model] = nil
    end

    local function watch(model, withSettings)
        if parry.watched[model] then return end
        local entry = {}
        parry.watched[model] = entry
        entry[#entry + 1] = model.AncestryChanged:Connect(function(_, parent)
            if not parent then unwatch(model) end
        end)
        task.spawn(function()
            local hum = model:WaitForChild('Humanoid', 10)
            if not hum or parry.watched[model] ~= entry then return end
            local animator = hum:FindFirstChildOfClass('Animator') or hum:WaitForChild('Animator', 3)
            if parry.watched[model] ~= entry then return end
            local source = animator or hum
            entry[#entry + 1] = source.AnimationPlayed:Connect(function(track) onEnemyAnimation(model, track) end)
            if not withSettings then return end
            local settings = model:WaitForChild(BUILD.SettingsFolder, 10)
            if not settings or parry.watched[model] ~= entry then return end
            local melee = settings:FindFirstChild(BUILD.SettingsMeleeCooldown)
            local skill = settings:FindFirstChild(BUILD.SettingsCurrentSkill)
            if melee and melee:IsA('BoolValue') then
                entry[#entry + 1] = melee:GetPropertyChangedSignal('Value'):Connect(function()
                    if melee.Value == true then onSettingsTrigger(model, 'MeleeCooldown=true', Toggles.BL_ParryOnMelee.Value) end
                end)
            end
            if skill and skill:IsA('StringValue') then
                entry[#entry + 1] = skill:GetPropertyChangedSignal('Value'):Connect(function()
                    if skill.Value ~= '' then onSettingsTrigger(model, 'CurrentSkill=' .. skill.Value, Toggles.BL_ParryOnSkill.Value) end
                end)
            end
        end)
    end

    local function isPlayerCharacter(model)
        local player = Players:FindFirstChild(model.Name)
        return player ~= nil and player ~= LocalPlayer and player.Character == model
    end

    -- `fresh` models may still be replicating their children, so wait briefly for the NPC value; the initial
    -- scan only looks at what is already there.
    local function watchIfEnemy(model, fresh)
        if not model:IsA('Model') then return end
        if Toggles.BL_ParryPlayers.Value and isPlayerCharacter(model) then
            watch(model, false)
            return
        end
        local function check(value)
            if value and value:IsA('StringValue') and value.Value == BUILD.NPCCombat then watch(model, true) end
        end
        if not fresh then
            check(model:FindFirstChild(BUILD.NPCValueName))
            return
        end
        task.spawn(function() check(model:WaitForChild(BUILD.NPCValueName, 5)) end)
    end

    local function active()
        return Toggles.BL_AutoParry.Value or Toggles.BL_ParryLog.Value
    end

    local function spy(action, ...)
        if action ~= BUILD.BlockAction and action ~= BUILD.EndBlockAction then return end
        local args = {}
        for i = 1, select('#', ...) do args[i] = tostring((select(i, ...))) end
        logParry('GAME ' .. action .. ' ' .. table.concat(args, ' '))
    end

    local function refreshWatch()
        if active() then
            for _, child in ipairs(workspace:GetChildren()) do watchIfEnemy(child, false) end
        else
            for model in pairs(parry.watched) do unwatch(model) end
        end
        if not Toggles.BL_ParryPlayers.Value then
            for model, entry in pairs(parry.watched) do
                if isPlayerCharacter(model) then unwatch(model) end
            end
        end
        if Toggles.BL_ParryLog.Value and installHook() then hook.spy = spy else hook.spy = nil end
    end

    connect(workspace.ChildAdded, function(child)
        if active() then watchIfEnemy(child, true) end
    end)
    Toggles.BL_AutoParry:OnChanged(function()
        if Toggles.BL_AutoParry.Value and not DataFunction then
            Library:Notify('Auto Parry unavailable: DataFunction missing')
            Toggles.BL_AutoParry:SetValue(false)
            return
        end
        refreshWatch()
    end)
    Toggles.BL_ParryLog:OnChanged(refreshWatch)
    Toggles.BL_ParryPlayers:OnChanged(refreshWatch)

    -- ---------------- projectiles ----------------
    -- Server projectiles are models in workspace.Debris (client script L15849 / GameManager: u1532.Parent = workspace.Debris, moved by a
    -- BodyVelocity, hit through Touched, perfect-blocked when Settings.canPerfectBlock is true). Seen in recordings: SmallFireball<owner>,
    -- WaterDragonHead. Each frame the velocity of every tracked projectile is measured from its position, and Pure.projectileHit says when
    -- it reaches me. Block goes up `lead + latency` before that. UNVERIFIED in game: that these models carry their velocity the way the
    -- server code suggests, and the perfect window for each jutsu.
    local proj = { tracked = {}, count = 0, stats = {}, leads = {}, lastTrigger = nil, nextAt = 0, seen = 0, blocks = 0 }
    parry.proj = proj

    local function projRoot(inst)
        if inst:IsA('BasePart') then return inst end
        if inst:IsA('Model') then return inst.PrimaryPart or inst:FindFirstChildWhichIsA('BasePart', true) end
        return nil
    end
    local function ownerNames()
        local names = {}
        for _, pl in ipairs(Players:GetPlayers()) do names[#names + 1] = pl.Name end
        return names
    end
    local function projStat(kind)
        local st = proj.stats[kind]
        if not st then st = { seen = 0, blocks = 0, perfect = 0, blocked = 0 } proj.stats[kind] = st end
        return st
    end
    local function projUntrack(inst)
        if proj.tracked[inst] then proj.tracked[inst] = nil proj.count = proj.count - 1 end
    end
    local function projTrack(inst)
        if proj.tracked[inst] or proj.count >= 80 then return end
        if not (inst:IsA('Model') or inst:IsA('BasePart')) then return end
        if string.find(inst.Name, LocalPlayer.Name, 1, true) then return end    -- mine
        if Pure.nameInList(inst.Name, Options.BL_ProjExclude.Value) then return end
        proj.tracked[inst] = { born = os.clock() }
        proj.count = proj.count + 1
        proj.seen = proj.seen + 1
        inst.AncestryChanged:Connect(function(_, parent) if not parent then projUntrack(inst) end end)
    end

    local function projFrame()
        if not (Toggles.BL_AutoParry.Value and Toggles.BL_ParryProjectiles.Value) then return end
        local _, _, me = getCharacter()
        if not me then return end
        local now = os.clock()
        local radius, minSpeed = Options.BL_ProjRadius.Value, Options.BL_ProjMinSpeed.Value
        for inst, tr in pairs(proj.tracked) do
            local root = inst.Parent and projRoot(inst)
            if not root then
                projUntrack(inst)
            else
                local pos = root.Position
                if tr.lastAt and now - tr.lastAt >= 0.03 then
                    local dt = now - tr.lastAt
                    tr.vx, tr.vy, tr.vz = (pos.X - tr.lastPos.X) / dt, (pos.Y - tr.lastPos.Y) / dt, (pos.Z - tr.lastPos.Z) / dt
                    tr.lastPos, tr.lastAt = pos, now
                elseif not tr.lastAt then
                    tr.lastPos, tr.lastAt = pos, now
                end
                if tr.vx then
                    local speed = math.sqrt(tr.vx ^ 2 + tr.vy ^ 2 + tr.vz ^ 2)
                    if speed >= minSpeed then
                        local mp = me.Position
                        local t, miss = Pure.projectileHit(pos.X, pos.Y, pos.Z, tr.vx, tr.vy, tr.vz, mp.X, mp.Y, mp.Z, radius, 3)
                        if t then
                            local kind = Pure.projectileKind(inst.Name, ownerNames())
                            local lead = proj.leads[kind] or Options.BL_ProjLead.Value
                            if not tr.logged then
                                tr.logged = true
                                projStat(kind).seen = projStat(kind).seen + 1
                                logParry(string.format('projectile %s: speed %.0f, reaches me in %.2fs (miss %.1f)', inst.Name, speed, t, tonumber(miss) or -1))
                            end
                            if not tr.handled and t <= lead + Options.BL_ProjLatency.Value and now >= proj.nextAt then
                                tr.handled = true
                                proj.nextAt = now + 0.25
                                proj.blocks = proj.blocks + 1
                                projStat(kind).blocks = projStat(kind).blocks + 1
                                proj.lastTrigger = { kind = kind, at = now }
                                if Toggles.BL_ParryFace.Value and not rt.safety.active and (pos.X - mp.X) ^ 2 + (pos.Z - mp.Z) ^ 2 > 1 then
                                    me.CFrame = CFrame.new(mp, Vector3.new(pos.X, mp.Y, pos.Z))
                                end
                                requestBlock(lead + 0.45)
                                logParry(string.format('PARRY projectile %s: block now, impact in %.2fs (lead %.2f)', inst.Name, t, lead))
                            end
                        end
                    end
                end
            end
        end
    end

    -- the server's verdict on the block I just raised for a projectile
    local function projVerdict(kind)
        local last = proj.lastTrigger
        if not last or os.clock() - last.at > 1.2 then return false end
        local st = projStat(last.kind)
        if kind == 'perfect' then
            st.perfect = st.perfect + 1
            logParry('projectile ' .. last.kind .. ': perfect guard (lead ' .. string.format('%.2f', proj.leads[last.kind] or Options.BL_ProjLead.Value) .. ' kept)')
        elseif kind == 'blocked' then
            st.blocked = st.blocked + 1
            -- the guard was up but the perfect window had ended: the Block call was too early, so ask for it later next time
            local lead = proj.leads[last.kind] or Options.BL_ProjLead.Value
            proj.leads[last.kind] = math.max(0.08, lead - 0.06)
            logParry(string.format('projectile %s: regular block, lead %.2f -> %.2f', last.kind, lead, proj.leads[last.kind]))
        end
        proj.lastTrigger = nil
        return true
    end

    -- the folder may appear after the script starts: looked for again every 2 s until it is found
    local function hookDebris()
        if proj.hooked then return end
        local debris = workspace:FindFirstChild('Debris')
        if not debris then return end
        proj.hooked = debris
        for _, child in ipairs(debris:GetChildren()) do projTrack(child) end
        connect(debris.ChildAdded, projTrack)
    end
    hookDebris()
    connect(RunService.Heartbeat, function()
        if not proj.hooked and os.clock() >= (proj.lookAt or 0) then
            proj.lookAt = os.clock() + 2
            pcall(hookDebris)
        end
        pcall(projFrame)
    end)
    onCleanup(function() proj.tracked, proj.count = {}, 0 end)
    ParryBox.tools:AddButton({ Text = 'Show Projectile Stats', Func = function()
        local rows = {}
        for kind, st in pairs(proj.stats) do
            rows[#rows + 1] = string.format('%s: seen %d, blocked %d (perfect %d, regular %d, lead %.2f)', kind, st.seen, st.blocks, st.perfect, st.blocked,
                proj.leads[kind] or Options.BL_ProjLead.Value)
        end
        table.sort(rows)
        Library:Notify(#rows > 0 and table.concat(rows, ' | ') or string.format('No projectile on course yet (%d tracked, %d seen)', proj.count, proj.seen), 12)
    end })

    -- ---------------- hits I take: attribute them to an enemy animation, learn its timing, adjust the lead ----------------
    local function attributeHit(kind, amount)
        local now = os.clock()
        if kind == 'damage' and amount then
            -- damage-over-time ticks (poison, fire, lava) are not attacks and would poison the timing samples
            local history = parry.damageHistory
            local tick = Pure.isDamageTick(history, now, amount, 0.8)
            history[#history + 1] = { t = now, amount = amount }
            while #history > 12 do table.remove(history, 1) end
            if tick then
                logParry(string.format('damage -%.1f: repeating tick, not attributed', amount))
                return
            end
        end
        local cfg = parryConfig()
        local cands = {}
        for i = #parry.recent, 1, -1 do
            local r = parry.recent[i]
            local age = now - r.t
            if age > PARRY_ATTRIBUTE_WINDOW then break end
            local plausible = not r.looped and r.id and r.rank >= 0 and r.length >= cfg.minLength and r.length <= cfg.maxLength
                and r.dist <= Options.BL_ParryRange.Value * 1.5
            if plausible then cands[#cands + 1] = { id = r.id, age = age, attack = r.attack, entry = r } end
        end
        local pick = Pure.pickAttacker(cands, parry.model, 0.35, PARRY_ATTRIBUTE_WINDOW)
        if not pick then
            logParry(string.format('HIT (%s)%s with no matching enemy animation', kind, amount and string.format(' -%.1f hp', amount) or ''))
            return
        end
        local r = pick.entry
        local last = parry.lastHit
        if last and last.id == r.id and now - last.at < 0.3 then
            -- the same hit reported twice (guard event, then chip damage): count it once
            if kind ~= 'damage' then last.at = now end
            return
        end
        parry.lastHit = { id = r.id, at = now }
        local profile = parry.model[r.id]
        if not profile then
            profile = Pure.parryProfile(0.3)
            parry.model[r.id] = profile
        end
        for _, token in ipairs(parry.pending) do
            if token.id == r.id then token.hit = true end
        end
        local outcome
        if kind == 'perfect' then outcome = 'perfect'
        elseif kind == 'blocked' then outcome = 'blocked'
        elseif kind == 'broken' then outcome = 'broken'
        elseif not parry.blocking and parry.plan and parry.plan.id == r.id and now - parry.plan.at < PARRY_PENDING_WINDOW then
            outcome = 'late'
        end
        local goodOnly = Toggles.BL_ParryGoodOnly.Value
        if goodOnly and not Pure.isGoodOutcome(kind) then
            parry.stats.skippedBad = (parry.stats.skippedBad or 0) + 1
            logParry(string.format('HIT (%s) %.2fs after %s anim id=%s: bad outcome (%s), not trained on', kind, pick.age, r.name, r.id, outcome or 'no guard'))
        else
            Pure.parryRecord(profile, pick.age)
            if outcome then Pure.parryAdjust(profile, outcome, PARRY_PLAN) end
        end
        logParry(string.format('HIT (%s)%s %.2fs after %s anim id=%s len=%.2f -> %s, lead now %.2f, %d samples', kind,
            amount and string.format(' -%.1f hp', amount) or '', pick.age, r.name, r.id, r.length, outcome or 'sample only', profile.lead, #profile.s))
        if kind ~= 'damage' and not parry.learned[r.id] then
            parry.learned[r.id] = true
            Library:Notify('Auto Parry learned attack animation ' .. r.id)
            logParry('LEARNED ' .. r.id .. ' (confirmed by the server\'s guard answer)')
        elseif kind == 'damage' and Toggles.BL_ParryLearn.Value and not r.attack and Pure.learnAttack(parry.counts, r.id, 2) then
            parry.learned[r.id] = true
            Library:Notify('Auto Parry learned attack animation ' .. r.id)
            logParry('LEARNED ' .. r.id)
        end
        parry.markDirty()
    end

    -- ---------------- the server's own verdicts on my block ----------------
    -- PerfectGuarded / BlockedAttack / ArmorBroken arrive on DataEvent with no arguments (recordings). ArmorBroken means the guard
    -- is gone: the hold is cut so EndBlock goes out at once.
    if DataEvent then
        connect(DataEvent.OnClientEvent, function(kind)
            if kind == 'PerfectGuarded' then
                parry.stats.perfect = parry.stats.perfect + 1
                logParry('GUARD perfect')
                if not projVerdict('perfect') then attributeHit('perfect') end
            elseif kind == 'BlockedAttack' then
                parry.stats.blocked = parry.stats.blocked + 1
                logParry('GUARD blocked')
                if not projVerdict('blocked') then attributeHit('blocked') end
            elseif kind == 'ArmorBroken' then
                parry.stats.broken = parry.stats.broken + 1
                parry.holdUntil = 0
                logParry('GUARD broken: releasing the block')
                attributeHit('broken')
            end
        end)
    end
    ParryBox.tools:AddButton({ Text = 'Show the game\'s own hit timings', Func = function()
        local table_ = actionTimes()
        local lines, shown = {}, 0
        for name, entry in pairs(table_.byName) do
            if shown < 12 then
                lines[#lines + 1] = string.format('%s %dms', name, math.floor(entry.actionTime * 1000 + 0.5))
                shown = shown + 1
            end
        end
        table.sort(lines)
        local window = timingValue('PerfectBlockWindow', 0.25)
        Library:Notify(string.format('%d moves carry an ActionTime. Window %dms, your latency %dms.\n%s',
            table_.count, math.floor(window * 1000 + 0.5), math.floor(latencySeconds() * 1000 + 0.5),
            table.concat(lines, ', ')), 14)
        logParry(string.format('ActionTime table: %d moves, window %.3f, latency %.3f',
            table_.count, window, latencySeconds()))
    end })
    ParryBox.tools:AddButton({ Text = 'Show Parry Stats', Func = function()
        local s = parry.stats
        Library:Notify(string.format('Perfect blocks %d, regular blocks %d, guard breaks %d, Block refused %d', s.perfect, s.blocked, s.broken, s.refused), 8)
    end })

    local function onDamaged(amount)
        attributeHit('damage', amount)
    end

    -- ---------------- the trained model: saved between sessions ----------------
    local function saveModel()
        if type(writefile) ~= 'function' then return false end
        local data, count = {}, 0
        for id, profile in pairs(parry.model) do
            if count < 400 then data[id] = profile count = count + 1 end
        end
        local ok, json = pcall(function() return HttpService:JSONEncode(data) end)
        if not ok then return false end
        pcall(function() if type(isfolder) == 'function' and not isfolder('Yazu') then makefolder('Yazu') end end)
        return (pcall(writefile, PARRY_MODEL_FILE, json))
    end
    local saveQueued = false
    function parry.markDirty()
        if saveQueued then return end
        saveQueued = true
        task.delay(20, function()
            saveQueued = false
            saveModel()
        end)
    end
    local function loadModel()
        if type(readfile) ~= 'function' or type(isfile) ~= 'function' then return 0 end
        local okFile, exists = pcall(isfile, PARRY_MODEL_FILE)
        if not (okFile and exists) then return 0 end
        local okRead, body = pcall(readfile, PARRY_MODEL_FILE)
        if not okRead then return 0 end
        local okJson, data = pcall(function() return HttpService:JSONDecode(body) end)
        if not okJson or type(data) ~= 'table' then return 0 end
        local n = 0
        for id, raw in pairs(data) do
            local profile = Pure.parrySanitize(raw, PARRY_PLAN.minLead, PARRY_PLAN.maxLead)
            if profile and type(id) == 'string' and string.match(id, '^%d+$') then
                parry.model[id] = profile
                if #profile.s >= 2 then parry.learned[id] = true end
                n = n + 1
            end
        end
        return n
    end
    local loaded = loadModel()
    if loaded > 0 then Library:Notify('Auto Parry: loaded ' .. loaded .. ' trained animations') end

    -- Drops timing samples far from each animation's main cluster, resets the
    -- leads that bad outcomes moved, and removes animations left with under 2
    -- samples. Run it once on a model trained before good-outcomes-only.
    ParryBox.tools:AddButton({ Text = 'Clean Parry Model', Tooltip = 'Throw away the samples that do not agree', Func = function()
        local before, removed, dropped, n = 0, 0, 0, 0
        for id, profile in pairs(parry.model) do
            before = before + 1
            local clean, d = Pure.parryClean(profile)
            dropped = dropped + (d or 0)
            if clean then parry.model[id] = clean n = n + 1 else parry.model[id] = nil parry.learned[id] = nil removed = removed + 1 end
        end
        saveModel()
        Library:Notify(string.format('Parry model cleaned: %d animations kept, %d removed, %d outlier samples dropped', n, removed, dropped), 10)
    end })
    ParryBox.tools:AddButton({ Text = 'Show Parry Model', Func = function()
        local rows = {}
        for id, profile in pairs(parry.model) do rows[#rows + 1] = { id = id, profile = profile } end
        table.sort(rows, function(a, b) return a.profile.h > b.profile.h end)
        if #rows == 0 then Library:Notify('Parry model is empty: it fills from hits and guards') return end
        for i = 1, math.min(#rows, 8) do
            local p = rows[i].profile
            local med = Pure.median(p.s)
            Library:Notify(string.format('%s: impact %.2fs after start (%d samples), lead %.2f, hits %d whiffs %d | perfect %d early %d late %d',
                rows[i].id, med or -1, #p.s, p.lead, p.h, p.m, p.p, p.b, p.l), 10)
        end
    end })
    ParryBox.tools:AddButton({ Text = 'Save Parry Model', Func = function()
        Library:Notify(saveModel() and ('Saved ' .. PARRY_MODEL_FILE) or 'Could not save the parry model', 6)
    end })
    ParryBox.tools:AddButton({ Text = 'Clear Parry Model', Func = function()
        parry.model, parry.pending = {}, {}
        saveModel()
        Library:Notify('Parry model cleared')
    end })
    onCleanup(function() saveModel() end)

    local healthConn
    local function watchMyHealth(char)
        if healthConn then healthConn:Disconnect() healthConn = nil end
        task.spawn(function()
            local hum = char:WaitForChild('Humanoid', 10)
            if not hum or LocalPlayer.Character ~= char then return end
            local last = hum.Health
            healthConn = hum.HealthChanged:Connect(function(health)
                if health < last - 0.01 and active() then onDamaged(last - health) end
                last = health
            end)
        end)
    end
    connect(LocalPlayer.CharacterAdded, watchMyHealth)
    if LocalPlayer.Character then watchMyHealth(LocalPlayer.Character) end

    -- ---------------- learning from everyone nearby ----------------
    -- Every other character within range is watched: its animations are remembered, and when a PLAYER (not me) loses health the hit is
    -- attributed to the animation that fits (Pure.worldPick). The timing goes into the same model as my own hits. Limits: only
    -- unblocked hits drop health, so blocks of others are not seen; the guess is skipped when several fighters are close together;
    -- NPC victims and victims within 15 studs of me are skipped because those hits are mostly mine. UNVERIFIED in game.
    local WORLD_CAP, WORLD_WINDOW, WORLD_LEARN_AT = 150, PARRY_ATTRIBUTE_WINDOW, 3
    local PERFECT_WINDOW = 0.62   -- longest PBCooldown seen in 20 recorded Block calls (0.53 to 0.62 s)
    local IMPACT_DEDUPE = 0.35
    local world = { watched = {}, recent = {}, hist = {}, counts = {}, hits = 0, victims = {}, ids = {}, attributed = 0, skipped = 0, n = 0,
        k = Pure.knowledgeNew(), klog = {}, blockAt = setmetatable({}, { __mode = 'k' }), lastImpact = setmetatable({}, { __mode = 'k' }),
        dirty = false, events = 0 }
    parry.world = world

    local function worldEnabled() return Toggles.BL_ParryWorld ~= nil and Toggles.BL_ParryWorld.Value == true end
    local function knowledgeEnabled() return Toggles.BL_ParryKnowledge ~= nil and Toggles.BL_ParryKnowledge.Value == true end

    local function klog(text)
        if not knowledgeEnabled() then return end
        local list = world.klog
        list[#list + 1] = string.format('%.3f %s', os.clock(), text)
        if #list > 3000 then table.remove(list, 1) end
        world.dirty = true
    end

    local function trackBlockAttribute(model)
        return model:GetAttributeChangedSignal('PBCooldown'):Connect(function()
            local now = os.clock()
            if model:GetAttribute('PBCooldown') then
                world.blockAt[model] = now
                world.k.blockStarts = world.k.blockStarts + 1
                klog(string.format('block start: %s', model.Name))
            else
                local started = world.blockAt[model]
                if started then
                    Pure.knowledgeWindow(world.k, now - started)
                    klog(string.format('PBCooldown ended: %s after %.3fs', model.Name, now - started))
                end
            end
        end)
    end

    local function worldUnwatch(model)
        local entry = world.watched[model]
        if not entry then return end
        for _, conn in ipairs(entry) do conn:Disconnect() end
        world.watched[model] = nil
        world.n = world.n - 1
        world.hist[model] = nil
        world.blockAt[model] = nil
    end

    local function worldOnAnim(model, track)
        if not worldEnabled() then return end
        local anim = track.Animation
        local info = { id = anim and anim.AnimationId, looped = track.Looped, length = track.Length, priority = track.Priority and track.Priority.Value }
        local id = Pure.animId(info.id)
        if not id then return end
        local isAttack = Pure.isAttackAnimation(info, parryConfig())
        local now = os.clock()
        local recent = world.recent
        recent[#recent + 1] = { t = now, id = id, who = model.Name, model = model, length = info.length, looped = info.looped,
            rank = Pure.priorityRank(info.priority), attack = isAttack }
        while #recent > 0 and (now - recent[1].t > WORLD_WINDOW or #recent > 300) do table.remove(recent, 1) end
        if isAttack then
            klog(string.format('anim: %s plays id=%s len=%.2f prio=%s', model.Name, id, info.length or -1, tostring(info.priority)))
        elseif track.Name and string.find(string.lower(track.Name), 'block', 1, true) then
            klog(string.format('block anim: %s plays %s (id=%s)', model.Name, track.Name, id))
        end
    end

    -- Which watched attack animation fits an impact on `model` now? Returns pick or nil, reason.
    local function worldAttacker(model, vroot, now)
        local cfg = parryConfig()
        local cands = {}
        for i = #world.recent, 1, -1 do
            local r = world.recent[i]
            local age = now - r.t
            if age > WORLD_WINDOW then break end
            local aroot = r.model and r.model.Parent and r.model:FindFirstChild('HumanoidRootPart')
            if aroot and not r.looped and r.rank >= 0 and r.length >= cfg.minLength and r.length <= cfg.maxLength then
                cands[#cands + 1] = { id = r.id, age = age, who = r.who, attack = r.attack, dist = (aroot.Position - vroot.Position).Magnitude, entry = r }
            end
        end
        return Pure.worldPick(cands, model.Name, parry.model, 0.35, WORLD_WINDOW, Options.BL_ParryWorldReach.Value)
    end

    local function worldTeach(model, pick)
        local profile = parry.model[pick.id]
        if not profile then
            profile = Pure.parryProfile(0.3)
            parry.model[pick.id] = profile
        end
        Pure.parryRecord(profile, pick.age)
        world.hits = world.hits + 1
        world.victims[model.Name] = true
        world.counts[pick.id] = (world.counts[pick.id] or 0) + 1
        world.ids[pick.id] = true
        logParry(string.format('world: %s hit %.2fs after %s anim id=%s (%d samples)', model.Name, pick.age, pick.who, pick.id, #profile.s))
        if world.counts[pick.id] >= WORLD_LEARN_AT and not parry.learned[pick.id] then
            parry.learned[pick.id] = true
            logParry('LEARNED ' .. pick.id .. ' (seen on other players)')
        end
        parry.markDirty()
    end

    -- kind: 'auto' (blocked or not decided from the victim's PBCooldown), 'block' (a block effect was broadcast), 'break'.
    -- Whichever of the HP drop and the broadcast event arrives first records the impact; the other is dropped (IMPACT_DEDUPE).
    local function worldImpact(model, kind, source)
        if not worldEnabled() or not model or not model.Parent then return end
        local now = os.clock()
        local last = world.lastImpact[model]
        if last and now - last < IMPACT_DEDUPE then return end
        world.lastImpact[model] = now
        local started = world.blockAt[model]
        local blockAge = started and (now - started) or nil
        if kind == 'auto' then
            kind = (blockAge and blockAge < 1.5) and Pure.worldClassifyBlock(blockAge, PERFECT_WINDOW) or 'unblocked'
        elseif kind == 'block' then
            kind = Pure.worldClassifyBlock(blockAge, PERFECT_WINDOW)
            if kind ~= 'unknown' and blockAge >= 1.5 then kind = 'unknown' end
        end
        local vroot = model:FindFirstChild('HumanoidRootPart')
        local pick, why
        if vroot then pick, why = worldAttacker(model, vroot, now) end
        Pure.knowledgeTally(world.k, pick and pick.id, kind, pick and pick.age)
        klog(string.format('impact: %s on %s [%s] block_age=%s attacker=%s id=%s age=%s%s', kind, model.Name, source,
            blockAge and string.format('%.3f', blockAge) or 'none', pick and pick.who or 'none', pick and pick.id or '-',
            pick and string.format('%.3f', pick.age) or '-', pick and '' or (' (' .. tostring(why) .. ')')))
        if not pick then world.skipped = world.skipped + 1 return end
        local _, _, myRoot = getCharacter()
        if Toggles.BL_ParryGoodOnly.Value and not Pure.isGoodOutcome(kind) then return end   -- only blocks that worked teach the model
        if isPlayerCharacter(model) and not (myRoot and vroot and (vroot.Position - myRoot.Position).Magnitude < 15) then
            worldTeach(model, pick)
        end
    end

    local function worldOnHurt(model, amount)
        if not worldEnabled() then return end
        local now = os.clock()
        local history = world.hist[model] or {}
        world.hist[model] = history
        local tick = Pure.isDamageTick(history, now, amount, 0.8)
        history[#history + 1] = { t = now, amount = amount }
        while #history > 8 do table.remove(history, 1) end
        if tick then return end
        -- the broadcast event, when there is one, is the better source: give it a moment to arrive first
        task.spawn(function()
            task.wait(0.12)
            worldImpact(model, 'auto', 'hp')
        end)
    end

    local function nearestWatched(position, maxDist)
        local best, bestD = nil, maxDist
        local function consider(model)
            local root = model and model.Parent and model:FindFirstChild('HumanoidRootPart')
            if root then
                local d = (root.Position - position).Magnitude
                if d <= bestD then best, bestD = model, d end
            end
        end
        for model in pairs(world.watched) do consider(model) end
        consider(LocalPlayer.Character)
        return best
    end

    local function worldWatch(model)
        if world.watched[model] or world.n >= WORLD_CAP then return end
        local entry = {}
        world.watched[model] = entry
        world.n = world.n + 1
        entry[#entry + 1] = model.AncestryChanged:Connect(function(_, parent)
            if not parent then worldUnwatch(model) end
        end)
        entry[#entry + 1] = trackBlockAttribute(model)
        task.spawn(function()
            local hum = model:WaitForChild('Humanoid', 10)
            if not hum or world.watched[model] ~= entry then return end
            local animator = hum:FindFirstChildOfClass('Animator') or hum:WaitForChild('Animator', 3)
            if world.watched[model] ~= entry then return end
            entry[#entry + 1] = (animator or hum).AnimationPlayed:Connect(function(track) worldOnAnim(model, track) end)
            local last = hum.Health
            entry[#entry + 1] = hum.HealthChanged:Connect(function(health)
                if health < last - 0.5 then worldOnHurt(model, last - health) end
                last = health
            end)
        end)
    end

    -- Broadcast events seen in the recordings (sent to every client): playHitEffect(Part), createBlockWithHitEffect(Vector3),
    -- stopAnimation('BlockBreak', Humanoid). What each one means exactly is inferred, so every one is logged with its raw argument types.
    if DataEvent then
        connect(DataEvent.OnClientEvent, function(kind, a, b)
            if not worldEnabled() then return end
            if kind == 'playHitEffect' then
                world.events = world.events + 1
                local model = typeof(a) == 'Instance' and a:FindFirstAncestorOfClass('Model') or nil
                if model and model:FindFirstChild('Humanoid') then worldImpact(model, 'auto', 'playHitEffect') end
            elseif kind == 'createBlockWithHitEffect' then
                world.events = world.events + 1
                local model = typeof(a) == 'Vector3' and nearestWatched(a, 14) or nil
                if model then
                    worldImpact(model, 'block', 'createBlockWithHitEffect')
                else
                    klog('createBlockWithHitEffect: no watched character within 14 studs of the effect')
                end
            elseif kind == 'stopAnimation' and a == 'BlockBreak' then
                world.events = world.events + 1
                local model = typeof(b) == 'Instance' and b.Parent or nil
                if model and model:IsA('Model') then
                    world.lastImpact[model] = nil   -- a break is its own event; never dropped as a duplicate of the hit before it
                    worldImpact(model, 'break', 'BlockBreak')
                end
            end
        end)
    end

    local function watchOwnBlocks(character)
        world.blockAt[character] = nil
        local conn = trackBlockAttribute(character)
        connect(character.AncestryChanged, function(_, parent) if not parent then conn:Disconnect() end end)
    end
    connect(LocalPlayer.CharacterAdded, watchOwnBlocks)
    if LocalPlayer.Character then watchOwnBlocks(LocalPlayer.Character) end

    local worldRun = 0
    local function worldScan()
        local _, _, myRoot = getCharacter()
        if not myRoot then return end
        local range = Options.BL_ParryWorldRange.Value
        local everyone = range <= 0
        local found = {}
        for _, child in ipairs(workspace:GetChildren()) do
            if child:IsA('Model') and child ~= LocalPlayer.Character and string.sub(child.Name, 1, 3) ~= 'Old' then
                local root = child:FindFirstChild('HumanoidRootPart')
                if root and child:FindFirstChild('Humanoid') then
                    local d = (root.Position - myRoot.Position).Magnitude
                    if everyone or d <= range then found[#found + 1] = { model = child, d = d } end
                end
            end
        end
        table.sort(found, function(x, y) return x.d < y.d end)
        for _, f in ipairs(found) do worldWatch(f.model) end
        if not everyone then
            for model in pairs(world.watched) do
                local root = model:FindFirstChild('HumanoidRootPart')
                if not root or (root.Position - myRoot.Position).Magnitude > range * 1.4 then worldUnwatch(model) end
            end
        end
    end

    local KNOWLEDGE_LATEST = 'YazuDumper/BL_ParryKnowledge_latest.txt'
    local function knowledgeText()
        return Pure.knowledgeSummary(world.k, PERFECT_WINDOW) .. '\n\n-- raw log (' .. #world.klog .. ' lines) --\n' .. table.concat(world.klog, '\n')
    end
    local function saveKnowledge(path)
        if type(writefile) ~= 'function' then return false, 'writefile missing' end
        pcall(function() if type(isfolder) ~= 'function' or not isfolder('YazuDumper') then makefolder('YazuDumper') end end)
        local ok, err = pcall(writefile, path, knowledgeText())
        if ok then world.dirty = false end
        return ok, err
    end

    local function worldRefresh()
        worldRun = worldRun + 1
        local mine = worldRun
        if not worldEnabled() then
            for model in pairs(world.watched) do worldUnwatch(model) end
            world.recent = {}
            return
        end
        task.spawn(function()
            local rounds = 0
            while worldRun == mine and worldEnabled() do
                pcall(worldScan)
                rounds = rounds + 1
                if rounds % 30 == 0 and world.dirty and knowledgeEnabled() then pcall(saveKnowledge, KNOWLEDGE_LATEST) end
                task.wait(4)
            end
        end)
    end
    Toggles.BL_ParryWorld:OnChanged(worldRefresh)
    worldRefresh()
    onCleanup(function()
        worldRun = worldRun + 1
        if world.dirty and knowledgeEnabled() then pcall(saveKnowledge, KNOWLEDGE_LATEST) end
        for model in pairs(world.watched) do worldUnwatch(model) end
    end)

    ParryBox.tools:AddButton({ Text = 'Show Server Learning', Func = function()
        local victims, ids = 0, 0
        for _ in pairs(world.victims) do victims = victims + 1 end
        for _ in pairs(world.ids) do ids = ids + 1 end
        local kinds = world.k.kinds
        Library:Notify(string.format('Watching %d characters. Impacts: unblocked %d, regular %d, perfect %d, break %d, unknown %d. %d hits on %d other players taught %d animations; %d skipped',
            world.n, kinds.unblocked or 0, kinds.regular or 0, kinds.perfect or 0, kinds['break'] or 0, kinds.unknown or 0, world.hits, victims, ids, world.skipped), 12)
    end })
    ParryBox.tools:AddButton({ Text = 'Save Parry Knowledge', Func = function()
        local path = 'YazuDumper/BL_ParryKnowledge_' .. tostring(os.time()) .. '.txt'
        local ok, err = saveKnowledge(path)
        Library:Notify(ok and ('Saved ' .. path .. ' (' .. #world.klog .. ' lines)') or ('Write error: ' .. tostring(err)))
    end })

    ParryBox.tools:AddButton({ Text = 'Save Parry Log', Func = function()
        if type(writefile) ~= 'function' or type(makefolder) ~= 'function' then
            Library:Notify('writefile/makefolder missing on this executor')
            return
        end
        local folder = 'YazuDumper'
        pcall(function() if type(isfolder) ~= 'function' or not isfolder(folder) then makefolder(folder) end end)
        local path = folder .. '/BL_ParryLog_' .. tostring(os.time()) .. '.txt'
        local ok, err = pcall(writefile, path, table.concat(parry.log, '\n'))
        Library:Notify(ok and ('Saved ' .. path .. ' (' .. #parry.log .. ' lines)') or ('Write error: ' .. tostring(err)))
    end })
    ParryBox.tools:AddButton({ Text = 'Force End Block', Func = function() task.spawn(endBlock) end })
    ParryBox.tools:AddButton({ Text = 'Print Learned Animations', Func = function()
        local ids = {}
        for id in pairs(parry.learned) do ids[#ids + 1] = id end
        table.sort(ids)
        Library:Notify(#ids > 0 and ('Learned: ' .. table.concat(ids, ', ')) or 'Nothing learned yet', 8)
    end })
    ParryBox.tools:AddButton({ Text = 'Clear Learned Animations', Func = function() parry.learned, parry.counts = {}, {} end })

    onCleanup(function()
        if healthConn then healthConn:Disconnect() end
        for model in pairs(parry.watched) do unwatch(model) end
        if parry.blocking then task.spawn(endBlock) end
    end)
end

-- ================================================================
--  VISUALS
-- ================================================================

local lightingOriginal = {
    Brightness = Lighting.Brightness, ClockTime = Lighting.ClockTime, FogEnd = Lighting.FogEnd,
    Ambient = Lighting.Ambient, OutdoorAmbient = Lighting.OutdoorAmbient, GlobalShadows = Lighting.GlobalShadows,
}
local atmosphereOriginal = setmetatable({}, { __mode = 'k' })
local TIME_OF_DAY = { Morning = 8, Afternoon = 14, Evening = 18, Night = 0 } -- chosen clock hours

VisualGrp:AddToggle('BL_NoFog', { Text = 'No Fog', Default = false })
VisualGrp:AddToggle('BL_FullBright', { Text = 'Full Bright', Default = false })
VisualGrp:AddSlider('BL_Brightness', { Text = 'Brightness Level', Default = 5, Min = 1, Max = 10, Rounding = 0 })
VisualGrp:AddToggle('BL_ForceTime', { Text = 'Force Time Of Day', Default = false })
VisualGrp:AddDropdown('BL_TimeOfDay', { Text = 'Time Of Day', Default = 1, Values = { 'Morning', 'Afternoon', 'Evening', 'Night' } })

local LIGHTING_KEYS = {
    fog    = { 'FogEnd' },
    bright = { 'Brightness', 'Ambient', 'OutdoorAmbient', 'GlobalShadows' },
    time   = { 'ClockTime' },
}

local function restoreLighting(group)
    for _, key in ipairs(LIGHTING_KEYS[group]) do Lighting[key] = lightingOriginal[key] end
    if group == 'fog' then
        for atmo, density in pairs(atmosphereOriginal) do
            if atmo.Parent then atmo.Density = density end
            atmosphereOriginal[atmo] = nil
        end
    end
end

connect(RunService.RenderStepped, function()
    if Toggles.BL_NoFog.Value then
        Lighting.FogEnd = 1e9
        for _, child in ipairs(Lighting:GetChildren()) do
            if child:IsA('Atmosphere') then
                if atmosphereOriginal[child] == nil then atmosphereOriginal[child] = child.Density end
                child.Density = 0
            end
        end
    end
    if Toggles.BL_FullBright.Value then
        Lighting.Brightness = Options.BL_Brightness.Value
        Lighting.Ambient = Color3.fromRGB(178, 178, 178)
        Lighting.OutdoorAmbient = Color3.fromRGB(178, 178, 178)
        Lighting.GlobalShadows = false
    end
    if Toggles.BL_ForceTime.Value then
        Lighting.ClockTime = TIME_OF_DAY[Options.BL_TimeOfDay.Value] or Lighting.ClockTime
    end
end)

Toggles.BL_NoFog:OnChanged(function()
    if not Toggles.BL_NoFog.Value then restoreLighting('fog') end
end)
Toggles.BL_FullBright:OnChanged(function()
    if not Toggles.BL_FullBright.Value then restoreLighting('bright') end
end)
Toggles.BL_ForceTime:OnChanged(function()
    if not Toggles.BL_ForceTime.Value then restoreLighting('time') end
end)
onCleanup(function()
    restoreLighting('fog'); restoreLighting('bright'); restoreLighting('time')
end)

-- ================================================================
--  ESP: players, NPCs (with status), harvest items, mission boards,
--  chakra points. One reconcile loop at 10 Hz; Highlights only on
--  players and Combat NPCs (the engine renders a limited number).
-- ================================================================

local ESP_CATEGORIES = {
    { toggle = 'BL_EspPlayers',  color = 'BL_EspPlayersColor',  label = 'Players',        default = Color3.fromRGB(255, 255, 255) },
    { toggle = 'BL_EspCombat',   color = 'BL_EspCombatColor',   label = 'Combat NPCs',    default = Color3.fromRGB(255, 70, 70) },
    { toggle = 'BL_EspDialog',   color = 'BL_EspDialogColor',   label = 'Dialog NPCs',    default = Color3.fromRGB(90, 255, 140) },
    { toggle = 'BL_EspItems',    color = 'BL_EspItemsColor',    label = 'Harvest Items',  default = Color3.fromRGB(255, 220, 80) },
    { toggle = 'BL_EspMissions', color = 'BL_EspMissionsColor', label = 'Mission Boards', default = Color3.fromRGB(80, 200, 255) },
    { toggle = 'BL_EspChakra',   color = 'BL_EspChakraColor',   label = 'Chakra Points',  default = Color3.fromRGB(190, 120, 255) },
    { toggle = 'BL_EspFruits',   color = 'BL_EspFruitsColor',   label = 'Fruits (from Auto Fruits)', default = Color3.fromRGB(255, 140, 60) },
}
for _, cat in ipairs(ESP_CATEGORIES) do
    EspGrp:AddToggle(cat.toggle, { Text = cat.label, Default = false })
    EspGrp:AddLabel(cat.label .. ' Color'):AddColorPicker(cat.color, { Default = cat.default })
end
local function spacer(group, title)
    pcall(function() group:AddDivider() end)
    if title then group:AddLabel(title) end
end
spacer(EspGrp, 'Player labels')
EspGrp:AddToggle('BL_EspSmart', { Text = 'Player ESP', Default = true,
    Tooltip = 'Players: full detail only when near, highlights only on the nearest few, friends green, hurt players orange.' })
EspGrp:AddToggle('BL_EspClan', { Text = 'Show player clan', Default = true,
    Tooltip = 'Read from the answer the game itself gets for GetPlayerList (needs the namecall hook; no extra requests are sent).',
    Callback = function(state) if state then installHook() end end })
task.defer(function() if Toggles.BL_EspClan.Value then installHook() end end)
EspGrp:AddToggle('BL_EspVillage', { Text = 'Show village and rank', Default = true })
EspGrp:AddToggle('BL_EspChakraBar', { Text = 'Show chakra', Default = true,
    Tooltip = 'Players\' Backpack.chakra / Backpack.maxChakra values (seen on another player in your probe).' })
EspGrp:AddToggle('BL_EspBlood', { Text = 'Show blood', Default = true,
    Tooltip = 'Players\' Backpack.blood value (0 on the probed player). UNVERIFIED: that this is the blood bar the notes describe.' })
EspGrp:AddToggle('BL_EspBloodline', { Text = 'Show player bloodline', Default = true,
    -- Read from the boolean attribute on the player character that is true
    -- (eight names seen in recordings). "?" = none of them is set yet.
    Tooltip = 'Which state the character is in' })
spacer(EspGrp, 'Detail and distance')
EspGrp:AddSlider('BL_EspDetail', { Text = 'Full Detail Within (studs)', Default = 150, Min = 20, Max = 1000, Rounding = 0 })
EspGrp:AddSlider('BL_EspMaxHighlights', { Text = 'Highlight Nearest', Default = 8, Min = 1, Max = 30, Rounding = 0 })
spacer(EspGrp, 'NPC labels')
EspGrp:AddToggle('BL_EspStatus', { Text = 'NPC Status (stun, block, skill)', Default = true })
EspGrp:AddSlider('BL_EspDistance', { Text = 'Max Distance', Default = 1000, Min = 100, Max = 5000, Rounding = 0 })

-- The player labels are always on: a saved config must not hide them (yours had half of them switched off). They are set on
-- here, kept on for the first 20 s while configs autoload, and are not written to configs (see main.lua).
-- ---------------- fire: dash to put myself out ----------------
-- Game code (decompiled client): the fire ailment is ReplicatedStorage.Ailments[<my name>]:FindFirstChild("Fire"); the client itself
-- sends DataEvent:FireServer("RemoveFireAilment") after a dash (Q key, needs a held direction, not Blocking/Stunned/ragdolled) and when
-- it enters the swimming state. Whether the server accepts RemoveFireAilment without a dash is UNVERIFIED, which is why the default
-- mode presses the real dash first.
local fireDash = { seen = 0, tries = 0, cleared = 0, nextAt = 0, fails = 0 }
getgenv().__YazuFireDash = fireDash
do
    local function myFire()
        local ailments = ReplicatedStorage:FindFirstChild('Ailments')
        local mine = ailments and ailments:FindFirstChild(LocalPlayer.Name)
        return mine and mine:FindFirstChild('Fire') or nil
    end

    local function pressKey(keyCode, down)
        local ok = false
        local vim = Services.VirtualInputManager
        if not vim then pcall(function() vim = game:GetService('VirtualInputManager') end) end
        if vim then ok = pcall(function() vim:SendKeyEvent(down, keyCode, false, game) end) end
        if ok then return true end
        local fn = down and getgenv().keypress or getgenv().keyrelease
        if type(fn) == 'function' then return pcall(fn, keyCode.Value) end
        return false
    end

    local function tryPutOut()
        fireDash.tries = fireDash.tries + 1
        local mode = Options.BL_FireDashMode.Value
        local sent = false
        if mode ~= 'Remove-ailment remote only' and not UserInputService:GetFocusedTextBox() then
            local _, hum = getCharacter()
            local moving = hum and hum.MoveDirection.Magnitude > 0.1
            if not moving and not pressKey(Enum.KeyCode.W, true) then moving = true end   -- no key input available: skip the W hold
            local okQ = pressKey(Enum.KeyCode.Q, true)
            task.wait(0.06)
            pressKey(Enum.KeyCode.Q, false)
            task.wait(0.4)
            if not moving then pressKey(Enum.KeyCode.W, false) end
            sent = okQ
        end
        if myFire() and DataEvent then
            -- the game sends this itself after a dash; here it is also the fallback when no key input exists
            pcall(function() DataEvent:FireServer('RemoveFireAilment') end)
            sent = true
        end
        task.wait(0.3)
        if not myFire() then
            fireDash.cleared = fireDash.cleared + 1
            fireDash.fails = 0
        else
            fireDash.fails = fireDash.fails + 1
        end
        return sent
    end

    local wasOn = false
    local function pass()
        if not (Toggles.BL_FireDash and Toggles.BL_FireDash.Value) then wasOn = false return end
        local on = myFire() ~= nil
        if on and not wasOn then fireDash.seen = fireDash.seen + 1 end
        wasOn = on
        if on and os.clock() >= fireDash.nextAt then
            tryPutOut()
            -- retry soon, but back off when it keeps failing (dash on cooldown, stunned, blocking)
            fireDash.nextAt = os.clock() + (fireDash.fails >= 4 and 5 or 1.2)
        end
    end
    fireDash.pass = pass

    local runId = 0
    task.spawn(function()
        runId = runId + 1
        local mine = runId
        while runId == mine do
            task.wait(0.15)
            if not pcall(pass) then fireDash.nextAt = os.clock() + 3 end
        end
    end)
    onCleanup(function() runId = runId + 1 end)
    ParryBox.tools:AddButton({ Text = 'Show Fire Dash Stats', Func = function()
        Library:Notify(string.format('Fire seen %d times, %d attempts, %d put out', fireDash.seen, fireDash.tries, fireDash.cleared), 8)
    end })
end

local BUILD_ID = 'bl-2026-12-28-pv1695'   -- shown in the ESP tab and the console, so a screenshot tells which upload is running
pcall(function() EspGrp:AddLabel('Build ' .. BUILD_ID) end)
print('[Bloodlines] build ' .. BUILD_ID)
local ESP_ALWAYS = { 'BL_EspPlayers', 'BL_EspSmart', 'BL_EspClan', 'BL_EspVillage', 'BL_EspChakraBar', 'BL_EspBlood', 'BL_EspBloodline' }

-- The GetPlayerList answer, for anything outside this file that needs a
-- player's in-game name, clan, village or rank. Keeps the same refresh rule
-- the player ESP uses: if no answer has been seen for a minute, ask once, the
-- same way the game asks for it itself.
-- Returns { clan, leader, village, rank, title, gameName } or nil.
State.BloodlinesPlayerInfo = function(userId)
    if DataFunction and (not hook.playerListAt or os.clock() - hook.playerListAt > 60)
        and os.clock() - (hook.playerListAsked or -1e9) > 45 then
        hook.playerListAsked = os.clock()
        task.spawn(function()
            if installHook() then pcall(function() return DataFunction:InvokeServer(BUILD.PlayerListAction) end) end
        end)
    end
    if not hook.playerList then return nil end
    if os.clock() - (hook.playerListAt or -1e9) > PLAYER_LIST_MAX_AGE then return nil end
    return Pure.playerEntry(hook.playerList, userId)
end

-- The names the game marks a bloodline with, for the same reason.
State.BloodlinesNames = { list = BUILD.Bloodlines, ignore = BUILD.NonBloodlineFlags }

State.BloodlinesEspAlways = ESP_ALWAYS
do
    local function enforce()
        for _, idx in ipairs(ESP_ALWAYS) do
            local toggle = Toggles[idx]
            if toggle and toggle.Value ~= true then toggle:SetValue(true) end
        end
    end
    State.BloodlinesEnforceEsp = enforce   -- main.lua calls this again right after the config autoload
    enforce()
    task.spawn(function()
        local untilT = os.clock() + 20
        while os.clock() < untilT do
            task.wait(1)
            enforce()
        end
    end)
end

local function adorneeOf(inst)
    if not inst then return nil end
    if inst:IsA('BasePart') then return inst end
    return inst:FindFirstChildWhichIsA('BasePart', true)
end

-- Registry of ItemDetector ClickDetectors; the scan only starts when first needed.
local itemDetectors = {}
local lootIds = {}       -- ID values that sit next to an Active flag (loose items)
local itemScanStarted = false
local function registerItem(inst)
    if inst.Name == BUILD.ItemDetectorName and inst:IsA('ClickDetector') then
        itemDetectors[inst] = true
    elseif inst.Name == BUILD.LootIdName and inst:IsA('ValueBase') then
        local holder = inst.Parent
        if holder and holder:FindFirstChild(BUILD.LootActiveName) then lootIds[inst] = true end
    elseif inst.Name == BUILD.LootActiveName and inst:IsA('BoolValue') then
        local holder = inst.Parent
        local idValue = holder and holder:FindFirstChild(BUILD.LootIdName)
        if idValue and idValue:IsA('ValueBase') then lootIds[idValue] = true end
    end
end
local function ensureItemScan()
    if itemScanStarted then return end
    itemScanStarted = true
    connect(workspace.DescendantAdded, registerItem)
    connect(workspace.DescendantRemoving, function(inst) itemDetectors[inst] = nil lootIds[inst] = nil end)
    task.spawn(function()
        local count = 0
        for _, inst in ipairs(workspace:GetDescendants()) do
            registerItem(inst)
            count = count + 1
            if count % 500 == 0 then RunService.Heartbeat:Wait() end
        end
    end)
end

local function npcStatusText(model)
    local settings = model:FindFirstChild(BUILD.SettingsFolder)
    if not settings then return '' end
    local parts = {}
    for _, flag in ipairs(BUILD.SettingsStatusFlags) do
        local v = settings:FindFirstChild(flag)
        if v and v:IsA('BoolValue') and v.Value then parts[#parts + 1] = flag end
    end
    local skill = settings:FindFirstChild(BUILD.SettingsCurrentSkill)
    if skill and skill:IsA('StringValue') and skill.Value ~= '' then parts[#parts + 1] = 'skill: ' .. skill.Value end
    if #parts == 0 then return '' end
    return '\n[' .. table.concat(parts, ', ') .. ']'
end

-- 'HP 900 / 1000' ; with withPercent 'HP 900 / 1000  (90%)'. Callers put it on its own line.
local function healthLine(hum, withPercent)
    if not hum then return nil end
    local text = string.format('HP %d / %d', math.floor(hum.Health), math.floor(hum.MaxHealth))
    if withPercent and hum.MaxHealth > 0 then
        text = text .. string.format('  (%d%%)', math.floor(hum.Health / hum.MaxHealth * 100 + 0.5))
    end
    return text
end

-- ---------------------------------------------------------------
--  Player clan and bloodline. Both come from things the recordings showed: the clan from the game's own GetPlayerList answer
--  (hook.playerList, keyed by UserId), the bloodline from the character attribute that is true (BUILD.Bloodlines). Nothing is
--  guessed: a missing answer or attribute shows no clan, or "?" for the bloodline. Life force is not shown: other players'
--  life force is not in any recording. "ESP Probe" lists every value and attribute near the nearest player.
-- ---------------------------------------------------------------
local PLAYER_LIST_MAX_AGE = 120   -- seconds a GetPlayerList answer stays usable

local function fieldRoots(player)
    local roots = { player }
    if player.Character then roots[#roots + 1] = player.Character end
    for _, child in ipairs(ReplicatedStorage:GetChildren()) do
        if string.find(child.Name, player.Name, 1, true) then roots[#roots + 1] = child end
    end
    return roots
end

-- Lists every attribute and value near the nearest other player, so the real clan and life force names can be read
-- (or the recorder's snapshots checked) when the name guesses above miss.
EspGrp:AddButton({ Text = 'ESP Probe (nearest player)', Func = function()
    local _, _, myRoot = getCharacter()
    local best, bestDistance
    for _, player in ipairs(Players:GetPlayers()) do
        local root = player ~= LocalPlayer and player.Character and player.Character:FindFirstChild('HumanoidRootPart')
        if root and myRoot then
            local distance = (root.Position - myRoot.Position).Magnitude
            if not bestDistance or distance < bestDistance then best, bestDistance = player, distance end
        end
    end
    if not best then Library:Notify('No other player loaded to probe') return end
    local lines = { 'Player probe: ' .. best.Name .. ' at ' .. string.format('%.0f', bestDistance) .. ' studs, os.time ' .. tostring(os.time()) }
    for _, root in ipairs(fieldRoots(best)) do
        lines[#lines + 1] = '== ' .. root:GetFullName()
        local okAttrs, attrs = pcall(function() return root:GetAttributes() end)
        if okAttrs and type(attrs) == 'table' then
            for name, value in pairs(attrs) do lines[#lines + 1] = '  attribute ' .. tostring(name) .. ' = ' .. tostring(value) end
        end
        local count = 0
        for _, d in ipairs(root:GetDescendants()) do
            if d:IsA('ValueBase') then
                count = count + 1
                if count > 200 then lines[#lines + 1] = '  ...more values not listed' break end
                local okValue, value = pcall(function() return d.Value end)
                lines[#lines + 1] = '  ' .. d.ClassName .. ' ' .. d:GetFullName() .. ' = ' .. tostring(okValue and value or '?')
            end
        end
    end
    for _, line in ipairs(lines) do print('[Bloodlines] ' .. line) end
    if type(writefile) ~= 'function' or type(makefolder) ~= 'function' then
        Library:Notify('Probe printed to the console (writefile missing)')
        return
    end
    pcall(function() if type(isfolder) ~= 'function' or not isfolder('YazuDumper') then makefolder('YazuDumper') end end)
    local path = 'YazuDumper/BL_PlayerProbe_' .. tostring(os.time()) .. '.txt'
    local ok, err = pcall(writefile, path, table.concat(lines, '\n'))
    Library:Notify(ok and ('Saved ' .. path .. ' (' .. #lines .. ' lines)') or ('Write error: ' .. tostring(err)), 8)
end })

local ESP_FRIEND = Color3.fromRGB(90, 255, 140)
local ESP_HURT = Color3.fromRGB(255, 160, 40)

-- add(key, adornee, highlightTarget or nil, text, colorOptionName or Color3, highlightOn)
local function collectMarkers(add)
    -- The box ESP in features/bloodlines_esp.lua draws players itself; when it
    -- is on, the text label for players would sit on top of it.
    if Toggles.BL_EspPlayers.Value and not (State.BloodlinesBoxEspOn and State.BloodlinesBoxEspOn()) then
        local _, _, myRoot = getCharacter()
        local smart = Toggles.BL_EspSmart.Value
        local list = {}
        for _, player in ipairs(Players:GetPlayers()) do
            local char = player ~= LocalPlayer and player.Character
            local root = char and char:FindFirstChild('HumanoidRootPart')
            if root then
                list[#list + 1] = { player = player, char = char, root = root,
                    distance = myRoot and (root.Position - myRoot.Position).Magnitude or 0 }
            end
        end
        table.sort(list, function(a, b) return a.distance < b.distance end)
        for rank, item in ipairs(list) do
            local hum = item.char:FindFirstChildOfClass('Humanoid')
            local near = (not smart) or item.distance <= Options.BL_EspDetail.Value
            local text = item.player.Name
            local entry
            if hook.playerList and os.clock() - (hook.playerListAt or -1e9) <= PLAYER_LIST_MAX_AGE then
                entry = Pure.playerEntry(hook.playerList, item.player.UserId)
            end
            if Toggles.BL_EspClan.Value and DataFunction and (not hook.playerListAt or os.clock() - hook.playerListAt > 60)
                and os.clock() - (hook.playerListAsked or -1e9) > 45 then
                -- the game asks for this list itself every 10 to 45 s; if no answer has been seen for a minute, ask once the same way
                hook.playerListAsked = os.clock()
                task.spawn(function()
                    if installHook() then pcall(function() return DataFunction:InvokeServer(BUILD.PlayerListAction) end) end
                end)
            end
            local clan = entry and entry.clan
            local bloodline
            if Toggles.BL_EspBloodline.Value then
                bloodline = Pure.bloodlineFromAttrs(item.char:GetAttributes(), BUILD.Bloodlines, BUILD.NonBloodlineFlags) or '?'
            end
            -- one fact per line: name and clan / bloodline / village / health / chakra and blood
            if clan and Toggles.BL_EspClan.Value then text = text .. '  [' .. clan .. ']' end
            if bloodline then text = text .. '\nBloodline: ' .. bloodline end
            if near then
                local line = Toggles.BL_EspVillage.Value and Pure.villageLine(entry)
                if line then text = text .. '\n' .. line end
                local hpText = healthLine(hum)
                if hpText then text = text .. '\n' .. hpText end
                local pack = item.player:FindFirstChild('Backpack')
                local function packNumber(name)
                    local value = pack and pack:FindFirstChild(name)
                    if value and value:IsA('ValueBase') and type(value.Value) == 'number' then return value.Value end
                    return nil
                end
                local resources = {}
                if Toggles.BL_EspChakraBar.Value then
                    resources[#resources + 1] = Pure.resourceText('Chakra', packNumber('chakra'), packNumber('maxChakra'))
                end
                if Toggles.BL_EspBlood.Value then
                    resources[#resources + 1] = Pure.resourceText('Blood', packNumber('blood'), nil)
                end
                if #resources > 0 then text = text .. '\n' .. table.concat(resources, '    ') end
            end
            local color = 'BL_EspPlayersColor'
            if smart then
                local class = Pure.playerClass(isFriend(item.player), hum and hum.Health, hum and hum.MaxHealth, 0.3)
                if class == 'friend' then color = ESP_FRIEND elseif class == 'hurt' then color = ESP_HURT end
            end
            add(item.char, item.root, item.char, text, color,
                (not smart) or Pure.highlightAllowed(rank, Options.BL_EspMaxHighlights.Value))
        end
    end
    if Toggles.BL_EspCombat.Value or Toggles.BL_EspDialog.Value then
        eachNpc(function(model, kind)
            local combat = kind == BUILD.NPCCombat
            if not ((combat and Toggles.BL_EspCombat.Value) or (kind == BUILD.NPCDialog and Toggles.BL_EspDialog.Value)) then return end
            local root = model:FindFirstChild('HumanoidRootPart')
            if not root then return end
            local text = model.Name
            local npcHp = healthLine(model:FindFirstChildOfClass('Humanoid'), true)
            if npcHp then text = text .. '\n' .. npcHp end
            if combat and Toggles.BL_EspStatus.Value then text = text .. npcStatusText(model) end
            add(model, root, combat and model or nil, text, combat and 'BL_EspCombatColor' or 'BL_EspDialogColor')
        end)
    end
    if Toggles.BL_EspItems.Value then
        ensureItemScan()
        for detector in pairs(itemDetectors) do
            local owner = detector.Parent
            local part = adorneeOf(owner)
            if part then add(detector, part, nil, owner.Name, 'BL_EspItemsColor') end
        end
    end
    if Toggles.BL_EspFruits.Value then
        for _, fruit in ipairs(rt.fruits) do
            if fruit.part and fruit.part.Parent then add(fruit.part, fruit.part, nil, fruit.part.Name .. ' (fruit)', 'BL_EspFruitsColor') end
        end
    end
    if Toggles.BL_EspMissions.Value then
        local boards = workspace:FindFirstChild(BUILD.MissionBoards)
        if boards then
            for _, board in ipairs(boards:GetChildren()) do
                local mission = board:FindFirstChild(BUILD.MissionModelName)
                local part = adorneeOf(board)
                if part then
                    local name = mission and mission:GetAttribute('Mission') or 'Mission'
                    local village = (mission and mission:GetAttribute('Village')) or board:GetAttribute('Village') or '?'
                    add(board, part, nil, tostring(name) .. ' (' .. tostring(village) .. ')', 'BL_EspMissionsColor')
                end
            end
        end
    end
    if Toggles.BL_EspChakra.Value then
        local points = workspace:FindFirstChild(BUILD.ChakraPoints)
        if points then
            for _, point in ipairs(points:GetChildren()) do
                local part = adorneeOf(point)
                if part then
                    local label = point:FindFirstChild('PointName')
                    add(point, part, nil, (label and label:IsA('StringValue') and label.Value ~= '' and label.Value) or point.Name, 'BL_EspChakraColor')
                end
            end
        end
    end
end

do
    local folder = Instance.new('Folder')
    folder.Name = 'YazuBL'
    folder.Parent = (type(gethui) == 'function' and gethui()) or CoreGui
    onCleanup(function() folder:Destroy() end)

    local entries = {}
    local function removeEntry(key)
        local e = entries[key]
        if not e then return end
        if e.highlight then e.highlight:Destroy() end
        e.billboard:Destroy()
        entries[key] = nil
    end

    local function makeEntry(key, adornee, target)
        local highlight
        if target then
            highlight = Instance.new('Highlight')
            highlight.Adornee = target
            highlight.FillTransparency = 0.7
            highlight.Parent = folder
        end
        local billboard = Instance.new('BillboardGui')
        billboard.Adornee = adornee
        billboard.AlwaysOnTop = true
        billboard.Size = UDim2.new(0, 260, 0, 60)
        billboard.StudsOffset = Vector3.new(0, 3, 0)
        billboard.Parent = folder
        local label = Instance.new('TextLabel')
        label.BackgroundTransparency = 1
        label.Size = UDim2.new(1, 0, 1, 0)
        label.TextSize = 15
        label.LineHeight = 1.2
        label.TextWrapped = false
        label.TextStrokeTransparency = 0.5
        label.Parent = billboard
        entries[key] = { highlight = highlight, billboard = billboard, label = label, adornee = adornee }
        return entries[key]
    end

    local accumulator = 0
    connect(RunService.Heartbeat, function(dt)
        accumulator = accumulator + dt
        if accumulator < 0.1 then return end
        accumulator = 0
        local _, _, myRoot = getCharacter()
        local seen = {}
        if myRoot then
            local maxDistance = Options.BL_EspDistance.Value
            collectMarkers(function(key, adornee, target, text, colorName, highlightOn)
                if not adornee.Parent then return end
                local distance = (adornee.Position - myRoot.Position).Magnitude
                if distance > maxDistance then return end
                seen[key] = true
                local e = entries[key]
                if e and e.adornee ~= adornee then removeEntry(key) e = nil end
                e = e or makeEntry(key, adornee, target)
                local color = typeof(colorName) == 'Color3' and colorName or Options[colorName].Value
                if e.highlight then
                    e.highlight.FillColor, e.highlight.OutlineColor = color, color
                    e.highlight.Enabled = highlightOn ~= false
                end
                e.label.TextColor3 = color
                local full = text .. '\n' .. math.floor(distance) .. ' studs'
                e.label.Text = full
                -- taller labels grow around their centre, so give them room and lift them by the same amount
                local lines = select(2, string.gsub(full, '\n', '\n')) + 1
                e.billboard.Size = UDim2.new(0, 260, 0, lines * 19 + 8)
                e.billboard.StudsOffset = Vector3.new(0, 2.5 + lines * 0.55, 0)
            end)
        end
        for key in pairs(entries) do
            if not seen[key] then removeEntry(key) end
        end
    end)
end

-- ================================================================
--  COLLECTING: harvest items, loot drops, fruits
--  One verified-pickup routine serves all three. A pickup counts only when the item changes state afterwards
--  (gone, hidden, detector disabled); otherwise it is retried, then put on a cooldown and counted as a failure.
--  UNVERIFIED in game: that this game's items change state on pickup (the harvest log records before/after so it
--  can be checked), the loot object layout (inferred from the click handler at L8201-8202) and the fruit return shape.
-- ================================================================

UtilBox.harvest:AddInput('BL_HarvestFilter', { Default = '', Text = 'Harvest name contains', Placeholder = 'empty = any item' })
UtilBox.harvest:AddSlider('BL_HarvestInterval', { Text = 'Harvest Interval (s) - uncalibrated', Default = 1.5, Min = 0.5, Max = 5, Rounding = 1 })
UtilBox.harvest:AddSlider('BL_HarvestSkip', { Text = 'Skip Collected For', Default = 30, Min = 0, Max = 300, Rounding = 0 })
UtilBox.harvest:AddSlider('BL_HarvestAttempts', { Text = 'Pickup Attempts Per Item', Default = 4, Min = 1, Max = 10, Rounding = 0 })
UtilBox.harvest:AddSlider('BL_HarvestVerify', { Text = 'Wait For Item To Change (s)', Default = 1.2, Min = 0.3, Max = 4, Rounding = 1 })
UtilBox.harvest:AddSlider('BL_HarvestFailCooldown', { Text = 'Retry Failed Item After (s)', Default = 20, Min = 3, Max = 300, Rounding = 0 })

local collect = { log = {}, stats = { ok = 0, fail = 0 } }

local function logCollect(text)
    local log = collect.log
    log[#log + 1] = string.format('%.3f %s', os.clock(), text)
    if #log > 2000 then table.remove(log, 1) end
end

-- ---------------- Pickup, as a ladder of methods ----------------
-- In 1695 a harvest item is a model carrying a ClickDetector named ItemDetector
-- with MaxActivationDistance 12 (world dump: Seaweed x6, Sealing Bells,
-- Training Bells; Cratos.Bracelet uses "Detector" at 15), a Script of its own
-- named PickUp, and a NumberValue SpawnTime. There are no ProximityPrompts
-- anywhere in the dump, and the DataEvent "PickUp" action this code used to
-- call is in no script on this build. So the click is the pickup - but which
-- way of firing that click the server accepts is not visible from a dump, and
-- the executor may not have every firing function.
--
-- Therefore: every way of firing it is a named method, they are tried one at a
-- time, best-first by what has worked before, and the result of each is written
-- into the ledger. One run in game tells us which one lands.

-- What an item offers, found once per item.
local function pickupParts(inst)
    local click, named, prompt, touch, script
    local function inspect(node)
        if node:IsA('ClickDetector') then
            click = click or node
            if node.Name == BUILD.ItemDetectorName then named = named or node end
        elseif node:IsA('ProximityPrompt') then prompt = prompt or node
        elseif node.Name == BUILD.ItemPickupScript and node:IsA('BaseScript') then script = script or node
        elseif node:IsA('TouchTransmitter') then touch = touch or node.Parent
        end
    end
    inspect(inst)
    for _, node in ipairs(inst:GetDescendants()) do inspect(node) end
    return { click = named or click, prompt = prompt, touch = touch, script = script }
end

-- One line saying what this item actually carries, for the log.
local function pickupShape(parts)
    local bits = {}
    if parts.click then
        bits[#bits + 1] = string.format('%s(%g studs)', parts.click.Name, parts.click.MaxActivationDistance)
    end
    if parts.prompt then bits[#bits + 1] = 'ProximityPrompt' end
    if parts.touch then bits[#bits + 1] = 'TouchInterest' end
    if parts.script then bits[#bits + 1] = 'PickUp script' end
    if #bits == 0 then return 'nothing to activate' end
    return table.concat(bits, ', ')
end

-- Snapshot of an item's pickup-relevant state; `holder` is the object, `part` a BasePart of it.
local function itemSnapshot(holder, part)
    local present = holder.Parent ~= nil and part.Parent ~= nil
    if not present then return { present = false } end
    local active = true
    local click = holder:FindFirstChildWhichIsA('ClickDetector', true)
    if click then active = click.MaxActivationDistance > 0 and click.Parent ~= nil end
    local flag = holder:FindFirstChild(BUILD.LootActiveName)
    if flag and flag:IsA('BoolValue') and flag.Value == false then active = false end
    return { present = true, transparency = part.Transparency, active = active, y = part.Position.Y }
end

-- The ladder. Each entry says what the executor needs and what it does with it.
local PICKUP_METHODS = {
    {   -- the plain call, what most executors document
        name = 'fireclickdetector',
        available = function() return capability('fireclickdetector') end,
        run = function(ctx, fire) fire(ctx.parts.click) end,
    },
    {   -- some executors read the second argument as the distance the click came from
        name = 'fireclickdetector(0)',
        available = function() return capability('fireclickdetector') end,
        run = function(ctx, fire) fire(ctx.parts.click, 0) end,
    },
    {   -- and some want a distance inside MaxActivationDistance
        name = 'fireclickdetector(in range)',
        available = function() return capability('fireclickdetector') end,
        run = function(ctx, fire)
            local max = ctx.parts.click and ctx.parts.click.MaxActivationDistance or 12
            fire(ctx.parts.click, math.max(0, max - 1))
        end,
    },
    {   -- walk the character inside the detector's radius first, then click, in case
        -- the item's own Script checks the distance server-side
        name = 'walk into range, then click',
        available = function() return capability('fireclickdetector') end,
        run = function(ctx, fire)
            local _, hum, root = getCharacter()
            if hum and root and ctx.part then
                local max = ctx.parts.click and ctx.parts.click.MaxActivationDistance or 12
                local want = math.max(3, max * 0.5)
                local from = ctx.part.Position
                if (root.Position - from).Magnitude > want then
                    -- A seated Humanoid ignores MoveTo, and the farm posture
                    -- seats it, so stand up for exactly this walk.
                    local standUp = State.BloodlinesSuspendPosture
                    local putBack = type(standUp) == 'function' and standUp() or nil
                    hum:MoveTo(from + Vector3.new(0, 0, math.min(4, want)))
                    local waited = 0
                    while waited < 2.5 and (root.Position - from).Magnitude > want do
                        task.wait(0.1)
                        waited = waited + 0.1
                    end
                    if putBack then putBack() end
                end
            end
            fire(ctx.parts.click)
        end,
    },
    {   -- no prompts exist in the 1695 dump, but an update could add them
        name = 'fireproximityprompt',
        available = function() return capability('fireproximityprompt') end,
        run = function(ctx, fire)
            if not ctx.parts.prompt then error('no prompt on this item', 0) end
            fire(ctx.parts.prompt)
        end,
    },
    {   -- touch-based pickup, if the item turns out to work that way
        name = 'firetouchinterest',
        available = function() return capability('firetouchinterest') end,
        run = function(ctx, fire)
            local _, _, root = getCharacter()
            if not (root and ctx.parts.touch) then error('no touch part or no character', 0) end
            fire(root, ctx.parts.touch, 0)
            task.wait(0.05)
            fire(root, ctx.parts.touch, 1)
        end,
    },
    {   -- a LocalScript listener, if the click is handled on the client after all
        name = 'MouseClick connections',
        available = function() return capability('getconnections') end,
        run = function(ctx, connections)
            local list = connections(ctx.parts.click.MouseClick)
            if type(list) ~= 'table' or #list == 0 then error('no client listener on MouseClick', 0) end
            for _, conn in ipairs(list) do
                pcall(function() conn:Fire(LocalPlayer) end)
            end
        end,
    },
    {   -- the dead remote, kept visible rather than deleted: if a build brings it
        -- back, setting PickUpAction in BUILD turns this row on by itself
        name = 'PickUp remote',
        available = function()
            if not BUILD.PickUpAction then return nil end
            return function() return true end
        end,
        run = function(ctx)
            remoteFire(BUILD.PickUpAction, BUILD.PickUpArg or ctx.holder)
        end,
    },
}

local PICKUP_METHOD_NAMES = {}
for i, m in ipairs(PICKUP_METHODS) do PICKUP_METHOD_NAMES[i] = m.name end

-- Moves next to `part`, then walks the ladder until something is observed to
-- work. Yields. Returns ok, attemptsUsed, reason, methodName.
local function collectWithVerify(owner, holder, part, parts, attempts, verifyTime)
    local before = itemSnapshot(holder, part)
    local lastReason, usedMethod = 'nothing tried', nil
    for attempt = 1, attempts do
        local _, _, root = getCharacter()
        if not root then return false, attempt - 1, 'no character', nil end
        if rt.safety.active then return false, attempt - 1, 'safety retreat', nil end
        if not part.Parent then return true, attempt - 1, 'gone', usedMethod end
        local pos = part.Position
        if attempt == 1 or (root.Position - pos).Magnitude > 6 then
            if not travelTo(owner, CFrame.new(pos + Vector3.new(0, 3, 0))) then
                return false, attempt - 1, 'move refused', nil
            end
        end
        local ctx = { holder = holder, part = part, parts = parts }
        local ok, method, why = runLadder('pickup', PICKUP_METHODS, function()
            local waited = 0
            while waited < verifyTime do
                task.wait(0.1)
                waited = waited + 0.1
                if not getCharacter() then return false, 'died' end
                local changed, reason = Pure.itemChanged(before, itemSnapshot(holder, part))
                if changed then return true, reason end
            end
            return false, 'no change'
        end, ctx)
        lastReason, usedMethod = why, method
        if ok then return true, attempt, why, method end
    end
    return false, attempts, lastReason, usedMethod
end

local function saveCollectLog()
    if type(writefile) ~= 'function' or type(makefolder) ~= 'function' then
        Library:Notify('writefile/makefolder missing on this executor')
        return
    end
    local folder = 'YazuDumper'
    pcall(function() if type(isfolder) ~= 'function' or not isfolder(folder) then makefolder(folder) end end)
    local path = folder .. '/BL_CollectLog_' .. tostring(os.time()) .. '.txt'
    local header = string.format('collected ok=%d failed=%d', collect.stats.ok, collect.stats.fail)
    local ok, err = pcall(writefile, path, header .. '\n' .. table.concat(collect.log, '\n'))
    Library:Notify(ok and ('Saved ' .. path .. ' (' .. #collect.log .. ' lines)') or ('Write error: ' .. tostring(err)))
end

-- ---------------- Harvest ----------------
local cooldownUntil = setmetatable({}, { __mode = 'k' })   -- holder instance -> os.clock() until which it is skipped
local visitedSpot = {}                                      -- known-position key -> os.clock() of last visit

-- The detector's owner is usually the item model; when it sits directly on a part, the part's model names the item.
local function itemName(holder)
    if holder:IsA('BasePart') and holder.Parent and holder.Parent ~= workspace and holder.Parent:IsA('Model') then
        return holder.Parent.Name
    end
    return holder.Name
end

local function nearestHarvestable()
    ensureItemScan()
    local _, _, root = getCharacter()
    if not root then return nil end
    local filter = Options.BL_HarvestFilter.Value
    local candidates, now = {}, os.clock()
    for detector in pairs(itemDetectors) do
        local holder = detector.Parent
        local part = holder and adorneeOf(holder)
        local label = holder and itemName(holder)
        if part and Pure.nameMatches(label, filter) and not rt.barren[label] then
            local p = part.Position
            remember('items', cellKey(label, p.X, p.Z), label, p.X, p.Y, p.Z)
            if not (cooldownUntil[holder] and now < cooldownUntil[holder]) then
                candidates[#candidates + 1] = { detector = detector, holder = holder, part = part, x = p.X, y = p.Y, z = p.Z }
            end
        end
    end
    local origin = root.Position
    return (Pure.pickNearest(candidates, origin.X, origin.Y, origin.Z))
end

-- Returns acted, ok. acted is false when nothing was loaded (or movement was busy).
local function harvestOnce()
    -- No single function is required any more: the ladder skips what the
    -- executor does not have and writes that down.
    local pick = nearestHarvestable()
    if not pick then return false end
    -- Read before anything is touched. Taking it from rt.unitsNow would start
    -- the first harvest of a run at zero, and every real bag would then look
    -- like a gain.
    local unitsBefore = (type(rt.inventoryUnits) == 'function') and rt.inventoryUnits() or nil
    if not rt.tryMove('harvest') then return false end
    local parts = pickupParts(pick.holder)
    local ok, used, why, method = false, 0, pickupShape(parts), nil
    if parts.click or parts.prompt or parts.touch then
        logCollect(string.format('harvest %s carries: %s', itemName(pick.holder), pickupShape(parts)))
        ok, used, why, method = collectWithVerify('harvest', pick.holder, pick.part, parts,
            Options.BL_HarvestAttempts.Value, Options.BL_HarvestVerify.Value)
    end
    rt.releaseMove('harvest')
    local now = os.clock()
    if ok then
        collect.stats.ok = collect.stats.ok + 1
        cooldownUntil[pick.holder] = now + Options.BL_HarvestSkip.Value
    else
        collect.stats.fail = collect.stats.fail + 1
        cooldownUntil[pick.holder] = now + Options.BL_HarvestFailCooldown.Value
    end
    logCollect(string.format('harvest %s: %s after %d attempt(s) via %s (%s)', itemName(pick.holder),
        ok and 'OK' or 'FAILED', used, tostring(method or 'no method'), tostring(why)))
    -- d29 harvested Training Bells and Sealing Bells ten times, every one
    -- verified gone from the world, with the inventory holding 147 units
    -- before and 147 after. The stack read works now, so that is not a
    -- measurement gap: those objects grant no inventory item. They are
    -- training equipment that happens to carry an ItemDetector and a PickUp
    -- script, which is how they got on the list in the first place.
    --
    -- Rather than hard-code a blocklist I cannot keep current, measure it. A
    -- name whose harvest lands twice without the unit count moving goes on
    -- the barren list and is skipped. Two strikes, because one harvest can
    -- land in the same tick as a bag that was already full.
    if ok then
        local name = itemName(pick.holder)
        local before = unitsBefore
        if before ~= nil then task.delay(3, function()
            local after = (type(rt.inventoryUnits) == 'function') and rt.inventoryUnits() or before
            rt.unitsNow = after
            if after > before then
                rt.barrenStrikes[name] = nil
                rt.barren[name] = nil
                return
            end
            local strikes = (rt.barrenStrikes[name] or 0) + 1
            rt.barrenStrikes[name] = strikes
            -- Don't call anything barren until this reader has been seen to
            -- notice a gain at all. d30 blacklisted Candy Cane, a real item,
            -- because the snapshot could not see the bag it landed in. A
            -- detector that has never measured a gain is measuring itself.
            if strikes >= 2 and rt.sawAnyGain and not rt.barren[name] then
                rt.barren[name] = true
                logCollect('harvest ' .. name .. ': granted nothing twice, skipping it from now on')
            end
        end) end
    end
    return true, ok
end

-- Nothing loaded: travel to a remembered or seeded item position so StreamingEnabled loads it.
-- Shared with features/bloodlines_sniper.lua, so the arena sweep can move
-- the character without carrying a second copy of the movement code.
State.BloodlinesTravel = function(owner, cf)
    if not rt.tryMove(owner) then return false end
    local ok = travelTo(owner, cf)
    rt.releaseMove(owner)
    return ok
end

local function travelToKnownItem()
    local _, _, root = getCharacter()
    if not root then return false end
    local now, skip = os.clock(), {}
    for key, at in pairs(visitedSpot) do
        if now - at < Options.BL_HarvestSkip.Value then skip[key] = true end
    end
    local origin = root.Position
    local pick = Pure.pickNearest(Pure.filterKnown(rt.known.items, Options.BL_HarvestFilter.Value, skip), origin.X, origin.Y, origin.Z)
    if not pick then return false end
    visitedSpot[pick.key] = now
    if not rt.tryMove('harvest') then return false end
    travelTo('harvest', CFrame.new(Vector3.new(pick.x, pick.y + 3, pick.z)))
    task.wait(1.2)
    rt.releaseMove('harvest')
    logCollect('travelled to remembered item spot: ' .. pick.name)
    return true
end

UtilGrp:AddButton({ Text = 'Harvest Nearest Item', Func = function()
    local acted, ok = harvestOnce()
    if not acted then Library:Notify('No harvestable item loaded (StreamingEnabled hides far ones)')
    elseif not ok then Library:Notify('Item did not change after the attempts; see Save Collect Log') end
end })
UtilGrp:AddToggle('BL_AutoHarvest', { Text = 'Item Farm', Default = false,
    Tooltip = 'Moves next to the item, fires the click, waits for the item to change, retries. Untested in game.' })

do
    local run = 0
    Toggles.BL_AutoHarvest:OnChanged(function()
        run = run + 1
        local mine = run
        if not Toggles.BL_AutoHarvest.Value then return end
        task.spawn(function()
            local warned = false
            while run == mine and Toggles.BL_AutoHarvest.Value do
                local wait = Options.BL_HarvestInterval.Value
                if getCharacter() and not rt.safety.active then
                    local called, acted = pcall(harvestOnce)
                    if not called then
                        if not warned then warned = true Library:Notify('Auto Harvest error: ' .. tostring(acted)) end
                    elseif acted then
                        warned = false
                    else
                        local moved = false
                        local ok2, res = pcall(travelToKnownItem)
                        moved = ok2 and res
                        if not moved and not warned then
                            warned = true
                            Library:Notify('Auto Harvest: nothing loaded or remembered; move toward resources once')
                        end
                    end
                end
                task.wait(wait)
            end
        end)
    end)
    onCleanup(function() run = run + 1 end)
end

-- ---------------- Loot drops (includes quest rewards and other players' drops) ----------------
UtilBox.loot:AddSlider('BL_LootInterval', { Text = 'Loot Interval (s)', Default = 1, Min = 0.3, Max = 5, Rounding = 1 })
UtilBox.loot:AddInput('BL_LootIgnore', { Default = '', Text = 'Never pick up (names)', Placeholder = 'empty = take everything',
    -- Empty = every drop is taken. The progression guide lists Sand Cloud
    -- (Gaara) as a rare drop that makes the Desert Master armor, so it is no
    -- longer skipped by default.
    Tooltip = 'Drops to leave on the ground' })
UtilBox.loot:AddSlider('BL_LootRange', { Text = 'Loot Range (studs)', Default = 200, Min = 20, Max = 1500, Rounding = 0 })
UtilGrp:AddToggle('BL_AutoLoot', { Text = 'Auto Loot', Default = false,
    Tooltip = 'Picks up loose items: objects with an ID value and an Active flag (the PickUp click handler). Untested in game.' })

local function nearestLoot(maxRange)
    ensureItemScan()
    local _, _, root = getCharacter()
    if not root then return nil end
    local candidates, now = {}, os.clock()
    for idValue in pairs(lootIds) do
        local holder = idValue.Parent
        local part = holder and adorneeOf(holder)
        local flag = holder and holder:FindFirstChild(BUILD.LootActiveName)
        local active = not (flag and flag:IsA('BoolValue') and flag.Value == false)
        local clearedValue = holder and holder:FindFirstChild('ClearedToPickUp')
        if part and active and Pure.clearedToPickUp(clearedValue and clearedValue.Value or nil, LocalPlayer.Name)
            and not Pure.nameInList(holder:GetAttribute('RealName') or holder.Name, Options.BL_LootIgnore.Value) and not (cooldownUntil[holder] and now < cooldownUntil[holder]) then
            local p = part.Position
            candidates[#candidates + 1] = { holder = holder, part = part, x = p.X, y = p.Y, z = p.Z }
        end
    end
    local origin = root.Position
    local pick, distance = Pure.pickNearest(candidates, origin.X, origin.Y, origin.Z)
    if pick and distance <= (maxRange or Options.BL_LootRange.Value) then return pick end
    return nil
end

local function lootOnce(maxRange)
    local pick = nearestLoot(maxRange)
    if not pick then return false end
    if not rt.tryMove('loot') then return false end
    local parts = pickupParts(pick.holder)
    local ok, used, why, method = false, 0, pickupShape(parts), nil
    if parts.click or parts.prompt or parts.touch then
        ok, used, why, method = collectWithVerify('loot', pick.holder, pick.part, parts,
            Options.BL_HarvestAttempts.Value, Options.BL_HarvestVerify.Value)
    end
    rt.releaseMove('loot')
    if ok then collect.stats.ok = collect.stats.ok + 1 else collect.stats.fail = collect.stats.fail + 1 end
    cooldownUntil[pick.holder] = os.clock() + (ok and 60 or Options.BL_HarvestFailCooldown.Value)
    logCollect(string.format('loot %s: %s after %d attempt(s) via %s (%s)', pick.holder.Name,
        ok and 'OK' or 'FAILED', used, tostring(method or 'no method'), tostring(why)))
    return true
end

rt.lootOnce = lootOnce

-- The item farm has reported "items picked up: 0" on every run for days while
-- walking 13,000 studs and holding 180 remembered spots. The collect log knows
-- exactly why each attempt ended and has done the whole time, and the only way
-- to read it was a file written on his machine that nothing asked for. The
-- feature check reads it here instead, so "0 items" comes with its reason.
State.BloodlinesCollectLog = function()
    local tail = {}
    local log = collect.log
    for i = math.max(1, #log - 11), #log do tail[#tail + 1] = log[i] end
    return { ok = collect.stats.ok, fail = collect.stats.fail, lines = #log, tail = tail }
end

do
    local run = 0
    local function startLootLoop()
        run = run + 1
        local mine = run
        local function wanted() return Toggles.BL_AutoLoot.Value or rt.assistOn() end
        if not wanted() then return end
        if not DataEvent then
            Library:Notify('Auto Loot unavailable: DataEvent missing')
            if Toggles.BL_AutoLoot.Value then Toggles.BL_AutoLoot:SetValue(false) end
            return
        end
        task.spawn(function()
            local warned = false
            while run == mine and wanted() do
                if getCharacter() and not rt.safety.active then
                    local called, err = pcall(lootOnce)
                    if not called and not warned then
                        warned = true
                        Library:Notify('Auto Loot error: ' .. tostring(err))
                    end
                end
                task.wait(Options.BL_LootInterval.Value)
            end
        end)
    end
    rt.restartLoot = startLootLoop
    Toggles.BL_AutoLoot:OnChanged(startLootLoop)
    onCleanup(function() run = run + 1 end)
end

-- ---------------- Fruits ----------------
UtilBox.fruit:AddSlider('BL_FruitInterval', { Text = 'Fruit Scan Interval (s)', Default = 3, Min = 1, Max = 30, Rounding = 0 })
UtilGrp:AddToggle('BL_AutoFruits', { Text = 'Auto Fruits', Default = false,
    -- Takes fruit that is in the world (ID + Active, the same objects the game's
    -- own click handler uses) by walking to it and sending PickUp. The game only
    -- lets you take it from under 8 studs, so the trip ends right on top of it.
    Tooltip = 'Walk to fruit and pick it up' })
UtilBox.fruit:AddToggle('BL_FruitRoam', { Text = 'Revisit Fruit Spots', Default = true,
    -- Every spot where a fruit was seen is remembered (and saved). When nothing
    -- is nearby, the nearest spot not visited for the respawn time is visited
    -- next. Fruit trees keep their place; the respawn time is a guess.
    Tooltip = 'Go back to spots where fruit was seen' })
UtilBox.fruit:AddSlider('BL_FruitRespawn', { Text = 'Fruit Respawn Guess (s)', Default = 180, Min = 30, Max = 1200, Rounding = 0 })
UtilBox.fruit:AddInput('BL_FruitPriority', { Default = 'Life Up, Chakra Fruit', Text = 'Fruits to take first (name contains)',
    Placeholder = 'Life Up, Chakra',
    Tooltip = 'Life Up Fruit and Chakra Fruit are item names in the game\'s own item list.' })

UtilBox.fruit:AddInput('BL_FruitNames', { Default = 'Apple, Orange, Banana, Mango, Pear, Life Up Fruit, Chakra Fruit, Fruit Of Forgetfulness', Text = 'Fruit names to take',
    Placeholder = 'Apple, Orange, ...',
    -- The game's own client script puts fruit into the world as objects with an
    -- ID, an Active flag and a Pickupable tag (it asks NearbyFruitsPlease about
    -- every 11 s; the true/false in your collect log means "none nearby"). Those
    -- objects are found here by name. The names come from the game's fruit table
    -- (GameManager.FruitRarity and the item list).
    Tooltip = 'Collect fruit lying in the world' })

-- Fruit that is in the world right now: the same objects the game's click handler uses (an ID value plus an Active flag, which the
-- loose-item registry already tracks), filtered by the fruit names and by the game's own ClearedToPickUp rule.
local function scanFruitObjects(origin, radius)
    ensureItemScan()
    local words = Pure.parseNameSet(Options.BL_FruitNames.Value)
    local out = {}
    for idValue in pairs(lootIds) do
        local holder = idValue.Parent
        if holder and holder.Parent then
            local realName = holder:GetAttribute('RealName') or holder.Name
            if Pure.nameHasAny(realName, words) then
                local flag = holder:FindFirstChild(BUILD.LootActiveName)
                local active = not (flag and flag:IsA('BoolValue') and flag.Value == false)
                local cleared = holder:FindFirstChild('ClearedToPickUp')
                local part = adorneeOf(holder)
                if active and part and Pure.clearedToPickUp(cleared and cleared.Value or nil, LocalPlayer.Name) then
                    local pos = part.Position
                    if (pos - origin).Magnitude <= radius then
                        out[#out + 1] = { inst = holder, part = part, x = pos.X, y = pos.Y, z = pos.Z }
                    end
                end
            end
        end
    end
    return out
end

-- Writes every pickable object (ID + Active) within 600 studs - fruit,
-- trinkets, quest rewards, mob drops - with its name, real name and
-- children, to YazuDumper/BL_DropProbe_<time>.txt. Press it right after a
-- kill or next to a fruit and paste the file back.
UtilBox.session:AddButton({ Text = 'Probe Drops and Fruits (write file)', Tooltip = 'Dump every pickable object nearby',
    Func = function()
        ensureItemScan()
        local _, _, root = getCharacter()
        if not root then Library:Notify('No living character') return end
        local lines, found = { 'drop probe at ' .. tostring(root.Position) .. ' time ' .. tostring(os.time()) }, 0
        for idValue in pairs(lootIds) do
            local holder = idValue.Parent
            local part = holder and adorneeOf(holder)
            if part and found < 300 then
                local dist = (part.Position - root.Position).Magnitude
                if dist <= 600 then
                    found = found + 1
                    local kids = {}
                    for _, child in ipairs(holder:GetChildren()) do
                        if #kids < 12 then
                            local okValue, value = pcall(function() return child.Value end)
                            kids[#kids + 1] = child.ClassName .. ':' .. child.Name .. (okValue and value ~= nil and ('=' .. tostring(value)) or '')
                        end
                    end
                    lines[#lines + 1] = string.format('%s [%s] real=%s %.0f studs | %s', holder:GetFullName(), holder.ClassName, tostring(holder:GetAttribute('RealName')), dist, table.concat(kids, ', '))
                end
            end
        end
        lines[#lines + 1] = 'pickable objects within 600 studs: ' .. found
        if type(writefile) ~= 'function' then
            print(table.concat(lines, '\n'))
            Library:Notify('Found ' .. found .. ' (writefile missing; printed to the console)')
            return
        end
        pcall(function() if type(isfolder) ~= 'function' or not isfolder('YazuDumper') then makefolder('YazuDumper') end end)
        local path = 'YazuDumper/BL_DropProbe_' .. tostring(os.time()) .. '.txt'
        local ok, err = pcall(writefile, path, table.concat(lines, '\n'))
        Library:Notify(ok and ('Found ' .. found .. ' pickable objects; saved ' .. path) or ('Write error: ' .. tostring(err)), 8)
    end })

local FRUIT_SPOT_FILE, FRUIT_SPOT_CAP = 'Yazu/bloodlines_fruit_spots.json', 600
rt.fruitSpots = {}
local fruitSpotsDirty, fruitSpotsSavedAt = false, 0

local function rememberFruitSpot(x, y, z)
    if not (Pure.isFinite(x) and Pure.isFinite(y) and Pure.isFinite(z)) then return nil end
    local key = Pure.spotKey(x, y, z)
    local spot = rt.fruitSpots[key]
    if spot then return spot end
    local count = 0
    for _ in pairs(rt.fruitSpots) do count = count + 1 end
    if count >= FRUIT_SPOT_CAP then return nil end
    spot = { x = x, y = y, z = z }
    rt.fruitSpots[key] = spot
    fruitSpotsDirty = true
    return spot
end

local function saveFruitSpots()
    if type(writefile) ~= 'function' then return false end
    local list = {}
    for _, spot in pairs(rt.fruitSpots) do list[#list + 1] = { spot.x, spot.y, spot.z } end
    local ok, json = pcall(function() return HttpService:JSONEncode(list) end)
    if not ok then return false end
    pcall(function() if type(isfolder) == 'function' and not isfolder('Yazu') then makefolder('Yazu') end end)
    fruitSpotsDirty = false
    return (pcall(writefile, FRUIT_SPOT_FILE, json))
end

do
    if type(readfile) == 'function' and type(isfile) == 'function' then
        local okFile, exists = pcall(isfile, FRUIT_SPOT_FILE)
        if okFile and exists then
            local okRead, body = pcall(readfile, FRUIT_SPOT_FILE)
            local okJson, data = false, nil
            if okRead then okJson, data = pcall(function() return HttpService:JSONDecode(body) end) end
            if okJson and type(data) == 'table' then
                for _, row in ipairs(data) do
                    if type(row) == 'table' and type(row[1]) == 'number' and type(row[2]) == 'number' and type(row[3]) == 'number' then
                        rememberFruitSpot(row[1], row[2], row[3])
                    end
                end
                fruitSpotsDirty = false
            end
        end
    end

    -- Revisit Fruit Spots is on by default and used to read nothing but the
    -- spots it had learned itself, which on a first run is an empty table: it
    -- said 'no fruit known yet' and roamed nowhere, for as long as you left it
    -- running. The surveyed tree positions were sitting in bloodlines_data.lua
    -- the whole time, unread by this file. They are seeded here so the roam has
    -- somewhere to go before it has learned anything.
    --
    -- Seeded, not substituted: rememberFruitSpot keys by rounded position, so
    -- a surveyed tree and a learned one at the same place collapse into one
    -- entry, and a learned spot the survey missed is kept.
    local survey = State.BloodlinesData and State.BloodlinesData.FruitTrees
    if type(survey) == 'table' then
        local seeded = 0
        for _, point in ipairs(survey) do
            if typeof(point) == 'Vector3' then
                if rememberFruitSpot(point.X, point.Y, point.Z) then seeded = seeded + 1 end
            end
        end
        if seeded > 0 then
            -- The survey is not the user's own data, so seeding it is not a
            -- reason to rewrite their file; a real visit marks it dirty again.
            -- rt.status does not exist this early in the file, so the count
            -- rides on rt itself and the fruit loop reads it from there.
            fruitSpotsDirty = false
            rt.fruitSeeded = seeded
        end
    end
end

local function shapeOf(value, depth)
    local t = typeof(value)
    if t == 'Instance' then return 'Instance(' .. value.ClassName .. ':' .. value.Name .. ')' end
    if t ~= 'table' then return t end
    if depth >= 2 then return 'table' end
    local parts, n = {}, 0
    for k, v in pairs(value) do
        n = n + 1
        if n <= 4 then parts[#parts + 1] = '[' .. shapeOf(k, depth + 1) .. ']=' .. shapeOf(v, depth + 1) end
    end
    return 'table{' .. table.concat(parts, ', ') .. (n > 4 and ', ...' or '') .. '} n=' .. n
end

-- Collects Instances and positions from whatever NearbyFruitsPlease returns (keys and values, depth <= 3).
local function parseFruits(result)
    local out, seen = {}, {}
    local function walk(value, depth)
        if depth > 3 then return end
        local t = typeof(value)
        if t == 'Instance' then
            if not seen[value] then
                seen[value] = true
                local part = adorneeOf(value)
                if part then out[#out + 1] = { inst = value, part = part, x = part.Position.X, y = part.Position.Y, z = part.Position.Z } end
            end
        elseif t == 'Vector3' then
            out[#out + 1] = { x = value.X, y = value.Y, z = value.Z }
        elseif t == 'CFrame' then
            local p = value.Position
            out[#out + 1] = { x = p.X, y = p.Y, z = p.Z }
        elseif t == 'table' then
            for k, v in pairs(value) do
                walk(k, depth + 1)
                walk(v, depth + 1)
            end
        end
    end
    walk(result, 0)
    return out
end

-- The instances the game itself is holding. v.myFruits and v.myTrinkets are
-- the lists its own harvest code keeps (1695 env section: 18 fruits, 3
-- trinkets), so what is nearby can be read without asking the server.
local function clientHeldItems()
    local v = clientState()
    if not v then return {} end
    local out = {}
    for _, field in ipairs({ BUILD.ClientFruits, BUILD.ClientTrinkets }) do
        local list = v[field]
        if type(list) == 'table' then
            for _, inst in ipairs(list) do
                if typeof(inst) == 'Instance' and inst.Parent then
                    local part = adorneeOf(inst)
                    if part then
                        local pos = part.Position
                        out[#out + 1] = { inst = inst, part = part, x = pos.X, y = pos.Y, z = pos.Z, source = field }
                    end
                end
            end
        end
    end
    return out
end

local function fruitPass(state)
    if not DataFunction then return end
    -- through the ledger, so the Methods tab records whether this action still answers
    local result = remoteInvoke(BUILD.FruitsFunction)
    local ok = result ~= nil
    if not ok then
        logCollect('fruits: call failed: ' .. tostring(result))
        return
    end
    local shape = shapeOf(result, 0)
    if shape ~= state.lastShape then
        state.lastShape = shape
        logCollect('fruits: return shape ' .. shape)
    end
    local list = parseFruits(result)
    -- The server's answer is a table of fruit objects, or false when none are near (your collect log shows "boolean"). The game's
    -- own script moves those objects into the world, so what can be picked up is found in the world, not in the answer.
    do
        local _, _, scanRoot = getCharacter()
        local scanned = scanRoot and scanFruitObjects(scanRoot.Position, 900) or {}
        if #scanned ~= state.scanCount then
            state.scanCount = #scanned
            logCollect('fruits: ' .. #scanned .. ' pickable fruit objects in the world')
        end
        local have = {}
        for _, fruit in ipairs(scanned) do have[fruit.inst] = true end
        for _, fruit in ipairs(list) do
            if fruit.inst and not have[fruit.inst] then scanned[#scanned + 1] = fruit; have[fruit.inst] = true end
        end
        -- Anything the game is already tracking and the name scan missed.
        local held = clientHeldItems()
        local addedFromClient = 0
        for _, item in ipairs(held) do
            if not have[item.inst] then
                scanned[#scanned + 1] = item
                have[item.inst] = true
                addedFromClient = addedFromClient + 1
            end
        end
        if addedFromClient ~= state.fromClient then
            state.fromClient = addedFromClient
            logCollect('fruits: ' .. addedFromClient .. ' more from the game\'s own myFruits / myTrinkets lists')
        end
        list = scanned
    end
    local shown = {}
    for _, fruit in ipairs(list) do
        if fruit.part then
            shown[#shown + 1] = fruit
            rememberFruitSpot(fruit.x, fruit.y, fruit.z)
        end
    end
    rt.fruits = shown
    local now = os.clock()
    local _, _, root = getCharacter()
    if not root then return end
    local origin = root.Position
    local range = Options.BL_AvoidRange.Value
    local pending, priority, crowded = {}, {}, 0
    local words = Pure.parseNameSet(Options.BL_FruitPriority.Value)
    for _, fruit in ipairs(list) do
        if fruit.inst and fruit.inst.Parent and not (cooldownUntil[fruit.inst] and now < cooldownUntil[fruit.inst]) then
            if rt.playerNear(Vector3.new(fruit.x, fruit.y, fruit.z), range) then
                crowded = crowded + 1
            else
                pending[#pending + 1] = fruit
                if Pure.nameHasAny(fruit.inst.Name, words) then priority[#priority + 1] = fruit end
            end
        end
    end
    local pick = Pure.pickNearest(#priority > 0 and priority or pending, origin.X, origin.Y, origin.Z)
    if not pick then
        if Toggles.BL_FruitRoam.Value then
            local spots = {}
            for _, spot in pairs(rt.fruitSpots) do
                if not rt.playerNear(Vector3.new(spot.x, spot.y, spot.z), range) then spots[#spots + 1] = spot end
            end
            local spot = Pure.pickFruitSpot(spots, now, origin.X, origin.Y, origin.Z, Options.BL_FruitRespawn.Value)
            if spot and rt.tryMove('fruit') then
                spot.visit = now
                rt.status.fruit = string.format('walking to a remembered spot (%d known)', #spots)
                travelTo('fruit', CFrame.new(Vector3.new(spot.x, spot.y + 4, spot.z)))
                rt.releaseMove('fruit')
            else
                if #spots > 0 then
                    rt.status.fruit = 'all remembered spots are waiting to respawn'
                elseif crowded > 0 then
                    rt.status.fruit = 'fruit near a player; skipped'
                elseif (rt.fruitSeeded or 0) > 0 then
                    rt.status.fruit = string.format('%d surveyed tree(s) known, all near a player right now', rt.fruitSeeded)
                else
                    rt.status.fruit = 'no fruit known yet'
                end
            end
        else
            rt.status.fruit = crowded > 0 and 'fruit near a player; skipped' or 'nothing nearby'
        end
        if fruitSpotsDirty and now - fruitSpotsSavedAt > 30 then fruitSpotsSavedAt = now saveFruitSpots() end
        return
    end
    if not rt.tryMove('fruit') then return end
    local parts = pickupParts(pick.inst)
    local done, used, why, method = false, 0, pickupShape(parts), nil
    if parts.click or parts.prompt or parts.touch then
        done, used, why, method = collectWithVerify('fruit', pick.inst, pick.part, parts,
            Options.BL_HarvestAttempts.Value, Options.BL_HarvestVerify.Value)
    end
    rt.releaseMove('fruit')
    if done then collect.stats.ok = collect.stats.ok + 1 else collect.stats.fail = collect.stats.fail + 1 end
    cooldownUntil[pick.inst] = os.clock() + (done and 60 or Options.BL_HarvestFailCooldown.Value)
    local spot = rememberFruitSpot(pick.x, pick.y, pick.z)
    if spot then spot.visit = os.clock() end
    rt.status.fruit = string.format('%s %s (%d ok, %d failed)', pick.inst.Name, done and 'taken' or 'failed', collect.stats.ok, collect.stats.fail)
    logCollect(string.format('fruit %s: %s after %d attempt(s) via %s (%s)', pick.inst.Name,
        done and 'OK' or 'FAILED', used, tostring(method or 'no method'), tostring(why)))
    if fruitSpotsDirty and now - fruitSpotsSavedAt > 30 then fruitSpotsSavedAt = now saveFruitSpots() end
end

do
    local run = 0
    Toggles.BL_AutoFruits:OnChanged(function()
        run = run + 1
        local mine = run
        if not Toggles.BL_AutoFruits.Value then return end
        if not DataFunction then
            Library:Notify('Auto Fruits unavailable: DataFunction missing')
            Toggles.BL_AutoFruits:SetValue(false)
            return
        end
        task.spawn(function()
            local state, warned = {}, false
            while run == mine and Toggles.BL_AutoFruits.Value do
                if getCharacter() and not rt.safety.active then
                    local called, err = pcall(fruitPass, state)
                    if not called and not warned then
                        warned = true
                        Library:Notify('Auto Fruits error: ' .. tostring(err))
                    end
                end
                task.wait(Options.BL_FruitInterval.Value)
            end
        end)
    end)
    onCleanup(function() run = run + 1 if fruitSpotsDirty then saveFruitSpots() end end)
end

UtilBox.session:AddButton({ Text = 'Save Collect Log', Func = saveCollectLog })

-- ================================================================
--  METHODS TAB
--  The ledger, shown. Nothing here acts on the game; it reports what the
--  features found out and writes it to disk.
-- ================================================================

MethodGrp:AddLabel('What works on this build', true)
local MethodVerdict = MethodGrp:AddLabel('nothing tried yet', true)
local MethodBody    = MethodGrp:AddLabel('', true)
local MethodTrail   = MethodGrp:AddLabel('', true)
MethodGrp:AddToggle('BL_MethodAutoSave', { Text = 'Save As It Changes', Default = true,
    Tooltip = 'Writes Yazu/bloodlines_methods.json after every method that works, so a crash does not lose it.' })
MethodGrp:AddToggle('BL_MethodShowTrail', { Text = 'Show the last attempts', Default = true })
MethodGrp:AddSlider('BL_MethodTrailLines', { Text = 'Lines of trail', Default = 10, Min = 3, Max = 40, Rounding = 0 })

local function methodText()
    local header = string.format('build %s%s', tostring(BUILD.PlaceVersion),
        ledger.loaded and '' or ' (no saved ledger read yet)')
    return Pure.ledgerReport(ledger.entries, header)
end

local function refreshMethods()
    local verdict = Pure.ledgerVerdict('pickup', PICKUP_METHOD_NAMES, ledger.entries)
    pcall(function() MethodVerdict:SetText('pickup: ' .. verdict) end)
    pcall(function() MethodBody:SetText(methodText()) end)
    if Toggles.BL_MethodShowTrail and Toggles.BL_MethodShowTrail.Value then
        local want = Options.BL_MethodTrailLines and Options.BL_MethodTrailLines.Value or 10
        local lines, trail = {}, ledger.trail
        for i = math.max(1, #trail - want + 1), #trail do lines[#lines + 1] = trail[i] end
        pcall(function() MethodTrail:SetText(table.concat(lines, '\n')) end)
    else
        pcall(function() MethodTrail:SetText('') end)
    end
end

MethodGrp:AddButton({ Text = 'Save the ledger', Func = function() ledgerSave(false) refreshMethods() end })
MethodGrp:AddButton({ Text = 'Load the ledger', Func = function() ledgerLoad(false) refreshMethods() end })
MethodGrp:AddButton({ Text = 'Copy the report', Func = function()
    if type(setclipboard) ~= 'function' then Library:Notify('setclipboard missing on this executor') return end
    setclipboard(methodText() .. '\n\n' .. table.concat(ledger.trail, '\n'))
    Library:Notify('Report copied')
end })
MethodGrp:AddButton({ Text = 'Forget what it learned', Func = function()
    ledger.entries = {}
    ledger.trail = {}
    ledger.dirty = true
    ledgerTrail('ledger cleared by hand')
    refreshMethods()
    Library:Notify('Ledger cleared; the next run starts the ladder from the top')
end })
MethodGrp:AddButton({ Text = 'Check what this executor has', Func = function()
    local names = { 'fireclickdetector', 'fireproximityprompt', 'firetouchinterest', 'getconnections',
                    'replicatesignal', 'writefile', 'readfile', 'isfile', 'makefolder', 'isfolder',
                    'setclipboard', 'hookmetamethod', 'getnamecallmethod', 'getgc', 'getupvalues',
                    'getscriptclosure', 'getprotos', 'getconstants', 'getsenv', 'getrawmetatable' }
    local have, missing = {}, {}
    for _, name in ipairs(names) do
        if capability(name) then have[#have + 1] = name else missing[#missing + 1] = name end
    end
    ledgerTrail('executor check: ' .. #have .. ' present, ' .. #missing .. ' missing')
    refreshMethods()
    Library:Notify(string.format('%s present. Missing: %s', tostring(#have),
        #missing > 0 and table.concat(missing, ', ') or 'nothing'), 10)
end })

do
    Toggles.BL_MethodAutoSave:OnChanged(function() ledger.autosave = Toggles.BL_MethodAutoSave.Value end)
    ledger.autosave = Toggles.BL_MethodAutoSave.Value
    local since = 0
    connect(RunService.Heartbeat, function(dt)
        since = since + dt
        if since < 1 then return end
        since = 0
        -- a broken label must never take the heartbeat down with it
        local ok, err = pcall(refreshMethods)
        if not ok then ledgerTrail('methods tab refresh failed: ' .. tostring(err)) end
    end)
    task.spawn(function()
        pcall(ledgerLoad, true)
        refreshMethods()
    end)
end

UtilGrp:AddToggle('BL_AntiAfk', { Text = 'Anti AFK', Default = false })

-- ---------------- session report ----------------
--  A periodic "what has this run earned" post, with the item tally. Zero Hub
--  keeps the same counters in its own session file; the difference here is
--  that the item names come from GameManager.Items through itemInfo, so each
--  line carries the game's own category.
do
    local function readData()
        local data = playerData()
        if not data then return nil, nil end
        return tonumber(rawget(data, 'Age')), tonumber(rawget(data, 'LifeForce'))
    end

    local function sessionStats()
        local age, life = readData()
        if dropSession.ageStart == nil and age then dropSession.ageStart = age end
        if dropSession.lifeStart == nil and life then dropSession.lifeStart = life end
        return {
            minutes = (os.time() - dropSession.started) / 60,
            items = dropSession.items,
            itemsBy = dropSession.itemsBy,
            deaths = dropSession.deaths,
            bosses = dropSession.bosses,
            ageGained = (age and dropSession.ageStart) and (age - dropSession.ageStart) or nil,
            lifeGained = (life and dropSession.lifeStart) and (life - dropSession.lifeStart) or nil,
        }
    end

    local function postReport(why)
        local request = dropRequestFn()
        if not request then
            ledgerRecord('report', 'post', false, 'no executor request function')
            return false, 'this executor has no request function'
        end
        local payload = Pure.sessionEmbed(sessionStats(), itemInfo, dropContext())
        if not payload then return false, 'nothing to report' end
        -- The response was being thrown away, so "sent" only ever meant
        -- the call did not throw. Discord answers 204 on a webhook it
        -- accepted and 4xx on one it did not, and that is the only part
        -- of delivery this machine can actually see.
        local ok, response = pcall(function()
            return request({ Url = dropWebhookUrl(), Method = 'POST',
                Headers = { ['Content-Type'] = 'application/json' },
                Body = httpEncode(payload) })
        end)
        dropSession.lastReport = os.clock()
        local status, body
        if ok and type(response) == 'table' then
            status = tonumber(response.StatusCode) or tonumber(response.Status)
            body = response.Body
        end
        local accepted = ok and status ~= nil and status >= 200 and status < 300
        local note
        if not ok then
            note = 'threw: ' .. tostring(response)
        elseif status == nil then
            note = 'sent, but this executor returned no status code'
        else
            note = 'HTTP ' .. tostring(status)
                .. (accepted and '' or (': ' .. tostring(body)))
        end
        ledgerRecord('report', 'post', accepted, note .. ' (' .. tostring(why) .. ')')
        return ok, note, status
    end

    State.BloodlinesSessionReport = postReport
    -- Published so a check run can read the same counters the webhook
    -- reports, instead of a second count that could disagree with it.
    State.BloodlinesSessionStats = sessionStats

    -- Deaths are worth counting because a run that earned a lot and died six
    -- times is not the same run as one that earned a lot and never did.
    local function watchHealth(char)
        local hum = char and char:FindFirstChildOfClass('Humanoid')
        if not hum then return end
        connect(hum.Died, function()
            dropSession.deaths = dropSession.deaths + 1
        end)
    end
    watchHealth(LocalPlayer.Character)
    connect(LocalPlayer.CharacterAdded, watchHealth)

    UtilBox.session:AddSlider('BL_HookReport', {
        Text = 'Session Report Every', Default = 0, Min = 0, Max = 240, Rounding = 0,
        Tooltip = 'Posts the running totals and the item tally to the same webhook as the drop feed.',
    })
    UtilBox.session:AddButton({ Text = 'Post Session Report Now', Func = function()
        local ok, err = postReport('by hand')
        Library:Notify(ok and 'Session report sent.' or ('Session report failed: ' .. tostring(err)), 6)
    end })
    UtilBox.session:AddButton({ Text = 'Reset Session Totals', Func = function()
        dropSession.started = os.time()
        dropSession.items = 0
        dropSession.itemsBy = {}
        dropSession.deaths = 0
        dropSession.bosses = {}
        dropSession.ageStart, dropSession.lifeStart = nil, nil
        Library:Notify('Session totals reset.', 4)
    end })

    task.spawn(function()
        while not Library.Unloaded do
            task.wait(20)
            local every = Options.BL_HookReport and Options.BL_HookReport.Value or 0
            if every and every > 0 then
                if dropSession.lastReport == 0 then dropSession.lastReport = os.clock() end
                if os.clock() - dropSession.lastReport >= every * 60 then
                    postReport('every ' .. every .. 'm')
                end
            end
        end
    end)
end

-- ---------------- drop feed UI ----------------
UtilBox.session:AddLabel('Drop webhook', true)
UtilBox.session:AddToggle('BL_DropFeed', { Text = 'Post drops to the webhook', Default = false,
    Tooltip = "When your held count of an item goes up, posts a 'Got <item>' embed with its icon and category, batched so a multi-drop is one message. Uses the webhook URL in the sniper's Alert tab." })
UtilBox.session:AddButton({ Text = 'Test the drop webhook', Func = function()
    local request = dropRequestFn()
    if not request then
        Library:Notify('This executor has no request function, so the drop feed cannot POST.', 6)
        return
    end
    local sample = { { name = 'Life Up Fruit', gained = 1, total = 1 } }
    local payload = Pure.dropEmbed(sample, itemInfo, dropContext())
    local ok, err = pcall(function()
        return request({ Url = dropWebhookUrl(), Method = 'POST',
            Headers = { ['Content-Type'] = 'application/json' },
            Body = httpEncode(payload) })
    end)
    Library:Notify(ok and 'Drop feed test sent. Check the channel.' or ('Drop feed failed: ' .. tostring(err)), 6)
end })
do
    local ok, virtualUser = pcall(game.GetService, game, 'VirtualUser')
    if ok and virtualUser then
        connect(LocalPlayer.Idled, function()
            if not Toggles.BL_AntiAfk.Value then return end
            virtualUser:CaptureController()
            virtualUser:ClickButton2(Vector2.new(0, 0))
        end)
    end
end

-- ================================================================
--  QUESTS
--  Mirrors the game's own dialogue flow (L6826-6832): GetQuestProgress(name) and, when the status is "Start",
--  StartQuest(name, 2). Quest names are not in the dump (they come from NPC dialogue modules at runtime), so they
--  are typed in or found with Discover Quest Names. Every status string the server returns is logged, because
--  only "Start" is known. UNVERIFIED in game: whether the server needs you near the quest giver (use Name@Npc).
-- ================================================================

AutoGrp:AddDropdown('BL_QuestMode', { Text = 'Quests To Run', Default = 'Starter set', Values = { 'Starter set', 'All discovered', 'Typed list' },
    -- Starter set: repeatable early quests from your dumps, checked against the
    -- live game. All discovered: every quest the game lists (except proposals).
    -- Typed list: only the names below. Names typed below are always added.
    Tooltip = 'Which quests to take' })
AutoGrp:AddInput('BL_QuestNames', { Default = '', Text = 'Extra quest names (optional)', Placeholder = 'Quest, Quest@Npc Name' })
AutoGrp:AddToggle('BL_QuestByReward', { Text = 'Best-paying quests first', Default = true,
    -- Orders the list by the rewards in the game's own quest table (fragments
    -- first). Not used for Typed list, which keeps your order. In All
    -- discovered, quests the game blocks from auto start are left out.
    Tooltip = 'Order quests by their reward' })
AutoGrp:AddSlider('BL_QuestMaxMinutes', { Text = 'Give Up After', Default = 10, Min = 0, Max = 60, Rounding = 0,
    -- Auto Quest follows one quest at a time. A quest whose goal needs something
    -- this script cannot do (a boss, an item) would block everything behind it,
    -- so after this time it is set aside for 30 minutes and the next quest is
    -- tried.
    Tooltip = 'Give up on a quest that cannot finish' })
AutoGrp:AddSlider('BL_QuestInterval', { Text = 'Quest Check Interval (s)', Default = 8, Min = 2, Max = 120, Rounding = 0 })
AutoGrp:AddToggle('BL_QuestBoards', { Text = 'Mission Boards First', Default = true,
    -- Auto Quest takes missions from the Mission Boards: goes to a board of your
    -- village, clicks it, travels to the yellow marker the server sends and
    -- fights there with Auto Farm (switched on for the mission). Boards that
    -- answer with a cooldown are skipped for that time, and the script walks to
    -- other boards it has seen. Untested in game.
    Tooltip = 'Take board missions before NPC quests' })
AutoGrp:AddToggle('BL_QuestNpc', { Text = 'Also Start NPC Quests', Default = false,
    -- NPC quests such as Samurai's Retribution are only started and then waited
    -- on: the script has no way to find or do their objectives, so it stands
    -- still until the give-up time. Off = Auto Quest works the mission boards
    -- only.
    Tooltip = 'Start NPC quests but do not run them' })
AutoGrp:AddInput('BL_MissionVillage', { Default = '', Text = 'Mission village (empty = my own)', Placeholder = 'Rain, Sorythia, ...',
    Tooltip = 'Boards only give missions to members of their village. Empty: the village the server lists for you (GetPlayerList).' })
AutoGrp:AddSlider('BL_MissionMaxMinutes', { Text = 'Give Up After', Default = 6, Min = 0, Max = 20, Rounding = 0 })
AutoGrp:AddToggle('BL_AutoQuest', { Text = 'Auto Quest', Default = false,
    -- Mission boards (if on), then NPC quests: GetQuestProgress for each listed
    -- quest and StartQuest when the status is Start. Statuses are logged.
    -- Untested in game.
    Tooltip = 'Accept quests and turn them in' })

AutoGrp:AddToggle('BL_QuestAssist', { Text = 'Grip And Loot On Quests', Default = true,
    -- While Auto Quest is on, the Auto Grip and Auto Loot loops run even when
    -- their own toggles are off. Pair it with Auto Farm for kill quests.
    Tooltip = 'Grip and loot during quests anyway' })
local function assistChanged()
    if rt.restartGrip then rt.restartGrip() end
    if rt.restartLoot then rt.restartLoot() end
end
Toggles.BL_AutoQuest:OnChanged(assistChanged)
Toggles.BL_QuestAssist:OnChanged(assistChanged)

local questLog = {}
local progressLabel = AutoGrp:AddLabel('Progress: idle', true)
rt.status = { quest = 'idle', farm = 'idle', fruit = 'idle', avoid = 'idle', started = 0, finished = 0 }
local function logQuest(text)
    rt.status.quest = text
    questLog[#questLog + 1] = string.format('%.3f %s', os.clock(), text)
    if #questLog > 2000 then table.remove(questLog, 1) end
end

-- Dialog NPC position: the loaded model when there is one, otherwise the position recorded in the dump.
local function dialogNpcCFrame(name)
    for _, child in ipairs(workspace:GetChildren()) do
        if child.Name == name and child:IsA('Model') and npcKind(child) == BUILD.NPCDialog then
            local cf = pivotOf(child)
            if cf then return cf end
        end
    end
    for _, seed in ipairs(BUILD.Seeds.npcs) do
        if seed.name == name then return CFrame.new(Vector3.new(seed.x, seed.y, seed.z)) end
    end
    return nil
end

-- Reads the game's own NPC table (the same module the Discover button reads) once per Refresh. Empty when it cannot be read.
local questIndexCache
local function questIndex(refresh)
    if questIndexCache and not refresh then return questIndexCache end
    local index = {}
    if type(getloadedmodules) == 'function' then
        local okModules, modules = pcall(getloadedmodules)
        if okModules and type(modules) == 'table' then
            for _, module in ipairs(modules) do
                local ok, data = pcall(require, module)
                if ok and type(data) == 'table' and type(rawget(data, 'NPC')) == 'table' then
                    local found = Pure.questIndex(data.NPC, 30000)
                    if #found > #index then index = found end
                end
            end
        end
    end
    questIndexCache = index
    return index
end

-- The game's own quest definitions (rewards, BlockAutoStart, dialogue), read from the module that holds GameManager.Quests.
local questDefsCache
local function questDefs()
    if questDefsCache then return questDefsCache end
    local defs, count = {}, 0
    if type(getloadedmodules) == 'function' then
        local okModules, modules = pcall(getloadedmodules)
        if okModules and type(modules) == 'table' then
            for _, module in ipairs(modules) do
                local ok, data = pcall(require, module)
                if ok and type(data) == 'table' and type(rawget(data, 'Quests')) == 'table' then
                    for name, def in pairs(data.Quests) do
                        if type(name) == 'string' and type(def) == 'table' then defs[name] = def count = count + 1 end
                    end
                    if count > 0 then break end
                end
            end
        end
    end
    if count > 0 then questDefsCache = defs end
    return defs
end

local function activeQuestList()
    local mode = Options.BL_QuestMode.Value
    local list = Pure.questPlan(mode, Pure.parseQuestList(Options.BL_QuestNames.Value), BUILD.StarterQuests, questIndex(false))
    local defs = questDefs()
    if next(defs) then
        list = Pure.questOrder(list, defs, Toggles.BL_QuestByReward.Value and mode ~= 'Typed list', mode == 'All discovered')
    end
    return list
end

local function questHint(name)
    local def = questDefs()[name]
    local text = def and (def.OngoingResponse or def.StartResponse)
    if type(text) ~= 'string' then return nil end
    return (string.gsub(string.gsub(text, '<[^>]+>', ''), '%s+', ' '))
end

AutoGrp:AddButton({ Text = 'Show Quest List', Func = function()
    local index = questIndex(true)
    local list = activeQuestList()
    local names = {}
    for i, e in ipairs(list) do names[i] = e.quest .. (e.npc and ('@' .. e.npc) or '') end
    Library:Notify(string.format('%d quests found in the game, %d will run (%s): %s', #index, #list, Options.BL_QuestMode.Value,
        #names > 0 and table.concat(names, ', ') or 'none'), 15)
end })

-- One quest at a time, in the order of the list, paced like the game's own dialogue:
--   nothing running  -> probe the listed quests in order (at most 3 per pass); the first "Start" one is travelled to (if an NPC is
--                       given), waited on for QuestPaceSeconds, then GetQuestProgress + StartQuest, and becomes the current quest
--   a quest running  -> only that one is probed; "Ongoing" waits, a "Finished..." answer is completed the way the game does and
--                       the quest rests for QuestRepeatAfter seconds before it can be looked at again
-- UNVERIFIED in game: that probing an unrelated quest from far away is accepted; that StartQuest needs no NPC dialogue first.
local function probeQuest(name)
    local ok, status, extra = pcall(function() return DataFunction:InvokeServer(BUILD.QuestProgressAction, name, BUILD.QuestProbeArg) end)
    if ledgerRecord then ledgerRecord('datafunction', tostring(BUILD.QuestProgressAction), ok and status ~= nil, ok and ('status ' .. tostring(status)) or 'call error') end
    logQuest(string.format('%s probe -> ok=%s status=%s extra=%s', name, tostring(ok), tostring(status), tostring(extra)))
    return ok, status
end

-- ---------- Mission Boards ----------
-- Flow (recorder logs): click Workspace.Mission Boards.<board>.Mission.ClickDetector -> the server answers with
-- addMissionMarker + 'Mission Assigned' -> go to the marker (the boss spawns when you get close) -> kill it ->
-- 'Mission Completed Successfully!'. A mission that is not reached in time ends with 'Mission Failed!' (about 66 s in one log).
-- UNVERIFIED in game: that fireclickdetector is accepted, that every mission is a kill mission, the time limit and the repeat delay.
rt.mission = {}
if DataEvent then
    connect(DataEvent.OnClientEvent, function(kind, a)
        local what, extra = Pure.missionClassify(kind, a)
        local m = rt.mission
        if what == 'marker' and typeof(a) == 'Vector3' then
            m.marker, m.markerAt = a, os.clock()
        elseif what == 'clear' then
            m.clearedAt = os.clock()
        elseif what == 'completed' or what == 'failed' then
            m.result, m.resultAt = what, os.clock()
        elseif what == 'wrongVillage' or what == 'busy' or what == 'cooldown' then
            m.refusal, m.refusalMinutes = what, extra
        end
    end)
end

-- Boards by village. The Village attribute on the board or its Mission part comes from the old dump comment (BUILD.MissionModelName);
-- the server's own refusal ("You need to join the Village ...") is the safety net when it is missing.
local BOARD_FILE = 'Yazu/bloodlines_boards.json'
rt.boardSpots = {}   -- village (lower case) -> { x, y, z }
local function loadBoardSpots()
    if type(readfile) ~= 'function' or type(isfile) ~= 'function' then return end
    local okFile, exists = pcall(isfile, BOARD_FILE)
    if not (okFile and exists) then return end
    local okRead, body = pcall(readfile, BOARD_FILE)
    local okJson, data = false, nil
    if okRead then okJson, data = pcall(function() return HttpService:JSONDecode(body) end) end
    if okJson and type(data) == 'table' then
        for village, v in pairs(data) do
            if type(village) == 'string' and type(v) == 'table' and Pure.isFinite(v.x) and Pure.isFinite(v.y) and Pure.isFinite(v.z) then
                rt.boardSpots[village] = { x = v.x, y = v.y, z = v.z }
            end
        end
    end
end
loadBoardSpots()
local function saveBoardSpots()
    if type(writefile) ~= 'function' then return end
    local ok, json = pcall(function() return HttpService:JSONEncode(rt.boardSpots) end)
    if not ok then return end
    pcall(function() if type(isfolder) == 'function' and not isfolder('Yazu') then makefolder('Yazu') end end)
    pcall(writefile, BOARD_FILE, json)
end

-- Cooldowns and every board ever seen survive toggling Auto Quest and restarting the script (real time, so os.time()).
-- Recording bl_1796517018: the board answered "come back in 42 minutes" three times in 75 s because a restarted loop forgot it.
local BOARD_STATE_FILE = 'Yazu/bloodlines_board_state.json'
rt.boardCool = {}    -- board id -> epoch seconds until it may be clicked again
rt.knownBoards = {}  -- board id -> { x, y, z }
local function saveBoardState()
    if type(writefile) ~= 'function' then return end
    local ok, json = pcall(function() return HttpService:JSONEncode({ cool = rt.boardCool, known = rt.knownBoards }) end)
    if not ok then return end
    pcall(function() if type(isfolder) == 'function' and not isfolder('Yazu') then makefolder('Yazu') end end)
    pcall(writefile, BOARD_STATE_FILE, json)
end
do
    if type(readfile) == 'function' and type(isfile) == 'function' then
        local okFile, exists = pcall(isfile, BOARD_STATE_FILE)
        if okFile and exists then
            local okRead, body = pcall(readfile, BOARD_STATE_FILE)
            local okJson, data = false, nil
            if okRead then okJson, data = pcall(function() return HttpService:JSONDecode(body) end) end
            if okJson and type(data) == 'table' then
                local nowEpoch = os.time()
                for id, untilEpoch in pairs(type(data.cool) == 'table' and data.cool or {}) do
                    if type(id) == 'string' and Pure.isFinite(untilEpoch) and untilEpoch > nowEpoch then rt.boardCool[id] = untilEpoch end
                end
                for id, v in pairs(type(data.known) == 'table' and data.known or {}) do
                    if type(id) == 'string' and type(v) == 'table' and Pure.isFinite(v.x) and Pure.isFinite(v.y) and Pure.isFinite(v.z) then
                        rt.knownBoards[id] = { x = v.x, y = v.y, z = v.z }
                    end
                end
            end
        end
    end
end

local function missionBoards()
    local list = {}
    local folder = workspace:FindFirstChild(BUILD.MissionBoards)
    if not folder then return list end
    local changed = false
    for _, board in ipairs(folder:GetChildren()) do
        local mission = board:FindFirstChild(BUILD.MissionModelName)
        local detector = mission and mission:FindFirstChildOfClass('ClickDetector')
        local cf = pivotOf(board)
        if detector and cf then
            local p = cf.Position
            local village = (mission and mission:GetAttribute('Village')) or board:GetAttribute('Village')
            if type(village) ~= 'string' then village = nil end
            list[#list + 1] = { id = board.Name .. '@' .. math.floor(p.X) .. ',' .. math.floor(p.Z), board = board, detector = detector, cf = cf,
                x = p.X, y = p.Y, z = p.Z, village = village }
            local id = list[#list].id
            if not rt.knownBoards[id] then rt.knownBoards[id] = { x = p.X, y = p.Y, z = p.Z } rt.boardsChanged = true end
            if village and village ~= '' then
                local key = string.lower(village)
                local known = rt.boardSpots[key]
                if not known or (known.x - p.X) ^ 2 + (known.z - p.Z) ^ 2 > 100 then
                    rt.boardSpots[key] = { x = p.X, y = p.Y, z = p.Z }
                    changed = true
                end
            end
        end
    end
    if changed then saveBoardSpots() end
    if rt.boardsChanged then rt.boardsChanged = false saveBoardState() end
    return list
end

-- The player's own village: the override box, else GetPlayerList (the entry keyed by my user id has Village; bl_1796515563).
local function myVillage(state)
    local typed = Options.BL_MissionVillage and Options.BL_MissionVillage.Value or ''
    if typed ~= '' then return typed end
    local now = os.clock()
    if state.village and now - (state.villageAt or 0) < 120 then return state.village end
    local list = remoteInvoke('GetPlayerList')
    local ok = list ~= nil
    local found = ok and Pure.villageOf(list, LocalPlayer.UserId) or nil
    if found then
        if found ~= state.village then logQuest('my village is ' .. found) end
        state.village, state.villageAt = found, now
    end
    return state.village
end

-- Location parts sit in a folder: Workspace.Locations.<Village name> (click path in bl_1796515563). Their height is not the ground height
-- (a village part at y 405, the player at y -34), so the way down is a raycast. UNVERIFIED in game.
local function travelToVillage(state, village)
    local spot = rt.boardSpots[string.lower(village)]
    local target
    if spot then
        target = Vector3.new(spot.x, spot.y + 3, spot.z)
    else
        local folder = workspace:FindFirstChild('Locations')
        local part
        if folder then
            for _, child in ipairs(folder:GetChildren()) do
                if Pure.villageMatches(child.Name, village) and child:IsA('BasePart') then part = child break end
            end
        end
        if not part then return false, 'no location part for ' .. village end
        local p = part.Position
        rt.streamAround(p, 3)
        local ground
        pcall(function()
            local hit = workspace:Raycast(Vector3.new(p.X, p.Y, p.Z), Vector3.new(0, -3000, 0))
            if hit and hit.Position then ground = hit.Position end
        end)
        target = ground and (ground + Vector3.new(0, 4, 0)) or p
    end
    if not rt.tryMove('quest') then return false, 'busy moving' end
    travelTo('quest', CFrame.new(target))
    rt.releaseMove('quest')
    return true
end

-- Recording bl_1796517876: three mission fights ended knocked out, and each knock-out cost 10 life force (NewLifeForce 90, 80, 70) with a
-- 100 HP character taking 16 to 20 per hit. While a mission runs Auto Safety is forced on with a higher floor; both are handed back.
local function missionFarm(on, state)
    local farm = Toggles.BL_AutoFarm
    if on then
        rt.missionActive = true
        if state.farmWas == nil then state.farmWas = farm.Value end
        if not farm.Value then farm:SetValue(true) end
        if state.safetyWas == nil then
            state.safetyWas = { on = Toggles.BL_AutoSafety.Value, enter = Options.BL_SafeEnterHP.Value, exit = Options.BL_SafeExitHP.Value }
            if not Toggles.BL_AutoSafety.Value then Toggles.BL_AutoSafety:SetValue(true) end
            if Options.BL_SafeEnterHP.Value < 60 then Options.BL_SafeEnterHP:SetValue(60) end
            if Options.BL_SafeExitHP.Value < 90 then Options.BL_SafeExitHP:SetValue(90) end
        end
    else
        rt.missionActive = false
        if state.farmWas == false and farm.Value then farm:SetValue(false) end
        state.farmWas = nil
        if state.safetyWas then
            local was = state.safetyWas
            state.safetyWas = nil
            Options.BL_SafeEnterHP:SetValue(was.enter)
            Options.BL_SafeExitHP:SetValue(was.exit)
            if not was.on and Toggles.BL_AutoSafety.Value then Toggles.BL_AutoSafety:SetValue(false) end
        end
    end
end

local function missionEnd(state, why, backoff)
    logQuest('mission ended: ' .. why)
    missionFarm(false, state)
    state.mission = nil
    state.mrest = os.clock() + backoff
    rt.status.quest = 'mission ' .. why
end

-- The game keeps the marker of a running mission as workspace.Debris.MissionContainer (a Part at the marker position, destroyed by
-- clearMissionMarkers; client script L15849). That is how a mission started before this script looked is found again.
local function activeMissionMarker()
    local debris = workspace:FindFirstChild('Debris')
    if not debris then return nil end
    for _, child in ipairs(debris:GetChildren()) do
        if child.Name == 'MissionContainer' and child:IsA('BasePart') then
            local p = child.Position
            if Pure.isFinite(p.X) and Pure.isFinite(p.Y) and Pure.isFinite(p.Z) then return p end
        end
    end
    return nil
end

local function missionResume(state, marker, why)
    rt.mission = { marker = marker, markerAt = os.clock() }
    state.mission = { phase = 'fight', since = os.clock(), board = state.mission and state.mission.board or 'resumed', marker = marker }
    missionFarm(true, state)
    logQuest(string.format('%s; resuming the running mission, marker at %d, %d, %d', why, marker.X, marker.Y, marker.Z))
    rt.status.quest = 'mission: resumed'
end

-- Returns true while a mission owns this pass (NPC quests wait).
local function missionPass(state)
    if not (Toggles.BL_QuestBoards and Toggles.BL_QuestBoards.Value) then
        if state.mission then missionEnd(state, 'switched off', 0) end
        return false
    end
    local now = os.clock()
    local ms = state.mission
    if not ms then
        if now < (state.mrest or 0) then return false end
        -- a mission is already running (started earlier, or given up on by the timer): finish it, do not ask the board again
        local running = activeMissionMarker()
        if running then
            missionResume(state, running, 'the game still shows a mission marker')
            return true
        end
        if type(fireclickdetector) ~= 'function' then
            if not state.noClick then
                state.noClick = true
                Library:Notify('Mission boards need fireclickdetector, which this executor lacks')
            end
            return false
        end
        state.boardSkip = state.boardSkip or {}
        local _, _, root = getCharacter()
        if not root then return false end
        local o = root.Position
        local village = myVillage(state)
        local skip = {}
        for id, untilClock in pairs(state.boardSkip) do skip[id] = untilClock end
        local epoch = os.time()
        for id, untilEpoch in pairs(rt.boardCool) do
            if untilEpoch > epoch then
                local untilClock = now + (untilEpoch - epoch)
                if untilClock > (skip[id] or 0) then skip[id] = untilClock end
            else
                rt.boardCool[id] = nil
            end
        end
        local pick = Pure.pickBoard(missionBoards(), skip, now, o.X, o.Y, o.Z, village)
        if not pick then
            -- no loaded board is usable: walk to the nearest board seen before that is not cooling down (streaming loads it on arrival)
            local loaded = {}
            for _, b in ipairs(missionBoards()) do loaded[b.id] = true end
            local bestId, bestD, soonest
            for id, spot in pairs(rt.knownBoards) do
                local left = skip[id] and (skip[id] - now) or 0
                if left > 0 then
                    if not soonest or left < soonest then soonest = left end
                elseif not loaded[id] then
                    local d = (spot.x - o.X) ^ 2 + (spot.z - o.Z) ^ 2
                    if not bestD or d < bestD then bestId, bestD = id, d end
                end
            end
            state.knownTrips = state.knownTrips or {}
            local trip = bestId and state.knownTrips[bestId] or nil
            if bestId and (not trip or now - trip.at > 600) then trip = { n = 0, at = now } end
            if bestId and trip.n < 2 and rt.tryMove('quest') then
                trip.n = trip.n + 1
                state.knownTrips[bestId] = trip
                local spot = rt.knownBoards[bestId]
                rt.streamAround(Vector3.new(spot.x, spot.y, spot.z), 3)
                travelTo('quest', CFrame.new(Vector3.new(spot.x, spot.y + 3, spot.z)))
                rt.releaseMove('quest')
                logQuest(string.format('no usable board loaded; went to the known board %s (try %d)', bestId, trip.n))
                state.mrest = now + BUILD.QuestPaceSeconds * 2
                return false
            end
            if soonest and not bestId then
                logQuest(string.format('every known mission board is cooling down; the next is ready in %d min', math.ceil(soonest / 60)))
                rt.status.quest = string.format('boards cooling down (next in %d min)', math.ceil(soonest / 60))
                state.mrest = now + math.min(120, math.max(15, soonest))
                return false
            end
        end
        local pickIsMine = pick and village and pick.village and Pure.villageMatches(pick.village, village)
        if (not pick or (not pickIsMine and village and rt.boardSpots[string.lower(village)])) and village then
            -- my village's board is not loaded: go to the village and look again on the next pass
            state.trips = state.trips or {}
            local trips = state.trips[village] or { n = 0, at = now }
            if now - trips.at > 600 then trips = { n = 0, at = now } end
            if trips.n < 3 then
                trips.n = trips.n + 1
                state.trips[village] = trips
                local ok, why = travelToVillage(state, village)
                logQuest(string.format('going to %s for its mission board (try %d): %s', village, trips.n, ok and 'ok' or tostring(why)))
                state.mrest = now + BUILD.QuestPaceSeconds * 2
                return false
            end
        end
        if not pick then
            if not state.warnedBoard then
                state.warnedBoard = true
                logQuest('no usable mission board is loaded (village ' .. tostring(village) .. '); looking again in 60 s')
            end
            state.mrest = now + 60
            return false
        end
        state.warnedBoard = nil
        if not rt.tryMove('quest') then return false end
        local near, whoNear = rt.playerNear(pick.cf.Position, Options.BL_AvoidRange.Value)
        if near then
            rt.releaseMove('quest')
            logQuest(string.format('%s is near the mission board; trying again in 20 s', tostring(whoNear)))
            state.mrest = now + 20
            return false
        end
        travelTo('quest', pick.cf + Vector3.new(0, 3, 0))
        rt.releaseMove('quest')
        task.wait(BUILD.QuestPaceSeconds)
        if rt.questRun ~= state.run or not Toggles.BL_AutoQuest.Value then return true end   -- a restarted loop owns the boards now
        rt.mission = {}
        local ok = pcall(fireclickdetector, pick.detector)
        logQuest(string.format('clicked mission board %s (village %s) -> ok=%s', pick.id, tostring(pick.village), tostring(ok)))
        state.mission = { phase = 'clicked', since = os.clock(), board = pick.id }
        rt.status.quest = 'mission: asking the board'
        return true
    end

    local m = rt.mission
    ms.marker, ms.result, ms.refusal = m.marker, m.result, m.refusal
    local act = Pure.missionNext(ms, now, { assignWait = BUILD.MissionAssignWait, maxSeconds = Options.BL_MissionMaxMinutes.Value * 60 })
    if act == 'wait' then return true end
    if act == 'refused' and ms.refusal == 'busy' then
        -- "You already have a mission!": carry on with that one
        local running = activeMissionMarker()
        if running then
            missionResume(state, running, 'the board says I already have a mission')
            return true
        end
        logQuest('the board says I already have a mission, but no marker is on screen; skipping boards for 90 s')
    end
    if act == 'refused' then
        local wait
        if ms.refusal == 'wrongVillage' then wait = 1800
        elseif ms.refusal == 'cooldown' then wait = math.ceil((m.refusalMinutes or 30) * 60) + 10
        else wait = 90 end
        state.boardSkip[ms.board] = now + wait
        if ms.refusal == 'cooldown' or ms.refusal == 'wrongVillage' then rt.boardCool[ms.board] = os.time() + wait saveBoardState() end
        missionEnd(state, string.format('the board refused (%s); skipping it for %d min', ms.refusal, math.ceil(wait / 60)), 5)
        return true
    end
    if act == 'noassign' then
        state.boardSkip[ms.board] = now + 120
        missionEnd(state, 'board gave no mission (will try another board or later)', 15)
        return true
    end
    if act == 'finish' then
        if ms.result == 'completed' then rt.status.finished = rt.status.finished + 1 end
        missionEnd(state, tostring(ms.result), ms.result == 'completed' and 5 or 30)
        return true
    end
    if act == 'timeout' then
        missionEnd(state, 'gave up after ' .. Options.BL_MissionMaxMinutes.Value .. ' min', 120)
        return true
    end
    local _, _, root = getCharacter()
    if not root then return true end
    if act == 'travel' then
        ms.phase, ms.since = 'fight', now
        if rt.tryMove('quest') then
            travelTo('quest', CFrame.new(ms.marker + Vector3.new(0, 3, 0)))
            rt.releaseMove('quest')
        end
        missionFarm(true, state)
        logQuest(string.format('mission assigned; marker at %d, %d, %d; fighting there', ms.marker.X, ms.marker.Y, ms.marker.Z))
        rt.status.quest = 'mission: at the marker'
        return true
    end
    -- fight: Auto Farm does the killing; come back if it wandered off
    if ms.marker and (root.Position - ms.marker).Magnitude > BUILD.MissionStayRadius and rt.tryMove('quest') then
        travelTo('quest', CFrame.new(ms.marker + Vector3.new(0, 3, 0)))
        rt.releaseMove('quest')
    end
    rt.status.quest = string.format('mission: fighting (%d s)', math.floor(now - ms.since))
    return true
end

local function questPass(state)
    if missionPass(state) then return end
    if Toggles.BL_QuestBoards.Value and not Toggles.BL_QuestNpc.Value then
        -- boards only: NPC quests have no objective driver in this script (it would start one and then stand still)
        if not state.mission then rt.status.quest = rt.status.quest or 'waiting for a mission board' end
        return
    end
    local list = activeQuestList()
    if #list == 0 then
        if not state.warned then
            state.warned = true
            Library:Notify('Auto Quest: no quests to run (mode ' .. tostring(Options.BL_QuestMode.Value) .. '); use Show Quest List')
        end
        return
    end
    state.rest = state.rest or {}
    state.starts = state.starts or {}
    local now = os.clock()

    if state.current then
        local ok, status = probeQuest(state.current)
        if not ok then return end
        if status == BUILD.QuestStatusOngoing then
            if Pure.questExpired(state.currentSince, now, Options.BL_QuestMaxMinutes.Value * 60) then
                logQuest(string.format('%s is still Ongoing after %d min; setting it aside for 30 min and moving on', state.current, Options.BL_QuestMaxMinutes.Value))
                state.rest[state.current] = now + 1800
                state.current, state.currentSince = nil, nil
            end
            return
        end
        if Pure.questFinished(status, BUILD.QuestFinishedPrefix) then
            remoteInvoke(BUILD.QuestProgressAction, state.current)
            logQuest(state.current .. ' finished (' .. tostring(status) .. ')')
            rt.status.finished = rt.status.finished + 1
            state.rest[state.current] = now + BUILD.QuestRepeatAfter
        else
            logQuest(state.current .. ' is no longer Ongoing (' .. tostring(status) .. '); released')
        end
        state.current = nil
        return
    end

    local probes = 0
    for _, entry in ipairs(list) do
        if not Toggles.BL_AutoQuest.Value or probes >= 3 then return end
        if (state.rest[entry.quest] or 0) <= now then
            probes = probes + 1
            local ok, status = probeQuest(entry.quest)
            if ok and status == BUILD.QuestStatusStart then
                if not Pure.startAllowed(state.starts, os.clock(), 3600, BUILD.QuestMaxStartsPerHour) then
                    if not state.capped then
                        state.capped = true
                        Library:Notify('Auto Quest: start limit reached for this hour')
                    end
                    return
                end
                if entry.npc and rt.tryMove('quest') then
                    local cf = dialogNpcCFrame(entry.npc)
                    local near, whoNear = false, nil
                    if cf then near, whoNear = rt.playerNear(cf.Position, Options.BL_AvoidRange.Value) end
                    if near then
                        rt.releaseMove('quest')
                        logQuest(string.format('%s: %s is near %s; trying again in 20 s', entry.quest, tostring(whoNear), entry.npc))
                        state.rest[entry.quest] = now + 20
                        return
                    end
                    if cf then
                        travelTo('quest', cf + Vector3.new(0, 3, 0))
                    else
                        logQuest('no position known for NPC ' .. entry.npc)
                    end
                    rt.releaseMove('quest')
                end
                task.wait(BUILD.QuestPaceSeconds)
                if not Toggles.BL_AutoQuest.Value then return end
                remoteInvoke(BUILD.QuestProgressAction, entry.quest)
                local started = remoteInvoke(BUILD.QuestStartAction, entry.quest, BUILD.QuestStartArg)
                local ok2 = started ~= nil
                logQuest(string.format('%s StartQuest -> ok=%s', entry.quest, tostring(ok2)))
                state.starts[#state.starts + 1] = os.clock()
                rt.status.started = rt.status.started + 1
                state.current, state.currentSince = entry.quest, os.clock()
                local hint = questHint(entry.quest)
                if hint then logQuest(entry.quest .. ' - the game says: ' .. hint) end
                return
            elseif ok and status == BUILD.QuestStatusOngoing then
                state.current, state.currentSince = entry.quest, os.clock()
                logQuest(entry.quest .. ' already Ongoing; following it')
                return
            elseif ok and Pure.questFinished(status, BUILD.QuestFinishedPrefix) then
                state.rest[entry.quest] = now + BUILD.QuestRepeatAfter
            elseif ok then
                logQuest(entry.quest .. ' answered ' .. tostring(status) .. '; resting 5 min')
                state.rest[entry.quest] = now + 300
            end
            task.wait(BUILD.QuestPaceSeconds / 4)
        end
    end
end

do
    local run = 0
    Toggles.BL_AutoQuest:OnChanged(function()
        run = run + 1
        local mine = run
        if rt.missionState then
            -- hand Auto Farm back to how it was, even when the old loop is stuck inside a wait
            missionFarm(false, rt.missionState)
            rt.missionState.mission = nil
        end
        if not Toggles.BL_AutoQuest.Value then return end
        if not DataFunction then
            Library:Notify('Auto Quest unavailable: DataFunction missing')
            Toggles.BL_AutoQuest:SetValue(false)
            return
        end
        task.spawn(function()
            local state, warnedError = { run = mine }, false
            rt.questRun = mine
            rt.missionState = state
            while run == mine and Toggles.BL_AutoQuest.Value do
                if getCharacter() and not rt.safety.active then
                    local called, err = pcall(questPass, state)
                    if not called and not warnedError then
                        warnedError = true
                        Library:Notify('Auto Quest error: ' .. tostring(err))
                    end
                end
                task.wait(state.mission and 2 or Options.BL_QuestInterval.Value)
            end
            missionFarm(false, state)
        end)
    end)
    onCleanup(function()
        run = run + 1
        if rt.missionState then missionFarm(false, rt.missionState) end
    end)
end

local function ensureFolder()
    local folder = 'YazuDumper'
    pcall(function() if type(isfolder) ~= 'function' or not isfolder(folder) then makefolder(folder) end end)
    return folder
end

-- Walks every loaded ModuleScript table for keys or string values mentioning "quest".
local function discoverQuests()
    if type(getloadedmodules) ~= 'function' then
        Library:Notify('getloadedmodules missing on this executor')
        return
    end
    local lines, candidates, order = {}, {}, {}
    local nodes = 0
    local function addCandidate(name)
        if type(name) == 'string' and name ~= '' and #name <= 60 and not candidates[name] and #order < 60 then
            candidates[name] = true
            order[#order + 1] = name
        end
    end
    local function walk(value, path, depth, seen)
        if depth > 5 or nodes > 20000 or seen[value] then return end
        seen[value] = true
        for k, v in pairs(value) do
            nodes = nodes + 1
            local keyText = tostring(k)
            local isQuestKey = string.find(string.lower(keyText), 'quest', 1, true) ~= nil
            if type(v) == 'string' and (isQuestKey or string.find(string.lower(v), 'quest', 1, true)) then
                lines[#lines + 1] = path .. '.' .. keyText .. ' = ' .. v
                if isQuestKey then addCandidate(v) end
            elseif isQuestKey and #lines < 400 then
                lines[#lines + 1] = path .. '.' .. keyText .. ' (' .. typeof(v) .. ')'
                if type(v) == 'table' then
                    for innerKey in pairs(v) do addCandidate(innerKey) end
                end
            end
            if type(v) == 'table' then walk(v, path .. '.' .. keyText, depth + 1, seen) end
        end
    end
    local okModules, modules = pcall(getloadedmodules)
    if not okModules or type(modules) ~= 'table' then
        Library:Notify('getloadedmodules failed: ' .. tostring(modules))
        return
    end
    for _, module in ipairs(modules) do
        if nodes > 20000 then break end
        local ok, data = pcall(require, module)
        if ok and type(data) == 'table' then walk(data, module.Name, 0, {}) end
    end
    -- candidates are only listed (log file and notification); copying them into Quest names is left to you,
    -- because Auto Quest follows that list and the candidates include names that are not quests.
    lines[#lines + 1] = 'candidates: ' .. table.concat(order, ', ')
    print('[Bloodlines] quest candidates: ' .. table.concat(order, ', '))
    if type(writefile) ~= 'function' or type(makefolder) ~= 'function' then
        Library:Notify('Found ' .. #order .. ' candidate names (writefile missing; they are only in the console)')
        return
    end
    local path = ensureFolder() .. '/BL_Quests_' .. tostring(os.time()) .. '.txt'
    local ok, err = pcall(writefile, path, table.concat(lines, '\n'))
    Library:Notify(ok and ('Found ' .. #order .. ' candidate names; saved ' .. path) or ('Write error: ' .. tostring(err)), 8)
end

-- Dumps the quest definitions table itself (requirements, rewards, steps) so quests can be ranked by what they ask for.
AutoGrp:AddButton({ Text = 'Dump Quest Definitions', Tooltip = 'Writes the contents of the game\'s Quests table to YazuDumper/BL_QuestDefs_<time>.txt. Paste it back to rank easy quests.',
    Func = function()
        task.spawn(function()
            if type(getloadedmodules) ~= 'function' then Library:Notify('getloadedmodules missing on this executor') return end
            local lines, nodes = {}, 0
            local function dump(value, path, depth, seen)
                if depth > 6 or nodes > 30000 or seen[value] then return end
                seen[value] = true
                for k, v in pairs(value) do
                    nodes = nodes + 1
                    local key = tostring(k)
                    if type(v) == 'table' then
                        lines[#lines + 1] = path .. '.' .. key .. ' (table)'
                        dump(v, path .. '.' .. key, depth + 1, seen)
                    elseif type(v) ~= 'function' then
                        lines[#lines + 1] = path .. '.' .. key .. ' = ' .. tostring(v)
                    end
                end
            end
            local okM, modules = pcall(getloadedmodules)
            if not okM or type(modules) ~= 'table' then Library:Notify('getloadedmodules failed') return end
            local found = 0
            for _, module in ipairs(modules) do
                local ok, data = pcall(require, module)
                if ok and type(data) == 'table' and type(rawget(data, 'Quests')) == 'table' then
                    found = found + 1
                    dump(data.Quests, module.Name .. '.Quests', 0, {})
                end
            end
            if found == 0 then Library:Notify('No loaded module has a Quests table') return end
            if type(writefile) ~= 'function' or type(makefolder) ~= 'function' then
                print(table.concat(lines, '\n'))
                Library:Notify('Printed to the console (writefile missing)')
                return
            end
            local path = ensureFolder() .. '/BL_QuestDefs_' .. tostring(os.time()) .. '.txt'
            local ok, err = pcall(writefile, path, table.concat(lines, '\n'))
            Library:Notify(ok and ('Saved ' .. path .. ' (' .. #lines .. ' lines)') or ('Write error: ' .. tostring(err)), 8)
        end)
    end })
AutoGrp:AddButton({ Text = 'Discover Quest Names', Func = function() task.spawn(discoverQuests) end })
AutoGrp:AddButton({ Text = 'Save Quest Log', Func = function()
    if type(writefile) ~= 'function' or type(makefolder) ~= 'function' then
        Library:Notify('writefile/makefolder missing on this executor')
        return
    end
    local path = ensureFolder() .. '/BL_QuestLog_' .. tostring(os.time()) .. '.txt'
    local ok, err = pcall(writefile, path, table.concat(questLog, '\n'))
    Library:Notify(ok and ('Saved ' .. path .. ' (' .. #questLog .. ' lines)') or ('Write error: ' .. tostring(err)))
end })

-- ================================================================
--  AUTO PROGRESSION: one switch for the grind loop
-- ================================================================

local PROGRESSION_TOGGLES = { 'BL_AutoQuest', 'BL_AutoFarm', 'BL_AutoGrip', 'BL_AutoLoot', 'BL_AutoFruits', 'BL_AutoParry', 'BL_AutoSafety' }
AutoGrp:AddToggle('BL_AutoProgress', { Text = 'Progression', Default = false,
    -- Turns on Auto Quest, Auto Farm, Auto Grip, Auto Loot, Auto Fruits, Auto
    -- Parry and Auto Safety together; off turns them off. Player avoidance has
    -- its own switch and stays as it is.
    Tooltip = 'Turn the whole grind loop on at once',
    Callback = function(state)
        for _, idx in ipairs(PROGRESSION_TOGGLES) do
            local toggle = Toggles[idx]
            if toggle and toggle.Value ~= state then toggle:SetValue(state) end
        end
    end })

-- Shows what the progression loop is doing, so "it does nothing" can be told apart from "it is waiting for X".
do
    local acc = 0
    connect(RunService.Heartbeat, function(dt)
        acc = acc + dt
        if acc < 1 then return end
        acc = 0
        local on = {}
        for _, idx in ipairs(PROGRESSION_TOGGLES) do
            if Toggles[idx] and Toggles[idx].Value then on[#on + 1] = (string.gsub(idx, '^BL_', '')) end
        end
        local reason = rt.safety.active and 'paused by Auto Safety (low HP / danger)' or (rt.mover and ('moving: ' .. rt.mover) or 'free')
        local text = 'On: ' .. (#on > 0 and table.concat(on, ', ') or 'nothing') .. '\nQuest: ' .. tostring(rt.status.quest)
            .. '\nQuests this session: ' .. tostring(rt.status.started) .. ' started, ' .. tostring(rt.status.finished) .. ' finished'
            .. '\nFarm: ' .. tostring(rt.status.farm) .. '\nFruit: ' .. tostring(rt.status.fruit)
            .. '\nPlayers: ' .. tostring(rt.status.avoid)
            .. (State.BL_LifeNote and ('\nLife: ' .. State.BL_LifeNote) or '')
            .. (State.BL_StaffNote and ('\nStaff: ' .. State.BL_StaffNote) or '')
            .. '\nState: ' .. reason
        pcall(function() progressLabel:SetText(text) end)
    end)
end

-- ================================================================
--  FIND SMALL SERVER
--  Lists the public servers of this place, ranks them by population (lowest first), skips this server, full
--  servers and servers below the minimum, then teleports to the best one. If the teleport is refused
--  (TeleportInitFailed) the next candidate is tried, up to three. Never runs while the game says you are in danger.
--  UNVERIFIED here, written from memory: the server-list URL and its query, including excludeFullGames;
--  the response is checked for the fields it needs (data[].id, playing, maxPlayers) and refused otherwise.
-- ================================================================

ServerGrp:AddLabel('Find Small Server: hops to the emptiest other public server.', true)
ServerGrp:AddSlider('BL_HopPages', { Text = 'Server Pages To Scan', Default = 2, Min = 1, Max = 10, Rounding = 0 })
ServerGrp:AddSlider('BL_HopMinPlayers', { Text = 'Skip Below Players', Default = 1, Min = 0, Max = 20, Rounding = 0,
    Tooltip = '0 also allows empty servers.' })
ServerGrp:AddToggle('BL_HopReexec', { Text = 'Re-run After Hop', Default = true })
ServerGrp:AddInput('BL_HopScript', { Default = "loadstring(game:HttpGet('" .. BUILD.ReexecUrl .. "'))()", Text = 'Script to re-run', Placeholder = 'queued with queue_on_teleport' })
local serverStatus = ServerGrp:AddLabel('No search yet.', true)
local function setServerStatus(text)
    pcall(function() serverStatus:SetText(text) end)
end

-- Yields. Returns servers (possibly partial) and an error text or nil.
local function fetchServers(pages)
    local HttpService = game:GetService('HttpService')
    local servers, cursor = {}, nil
    for _ = 1, pages do
        local url = BUILD.ServerListBase .. tostring(game.PlaceId) .. BUILD.ServerListQuery .. (cursor and ('&cursor=' .. cursor) or '')
        local body, getError
        for attempt = 1, 3 do
            local okGet, result = pcall(function() return game:HttpGet(url) end)
            if okGet then body, getError = result, nil break end
            getError = tostring(result)
            -- rate limited: wait and retry; any other error is final
            if not string.find(getError, '429', 1, true) then break end
            task.wait(2 * attempt)
        end
        if not body then return servers, 'request failed: ' .. tostring(getError) end
        local okJson, data = pcall(function() return HttpService:JSONDecode(body) end)
        if not okJson or type(data) ~= 'table' or type(data.data) ~= 'table' then return servers, 'unexpected response' end
        for _, s in ipairs(data.data) do
            if type(s) == 'table' and type(s.id) == 'string' and type(s.playing) == 'number' then
                servers[#servers + 1] = { id = s.id, playing = s.playing, maxPlayers = s.maxPlayers }
            end
        end
        cursor = data.nextPageCursor
        if type(cursor) ~= 'string' then break end
    end
    return servers
end

local TeleportService = game:GetService('TeleportService')
local hopState = { busy = false, failedAt = nil, failedText = nil }
connect(TeleportService.TeleportInitFailed, function(player, _, message)
    if player == LocalPlayer then hopState.failedAt, hopState.failedText = os.clock(), tostring(message) end
end)

local function findSmallServer()
    if hopState.busy then Library:Notify('Server search already running') return end
    if inDanger then
        Library:Notify('In danger: not leaving the server')
        setServerStatus('Blocked: the game reports you are in danger.')
        return
    end
    hopState.busy = true
    setServerStatus('Searching servers...')
    local servers, err = fetchServers(Options.BL_HopPages.Value)
    if #servers == 0 then
        setServerStatus('No server list (' .. tostring(err) .. ').')
        Library:Notify('Find Small Server: no server list (' .. tostring(err) .. ')', 8)
        hopState.busy = false
        return
    end
    local ranked = Pure.rankServers(servers, game.JobId, Options.BL_HopMinPlayers.Value, 3)
    if #ranked == 0 then
        setServerStatus('No other server matched in ' .. #servers .. ' scanned.')
        Library:Notify('Find Small Server: no other server matched in ' .. #servers .. ' scanned', 8)
        hopState.busy = false
        return
    end
    if Toggles.BL_HopReexec.Value and type(queue_on_teleport) == 'function' then
        pcall(queue_on_teleport, Options.BL_HopScript.Value)
    end
    for index, pick in ipairs(ranked) do
        local text = string.format('Hopping to %d/%s players (%d servers scanned, try %d).', pick.playing, tostring(pick.maxPlayers), #servers, index)
        setServerStatus(text)
        Library:Notify(text, 6)
        hopState.failedAt = nil
        local started = os.clock()
        local ok, teleportError = pcall(function() TeleportService:TeleportToPlaceInstance(game.PlaceId, pick.id, LocalPlayer) end)
        if not ok then hopState.failedAt, hopState.failedText = os.clock(), tostring(teleportError) end
        -- a successful teleport tears this script down; only a refusal lets the loop continue
        while not hopState.failedAt and os.clock() - started < 15 do task.wait(0.25) end
        if not hopState.failedAt then break end
        setServerStatus('Refused: ' .. tostring(hopState.failedText) .. '. Trying the next one.')
    end
    setServerStatus(hopState.failedAt and 'All candidates were refused. Search again.' or 'Teleport is taking long; still waiting on the game.')
    hopState.busy = false
end

ServerGrp:AddButton({ Text = 'Find Small Server', Func = function() task.spawn(findSmallServer) end })
State.BloodlinesHop = findSmallServer
ServerGrp:AddButton({ Text = 'Show Smallest Servers', Func = function()
    task.spawn(function()
        local servers, err = fetchServers(Options.BL_HopPages.Value)
        if #servers == 0 then Library:Notify('No server list (' .. tostring(err) .. ')', 8) return end
        local ranked = Pure.rankServers(servers, game.JobId, Options.BL_HopMinPlayers.Value, 5)
        local parts = {}
        for _, s in ipairs(ranked) do parts[#parts + 1] = tostring(s.playing) .. '/' .. tostring(s.maxPlayers) end
        local text = 'Smallest of ' .. #servers .. ' scanned: ' .. (#parts > 0 and table.concat(parts, ', ') or '(none match)')
        setServerStatus(text)
        Library:Notify(text, 10)
    end)
end })

-- ================================================================
--  SERVER LIFESPAN
--  rin: servers seem to shut down around the three hour mark, and a run that
--  is still farming when that happens just gets dropped.
--
--  CONFIRMED, and better than an approximation: the game publishes the
--  current server's age itself, as workspace:GetAttribute('ServerAge'), in
--  seconds. Its own HUD reads that attribute and formats it "%dd, %dh, %dm",
--  and the server browser reads the same attribute off each listed server
--  alongside ServerName, ServerRegion, CountryCode and Players. So the age
--  here is the game's own number, not a clock this hub started.
--
--  What is NOT confirmed is the three hours. That is rin's observation of
--  when his servers go down, so the thresholds default around it and are
--  sliders rather than constants. Nothing in the client states a maximum
--  lifespan, and nothing here pretends to know one.
--
--  The honest gap: the public server list this hub hops with returns id,
--  playing and maxPlayers, and no age at all. A hop therefore cannot aim at
--  a young server -- it can only land somewhere and read the age on arrival.
--  So the watch re-checks after a hop and will hop again if it lands on one
--  that is already old, with a cooldown so that cannot run away.
do
    local LifeGrp = (Tabs.blServers or Tab):AddRightGroupbox('Server Lifespan')

    --- The server's own age in seconds, or nil when the attribute is not there.
    --- nil is not zero: a missing attribute must not read as a brand new server.
    local function serverAgeSeconds()
        local ok, value = pcall(function() return workspace:GetAttribute('ServerAge') end)
        if not ok then return nil end
        local number = tonumber(value)
        if type(number) ~= 'number' or number ~= number or number < 0 then return nil end
        return number
    end
    State.BloodlinesServerAge = serverAgeSeconds

    local function clock(seconds)
        local hours = math.floor(seconds / 3600)
        local minutes = math.floor(seconds % 3600 / 60)
        return string.format('%dh %02dm', hours, minutes)
    end

    LifeGrp:AddToggle('BL_ServerWatch', { Text = 'Watch Server Age', Default = true,
        Tooltip = 'Reads the age the game itself publishes on the workspace' })
    LifeGrp:AddToggle('BL_ServerHopOld', { Text = 'Hop Before The Shutdown', Default = true,
        Tooltip = 'Leaves on your terms instead of being dropped mid-farm' })
    LifeGrp:AddSlider('BL_ServerWarnAt', { Text = 'Warn At (minutes)', Default = 150,
        Min = 30, Max = 600, Rounding = 0,
        Tooltip = 'From rin\'s own observation that servers go at about three hours. The game states no maximum.' })
    LifeGrp:AddSlider('BL_ServerHopAt', { Text = 'Hop At (minutes)', Default = 165,
        Min = 30, Max = 600, Rounding = 0,
        Tooltip = 'Kept under the warning\'s own three-hour mark so there is margin to land and re-run' })
    local lifeLabel = LifeGrp:AddLabel('Server age: not read yet.', true)

    LifeGrp:AddButton({ Text = 'Read Server Age Now', Func = function()
        local age = serverAgeSeconds()
        Library:Notify(age and ('This server has been up ' .. clock(age))
            or 'The server does not publish ServerAge on this build', 8)
    end })

    local warned, hoppedAt = false, nil
    connect(RunService.Heartbeat, function()
        local now = os.clock()
        if now - (rt.serverWatchAt or 0) < 15 then return end
        rt.serverWatchAt = now
        if not Toggles.BL_ServerWatch.Value then return end

        local age = serverAgeSeconds()
        if age == nil then
            lifeLabel:SetText('Server age: the game does not publish ServerAge here.')
            rt.status.server = 'server age not published'
            return
        end
        local hopAt = Options.BL_ServerHopAt.Value * 60
        local left = hopAt - age
        lifeLabel:SetText(string.format('Server age: %s. %s the hop mark.',
            clock(age), left > 0 and (clock(left) .. ' to') or 'past'))
        rt.status.server = string.format('up %s', clock(age))

        if not warned and age >= Options.BL_ServerWarnAt.Value * 60 then
            warned = true
            Library:Notify('This server has been up ' .. clock(age)
                .. '. It is near the age yours tend to shut down at.', 10)
        end

        if age >= hopAt and Toggles.BL_ServerHopOld.Value then
            -- The cooldown is the whole safety here. A hop that lands on an
            -- equally old server would otherwise hop again immediately, and
            -- again, for as long as the list kept handing back old ones.
            if hoppedAt and now - hoppedAt < 300 then return end
            hoppedAt = now
            Library:Notify('Server is ' .. clock(age) .. ' old; hopping before it goes down', 8)
            task.spawn(findSmallServer)
        end
    end)
end

-- ================================================================
--  TELEPORTS
-- ================================================================

TpGrp:AddDropdown('BL_ChakraPoint', { Text = 'Chakra Point', Values = {}, AllowNull = true })
TpGrp:AddButton({ Text = 'Teleport To Chakra Point', Func = function()
    local key = Options.BL_ChakraPoint.Value
    local point = key and State.BL_ChakraMap and State.BL_ChakraMap[key]
    if not (point and point.Parent and teleportTo(pivotOf(point))) then
        Library:Notify('Chakra point not available (press Refresh Lists)')
    end
end })
--  Sitting at a chakra point is the game's own rest: it unlocks the point
--  as a spawn and seats the character. Both calls are CONFIRMED from rin's
--  own captured traffic, and both answered true, so this is his game's
--  mechanic driven the way his client drives it rather than a position
--  anybody guessed at.
-- Wrapped: this file sits on Luau's 200-local ceiling at file scope, so
-- new work goes in a block of its own and reaches the rest through State.
do
local function chakraSit(point)
    if not (point and point.Parent) then
        return false, 'that chakra point is not in the world right now'
    end
    local unlocked = remoteInvoke(BUILD.ChakraUnlockAction, point)
    local sat = remoteInvoke(BUILD.ChakraSitAction, point)
    local satOk = sat ~= nil and sat ~= false
    return satOk, string.format('unlock %s, sit %s',
        tostring(unlocked), tostring(sat))
end

--- Teleport to a chakra point, then unlock it and sit on it.
--- Travel first: the server will not seat a character that is not there.
local function chakraRest(point)
    if not (point and point.Parent) then
        return false, 'that chakra point is not in the world right now'
    end
    local cf = pivotOf(point)
    if cf and not teleportTo(cf) then
        return false, 'could not travel to it'
    end
    task.wait(1)
    return chakraSit(point)
end

TpGrp:AddButton({ Text = 'Sit At Chakra Point', Func = function()
    local key = Options.BL_ChakraPoint.Value
    local point = key and State.BL_ChakraMap and State.BL_ChakraMap[key]
    local ok, why = chakraRest(point)
    Library:Notify(ok and ('Sat at ' .. tostring(key) .. ': ' .. tostring(why))
        or ('Could not sit: ' .. tostring(why)), 6)
end })

State.BloodlinesChakraRest = chakraRest
State.BloodlinesChakraSit = chakraSit
end

-- ================================================================
--  RESTING THE FARM
--
--  rin: "the sitting mechanic ... make sure you don't forget it." It was
--  not forgotten, but until now nothing but a button called it, so a farm
--  ran itself dry and kept swinging. This is the loop that uses it.
--
--  The chakra numbers come from the player's own Backpack, as `chakra` and
--  `maxChakra`. That is the same pair the ESP reads off other players and
--  saw filled on a live probe, so the shape is confirmed; that the local
--  player's Backpack carries them too is DERIVED, not seen. When either is
--  missing the loop stays asleep rather than guessing a percentage, and
--  says so once.
--
--  Travel goes through State.BloodlinesTravel, which takes the mover lock
--  and is not behind the risky-features gate. teleportTo is, and an
--  automatic rest must not need rin to have unlocked anything.
-- ================================================================
do
local REST_TOGGLES = { 'BL_AutoFarm', 'BL_AutoTarget', 'BL_AutoAttack',
                       'BL_AutoHarvest', 'BL_AutoLoot', 'BL_AutoFruits' }

-- Its own card: the Boss Farm card was already at the limit, and resting is
-- a thing the farm does rather than a setting of the farm.
local RestGrp = (Tabs.blBossFarm or Tab):AddRightGroupbox('Chakra Rest')

-- Chakra is not only an attack budget. GameManager.Settings carries
-- SubCost = 5, which is what the game's own substitution costs, and
-- substitution is what adds the damage just taken back onto your health. So
-- the floor this rest keeps is a defensive number as much as an offensive one.
-- CONFIRMED: the cost, 5, and the cooldown, 8 seconds, both read verbatim out
-- of GameManager.Settings in the 2026-12-28 dump.
-- UNKNOWN: whether the server actually refuses to substitute below that cost.
-- The call site that would show the check is server code the client dump does
-- not carry, so nothing here is built on the assumption; the default rest
-- threshold already sits far above 5 on a 100-chakra bar.
RestGrp:AddToggle('BL_AutoChakraRest', { Text = 'Rest At Chakra Point', Default = true,
    Tooltip = 'Parks the farm and sits at the nearest chakra point when chakra runs low' })
RestGrp:AddSlider('BL_ChakraRestAt', { Text = 'Rest Below %', Default = 25,
    Min = 5, Max = 80, Rounding = 0,
    Tooltip = 'Chakra percent that sends the farm to rest. Substitution costs 5 chakra, so an empty bar costs you its refund too.' })
RestGrp:AddSlider('BL_ChakraRestTo', { Text = 'Rest Until %', Default = 90,
    Min = 20, Max = 100, Rounding = 0,
    Tooltip = 'Chakra percent that sends the farm back to work' })

--- Read the local player's chakra. Returns current, maximum. Either is nil
--- when the value is not there, which is not the same as zero.
local function ownChakra()
    local pack = LocalPlayer:FindFirstChild('Backpack')
    if not pack then return nil, nil end
    local function number(name)
        local value = pack:FindFirstChild(name)
        local raw = value and value.Value
        if type(raw) ~= 'number' or raw ~= raw then return nil end
        return raw
    end
    return number('chakra'), number('maxChakra')
end

local function chakraPercent()
    local now, most = ownChakra()
    if not (now and most and most > 0) then return nil end
    return (now / most) * 100
end

--- The nearest chakra point that is actually in the world right now.
local function nearestPoint()
    local _, _, root = getCharacter()
    local map = State.BL_ChakraMap
    if not (root and type(map) == 'table') then return nil, nil end
    local best, bestKey, bestDist
    for key, point in pairs(map) do
        if point and point.Parent then
            local cf = pivotOf(point)
            if cf then
                local dist = (cf.Position - root.Position).Magnitude
                if not bestDist or dist < bestDist then
                    best, bestKey, bestDist = point, key, dist
                end
            end
        end
    end
    return best, bestKey
end

local resting = false

--- Park whatever is farming, rest, then put back exactly what was on.
--- Returns true when it rested, plus a line saying what happened.
local function restNow()
    if resting then return false, 'already resting' end
    local point, key = nearestPoint()
    if not point then return false, 'no chakra point is in the world right now' end

    resting = true
    local was = {}
    for _, name in ipairs(REST_TOGGLES) do
        local toggle = Toggles[name]
        if toggle and toggle.Value then
            was[name] = true
            toggle:SetValue(false)
        end
    end

    local cf = pivotOf(point)
    local travelled = cf ~= nil and State.BloodlinesTravel('chakra-rest', cf + Vector3.new(0, 3, 0))
    local sat, why = false, 'did not reach it'
    if travelled then
        task.wait(1)
        sat, why = chakraSit(point)
    end

    local filled = false
    if sat then
        local goal = Options.BL_ChakraRestTo.Value
        local waited = 0
        while waited < 120 do
            task.wait(2)
            waited = waited + 2
            local pct = chakraPercent()
            if pct == nil or pct >= goal then filled = true break end
        end
    end

    for name in pairs(was) do
        local toggle = Toggles[name]
        if toggle then toggle:SetValue(true) end
    end
    resting = false

    local note = string.format('%s at %s: sat %s, %s', sat and 'rested' or 'could not rest',
        tostring(key), tostring(sat), filled and 'chakra back up' or tostring(why))
    ledgerRecord('chakra rest', tostring(key), sat, note)
    return sat, note
end

State.BloodlinesChakraRestNow = restNow

RestGrp:AddButton({ Text = 'Rest Now', Func = function()
    task.spawn(function()
        local ok, note = restNow()
        Library:Notify((ok and 'Rest: ' or 'Rest failed: ') .. tostring(note), 6)
    end)
end })

-- The watcher. Slow on purpose: a chakra bar does not need a heartbeat, and
-- a rest that fires twice is worse than one that fires a second late.
local saidNoValue = false
task.spawn(function()
    while true do
        task.wait(4)
        local on = false
        for _, name in ipairs(REST_TOGGLES) do
            local toggle = Toggles[name]
            if toggle and toggle.Value then on = true break end
        end
        if on and Toggles.BL_AutoChakraRest and Toggles.BL_AutoChakraRest.Value and not resting then
            local pct = chakraPercent()
            if pct == nil then
                if not saidNoValue then
                    saidNoValue = true
                    Library:Notify('Chakra rest is off: this character\'s Backpack has no'
                        .. ' chakra / maxChakra value to read', 8)
                end
            elseif pct < Options.BL_ChakraRestAt.Value then
                task.spawn(restNow)
            end
        end
    end
end)
end

-- ================================================================
--  FARM POSTURE
--
--  rin: "when I'm auto-farming, it looks like I'm sitting down while I'm
--  using my M1s ... I don't really understand it."
--
--  What it is, read out of the game's own code in his client. Every place
--  Bloodlines sets Humanoid.PlatformStand it is putting a character into a
--  knocked, ragdolled, grabbed or held state, and in the game's own code the
--  call sits next to `Data2:stopAllAnimations(Object)` and
--  `Humanoid.AutoRotate = false`. That is what the posture buys:
--
--    * the animation stack stops, so an attack fires without its windup
--      playing out, which is what makes an M1 chain faster
--    * AutoRotate off, so the character stops turning toward things and
--      the mover no longer fights the Humanoid for the facing
--
--  What it does NOT buy: regeneration. There is no seated-regen mechanic
--  anywhere in the source. ChakraRegen exists only as a multiplier on gear
--  and clothing (Ring Of Vitality 1.05 to 1.3, Ascended Moon Rags 1.4), and
--  nothing reads a posture to apply it.
--
--  Anti-cheat: no Offense check in ClientGui reads PlatformStand, Sit or
--  Seated. Checked by searching every BanMe and Offense site for a posture
--  reference and finding none. The 22 other PlatformStand sites are the
--  game putting characters down, not watching them.
--
--  UNKNOWN: whether the server treats a self-set PlatformStand as knocked.
--  Nothing in the client says it does, and `ragdolled` and `Invincible` are
--  separate values the game sets alongside it, which this does not touch.
-- ================================================================
do
-- Not the Boss Farm page. This is how the character fights in every farm, so
-- it sits on Combat, next to Aim, and one setting serves all of them.
local PostureGrp = (Tabs.blCombat or Tab):AddLeftGroupbox('Farm Posture')

PostureGrp:AddToggle('BL_FarmSeated', { Text = 'Sit While Farming', Default = true,
    Tooltip = 'Drops the attack windup so M1s chain faster, on every auto farm' })
PostureGrp:AddDropdown('BL_SeatedMode', { Text = 'Sit As', Default = 1,
    Values = { 'Platform Stand', 'Seated' },
    Tooltip = 'Which Humanoid state to hold while the farm runs' })
PostureGrp:AddToggle('BL_SeatedHoldFacing', { Text = 'Stop Auto Rotate', Default = true,
    Tooltip = 'Keeps the Humanoid from turning while the mover aims' })

local posture = { held = false, autoRotate = nil, suspended = 0 }

-- rin: "it should be implemented by default on auto farms in general." Every
-- farming loop, not the Boss Farm page it happened to be written on.
local FARM_TOGGLES = { 'BL_AutoFarm', 'BL_AutoTarget', 'BL_AutoAttack',
                       'BL_AutoHarvest', 'BL_AutoLoot', 'BL_AutoFruits',
                       'BL_AutoGrip', 'BL_AutoQuest', 'BL_AutoProgress' }

local function farmingNow()
    for _, name in ipairs(FARM_TOGGLES) do
        local toggle = Toggles[name]
        if toggle and toggle.Value then return true end
    end
    return false
end

--- Put the posture back exactly as it was found. Called when the farm stops,
--- when the toggle goes off, and on a fresh character.
local function releasePosture(hum)
    local _, current = getCharacter()
    hum = hum or current
    if hum then
        pcall(function()
            hum.PlatformStand = false
            hum.Sit = false
            if posture.autoRotate ~= nil then hum.AutoRotate = posture.autoRotate end
        end)
    end
    posture.held = false
    posture.autoRotate = nil
end

local function holdPosture()
    local _, hum = getCharacter()
    if not hum then
        if posture.held then posture.held = false posture.autoRotate = nil end
        return
    end
    local wanted = farmingNow()
        and Toggles.BL_FarmSeated and Toggles.BL_FarmSeated.Value
    -- A seated Humanoid will not honour Humanoid:MoveTo, and a rest owns the
    -- character while it travels and seats at a point. Anything that has to
    -- walk raises the suspension count for as long as it needs the legs.
    if wanted and posture.suspended > 0 then wanted = false end
    if wanted and rt.mover and string.sub(tostring(rt.mover), 1, 7) ~= 'combat-' then
        wanted = false
    end
    if not wanted then
        if posture.held then releasePosture(hum) end
        return
    end
    if not posture.held then
        posture.autoRotate = hum.AutoRotate
        posture.held = true
    end
    local seated = Options.BL_SeatedMode and Options.BL_SeatedMode.Value == 'Seated'
    pcall(function()
        if seated then
            if not hum.Sit then hum.Sit = true end
            if hum.PlatformStand then hum.PlatformStand = false end
        else
            if not hum.PlatformStand then hum.PlatformStand = true end
            if hum.Sit then hum.Sit = false end
        end
        if Toggles.BL_SeatedHoldFacing and Toggles.BL_SeatedHoldFacing.Value then
            if hum.AutoRotate then hum.AutoRotate = false end
        elseif posture.autoRotate ~= nil and hum.AutoRotate ~= posture.autoRotate then
            hum.AutoRotate = posture.autoRotate
        end
    end)
end

-- The Humanoid turns PlatformStand back off on its own after some state
-- changes, so this is set on a heartbeat rather than once on the toggle.
connect(RunService.Heartbeat, function() pcall(holdPosture) end)

if Toggles.BL_FarmSeated then
    Toggles.BL_FarmSeated:OnChanged(function()
        if not Toggles.BL_FarmSeated.Value then releasePosture() end
    end)
end

LocalPlayer.CharacterAdded:Connect(function()
    posture.held = false
    posture.autoRotate = nil
end)

--- Stand the character up for as long as the caller needs to walk, and give
--- back the one function that puts it down again. Counted, so two callers
--- cannot undo each other.
local function suspendPosture()
    posture.suspended = posture.suspended + 1
    releasePosture()
    local done = false
    return function()
        if done then return end
        done = true
        posture.suspended = math.max(0, posture.suspended - 1)
    end
end

State.BloodlinesReleasePosture = releasePosture
State.BloodlinesSuspendPosture = suspendPosture
State.BloodlinesPostureHeld = function() return posture.held end
State.BloodlinesPostureFarming = farmingNow
end

TpGrp:AddDropdown('BL_Npc', { Text = 'Dialog NPC', Values = {}, AllowNull = true })
TpGrp:AddButton({ Text = 'Teleport To NPC', Func = function()
    local entry = State.BL_NpcMap and State.BL_NpcMap[Options.BL_Npc.Value]
    local cf
    if entry and entry.seed then
        cf = CFrame.new(Vector3.new(entry.seed.x, entry.seed.y, entry.seed.z))
    elseif entry and entry.model and entry.model.Parent then
        cf = pivotOf(entry.model)
    end
    if not (cf and teleportTo(cf)) then
        Library:Notify('NPC position unknown (press Refresh Lists)')
    end
end })
TpGrp:AddDropdown('BL_Player', { Text = 'Player', Values = {}, AllowNull = true })
TpGrp:AddButton({ Text = 'Teleport To Player', Func = function()
    local player = Players:FindFirstChild(Options.BL_Player.Value or '')
    local char = player and player.Character
    if not (char and teleportTo(pivotOf(char))) then
        Library:Notify('Player not available')
    end
end })

local function nearestMissionBoard()
    local folder = workspace:FindFirstChild(BUILD.MissionBoards)
    local _, _, root = getCharacter()
    if not (folder and root) then return nil end
    local candidates = {}
    for _, board in ipairs(folder:GetChildren()) do
        local cf = pivotOf(board)
        if cf then
            local p = cf.Position
            candidates[#candidates + 1] = { board = board, cf = cf, x = p.X, y = p.Y, z = p.Z }
        end
    end
    local origin = root.Position
    return (Pure.pickNearest(candidates, origin.X, origin.Y, origin.Z))
end

TpGrp:AddButton({ Text = 'Teleport To Nearest Mission Board', Func = function()
    local pick = nearestMissionBoard()
    if not (pick and teleportTo(pick.cf)) then Library:Notify('No mission board loaded') end
end })
TpGrp:AddButton({ Text = 'Click Nearest Mission Board', Func = function()
    local pick = nearestMissionBoard()
    local mission = pick and pick.board:FindFirstChild('Mission')
    local detector = mission and mission:FindFirstChildOfClass('ClickDetector')
    if not detector then Library:Notify('No mission board ClickDetector loaded') return end
    if type(fireclickdetector) ~= 'function' then Library:Notify('fireclickdetector missing on this executor') return end
    fireclickdetector(detector)
end })

local function refreshLists()
    local chakraMap, chakraNames = {}, {}
    local points = workspace:FindFirstChild(BUILD.ChakraPoints)
    if points then
        for index, child in ipairs(points:GetChildren()) do
            local label = child:FindFirstChild('PointName')
            local name = (label and label:IsA('StringValue') and label.Value ~= '' and label.Value) or child.Name
            if chakraMap[name] then name = name .. ' #' .. index end
            chakraMap[name] = child
            chakraNames[#chakraNames + 1] = name
        end
    end
    table.sort(chakraNames)
    State.BL_ChakraMap = chakraMap
    Options.BL_ChakraPoint:SetValues(chakraNames)

    -- Loaded Dialog NPCs first, then the dump's recorded positions for the ones streaming has unloaded.
    local npcMap, npcNames = {}, {}
    eachNpc(function(model, kind)
        if kind == BUILD.NPCDialog and not npcMap[model.Name] then
            npcMap[model.Name] = { model = model }
            npcNames[#npcNames + 1] = model.Name
        end
    end)
    for _, seed in ipairs(BUILD.Seeds.npcs) do
        if not npcMap[seed.name] then
            npcMap[seed.name] = { seed = seed }
            npcNames[#npcNames + 1] = seed.name
        end
    end
    table.sort(npcNames)
    State.BL_NpcMap = npcMap
    Options.BL_Npc:SetValues(npcNames)

    local playerNames = {}
    for _, player in ipairs(Players:GetPlayers()) do
        if player ~= LocalPlayer then playerNames[#playerNames + 1] = player.Name end
    end
    table.sort(playerNames)
    Options.BL_Player:SetValues(playerNames)
end

TpGrp:AddButton({ Text = 'Refresh Lists', Func = refreshLists })
task.defer(refreshLists)

-- ================================================================
--  MOVEMENT DIAGNOSTICS
--  Nothing in this module moves the character unless a toggle is on.
--  SaveManager:LoadAutoloadConfig() in main.lua restores toggles from a
--  saved config AFTER every module loads, so a stale saved toggle (Fly,
--  Desync, Null Strike, ...) can start pulling you on execute. The audit
--  below lists any such toggle that is on, using index names taken from
--  features/misc.lua and this file.
-- ================================================================

local MOVEMENT_TOGGLES = {
    -- misc.lua
    'FlyToggle', 'NoClipToggle', 'BetterNoClip', 'GhostMode', 'FreeCamToggle', 'ClickTeleport',
    'InfiniteJump', 'WalkspeedToggle', 'JumpPowerToggle', 'SpinBotEnabled',
    'NullStrikeEnabled', 'DesyncEnabled', 'PassiveLagEnabled', 'StateSpoofEnabled',
    'HitConfusionEnabled', 'BaitEnabled',
    -- this file
    'BL_Fly', 'BL_Noclip', 'BL_Speed', 'BL_AutoFarm', 'BL_AutoTarget', 'BL_AutoAttack', 'BL_AutoGrip', 'BL_AutoHarvest',
    'BL_AutoLoot', 'BL_AutoFruits', 'BL_AutoQuest', 'BL_AutoSafety', 'BL_AutoProgress', 'BL_AutoParry',
}

local function enabledMovementToggles()
    local on = {}
    for _, idx in ipairs(MOVEMENT_TOGGLES) do
        local toggle = Toggles[idx]
        if toggle and toggle.Value == true then on[#on + 1] = idx end
    end
    return on
end

local MOVER_CLASSES = {
    BodyVelocity = true, BodyGyro = true, BodyPosition = true, BodyThrust = true, BodyForce = true,
    BodyAngularVelocity = true, RocketPropulsion = true, LinearVelocity = true, VectorForce = true,
    AlignPosition = true, AlignOrientation = true,
}

local function movementReport()
    local lines = { 'Bloodlines movement report, os.time ' .. tostring(os.time()) }
    local on = enabledMovementToggles()
    lines[#lines + 1] = 'Toggles on: ' .. (#on > 0 and table.concat(on, ', ') or '(none)')
    lines[#lines + 1] = 'Block BanMe hook installed: ' .. tostring(hook.installed) .. ', BanMe reports blocked so far: ' .. tostring(hook.blockedBans)
    lines[#lines + 1] = 'BanMe reasons: ' .. banReasonsText()
    local char, hum, root = getCharacter()
    if not char then
        lines[#lines + 1] = 'No living character.'
        return lines
    end
    local okState, state = pcall(function() return hum:GetState() end)
    lines[#lines + 1] = string.format('Humanoid: state=%s WalkSpeed=%s JumpPower=%s PlatformStand=%s Sit=%s',
        okState and tostring(state) or '?', tostring(hum.WalkSpeed), tostring(hum.JumpPower), tostring(hum.PlatformStand), tostring(hum.Sit))
    local v = root.AssemblyLinearVelocity
    lines[#lines + 1] = string.format('Root: Anchored=%s position=(%.1f, %.1f, %.1f) velocity=(%.1f, %.1f, %.1f)',
        tostring(root.Anchored), root.Position.X, root.Position.Y, root.Position.Z, v.X, v.Y, v.Z)
    lines[#lines + 1] = 'Workspace.Gravity: ' .. tostring(workspace.Gravity)
    local movers = 0
    for _, inst in ipairs(char:GetDescendants()) do
        if MOVER_CLASSES[inst.ClassName] then
            movers = movers + 1
            lines[#lines + 1] = 'Mover on character: ' .. inst:GetFullName() .. ' (' .. inst.ClassName .. ')'
        end
    end
    if movers == 0 then lines[#lines + 1] = 'Movers on character: none' end
    return lines
end

DiagGrp:AddButton({ Text = 'Save Movement Report', Func = function()
    local lines = movementReport()
    for _, line in ipairs(lines) do print('[Bloodlines] ' .. line) end
    if type(writefile) ~= 'function' or type(makefolder) ~= 'function' then
        Library:Notify('Report printed to the console (writefile missing)')
        return
    end
    local folder = 'YazuDumper'
    pcall(function() if type(isfolder) ~= 'function' or not isfolder(folder) then makefolder(folder) end end)
    local path = folder .. '/BL_MoveReport_' .. tostring(os.time()) .. '.txt'
    local ok, err = pcall(writefile, path, table.concat(lines, '\n'))
    Library:Notify(ok and ('Saved ' .. path) or ('Write error: ' .. tostring(err)))
end })
-- Finds what the game's own client scripts do around BanMe / Offense so the 2E condition can be read, not guessed.
DiagGrp:AddButton({ Text = 'Dump Anti-Cheat Code', Tooltip = 'Needs decompile(). Writes the code around BanMe / Offense to YazuDumper/BL_AntiCheat_<time>.txt. Paste that file back.',
    Func = function()
        if type(decompile) ~= 'function' then Library:Notify('This executor has no decompile()') return end
        local roots = { LocalPlayer:FindFirstChildOfClass('PlayerGui'), LocalPlayer:FindFirstChild('PlayerScripts'), LocalPlayer.Character }
        local out, scanned, found = {}, 0, 0
        local SCRIPT_CAP, BLOCK_CAP, BYTES_CAP = 400, 12, 400000
        local bytes = 0
        for _, root in pairs(roots) do
            for _, inst in ipairs(root:GetDescendants()) do
                if scanned >= SCRIPT_CAP or bytes >= BYTES_CAP then break end
                if inst:IsA('LocalScript') or inst:IsA('ModuleScript') then
                    scanned = scanned + 1
                    local ok, source = pcall(decompile, inst)
                    if ok and type(source) == 'string' then
                        local blocks = Pure.contextLines(source, { 'BanMe', 'Offense' }, 30, BLOCK_CAP)
                        if #blocks > 0 then
                            found = found + 1
                            out[#out + 1] = '===== ' .. inst:GetFullName() .. ' (' .. inst.ClassName .. ') ====='
                            for _, b in ipairs(blocks) do
                                out[#out + 1] = '--- lines ' .. b.first .. '-' .. b.last
                                out[#out + 1] = b.text
                                bytes = bytes + #b.text
                            end
                        end
                    end
                end
            end
        end
        out[#out + 1] = ('scanned %d scripts, %d with matches'):format(scanned, found)
        if found == 0 then Library:Notify('No BanMe / Offense text found in ' .. scanned .. ' scripts') end
        if type(writefile) ~= 'function' or type(makefolder) ~= 'function' then
            print(table.concat(out, '\n'))
            Library:Notify('Printed to the console (writefile missing)')
            return
        end
        pcall(function() if type(isfolder) ~= 'function' or not isfolder('YazuDumper') then makefolder('YazuDumper') end end)
        local path = 'YazuDumper/BL_AntiCheat_' .. tostring(os.time()) .. '.txt'
        local ok, err = pcall(writefile, path, table.concat(out, '\n'))
        Library:Notify(ok and ('Saved ' .. path) or ('Write error: ' .. tostring(err)))
    end })
DiagGrp:AddButton({ Text = 'Turn Off Movement Toggles', Func = function()
    local on = enabledMovementToggles()
    for _, idx in ipairs(on) do Toggles[idx]:SetValue(false) end
    Library:Notify(#on > 0 and ('Turned off: ' .. table.concat(on, ', ')) or 'No movement toggle was on')
end })

-- Records position, velocity and humanoid state every frame, so a pull that lasts only a moment
-- is still captured. Velocity-consistent drift looks like a physics force; a frame that jumps
-- away from the previous frame's prediction is a snap (server correction or a direct CFrame write).
DiagGrp:AddSlider('BL_RecordSeconds', { Text = 'Record Length (s)', Default = 15, Min = 5, Max = 60, Rounding = 0 })
DiagGrp:AddSlider('BL_SnapThreshold', { Text = 'Snap Threshold (studs)', Default = 8, Min = 2, Max = 50, Rounding = 0 })

local recorder = { conn = nil }
local function finishRecording(samples, seconds, bansBefore, reasonsBefore)
    if recorder.conn then recorder.conn:Disconnect() recorder.conn = nil end
    local analysis = Pure.analyzeTrack(samples, Options.BL_SnapThreshold.Value)
    local lines = {
        'Bloodlines movement recording, os.time ' .. tostring(os.time()),
        string.format('Length %.1fs, frames %d, max speed %.1f studs/s, max single-frame step %.1f studs',
            seconds, analysis.frames, analysis.maxSpeed, analysis.maxStep),
        'BanMe reports dropped during recording: ' .. tostring(hook.blockedBans - bansBefore),
    }
    local reasonParts = {}
    for key, count in pairs(hook.reasons) do
        local gained = count - (reasonsBefore[key] or 0)
        if gained > 0 then reasonParts[#reasonParts + 1] = key .. ' x' .. gained end
    end
    table.sort(reasonParts)
    lines[#lines + 1] = 'BanMe reasons during recording: ' .. (#reasonParts > 0 and table.concat(reasonParts, ', ') or '(none)')
    local on = enabledMovementToggles()
    lines[#lines + 1] = 'Toggles on: ' .. (#on > 0 and table.concat(on, ', ') or '(none)')
    lines[#lines + 1] = string.format('Snaps (frame position differs from velocity prediction by more than %d studs): %d',
        Options.BL_SnapThreshold.Value, #analysis.snaps)
    for i = 1, math.min(#analysis.snaps, 40) do
        local snap = analysis.snaps[i]
        lines[#lines + 1] = string.format('  snap t=%.2f err=%.1f delta=(%.1f, %.1f, %.1f)', snap.t, snap.err, snap.dx, snap.dy, snap.dz)
    end
    lines[#lines + 1] = 'Samples every 0.1s: t x y z vx vy vz state'
    local nextAt = 0
    for _, s in ipairs(samples) do
        if s.t >= nextAt then
            nextAt = s.t + 0.1
            lines[#lines + 1] = string.format('%.2f %.1f %.1f %.1f %.1f %.1f %.1f %s', s.t, s.x, s.y, s.z, s.vx, s.vy, s.vz, s.state)
        end
    end
    for _, line in ipairs(lines) do print('[Bloodlines] ' .. line) end
    if type(writefile) ~= 'function' or type(makefolder) ~= 'function' then
        Library:Notify('Recording printed to the console (writefile missing)')
        return
    end
    local folder = 'YazuDumper'
    pcall(function() if type(isfolder) ~= 'function' or not isfolder(folder) then makefolder(folder) end end)
    local path = folder .. '/BL_MoveRecord_' .. tostring(os.time()) .. '.txt'
    local ok, err = pcall(writefile, path, table.concat(lines, '\n'))
    Library:Notify(ok and ('Saved ' .. path .. ' (' .. #analysis.snaps .. ' snaps)') or ('Write error: ' .. tostring(err)), 8)
end

DiagGrp:AddButton({ Text = 'Record Movement', Func = function()
    if recorder.conn then Library:Notify('Already recording') return end
    local seconds = Options.BL_RecordSeconds.Value
    local samples, elapsed = {}, 0
    local bansBefore = hook.blockedBans
    local reasonsBefore = {}
    for key, count in pairs(hook.reasons) do reasonsBefore[key] = count end
    Library:Notify('Recording movement for ' .. seconds .. 's')
    recorder.conn = RunService.Heartbeat:Connect(function(dt)
        elapsed = elapsed + dt
        local _, hum, root = getCharacter()
        if root and #samples < 20000 then
            local v = root.AssemblyLinearVelocity
            local p = root.Position
            local okState, state = pcall(function() return hum:GetState() end)
            samples[#samples + 1] = { t = elapsed, x = p.X, y = p.Y, z = p.Z, vx = v.X, vy = v.Y, vz = v.Z,
                state = okState and string.gsub(tostring(state), 'Enum.HumanoidStateType.', '') or '?' }
        end
        if elapsed >= seconds then finishRecording(samples, elapsed, bansBefore, reasonsBefore) end
    end)
end })
onCleanup(function()
    if recorder.conn then recorder.conn:Disconnect() recorder.conn = nil end
end)

-- Wire the gate now that every risky toggle exists. A locked toggle ignores SetValue(true); closing the gate
-- switches the risky toggles off. SaveManager restores saved values after load, so a stale saved "on" cannot start.
do
    local gate = Toggles.BL_UnlockRisky
    for _, idx in ipairs(RISKY_IDS) do
        local toggle = Toggles[idx]
        if toggle and type(toggle.SetValue) == 'function' then
            local original = toggle.SetValue
            toggle.SetValue = function(self, value)
                if value and not gate.Value then
                    Library:Notify('Locked: turn on "Unlock risky features" first', 4)
                    return
                end
                return original(self, value)
            end
            -- a toggle that is already on when the gate was not open (saved config) is forced off
            if toggle.Value == true and not gate.Value then original(toggle, false) end
        else
            warn('[Yazu] risky toggle missing: ' .. tostring(idx))
        end
    end
    gate:OnChanged(function()
        if gate.Value then return end
        for _, idx in ipairs(RISKY_IDS) do
            local toggle = Toggles[idx]
            if toggle and toggle.Value == true then toggle:SetValue(false) end
        end
    end)
    onCleanup(function()
        for _, idx in ipairs(RISKY_IDS) do
            local toggle = Toggles[idx]
            if toggle and toggle.Value == true then pcall(function() toggle:SetValue(false) end) end
        end
    end)
end

-- ================================================================
--  BOSS WATCH
--  rin: "a boss that won't spawn -- figure that out yourself, see how long
--  it's been down or knocked, if it's up and alive, find its HP."
--
--  The client carries no respawn timer. Searched the whole 18 MB decompile
--  for RespawnTime, RespawnAt, KilledAt, DeathTime, TimeOfDeath, NextSpawn,
--  SpawnTime, RespawnDelay, DeadTime and NPCRespawn: zero hits, every one of
--  them. A Combat NPC's table carries MaxHealth, NPCType, InstantDeath and
--  the Combat block, and nothing temporal at all. Respawning is server side
--  and the client is never told when.
--
--  So nothing here predicts a respawn. It measures instead: every five
--  seconds it writes down which bosses are standing, what health they are
--  on, and the moment each one stopped being there. "Down for 14 minutes" is
--  then a thing that was observed, not a thing that was guessed, and a farm
--  that found nothing can say which boss it was waiting on and for how long.
--
--  Kept on disk so a reload does not reset the clock, which would make every
--  boss look freshly down the moment the hub restarts.
do
    local WATCH_FILE = 'Yazu/bloodlines_boss_watch.json'
    rt.bossSeen = {}
    local dirty, savedAt = false, 0

    local function loadWatch()
        if type(readfile) ~= 'function' or type(isfile) ~= 'function' then return end
        local okFile, exists = pcall(isfile, WATCH_FILE)
        if not (okFile and exists) then return end
        local okRead, body = pcall(readfile, WATCH_FILE)
        if not okRead then return end
        local okJson, data = pcall(function() return HttpService:JSONDecode(body) end)
        if not okJson or type(data) ~= 'table' then return end
        for name, row in pairs(data) do
            if type(name) == 'string' and type(row) == 'table' then
                rt.bossSeen[name] = {
                    aliveAt = tonumber(row.aliveAt),
                    seenAt = tonumber(row.seenAt),
                    downAt = tonumber(row.downAt),
                    hp = tonumber(row.hp),
                    maxHp = tonumber(row.maxHp),
                    state = type(row.state) == 'string' and row.state or nil,
                }
            end
        end
    end

    local function saveWatch()
        if type(writefile) ~= 'function' then return end
        local okJson, json = pcall(function() return HttpService:JSONEncode(rt.bossSeen) end)
        if not okJson then return end
        pcall(function() if type(isfolder) == 'function' and not isfolder('Yazu') then makefolder('Yazu') end end)
        pcall(writefile, WATCH_FILE, json)
        dirty = false
    end

    pcall(loadWatch)

    --- What the game itself says about one model, with nothing inferred.
    --- Knocked and Stunned come from the model's own Settings folder, which is
    --- where the server publishes them.
    local function stateOf(model, hum)
        if flagOf(model, 'Knocked') == true then return 'knocked' end
        if hum.Health <= 0 then return 'dead' end
        if flagOf(model, 'Stunned') == true then return 'stunned' end
        return 'alive'
    end

    connect(RunService.Heartbeat, function()
        local now = os.time()
        if now - (rt.bossWatchAt or 0) < 5 then return end
        rt.bossWatchAt = now

        local standing = {}
        eachNpc(function(model, kind)
            if kind ~= BUILD.NPCCombat then return end
            local hum = model:FindFirstChildOfClass('Humanoid')
            if not hum then return end
            local name = Pure.stripNumericSuffix(model.Name)
            standing[name] = true
            local row = rt.bossSeen[name]
            if not row then
                row = {}
                rt.bossSeen[name] = row
            end
            row.seenAt = now
            row.hp = hum.Health
            row.maxHp = hum.MaxHealth
            row.state = stateOf(model, hum)
            if row.state == 'alive' then
                row.aliveAt = now
                row.downAt = nil
            elseif row.downAt == nil then
                row.downAt = now
            end
            dirty = true
        end)

        -- A boss that was standing and is not in the world any more went down
        -- between this pass and the last one. The stamp is what makes the wait
        -- measurable, so it is only written once.
        for name, row in pairs(rt.bossSeen) do
            if not standing[name] and row.downAt == nil then
                row.downAt = now
                row.state = 'gone'
                dirty = true
            end
        end

        if dirty and now - savedAt > 30 then
            savedAt = now
            saveWatch()
        end
    end)

    --- One line per boss, for the feature check and for anything else that has
    --- to explain an empty run. Never invents a row: a boss this hub has not
    --- seen in this world says exactly that.
    State.BloodlinesBossWatch = function(names)
        local out = {}
        local wanted = {}
        if type(names) == 'table' then
            for _, name in ipairs(names) do wanted[Pure.stripNumericSuffix(name)] = true end
        end
        local now = os.time()
        local live = {}
        eachNpc(function(model, kind)
            if kind == BUILD.NPCCombat then
                live[Pure.stripNumericSuffix(model.Name)] = model
            end
        end)
        for name, row in pairs(rt.bossSeen) do
            if next(wanted) == nil or wanted[name] then
                local model = live[name]
                local hum = model and model:FindFirstChildOfClass('Humanoid')
                out[#out + 1] = {
                    name = name,
                    present = model ~= nil,
                    hp = hum and hum.Health or row.hp,
                    maxHp = hum and hum.MaxHealth or row.maxHp,
                    state = (model and hum) and stateOf(model, hum) or (row.state or 'gone'),
                    secondsSinceSeen = row.seenAt and (now - row.seenAt) or nil,
                    secondsSinceAlive = row.aliveAt and (now - row.aliveAt) or nil,
                    secondsDown = row.downAt and (now - row.downAt) or nil,
                }
            end
        end
        -- A name that was asked for and has never been seen still gets a row,
        -- because "never seen in this world" is the answer to why a farm found
        -- nothing, and leaving it out would look like the boss was fine.
        for name in pairs(wanted) do
            if rt.bossSeen[name] == nil then
                out[#out + 1] = { name = name, present = false, state = 'never seen', neverSeen = true }
            end
        end
        table.sort(out, function(a, b) return a.name < b.name end)
        return out
    end
end

task.delay(3, function()
    local on = enabledMovementToggles()
    if #on > 0 then
        -- The toast says the one thing that matters. The flag ids and where
        -- to turn them off go to the console, which is where a list belongs.
        local count = #on
        Library:Notify(count == 1
            and '1 movement toggle is on from your config'
            or (count .. ' movement toggles are on from your config'), 6)
        print('[yazu] movement toggles on from the saved config: '
            .. table.concat(on, ', ')
            .. ' -- turn them off under Bloodlines > Safety > Turn Off Movement Toggles')
    end
end)

end
