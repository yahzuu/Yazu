-- ================================================================
--  Yazu | features/gpo.lua   (Grand Piece Online, ONE file for the whole GPO tab)
--  PlaceId 7465136166, GameId 648454481, dump PlaceVersion 1662, Potassium v2.7.0.
--  features/gpo_record.lua stays a separate file (the Record button).
--
--  LAYOUT OF THIS FILE (top to bottom)
--    1. PURE      math, parsing, planning. No Roblox globals, checked by tests/gpo_test.py.
--    2. CORE      the game's _G, input guard, safe stepping, and GPOMove (the Geppo / Sky Walk mover).
--    3. BUILDERS  one local function per area. Each gets the shared context C and is pcall-wrapped
--                 at the bottom, so one failing cannot stop the others:
--                   layout    every group on the GPO tab, plus ALL general settings
--                   engine    shared helpers: character, mobs, bosses, skills, one fight routine, job runner
--                   farms     Auto Level, Target, Mob, Aura, Factory, Bounty, Merchant, bosses, world boss, gun aura
--                   tools     stats, Buso, hitbox, mob ESP, fruit, travel, ship, server alerts, rejoin
--                   visuals   ESP, boss tracker, island names, streamer mode, servers, performance
--                   movement  anti-stun, jump, speed, fly, water walk, sprint
--
--  SETTINGS: every setting that more than one feature reads lives in General Settings
--  (movement, positions, safety) or Combat (weapon, attack mode, skills). A farm only keeps the
--  controls that are about that one farm (names to hunt, ranges, lists).
--
--  Where each fact comes from: runtime paths, remotes and argument layouts are from the universal dump
--  (scripts/..., remotes.json, tree.json) and the two Record sessions of Robloxianklerde. Anything the
--  server decides (TP Check thresholds, Geppo budget in combat) is an OBSERVED trigger point, not a
--  known limit. Nothing here has been run in the game.
-- ================================================================

-- >>> PURE  (no Roblox globals; tests/gpo_test.py)
local Pure = {}

local function finite(n) return type(n) == 'number' and n == n and n > -1e9 and n < 1e9 end
local function clamp(x, lo, hi) if x < lo then return lo elseif x > hi then return hi end return x end

-- ---------- geometry ----------
function Pure.validPos(p)
    return type(p) == 'table' and finite(p.x) and finite(p.y) and finite(p.z)
end

function Pure.dist(a, b)
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

function Pure.stepToward(cur, goal, speed, dt)
    local d = Pure.dist(cur, goal)
    local maxStep = speed * dt
    if d <= maxStep or d < 1e-6 then return { x = goal.x, y = goal.y, z = goal.z }, true end
    local k = maxStep / d
    return { x = cur.x + (goal.x - cur.x) * k, y = cur.y + (goal.y - cur.y) * k,
        z = cur.z + (goal.z - cur.z) * k }, false
end

-- clamp the vertical part of one step: at most maxUp studs/s up, maxDown studs/s down
function Pure.limitVertical(cur, nxt, dt, maxUp, maxDown)
    local dy = nxt.y - cur.y
    local up, down = maxUp * dt, maxDown * dt
    local y = nxt.y
    if dy > up then y = cur.y + up elseif dy < -down then y = cur.y - down end
    return { x = nxt.x, y = y, z = nxt.z }
end

-- never ask for more than maxH above the floor; no floor known = no cap
function Pure.capHeight(y, floorY, maxH)
    if type(floorY) ~= 'number' or type(maxH) ~= 'number' then return y end
    if y > floorY + maxH then return floorY + maxH end
    return y
end

-- Swim.lua (SwimClientV2) puts you in the water when HumanoidRootPart.Y + 1 < wave height
-- (it uses -1 once already swimming). Standing height is hip height + half root height.
function Pure.waterStand(wave, hrpY, stand)
    return { top = wave, standY = wave + stand, swimming = hrpY + 1 < wave, lift = math.max(0, wave + stand - hrpY) }
end

function Pure.nearest(items, from)
    local best, bestD
    for _, it in ipairs(items) do
        if Pure.validPos(it.pos) then
            local d = Pure.dist(it.pos, from)
            if not bestD or d < bestD then best, bestD = it, d end
        end
    end
    return best, bestD
end

-- unit vector in the XZ plane (look = {x=, z=}); falls back to +Z when degenerate
function Pure.horizontalUnit(look)
    local x, z = look and look.x or 0, look and look.z or 1
    local len = math.sqrt(x * x + z * z)
    if len < 1e-4 then return { x = 0, z = 1 } end
    return { x = x / len, z = z / len }
end

function Pure.hoverPoint(target, height)
    return { x = target.x, y = target.y + height, z = target.z }
end

-- circle in the horizontal plane around target, y up, angle in radians
function Pure.orbitPoint(target, radius, angle, height)
    return { x = target.x + math.cos(angle) * radius, y = target.y + height, z = target.z + math.sin(angle) * radius }
end

-- Roblox right vector for a look vector with y up is (-lz, 0, lx)
function Pure.attachPoint(target, look, side, dist, hip)
    local u = Pure.horizontalUnit(look)
    local dx, dz
    if side == 'Front' then dx, dz = u.x, u.z
    elseif side == 'Left' then dx, dz = u.z, -u.x
    elseif side == 'Right' then dx, dz = -u.z, u.x
    else dx, dz = -u.x, -u.z end -- 'Behind' (default)
    return { x = target.x + dx * dist, y = target.y + hip, z = target.z + dz * dist }
end

-- stand `standoff` studs from the target on the side you are already on
function Pure.approachPoint(target, from, standoff, height)
    local dx, dz = from.x - target.x, from.z - target.z
    local len = math.sqrt(dx * dx + dz * dz)
    if len < 1e-3 then dx, dz, len = 0, 1, 1 end
    return { x = target.x + dx / len * standoff, y = target.y + height, z = target.z + dz / len * standoff }
end

-- ONE position rule for every farm. style: Above | Beside | Behind | Front | Left | Right | Orbit
function Pure.fightGoal(style, tp, look, from, dist, height, angle)
    if style == 'Above' then return Pure.hoverPoint(tp, height) end
    if style == 'Orbit' then return Pure.orbitPoint(tp, dist, angle or 0, height) end
    if style == 'Beside' then return Pure.approachPoint(tp, from, dist, height) end
    return Pure.attachPoint(tp, look, style, dist, height)
end

-- height used while fighting. dive = "stay high between attacks" applies, striking = an attack is about to land.
function Pure.fightHeight(dive, striking, hover, strike)
    if dive and striking then return strike end
    return hover
end

-- never aim lower than minY (above a lava surface). minY nil = no limit.
function Pure.clampMinY(goal, minY)
    if type(minY) ~= 'number' or goal.y >= minY then return goal end
    return { x = goal.x, y = minY, z = goal.z }
end

-- speed limit learned from a server note ("TP Check: 126 your Threshold: 97"): cap = threshold * margin until capUntil
function Pure.adaptiveCap(speed, cap, now, capUntil)
    if type(cap) ~= 'number' or now >= capUntil then return speed end
    return math.min(speed, cap)
end

-- densest group of points: for each point count the others within `radius` (flat distance); the best group wins, ties go to
-- the one closest to `prefer`. Returns the group's average position and its size, or nil for an empty list.
function Pure.clusterCenter(points, radius, prefer)
    local bestN, bestCenter, bestD = 0, nil, math.huge
    for _, a in ipairs(points) do
        local n, sx, sy, sz = 0, 0, 0, 0
        for _, b in ipairs(points) do
            local dx, dz = a.x - b.x, a.z - b.z
            if dx * dx + dz * dz <= radius * radius then n = n + 1 sx = sx + b.x sy = sy + b.y sz = sz + b.z end
        end
        local center = { x = sx / n, y = sy / n, z = sz / n }
        local d = prefer and ((center.x - prefer.x) ^ 2 + (center.z - prefer.z) ^ 2) or 0
        if n > bestN or (n == bestN and d < bestD) then bestN, bestCenter, bestD = n, center, d end
    end
    return bestCenter, bestN
end

-- arrive above a compass point
function Pure.arrivalPoint(p, lift) return { x = p.x, y = p.y + lift, z = p.z } end

-- ---------- small helpers ----------
function Pure.healthFraction(h, maxH)
    if not finite(h) or not finite(maxH) or maxH <= 0 then return nil end
    return math.max(0, math.min(1, h / maxH))
end

function Pure.pct(h, maxH)
    local f = Pure.healthFraction(h, maxH)
    return f and math.floor(f * 100 + 0.5) or nil
end

-- first skill in order whose ready-time has passed (readyAt[name] = os.clock value)
function Pure.nextReady(order, readyAt, now)
    for _, name in ipairs(order) do
        if (readyAt[name] or 0) <= now then return name end
    end
    return nil
end

-- A name that looks like a guard state or guard animation ("Blocking", "Guard"). Names only: what the game calls Juzo's guard is not in any dump.
function Pure.isGuardName(name)
    if type(name) ~= 'string' then return false end
    local n = name:lower()
    if n:find('unblock', 1, true) or n:find('blocked', 1, true) then return false end
    return n:find('block', 1, true) ~= nil or n:find('guard', 1, true) ~= nil
end

-- What a boss probably uses next, from the gaps between its past moves. history: { { key = string, t = seconds }, ... } oldest first.
-- Uses of one key closer than minGap (default 3 s) count as one (a string of hits is one move). With 2 or more uses: every = median of
-- the last 5 gaps, dueIn = last + every - now (negative = overdue). This is an inference from observed timing, not the game's cooldown value.
function Pure.moveEstimates(history, now, minGap)
    minGap = minGap or 3
    local by, order = {}, {}
    for _, e in ipairs(history) do
        local r = by[e.key]
        if not r then r = { key = e.key, times = {} } by[e.key] = r order[#order + 1] = r end
        local n = #r.times
        if n == 0 or e.t - r.times[n] >= minGap then r.times[n + 1] = e.t end -- a closer repeat belongs to the same move; its start time stays
    end
    local out = {}
    for _, r in ipairs(order) do
        local n = #r.times
        local est = { key = r.key, uses = n, last = r.times[n] }
        if n >= 2 then
            local gaps = {}
            for i = math.max(2, n - 4), n do gaps[#gaps + 1] = r.times[i] - r.times[i - 1] end
            table.sort(gaps)
            est.every = gaps[math.ceil(#gaps / 2)]
            est.dueIn = r.times[n] + est.every - now
        end
        out[#out + 1] = est
    end
    table.sort(out, function(a, b)
        if (a.dueIn ~= nil) ~= (b.dueIn ~= nil) then return a.dueIn ~= nil end
        if a.dueIn and b.dueIn and a.dueIn ~= b.dueIn then return a.dueIn < b.dueIn end
        return a.key < b.key
    end)
    return out
end

function Pure.nextIndex(i, n)
    if n < 1 then return 0 end
    return (i % n) + 1
end

function Pure.rejoinDue(startedAt, now, hours)
    if type(hours) ~= 'number' or hours <= 0 then return false end
    return now - startedAt >= hours * 3600
end

function Pure.counterText(label, n)
    return string.format('%s: %d', label or 'Loops', math.floor(n or 0))
end

function Pure.splitPoints(points, names, weights)
    local out, total = {}, 0
    if type(points) ~= 'number' or points < 1 then return out end
    for _, n in ipairs(names) do total = total + math.max(0, weights[n] or 0) end
    if total <= 0 then return out end
    local used = 0
    for _, n in ipairs(names) do
        local share = math.floor(points * math.max(0, weights[n] or 0) / total)
        if share > 0 then out[n] = share; used = used + share end
    end
    if used < points and names[1] then out[names[1]] = (out[names[1]] or 0) + (points - used) end
    return out
end

-- ---------- names ----------
-- lowercase, drop apostrophes (straight and curly), spaces, underscores, dots
function Pure.norm(s)
    if type(s) ~= 'string' then return '' end
    s = s:lower():gsub("\226\128\152", ''):gsub("\226\128\153", ''):gsub("[%s_%.'`]", '')
    return s
end

-- patterns: array of strings; true when the normalised name contains any normalised pattern
function Pure.matchesAny(name, patterns)
    local n = Pure.norm(name)
    if n == '' or type(patterns) ~= 'table' then return false end
    for _, p in ipairs(patterns) do
        local q = Pure.norm(p)
        if q ~= '' and n:find(q, 1, true) then return true end
    end
    return false
end

function Pure.splitList(text)
    local out = {}
    if type(text) ~= 'string' then return out end
    for piece in text:gmatch('[^,;\n]+') do
        local t = piece:match('^%s*(.-)%s*$')
        if t ~= '' then out[#out + 1] = t end
    end
    return out
end

-- "Enum.KeyCode.R" (the buttonKey attribute KeySetup writes) -> "R"
function Pure.parseKeyAttr(attr)
    if type(attr) ~= 'string' then return nil end
    return attr:match('^Enum%.KeyCode%.(%w+)$')
end

-- ---------- quests (Auto Level) ----------
function Pure.candidates(route, level, skipMobs)
    local out = {}
    if type(route) ~= 'table' or type(level) ~= 'number' then return out end
    for _, e in ipairs(route) do
        if type(e) == 'table' and type(e.QuestName) == 'string' and type(e.MobName) == 'string'
            and type(e.NPC) == 'string' and type(e.LevelRequirement) == 'number'
            and not e.HoldUntilComplete and not e.AppliesUntilQuestCompleted
            and not (skipMobs and skipMobs[e.MobName])
            and level >= e.LevelRequirement
            and (e.UntilLevel == nil or level < e.UntilLevel) then
            out[#out + 1] = e
        end
    end
    table.sort(out, function(a, b) return a.LevelRequirement > b.LevelRequirement end)
    return out
end

function Pure.findByQuestName(route, name)
    if type(route) ~= 'table' then return nil end
    for _, e in ipairs(route) do
        if type(e) == 'table' and e.QuestName == name then return e end
    end
    return nil
end

-- ---------- Geppo / Sky Walk (Backpack.InputCallbacks.Geppo, tryGeppo) ----------
-- Which Events.Skill name the game itself sends for your fighting style.
function Pure.geppoSkill(style, skyWalkOwned)
    if style == 'Rokushiki' then return 'Geppo' end
    if style == 'BlackLeg' then return 'Sky Walk' end
    if style == 'Kamishiki' then return 'KamishikiGeppo' end
    if skyWalkOwned == true then return 'Sky Walk2' end
    return nil
end

-- the game returns early below these mastery values (Skills.Rokushiki < 4, Skills.BlackLeg < 3)
function Pure.geppoMasteryOk(style, m)
    m = m or {}
    if style == 'Rokushiki' then return (tonumber(m.Rokushiki) or 0) >= 4 end
    if style == 'BlackLeg' then return (tonumber(m.BlackLeg) or 0) >= 3 end
    return true
end

-- BodyVelocity horizontal speed: ScaleWithHP(_G.running and 75 or 50); upward part ScaleWithHP(25)
function Pure.hopSpeed(running) return running and 75 or 50 end

-- Velocity of one hop toward goal. The game adds a fixed upward part to the move direction; with no
-- move direction it goes straight up at the horizontal speed (Geppo2 animation). Here the upward part
-- is only as large as the goal needs, never above `up`, never negative.
function Pure.hopVelocity(cur, goal, hSpeed, up, hopTime, minHoriz)
    local dx, dz = goal.x - cur.x, goal.z - cur.z
    local len = math.sqrt(dx * dx + dz * dz)
    if len < (minHoriz or 2) then
        return { x = 0, y = hSpeed, z = 0 }, true
    end
    local vy = clamp((goal.y - cur.y) / hopTime, 0, up)
    return { x = dx / len * hSpeed, y = vy, z = dz / len * hSpeed }, false
end

-- Combat budget: in combat the game blocks the 6th hop until you stand on the ground (one hop back per
-- second on the ground, or all at once when ReplicatedStorage.reservedCode has InstantGeppoLandingReset).
function Pure.newBudget() return { hops = 0, ground = 0 } end
function Pure.budgetCanHop(b, inCombat) return not (inCombat and b.hops >= 5) end
function Pure.budgetOnHop(b, inCombat)
    if inCombat then b.hops = b.hops + 1 else b.hops = 0 end
    b.ground = 0
end
function Pure.budgetTick(b, grounded, dt, instant)
    if b.hops <= 0 or not grounded then return end
    if instant then b.hops = 0 b.ground = 0 return end
    b.ground = b.ground + dt
    if b.ground >= 1 then
        b.hops = math.max(0, math.min(b.hops, 5) - 1)
        b.ground = 0
    end
end

-- ---------- server notes (Events.note) ----------
function Pure.stripTags(s)
    if type(s) ~= 'string' then return '' end
    s = s:gsub('<[^>]*>', '')
    s = s:gsub('^%s+', '')
    s = s:gsub('%s+$', '')
    return s
end

-- Returns kind, a, b.  Wording comes from the Record sessions (Events.note) and the on-screen alerts
-- quoted in the thread.  tpcheck: a = your speed, b = the threshold.  arrived: a = who, b = where.
function Pure.parseNote(text)
    local s = Pure.stripTags(text)
    if s == '' then return nil end
    local v, th = s:match('^TP Check:%s*(%d+)%s+your Threshold:%s*(%d+)')
    if v then return 'tpcheck', tonumber(v), tonumber(th) end
    if s:find('Axis too fast', 1, true) then return 'axis' end
    if s:find('Flight Strike', 1, true) then return 'flight' end
    if s:find('Noclip Detection', 1, true) then return 'noclip' end
    local who, where = s:match('^(.-) has arrived at (.-)!?$')
    if who and where and who ~= '' and where ~= '' then return 'arrived', who, where end
    local dead = s:match('^(.-) has been defeated!?$')
    if dead and dead ~= '' then return 'defeated', dead end
    if s:find('DEVIL FRUIT DROP', 1, true) then return 'fruitdrop' end
    if s:find('LAVA HAS STARTED RISING', 1, true) then return 'lava' end
    if s:find('SOUL KING PERFORMS', 1, true) then return 'soulking' end
    return nil
end

-- movement back-off after a server check note: 15 % slower each time (floor 50 %), +1 % per second back
function Pure.scaleAfterAlert(scale) return math.max(0.5, scale * 0.85) end
function Pure.scaleRecover(scale, dt) return math.min(1, scale + 0.01 * dt) end

-- ---------- visuals / info ----------
-- islands = { { name=, pos={x,y,z}, size={x,y,z} } } from workspace.Islands attributes islandPosition / islandSize.
-- Returns the smallest island box that holds p, or else the nearest island centre and its distance.
function Pure.islandAt(islands, p)
    local inside, insideVol, near, nearD
    for _, isl in ipairs(islands or {}) do
        local c, s = isl.pos, isl.size
        if c and s then
            local dx, dy, dz = math.abs(p.x - c.x), math.abs(p.y - c.y), math.abs(p.z - c.z)
            if dx <= s.x / 2 and dy <= s.y / 2 + 150 and dz <= s.z / 2 then
                local vol = s.x * s.y * s.z
                if not insideVol or vol < insideVol then inside, insideVol = isl.name, vol end
            end
            local d = math.sqrt(dx * dx + dz * dz)
            if not nearD or d < nearD then near, nearD = isl.name, d end
        end
    end
    if inside then return inside, 0 end
    return near, nearD
end

function Pure.where(islands, p)
    local name, d = Pure.islandAt(islands, p)
    if not name then return 'open sea' end
    if d == 0 then return name end
    if d < 2500 then return 'near ' .. name end
    return 'open sea'
end

function Pure.fmtNum(n)
    n = tonumber(n) or 0
    local a = math.abs(n)
    if a >= 1e9 then return string.format('%.2fB', n / 1e9) end
    if a >= 1e6 then return string.format('%.2fM', n / 1e6) end
    if a >= 1e4 then return string.format('%.1fK', n / 1e3) end
    return tostring(math.floor(n + 0.5))
end

-- "1,234,567", "$1.2M", "Bounty: 50K" -> number (nil when none)
function Pure.parseBounty(text)
    if type(text) == 'number' then return text end
    if type(text) ~= 'string' then return nil end
    local s = text:gsub(',', '')
    local num, suf = s:match('(%d+%.?%d*)%s*([KkMmBb]?)')
    num = tonumber(num)
    if not num then return nil end
    local mult = ({ k = 1e3, m = 1e6, b = 1e9 })[suf:lower()] or 1
    return math.floor(num * mult + 0.5)
end

function Pure.fmtSec(s)
    s = math.max(0, math.floor(tonumber(s) or 0))
    if s >= 3600 then return string.format('%dh%02dm', s // 3600, (s % 3600) // 60) end
    if s >= 60 then return string.format('%dm%02ds', s // 60, s % 60) end
    return s .. 's'
end

-- Mirrors Backpack.InputCallbacks.Buso.PC_Activate:
-- needs a Tool out, BusoMastery > 0, BusoBar >= 10% of max, not already on,
-- the game's own 2 s gate, and _G.canuse when we can read it.
-- s = { tool, active, mastery, bar, maxBar, now, last, cooldown, canuse, minFrac }
-- minFrac is the bar fraction needed: 0.1 is the game's own rule (default); 0.98 waits for a full bar (the bar value can stop a hair under MaxValue).
function Pure.shouldBuso(s)
    if s.active then return false, 'already on' end
    if not s.tool then return false, 'no tool out' end
    if (tonumber(s.mastery) or 0) <= 0 then return false, 'no buso mastery' end
    local maxBar = tonumber(s.maxBar) or 0
    local need = tonumber(s.minFrac) or 0.1
    if maxBar <= 0 or (tonumber(s.bar) or 0) < maxBar * need then return false, string.format('bar under %d%%', math.floor(need * 100 + 0.5)) end
    if s.canuse == false then return false, 'game says busy' end
    if s.last and s.now - s.last < math.max(2.1, s.cooldown or 0) then return false, 'cooldown' end
    return true, 'ready'
end

-- before/after = { [key] = name }. Returns sorted name lists.
function Pure.diff(before, after)
    local added, removed = {}, {}
    for k, n in pairs(after) do if before[k] == nil then added[#added + 1] = n end end
    for k, n in pairs(before) do if after[k] == nil then removed[#removed + 1] = n end end
    table.sort(added); table.sort(removed)
    return added, removed
end

-- rows = { { name=, hp=, max=, dist=, where= } } -> sorted lines, nearest first
function Pure.bossLines(rows)
    table.sort(rows, function(a, b)
        local da, db = a.dist or math.huge, b.dist or math.huge
        if da ~= db then return da < db end
        return a.name < b.name
    end)
    local out = {}
    for i, r in ipairs(rows) do
        local p = (r.max and r.max > 0) and math.floor(100 * (r.hp or 0) / r.max + 0.5) or nil
        out[i] = string.format('%s  %s  %s%s', r.name, p and (p .. '%') or '?',
            r.where or '?', r.dist and string.format('  %dm', math.floor(r.dist)) or '')
    end
    return out
end

-- "Juzo the Diamondback's Bounty Poster" -> "Juzo the Diamondback"
function Pure.posterTarget(toolName)
    if type(toolName) ~= 'string' then return nil end
    return toolName:match("^(.-)'s Bounty Poster$")
end

-- Pick who gets the limited Highlights (Roblox caps them near 31).
-- items = { { key=, dist=, prio= } }, higher prio first, then nearest.
function Pure.pickHighlights(items, cap)
    table.sort(items, function(a, b)
        if (a.prio or 0) ~= (b.prio or 0) then return (a.prio or 0) > (b.prio or 0) end
        return (a.dist or math.huge) < (b.dist or math.huge)
    end)
    local keep = {}
    for i = 1, math.min(cap, #items) do keep[items[i].key] = true end
    return keep
end

function Pure.smallServers(list, currentJobId, maxPlayers, limit)
    local ok = {}
    for _, s in ipairs(list or {}) do
        if type(s) == 'table' and s.id ~= currentJobId and type(s.playing) == 'number'
            and type(s.maxPlayers) == 'number' and s.playing < s.maxPlayers
            and (maxPlayers == nil or s.playing <= maxPlayers) then
            ok[#ok + 1] = s
        end
    end
    table.sort(ok, function(a, b)
        if a.playing ~= b.playing then return a.playing < b.playing end
        return (tonumber(a.ping) or 9999) < (tonumber(b.ping) or 9999)
    end)
    while limit and #ok > limit do table.remove(ok) end
    return ok
end

-- ---------- sea travel (island to island, hugging the water) ----------
-- boxes = { { name=, x=, z=, hx=, hz= } } island footprints (islandPosition / islandSize / 2). Pure, XZ only.
local function flat(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2) end
Pure.flatDist = flat
-- does the segment a->c touch the box grown by m? returns hit, tEnter, tExit
function Pure.segHitsBox(a, c, b, m)
    local hx, hz = b.hx + m, b.hz + m
    local dx, dz = c.x - a.x, c.z - a.z
    local t0, t1 = 0, 1
    local function slab(p, d, lo, hi)
        if math.abs(d) < 1e-9 then return p >= lo and p <= hi end
        local ta, tb = (lo - p) / d, (hi - p) / d
        if ta > tb then ta, tb = tb, ta end
        if ta > t0 then t0 = ta end
        if tb < t1 then t1 = tb end
        return t0 <= t1
    end
    if not slab(a.x, dx, b.x - hx, b.x + hx) then return false end
    if not slab(a.z, dz, b.z - hz, b.z + hz) then return false end
    return true, t0, t1
end
local function inBox(b, p, m) return math.abs(p.x - b.x) <= b.hx + m and math.abs(p.z - b.z) <= b.hz + m end
-- Route from `from` to `to`: shore point S (where the straight line leaves the island you stand on), sea waypoints that go
-- round every other island box (grown by margin), shore point E (where it enters the destination island). Points are {x,z}.
-- Returns { S=, E=, via={...}, sea={S, via..., E}, seaLength=, startIsland=, endIsland= }.
function Pure.seaRoute(boxes, from, to, margin)
    margin = margin or 30
    local function smallestContaining(p)
        local best, area
        for _, b in ipairs(boxes or {}) do
            if inBox(b, p, 0) then
                local a = b.hx * b.hz
                if not area or a < area then best, area = b, a end
            end
        end
        return best
    end
    local sb, eb = smallestContaining(from), smallestContaining(to)
    local d = { x = to.x - from.x, z = to.z - from.z }
    local S = { x = from.x, z = from.z }
    if sb then
        local hit, _, t1 = Pure.segHitsBox(from, to, sb, margin)
        if hit then S = { x = from.x + d.x * t1, z = from.z + d.z * t1 } end
    end
    local E = { x = to.x, z = to.z }
    if eb then
        local hit, t0 = Pure.segHitsBox(from, to, eb, margin)
        if hit then E = { x = from.x + d.x * t0, z = from.z + d.z * t0 } end
    end
    if flat(from, S) + flat(S, E) + flat(E, to) > flat(from, to) * 3 + 2000 then E = { x = to.x, z = to.z } end
    local path = { S }
    local blockers = {}
    for _, b in ipairs(boxes or {}) do if b ~= sb and b ~= eb then blockers[#blockers + 1] = b end end
    for _ = 1, 10 do
        local last = path[#path]
        local firstB, firstT
        for _, b in ipairs(blockers) do
            local hit, t0 = Pure.segHitsBox(last, E, b, margin - 1)
            if hit and (not firstT or t0 < firstT) then firstB, firstT = b, t0 end
        end
        if not firstB then break end
        local m2 = margin + 1
        local best, bestLen
        for _, sx in ipairs({ -1, 1 }) do
            for _, sz in ipairs({ -1, 1 }) do
                local c = { x = firstB.x + sx * (firstB.hx + m2), z = firstB.z + sz * (firstB.hz + m2) }
                local len = flat(last, c) + flat(c, E)
                if flat(last, c) > 1 and not Pure.segHitsBox(last, c, firstB, margin - 1) and (not bestLen or len < bestLen) then best, bestLen = c, len end
            end
        end
        if not best then break end
        path[#path + 1] = best
    end
    path[#path + 1] = E
    local len = 0
    for i = 2, #path do len = len + flat(path[i - 1], path[i]) end
    return { S = S, E = E, sea = path, seaLength = len, startIsland = sb and sb.name, endIsland = eb and eb.name }
end

-- Open spot near `center` for luring an enemy out of cover: rings at the given radii, `steps` points each; probe(x, z) says whether the
-- point is on the same floor with open sky above it. Returns the closest accepted point {x, z, r} (closest ring first, ties by angle), or nil.
function Pure.openSpot(center, probe, radii, steps)
    steps = steps or 12
    for _, r in ipairs(radii or { 25, 40, 60, 85 }) do
        for i = 0, steps - 1 do
            local a = (i / steps) * 2 * math.pi
            local x, z = center.x + math.cos(a) * r, center.z + math.sin(a) * r
            if probe(x, z) then return { x = x, z = z, r = r } end
        end
    end
    return nil
end

-- ---- 3D route search (pure: the world is injected, so it is testable without the game) ----
-- Weighted A* on a lattice (cell studs sideways, vcell studs up) starting at o.start. o.nodeCost(x,y,z) -> extra cost >= 0, or nil when the
-- body may not be there; o.edgeFree(a, b) -> bool (swept body test); o.visit(i, j, k) -> extra cost for revisited places; o.yield() is called
-- every 60 expansions. Goal = within 1.2 cells sideways of o.goal (height is free). Returns { path = {points}, reached, expanded, best }.
-- When the budget runs out the path leads to the expanded node closest to the goal (partial path).
function Pure.astar3d(o)
    local cell, vcell, w = o.cell or 8, o.vcell or 6, o.weight or 1.6
    local sx, sy, sz = o.start.x, o.start.y, o.start.z
    local gx, gz = o.goal.x, o.goal.z
    local budget = o.budget or 600
    local function key(i, j, k) return ((i + 1024) * 2048 + (j + 1024)) * 2048 + (k + 1024) end
    local function pos(i, j, k) return { x = sx + i * cell, y = sy + k * vcell, z = sz + j * cell } end
    local gy = o.goal.y -- optional: a goal height makes the search climb or descend to it
    local function flatOf(i, j)
        local dx, dz = sx + i * cell - gx, sz + j * cell - gz
        return math.sqrt(dx * dx + dz * dz)
    end
    local function hOf(i, j, k)
        local h = flatOf(i, j)
        if gy then h = h + 0.5 * math.abs(sy + k * vcell - gy) end
        return h
    end
    local heap, n = {}, 0
    local function push(f, id)
        n = n + 1
        heap[n] = { f, id }
        local c = n
        while c > 1 do
            local par = math.floor(c / 2)
            if heap[par][1] <= heap[c][1] then break end
            heap[par], heap[c] = heap[c], heap[par]
            c = par
        end
    end
    local function pop()
        local top = heap[1]
        heap[1] = heap[n]
        heap[n] = nil
        n = n - 1
        local c = 1
        while true do
            local l, r, m = c * 2, c * 2 + 1, c
            if l <= n and heap[l][1] < heap[m][1] then m = l end
            if r <= n and heap[r][1] < heap[m][1] then m = r end
            if m == c then break end
            heap[m], heap[c] = heap[c], heap[m]
            c = m
        end
        return top
    end
    local nodes = {} -- id -> { i, j, k, g, parent, closed }
    local okCache, edgeCache = {}, {}
    local function nodeCost(i, j, k)
        local id = key(i, j, k)
        local c = okCache[id]
        if c == nil then
            local p = pos(i, j, k)
            c = o.nodeCost(p.x, p.y, p.z) or false
            okCache[id] = c
        end
        return c
    end
    local function edgeFree(a, b, ia, ib)
        local id = ia < ib and (ia .. '>' .. ib) or (ib .. '>' .. ia)
        local c = edgeCache[id]
        if c == nil then c = o.edgeFree(a, b) and true or false edgeCache[id] = c end
        return c
    end
    local startId = key(0, 0, 0)
    nodes[startId] = { i = 0, j = 0, k = 0, g = 0 }
    push(hOf(0, 0, 0) * w, startId)
    local bestId, bestH = startId, hOf(0, 0, 0)
    local expanded, reachedId = 0, nil
    local reachR = cell * 1.2
    while n > 0 and expanded < budget do
        local top = pop()
        local nd = nodes[top[2]]
        if not nd.closed then
            nd.closed = true
            expanded = expanded + 1
            if o.yield and expanded % 60 == 0 then o.yield() end
            local h = hOf(nd.i, nd.j, nd.k)
            if h < bestH then bestH, bestId = h, top[2] end
            if flatOf(nd.i, nd.j) <= reachR and (not gy or math.abs(sy + nd.k * vcell - gy) <= vcell * 3) then reachedId = top[2] break end
            local pa = pos(nd.i, nd.j, nd.k)
            for di = -1, 1 do for dj = -1, 1 do for dk = -1, 1 do
                if di ~= 0 or dj ~= 0 or dk ~= 0 then
                    local i, j, k = nd.i + di, nd.j + dj, nd.k + dk
                    if math.abs(i) < 1000 and math.abs(j) < 1000 and math.abs(k) < 1000 then
                        local id = key(i, j, k)
                        local ex = nodes[id]
                        if not (ex and ex.closed) then
                            local extra = nodeCost(i, j, k)
                            if extra then
                                local pb = pos(i, j, k)
                                local len = math.sqrt((di * cell) ^ 2 + (dj * cell) ^ 2 + (dk * vcell) ^ 2)
                                local g2 = nd.g + len * (1 + extra) + (o.visit and o.visit(i, j, k) or 0)
                                if not ex or g2 < ex.g then
                                    if edgeFree(pa, pb, top[2], id) then
                                        nodes[id] = { i = i, j = j, k = k, g = g2, parent = top[2] }
                                        push(g2 + hOf(i, j, k) * w, id)
                                    end
                                end
                            end
                        end
                    end
                end
            end end end
        end
    end
    local endId = reachedId or bestId
    local path, id = {}, endId
    while id do
        local nd = nodes[id]
        table.insert(path, 1, pos(nd.i, nd.j, nd.k))
        id = nd.parent
    end
    return { path = path, reached = reachedId ~= nil, expanded = expanded, best = bestH }
end

-- shortcut a path: from each point jump to the farthest later point that can be reached in one swept move
function Pure.smoothPath(path, edgeFree)
    if #path <= 2 then return path end
    local out, i = { path[1] }, 1
    while i < #path do
        local j = #path
        while j > i + 1 and not edgeFree(path[i], path[j]) do j = j - 1 end
        out[#out + 1] = path[j]
        i = j
    end
    return out
end

-- Monte Carlo fallback: n random rollouts of up to `segs` swept moves (half of them aimed at the goal +-40 deg, half anywhere); the rollout
-- that ends closest to the goal (minus a revisit penalty) wins. rand() -> [0,1). Returns the point list or nil when nothing got 10 studs closer.
local atan2 = math.atan2 or function(y, x) return math.atan(y, x) end -- Luau has atan2, Lua 5.4+ takes two arguments in atan
function Pure.mcRollout(o)
    local n, segs = o.n or 64, o.segs or 5
    local sx, sy, sz = o.start.x, o.start.y, o.start.z
    local base = flat(o.start, o.goal)
    local bestPath, bestScore
    for _ = 1, n do
        local cur, path = { x = sx, y = sy, z = sz }, { { x = sx, y = sy, z = sz } }
        local toGoal = atan2(o.goal.z - sz, o.goal.x - sx)
        for _ = 1, segs do
            local ang = (o.rand() < 0.5) and (toGoal + (o.rand() - 0.5) * math.rad(80)) or (o.rand() * 2 * math.pi)
            local len = 25 + o.rand() * 40
            local dy = (o.rand() - 0.5) * 24
            local nxt = { x = cur.x + math.cos(ang) * len, y = cur.y + dy, z = cur.z + math.sin(ang) * len }
            if o.free and not o.free(nxt) then break end
            if not o.segFree(cur, nxt) then break end
            path[#path + 1] = nxt
            cur = nxt
            toGoal = atan2(o.goal.z - cur.z, o.goal.x - cur.x)
        end
        local score = flat(cur, o.goal) + (o.visit and o.visit(cur) or 0)
        if #path > 1 and (not bestScore or score < bestScore) then bestPath, bestScore = path, score end
    end
    if bestPath and flat(bestPath[#bestPath], o.goal) < base - 10 then return bestPath end
    return nil
end

-- remaining seconds -> "m:ss"
function Pure.etaText(sec)
    if type(sec) ~= 'number' or sec ~= sec or sec == math.huge then return '--:--' end
    sec = math.max(0, math.floor(sec + 0.5))
    return string.format('%d:%02d', math.floor(sec / 60), sec % 60)
end
-- <<< PURE

-- ================================================================
--  CORE: the game's _G, option readers, input guard, safe stepping, the Geppo mover
-- ================================================================

-- The game's _G (StamCheck, canuse, getWavePosition, SeaLevel ...) is getrenv()._G. The executor's own _G is a
-- different table, which is why Jesus Mode could not see getWavePosition.
local GG = (function()
    local ok, r = pcall(function() return getrenv()._G end)
    if ok and type(r) == 'table' then return r end
    return _G
end)()
local GG_READABLE = rawequal(GG, _G) == false

-- option readers that survive a control that was not built (returns the default)
local function optv(id, default)
    local O = getgenv().Options
    local o = O and O[id]
    if o and o.Value ~= nil then return o.Value end
    return default
end
local function tog(id, default)
    local T = getgenv().Toggles
    local t = T and T[id]
    if t then return t.Value == true end
    return default == true
end

-- Server check back-off. A note like "TP Check: 126 your Threshold: 97" scales every speed down for a while.
local Guard = { scale = 1, alerts = 0, last = '', noHopUntil = 0, fastUntil = 0,
    cap = nil, capUntil = 0, minY = nil, counts = {}, logFn = nil, pulseBlockUntil = 0 }
local function glog(msg) if Guard.logFn then Guard.logFn(msg) end end

local GPOInput = { cursorWarp = false, lastWarp = 0, focused = true, down = {} }
do
    local UIS = game:GetService('UserInputService')
    GPOInput.focusConns = {
        UIS.WindowFocused:Connect(function() GPOInput.focused = true end),
        UIS.WindowFocusReleased:Connect(function() GPOInput.focused = false end),
    }
end
-- false while the Roblox window is not the active window: every synthetic input stops, so alt-tab / the
-- Windows key always frees your mouse
function GPOInput.active()
    if not GPOInput.focused then return false end
    if type(isrbxactive) == 'function' then
        local ok, a = pcall(isrbxactive)
        if ok and a == false then return false end
    end
    return true
end
-- moving the real cursor is what locks your mouse: off unless you tick "Move cursor to target"
function GPOInput.warp(x, y)
    if not GPOInput.cursorWarp or not GPOInput.active() or type(mousemoveabs) ~= 'function' then return end
    if os.clock() - GPOInput.lastWarp < 0.2 then return end
    GPOInput.lastWarp = os.clock()
    pcall(mousemoveabs, x, y)
end
function GPOInput.key(name, hold)
    local code = Enum.KeyCode[name]
    if not code or not GPOInput.active() then return false end
    local VIM = game:GetService('VirtualInputManager')
    GPOInput.down[code] = true
    pcall(function() VIM:SendKeyEvent(true, code, false, game) end)
    task.wait(hold)
    pcall(function() VIM:SendKeyEvent(false, code, false, game) end)
    GPOInput.down[code] = nil
    return true
end
local function backpackModule(name)
    local bp = game:GetService('Players').LocalPlayer:FindFirstChildOfClass('Backpack')
    local m = bp and bp:FindFirstChild(name)
    if m and m:IsA('ModuleScript') then
        local ok, mod = pcall(require, m)
        if ok and type(mod) == 'table' then return mod end
    end
    return nil
end
GPOInput.backpackModule = backpackModule
-- M1 without any input: Backpack.MeleeScript calls InputCallbacks.Callbacks.Attack:PC_Activate() on a mouse press
-- while InputCallbacks.Utils.canAutoM1() is true. Calling the same two things works with the window tabbed out.
-- Returns true when handled that way; false means "module not found" and the caller may fall back to a click.
function GPOInput.m1Direct()
    local IC = backpackModule('InputCallbacks')
    local attack = IC and IC.Callbacks and IC.Callbacks.Attack
    if not attack or type(attack.PC_Activate) ~= 'function' then return false, 'Attack callback not found' end
    local U = IC.Utils
    if U and type(U.holdingValidMelee) == 'function' then
        local ok, v = pcall(U.holdingValidMelee)
        if ok and v == false then return true, 'no melee tool in hand' end
    end
    if U and type(U.canAutoM1) == 'function' then
        local ok, can = pcall(U.canAutoM1)
        if ok and can ~= true then return true, 'M1 not ready (cooldown, block or stun)' end
    end
    task.spawn(function() pcall(function() attack:PC_Activate() end) end) -- PC_Activate yields
    return true, 'fired'
end
-- true when the game would accept an M1 right now (same test the game's own M1 loop makes)
function GPOInput.m1Ready()
    local IC = backpackModule('InputCallbacks')
    local U = IC and IC.Utils
    if not U or type(U.canAutoM1) ~= 'function' then return true end
    local ok, can = pcall(U.canAutoM1)
    return ok and can == true
end
-- returns fired (bool), why
function GPOInput.click()
    local handled, why = GPOInput.m1Direct()
    if handled then return why == 'fired', why end
    if not GPOInput.active() then return false, 'window not focused and no Attack callback' end
    local cam = workspace.CurrentCamera
    if not cam then return false, 'no camera' end
    local VIM = game:GetService('VirtualInputManager')
    local vp = cam.ViewportSize
    GPOInput.down.mouse = true
    pcall(function() VIM:SendMouseButtonEvent(vp.X / 2, vp.Y / 2, 0, true, game, 0) end)
    task.wait(0.03 + math.random() * 0.03)
    pcall(function() VIM:SendMouseButtonEvent(vp.X / 2, vp.Y / 2, 0, false, game, 0) end)
    GPOInput.down.mouse = nil
    return true, 'clicked'
end
-- release anything still held (panic key, panic button, unload)
function GPOInput.releaseAll()
    local VIM = game:GetService('VirtualInputManager')
    for code in pairs(GPOInput.down) do
        if code == 'mouse' then
            local cam = workspace.CurrentCamera
            local vp = cam and cam.ViewportSize
            if vp then pcall(function() VIM:SendMouseButtonEvent(vp.X / 2, vp.Y / 2, 0, false, game, 0) end) end
        else
            pcall(function() VIM:SendKeyEvent(false, code, false, game) end)
        end
        GPOInput.down[code] = nil
    end
end

-- ================================================================
--  GPOSafe: one safe movement step. Thresholds come from alerts the game showed on screen:
--    "+Y Axis too fast: 34 / 17 | Ground: Not Grounded"  -> vertical limit about 17 studs/s in the air
--    "Minor Flight Strike ... Distance from Floor: 16.66" -> alert at about 16.7 studs above floor
--    "OverlapHead Noclip Detection: ...Terrain.Terrain.Part" -> head overlapping terrain
--    "TP Check: 80 your Threshold: 48" at 70 and 80 studs/s on foot
--  The checks run on the server and are NOT in the dump: these are observed trigger points, not the
--  real limits. The sliders in General Settings let you move them.
-- ================================================================
local GPOSafe = {}
function GPOSafe.on() return tog('GASafeMove', false) end
function GPOSafe.maxVy() return optv('GAMaxVy', 14) * Guard.scale end
function GPOSafe.maxSpeed() return optv('GAMaxSpeed', 120) * Guard.scale end
function GPOSafe.maxHeight() return optv('GAMaxHeight', 12) end
function GPOSafe.wave(pos)
    local f = GG.getWavePosition -- the game's own sea-surface height (SwimClientV2); a function at runtime
    if type(f) == 'function' then
        local ok, y = pcall(f, Vector3.new(pos.x, pos.y, pos.z))
        if ok and type(y) == 'number' then return y end
    end
    if type(GG.SeaLevel) == 'number' then return GG.SeaLevel end
    return nil
end
local function solidFolders()
    local inc = {}
    for _, n in ipairs({ 'Islands', 'Ships' }) do
        local f = workspace:FindFirstChild(n)
        if f then inc[#inc + 1] = f end
    end
    return inc
end
-- ground height below pos (islands / ships / env), else the sea surface, else nil
function GPOSafe.floorY(pos)
    local inc = solidFolders()
    if #inc > 0 then
        local p = RaycastParams.new()
        p.FilterType = Enum.RaycastFilterType.Include
        p.FilterDescendantsInstances = inc
        local hit = workspace:Raycast(Vector3.new(pos.x, pos.y + 2, pos.z), Vector3.new(0, -300, 0), p)
        if hit then
            -- a seabed part 11 studs under the water is not a floor to land on (log 19b9ac85: the idle landing took the character down
            -- to "7 over the seabed", under the surface, and it drowned): the sea surface wins when it is higher
            local w = GPOSafe.wave(pos)
            if w and w > hit.Position.Y then return w, 'sea' end
            return hit.Position.Y, 'ground'
        end
    end
    return GPOSafe.wave(pos), 'sea'
end
function GPOSafe.headBlocked(pos)
    local f = workspace:FindFirstChild('Islands')
    if not f then return false end
    local p = OverlapParams.new()
    p.FilterType = Enum.RaycastFilterType.Include
    p.FilterDescendantsInstances = { f }
    local ok, parts = pcall(function()
        return workspace:GetPartBoundsInRadius(Vector3.new(pos.x, pos.y + 1.5, pos.z), 2.4, p)
    end)
    return ok and #parts > 0
end

-- Inside map geometry: head or torso sphere overlaps an island part (same query family as the server's OverlapHead check, radius is a guess).
function GPOSafe.embedded(pos)
    local f = workspace:FindFirstChild('Islands')
    if not f then return false end
    local p = OverlapParams.new()
    p.FilterType = Enum.RaycastFilterType.Include
    p.FilterDescendantsInstances = { f }
    -- head only: a torso sphere also touches the ground the character stands on (log 8274bb2d: UNCLIP fired while standing on a roof)
    local ok, a = pcall(function() return workspace:GetPartBoundsInRadius(Vector3.new(pos.x, pos.y + 1.5, pos.z), 2.0, p) end)
    return ok and #a > 0
end

-- Nearest point (up to 40 studs) whose head sphere is not inside island geometry; nil when none. Shell order: down, up, then sideways.
function GPOSafe.freeNear(pos)
    local dirs = { {0,-1,0}, {0,1,0}, {1,0,0}, {-1,0,0}, {0,0,1}, {0,0,-1}, {1,0,1}, {-1,0,1}, {1,0,-1}, {-1,0,-1} }
    for _, r in ipairs({ 3, 5, 8, 12, 18, 26, 40 }) do
        for _, d in ipairs(dirs) do
            local m = math.sqrt(d[1] * d[1] + d[2] * d[2] + d[3] * d[3])
            local q = { x = pos.x + d[1] / m * r, y = pos.y + d[2] / m * r, z = pos.z + d[3] / m * r }
            if not GPOSafe.embedded(q) then return Vector3.new(q.x, q.y, q.z) end
        end
    end
    return nil
end

-- ================================================================
--  GPOMove: move the way the game's own Geppo / Sky Walk does, so the server sees a real skill use.
--  Source: Backpack.InputCallbacks.Geppo (tryGeppo) in the dump, and the Record session where 28 hops
--  were fired with Events.Skill:InvokeServer("Geppo", { char = <character>, cf = <CFrame> }):
--    hops 0.35 to 0.38 s apart, about 72 studs/s sideways, +7 studs up per hop, server answer
--    Events.skillManager("Geppo", 0.2) after each. The BodyVelocity runs 0.25 s.
--  Stamina is charged by the server when the skill remote lands, so it drains like a normal Geppo.
--  What the server does with the remote is NOT in the dump. In the session the TP Check threshold read
--  85 to 97 around Geppo chains, against 48 on foot, which is why this is the default mover.
-- ================================================================
local HOP = { TIME = 0.25, GAP = 0.11, UP = 25 }
local GPOMove = { flightUntil = 0, lastHop = -1e9, nextTry = 0, chain = false, anim = 1,
    budget = Pure.newBudget(), why = 'idle', count = 0, lastTick = nil, sprinting = false,
    lastPulse = -1e9, pulses = 0, velAt = -1e9, bv = nil }

local function rsvc() return game:GetService('ReplicatedStorage') end
local function localPlayer() return game:GetService('Players').LocalPlayer end

-- 'hops': the game's own hop (BodyVelocity + remote) for far trips.  'velocity': AssemblyLinearVelocity toward the goal.
-- 'glide': small CFrame steps.  Velocity and glide fire the skill remote on a timer (GPOMove.pulse).
function GPOMove.mode()
    local m = optv('GPOMoveMode', 'Velocity')
    if m == 'Geppo / Sky Walk' then return 'hops' end
    if m == 'Glide' then return 'glide' end
    if m == 'Body velocity' then return 'body' end
    if m == 'Cyborg Flight' then return 'flight' end
    return 'velocity'
end
function GPOMove.enabled() return GPOMove.mode() == 'hops' end
-- true while velocity travel owns the character (placeAt must not zero it or teleport)
function GPOMove.velocityOwned() return os.clock() - GPOMove.velAt < 0.06 end
function GPOMove.flying() return os.clock() < GPOMove.flightUntil end

-- the Events.Skill name for your fighting style (same choice the game makes)
function GPOMove.skill()
    local sf = rsvc():FindFirstChild('Stats' .. localPlayer().Name)
    if not sf then return nil, 'stats folder not ready' end
    local st = sf:FindFirstChild('Stats')
    local style = st and st:FindFirstChild('FightingStyle')
    local sk = sf:FindFirstChild('Skills')
    local sw, rok, bl = sk and sk:FindFirstChild('skyWalk'), sk and sk:FindFirstChild('Rokushiki'), sk and sk:FindFirstChild('BlackLeg')
    local styleName = style and style.Value
    local name = Pure.geppoSkill(styleName, sw and sw.Value == true)
    if not name then return nil, 'this style has no Geppo / Sky Walk' end
    if not Pure.geppoMasteryOk(styleName, { Rokushiki = rok and rok.Value, BlackLeg = bl and bl.Value }) then
        return nil, 'Geppo mastery too low'
    end
    return name, styleName
end

local function scaleHp(v)
    if type(GG.ScaleWithHP) == 'function' then
        local ok, r = pcall(GG.ScaleWithHP, v)
        if ok and type(r) == 'number' then return r end
    end
    return v
end
function GPOMove.hopSpeed() return scaleHp(Pure.hopSpeed(GG.running == true)) end

local function inCombat(char)
    return char:FindFirstChild('inCombat') ~= nil and not localPlayer():GetAttribute('IgnoreGeppoCombatRestriction')
end

-- the game's own preconditions for a Geppo, in the game's order. Returns true, skillName or false, reason.
function GPOMove.canHop()
    if os.clock() < Guard.noHopUntil then return false, 'paused after a server check note' end
    if not GG_READABLE then return false, 'game _G not readable (getrenv)' end
    local char = localPlayer().Character
    local hum = char and char:FindFirstChildOfClass('Humanoid')
    local hrp = char and char:FindFirstChild('HumanoidRootPart')
    if not hum or not hrp or hum.Health <= 0 then return false, 'no character' end
    local name, why = GPOMove.skill()
    if not name then return false, why end
    if GG.isCustomHUB ~= false or GG.canGlide ~= true then return false, 'game blocks Geppo right now' end
    if hum.Sit or hum.PlatformStand or hrp.Anchored or hum:GetState() == Enum.HumanoidStateType.Physics then
        return false, 'seated, stunned or anchored'
    end
    if char:GetAttribute('flyMode') then return false, 'flyMode' end
    if char:FindFirstChild('Cuffed') then return false, 'cuffed' end
    local evading = char:GetAttribute('evading') ~= nil
    if GG.check and type(GG.check.inspect) == 'function' then
        local ok, good = pcall(function() return GG.check:inspect(char) end)
        if ok and good == false and not evading and not char:FindFirstChild('ragcarry') then return false, 'stunned' end
    end
    if GG.canuse ~= true and not evading then return false, 'game busy (canuse)' end
    if GG.swimming ~= false then return false, 'swimming' end
    if not Pure.budgetCanHop(GPOMove.budget, inCombat(char)) then return false, 'combat budget: land to recover hops' end
    local okS, Skills = pcall(function() return require(rsvc().Modules.Skills) end)
    if okS and type(Skills) == 'table' and type(Skills.GetM) == 'function' then
        local okM, m = pcall(Skills.GetM, name)
        if okM and type(m) == 'table' and m.statreq and type(GG.MeetReq) == 'function' then
            local okR, met = pcall(GG.MeetReq, m.statreq, nil, true)
            if okR and met == false then return false, 'stat requirement not met' end
        end
    end
    -- the game checks "Sky Walk2" here for every style (stamina cost comes from that entry)
    if type(GG.StamCheck) == 'function' then
        local okC, enough = pcall(GG.StamCheck, 'Sky Walk2', true)
        if okC and enough ~= true then return false, 'stamina low' end
    end
    return true, name
end

-- one hop with velocity vel = {x,y,z}; vertical = true for the straight-up version. true when launched.
function GPOMove.launch(vel, vertical)
    local char = localPlayer().Character
    local hrp = char and char:FindFirstChild('HumanoidRootPart')
    local hum = char and char:FindFirstChildOfClass('Humanoid')
    if not hrp or not hum then return false end
    local name = GPOMove.skill()
    if not name then return false end
    local now = os.clock()
    local v3 = Vector3.new(vel.x, vel.y, vel.z)
    local cf = CFrame.lookAt(hrp.Position, v3 + hrp.Position) -- same CFrame the game sends
    if not vertical then
        hrp.CFrame = CFrame.lookAt(hrp.Position, hrp.Position + Vector3.new(vel.x, 0, vel.z))
    end
    local bv = Instance.new('BodyVelocity')
    bv.Name = 'geppo'
    bv.MaxForce = Vector3.new(1000000, 1000000, 1000000)
    bv.Velocity = v3
    bv.Parent = hrp
    game:GetService('Debris'):AddItem(bv, HOP.TIME)
    hum.AutoRotate = false
    task.delay(HOP.TIME, function()
        pcall(function()
            hum.AutoRotate = true
            hum:ChangeState(Enum.HumanoidStateType.GettingUp)
        end)
    end)
    task.delay(0.3, function() -- the game also drops a short-lived marker in the root part
        pcall(function()
            local b = Instance.new('BoolValue')
            b.Name = 'geppo'
            b.Parent = hrp
            game:GetService('Debris'):AddItem(b, HOP.TIME)
        end)
    end)
    task.spawn(function()
        local ev = rsvc():FindFirstChild('Events')
        local r = ev and ev:FindFirstChild('Skill')
        if r then pcall(function() r:InvokeServer(name, { char = char, cf = cf }) end) end
    end)
    pcall(function() -- visuals only: the game's own effect and animation
        if type(GG.PlayEffect) == 'function' then GG.PlayEffect('Geppo', nil, { char = char, cf = cf }) end
        local AnimUtil = require(rsvc().Modules.Shared.AnimUtil)
        local anim = rsvc().Util.Movement[(vertical and 'Geppo2' or 'Geppo') .. GPOMove.anim]
        local tr = AnimUtil.PlayHeld(hum.Animator, anim, { fadeIn = 0.25, priority = Enum.AnimationPriority.Action, bindTo = char })
        tr:AdjustWeight(5)
        tr:AdjustSpeed(2)
        task.delay(HOP.TIME, function() pcall(function() tr:Release(0.25) end) end)
    end)
    GPOMove.anim = GPOMove.anim % 2 + 1
    Pure.budgetOnHop(GPOMove.budget, inCombat(char))
    GPOMove.lastHop, GPOMove.flightUntil = now, now + HOP.TIME
    GPOMove.count = GPOMove.count + 1
    GPOMove.why = 'hopping (' .. name .. ')'
    return true
end

-- Fire the skill remote with no hop, so the server sees a Geppo / Sky Walk use while we move by velocity or glide.
-- Same call and argument layout as the game's tryGeppo: Events.Skill:InvokeServer(name, { char, cf }).
-- Interval: Options.GPOPulse (default 0.3 s; the recorded hops were 0.35 s apart), 0.2 s for 6 s after a
-- server check note. The server charges stamina for each one, as for a real Geppo. Returns true when fired.
-- Stamina of the local player: Stats<Name>.Stamina and its MaxValue (the HUD shows 0 / 395). nil when unreadable.
function GPOMove.stamina()
    local sf = rsvc():FindFirstChild('Stats' .. localPlayer().Name)
    local v = sf and sf:FindFirstChild('Stamina')
    if not v then
        local inner = sf and sf:FindFirstChild('Stats')
        v = inner and inner:FindFirstChild('Stamina')
    end
    if not v or type(v.Value) ~= 'number' then return nil end
    local mx = v.MaxValue
    return v.Value, (type(mx) == 'number' and mx > 0) and mx or nil
end

-- Reserve gate with hysteresis: stop firing below GPOStamFloor percent, resume above floor + 15. Fires cost stamina,
-- and a bar left at 0 cannot start regenerating while we keep spending it.
GPOMove.stamLocked = false
function GPOMove.staminaOk()
    local v, mx = GPOMove.stamina()
    if not v or not mx then return true end
    local pct = v / mx * 100
    local floor = optv('GPOStamFloor', 20)
    if GPOMove.stamLocked then
        if pct >= floor + 15 then GPOMove.stamLocked = false end
    elseif pct < floor then
        GPOMove.stamLocked = true
        glog(string.format('skill fires paused: stamina %.0f / %.0f (%.0f%%)', v, mx, pct))
    end
    return not GPOMove.stamLocked
end

function GPOMove.pulse(dir)
    if not tog('GPOFireSkill', true) then return false end
    local now = os.clock()
    if not GPOMove.staminaOk() then GPOMove.why = 'skill fires paused: stamina reserve' return false end
    if now < Guard.pulseBlockUntil then return false end -- a charge skill is running: its stamina is not ours to spend
    local gap = now < Guard.fastUntil and 0.2 or optv('GPOPulse', 0.3)
    if now - GPOMove.lastPulse < gap then return false end
    local char = localPlayer().Character
    local hrp = char and char:FindFirstChild('HumanoidRootPart')
    local hum = char and char:FindFirstChildOfClass('Humanoid')
    if not hrp or not hum or hum.Health <= 0 or char:FindFirstChild('Cuffed') then return false end
    local name, why = GPOMove.skill()
    if not name then GPOMove.why = 'no skill fire: ' .. tostring(why) return false end
    if type(GG.StamCheck) == 'function' then
        local ok, enough = pcall(GG.StamCheck, 'Sky Walk2', true)
        if ok and enough ~= true then GPOMove.why = 'no skill fire: stamina low' return false end
    end
    local ev = rsvc():FindFirstChild('Events')
    local r = ev and ev:FindFirstChild('Skill')
    if not r then GPOMove.why = 'no skill fire: Events.Skill missing' return false end
    local look = hrp.CFrame.LookVector
    if typeof(dir) == 'Vector3' and dir.Magnitude > 0.01 then look = dir.Unit end
    local cf = CFrame.lookAt(hrp.Position, hrp.Position + look)
    GPOMove.lastPulse = now
    GPOMove.pulses = GPOMove.pulses + 1
    GPOMove.why = 'skill fire (' .. name .. ') + ' .. GPOMove.mode()
    task.spawn(function()
        local okR, res = pcall(function() return r:InvokeServer(name, { char = char, cf = cf }) end)
        if not okR then glog('pulse ' .. name .. ' failed: ' .. tostring(res)) end
    end)
    return true
end

local function budgetTick()
    local now = os.clock()
    local last = GPOMove.lastTick
    GPOMove.lastTick = now
    if not last then return end
    local char = localPlayer().Character
    local hum = char and char:FindFirstChildOfClass('Humanoid')
    local rc = rsvc():FindFirstChild('reservedCode')
    local grounded = hum ~= nil and hum.FloorMaterial ~= Enum.Material.Air
    Pure.budgetTick(GPOMove.budget, grounded, math.min(now - last, 1),
        rc ~= nil and rc:GetAttribute('InstantGeppoLandingReset') == true)
end

-- Called by GPOSafe.step every frame while something is travelling. true = the hop owns this frame
-- (airborne, the short gap between chained hops, or just launched); false = glide as usual.
function GPOMove.drive(cur, goal)
    if not GPOMove.enabled() then GPOMove.chain = false return false end
    budgetTick()
    local now = os.clock()
    if now < GPOMove.flightUntil then return true end
    if Pure.dist(cur, goal) <= optv('GPOHopMin', 30) then GPOMove.chain = false return false end
    if now < GPOMove.lastHop + HOP.TIME + HOP.GAP then return GPOMove.chain end
    if now < GPOMove.nextTry then return false end
    local ok, why = GPOMove.canHop()
    if not ok then
        GPOMove.why, GPOMove.nextTry, GPOMove.chain = 'gliding: ' .. tostring(why), now + 0.6, false
        return false
    end
    local vel, vertical = Pure.hopVelocity(cur, goal, GPOMove.hopSpeed(), scaleHp(HOP.UP), HOP.TIME, 2)
    GPOMove.chain = GPOMove.launch(vel, vertical)
    return GPOMove.chain
end

-- hop along a free 3D direction (Fly in hop mode). dir = Vector3, any length. true when launched.
function GPOMove.hopDir(dir)
    if os.clock() < GPOMove.lastHop + HOP.TIME + HOP.GAP then return false end
    local ok, why = GPOMove.canHop()
    if not ok then GPOMove.why = 'fly: ' .. tostring(why) return false end
    local s = GPOMove.hopSpeed()
    local h = Vector3.new(dir.X, 0, dir.Z)
    if h.Magnitude < 0.05 then return GPOMove.launch({ x = 0, y = s, z = 0 }, true) end
    local hu = h.Unit
    local vy = math.clamp(dir.Y * s, -s, scaleHp(HOP.UP))
    return GPOMove.launch({ x = hu.X * s, y = vy, z = hu.Z * s }, false)
end

-- Sprint through the game's own Run callback (what Movements.lua does for AutoRun): hops then use 75, not 50.
function GPOMove.setSprint(on)
    local IC = GPOInput.backpackModule('InputCallbacks')
    local run = IC and IC.Callbacks and IC.Callbacks.Run
    if not run or type(run.PC_Activate) ~= 'function' then return false end
    if on and not GPOMove.sprinting then
        GPOMove.sprinting = true
        run.HoldingRun = true
        GG.running = true
        task.spawn(function() pcall(function() run:PC_Activate() end) end)
    elseif not on and GPOMove.sprinting then
        GPOMove.sprinting = false
        run.HoldingRun = false
        GG.running = false
    end
    return true
end

-- bounded step: vertical speed, height above floor, never advancing into terrain (Safe movement)
local function safeStep(cur, goal, speed, dt)
    if not GPOSafe.on() then return Pure.stepToward(cur, goal, speed, dt) end
    local maxVy, maxH = GPOSafe.maxVy(), GPOSafe.maxHeight()
    speed = math.min(speed, GPOSafe.maxSpeed())
    local g = goal
    local gFloor = GPOSafe.floorY(goal)
    if gFloor then g = { x = goal.x, y = Pure.capHeight(goal.y, gFloor, maxH), z = goal.z } end
    local nxt, arrived = Pure.stepToward(cur, g, speed, dt)
    nxt = Pure.limitVertical(cur, nxt, dt, maxVy, maxVy * 2.5)
    local nFloor = GPOSafe.floorY(nxt)
    if nFloor and nxt.y > nFloor + maxH and nxt.y > cur.y then nxt = { x = nxt.x, y = cur.y, z = nxt.z } end
    if GPOSafe.headBlocked(nxt) then
        local cFloor = GPOSafe.floorY(cur)
        if cFloor and cur.y >= cFloor + maxH then return { x = cur.x, y = cur.y, z = cur.z }, false end -- cannot climb higher: hold
        return { x = cur.x, y = cur.y + maxVy * dt, z = cur.z }, false
    end
    return nxt, arrived
end

-- one movement step toward goal. Mode 'hops': far trips are hops. Otherwise a velocity or glide step, and the
-- Geppo skill remote is fired on a timer whenever we move, so the server accepts the movement.
-- Returns the position to place the character at (velocity travel returns cur: the velocity moves it) and arrived.
function GPOSafe.step(cur, goal, speed, dt)
    GPOMove.stepAt = os.clock()
    if GPOMove.drive(cur, goal) then return { x = cur.x, y = cur.y, z = cur.z }, false end
    Guard.scale = Pure.scaleRecover(Guard.scale, dt)
    goal = Pure.clampMinY(goal, Guard.minY) -- lava: never aim below the surface
    if tog('GPOAdaptiveCap', true) then speed = Pure.adaptiveCap(speed, Guard.cap, os.clock(), Guard.capUntil) end
    if GPOMove.mode() == 'flight' and GPOMove.flightStep then
        local fn, fa, handled = GPOMove.flightStep(cur, goal, speed * Guard.scale, dt)
        if handled then return fn, fa end
    end
    local nxt, arrived = safeStep(cur, goal, speed * Guard.scale, dt)
    local dx, dy, dz = nxt.x - cur.x, nxt.y - cur.y, nxt.z - cur.z
    if dx * dx + dy * dy + dz * dz < 1e-4 then return nxt, arrived end
    local dir = Vector3.new(dx, dy, dz)
    -- only real travel earns a Geppo fire; tiny follow-steps during a fight would drain stamina for nothing
    if dt > 0 and dir.Magnitude / dt >= 25 then GPOMove.pulse(dir) end
    local mode = GPOMove.mode()
    if (mode == 'velocity' or mode == 'body') and not arrived and Pure.dist(nxt, goal) > 3 then
        local char = localPlayer().Character
        local hrp = char and char:FindFirstChild('HumanoidRootPart')
        if hrp and dt > 0 then
            if mode == 'body' then
                -- the same object the game's own Geppo makes: BodyVelocity "geppo", MaxForce 1e6
                local bv = GPOMove.bv
                if not bv or bv.Parent ~= hrp then
                    bv = Instance.new('BodyVelocity')
                    bv.Name = 'geppo'
                    bv.MaxForce = Vector3.new(1000000, 1000000, 1000000)
                    bv.Parent = hrp
                    GPOMove.bv = bv
                end
                bv.Velocity = dir / dt
                game:GetService('Debris'):AddItem(bv, 0.15) -- gone shortly after we stop feeding it
            else
                hrp.AssemblyLinearVelocity = dir / dt
            end
            GPOMove.velAt = os.clock()
            return { x = cur.x, y = cur.y, z = cur.z }, false
        end
    end
    GPOMove.velAt = -1e9 -- close to the goal: place exactly (placeAt zeroes the velocity)
    return nxt, arrived
end

-- ================================================================
--  BUILDER layout: every group on the GPO tab, and ALL the general settings
--  Linoria: Tab:AddLeftTabbox(name) -> :AddTab(name) gives a group that takes the same Add* calls.
-- ================================================================
local STYLES = { 'Behind', 'Above', 'Beside', 'Front', 'Left', 'Right', 'Orbit' }

local function buildLayout(C)
    local Tab = C.Tabs.GPO
    local ui = C.ui

    -- left column: things you switch on
    local farm = Tab:AddLeftTabbox('Farm')
    ui.farmMobs, ui.farmBoss, ui.farmJozu, ui.farmRaid, ui.farmWorld = farm:AddTab('Mobs'), farm:AddTab('Bosses'), farm:AddTab('Jozu'), farm:AddTab('Raid'), farm:AddTab('World')
    local combat = Tab:AddLeftTabbox('Combat')
    ui.attack, ui.skills, ui.misc = combat:AddTab('Attack'), combat:AddTab('Skills'), combat:AddTab('Misc')
    local vis = Tab:AddLeftTabbox('Visuals')
    ui.esp, ui.bossTrack, ui.streamer = vis:AddTab('ESP'), vis:AddTab('Bosses'), vis:AddTab('Hide')

    -- right column: status and the settings every feature shares
    ui.status = Tab:AddRightGroupbox('Status')
    local general = Tab:AddRightTabbox('General Settings')
    ui.gMove, ui.gPlace, ui.gSafe, ui.gHook = general:AddTab('Move'), general:AddTab('Place'), general:AddTab('Safety'), general:AddTab('Hook')
    local go = Tab:AddRightTabbox('Go')
    ui.travel, ui.moveTools = go:AddTab('Travel'), go:AddTab('Move tools')
    local world = Tab:AddRightTabbox('World')
    ui.ship, ui.servers, ui.perf, ui.party = world:AddTab('Events'), world:AddTab('Servers'), world:AddTab('Perf'), world:AddTab('Party')
    ui.gates = Tab:AddRightGroupbox('Not wired')

    local Options = C.Options

    -- ---------- General Settings > Move ----------
    ui.gMove:AddDropdown('GPOMoveMode', { Text = 'Mover', Values = { 'Geppo / Sky Walk', 'Velocity', 'Body velocity', 'Glide', 'Cyborg Flight' }, Default = 2,
        Tooltip = 'Velocity: sets the character velocity toward the goal. Body velocity: the same, through a BodyVelocity named geppo like the game makes. Glide: small CFrame steps. Geppo / Sky Walk: far trips are the game\'s own hops. Cyborg Flight: the game\'s own T flight (Cyborg only), so the server sees real flight; you hover at any height. Whatever else you pick, the Geppo skill remote is fired while you move (next toggle).' })
    ui.gMove:AddToggle('GPOPlanner', { Text = '3D route planner (A*, tunnels, arches, over walls)', Default = true,
        Tooltip = 'Used by every travel and by all farms through the smart path. Off = the old pathfinding.' })
    ui.gMove:AddToggle('GPOSmartPath', { Text = 'Smart pathfinding (route around walls)', Default = true,
        Tooltip = 'Travel and mob / boss approaches test the straight line first. If a wall is in the way it finds a route with PathfindingService and follows it, cutting corners only where it can see. Stuck three times: noclip for 5 s (next toggle).' })
    ui.gMove:AddToggle('GPOPathNoclip', { Text = 'Noclip when stuck (last resort)', Default = true,
        Tooltip = 'Only after pathfinding and re-planning failed three times in a row. Noclip is switched off again afterwards.' })
    ui.gMove:AddToggle('GPOAvoidZipline', { Text = 'Never ride ziplines', Default = true,
        Tooltip = 'While a farm or travel moves you, the game\'s zipline detection is switched off, and a ride that already started is left the way the jump button does. Restored a few seconds after you stop.' })
    ui.gMove:AddToggle('GPOFireSkill', { Text = 'Fire Geppo skill while moving', Default = true,
        Tooltip = 'Events.Skill:InvokeServer(<Geppo / Sky Walk>, { char, cf }) on a timer while any farm, travel or fly moves you. The server charges stamina for each one. If the server still corrects your position, lower the interval.' })
    ui.gMove:AddSlider('GPOPulse', { Text = 'Skill fire interval (s)', Default = 0.3, Min = 0.2, Max = 0.6, Rounding = 2,
        Tooltip = 'Recorded Geppo hops were 0.35 s apart; the server answered with a 0.2 s cooldown. It fires every 0.2 s for 6 s after a server check note.' })
    ui.gMove:AddSlider('GPOStamFloor', { Text = 'Keep stamina above (%)', Default = 20, Min = 0, Max = 60, Rounding = 0,
        Tooltip = 'Skill fires pause below this percent of your stamina bar and resume 15 points above it, so the bar can regenerate and skills such as Missile Shower have stamina to run on.' })
    ui.gMove:AddSlider('GPOSpeed', { Text = 'Travel speed (studs/s)', Default = 80, Min = 20, Max = 250, Rounding = 0,
        Tooltip = 'Used by Velocity and Glide. Geppo hops use the game\'s own 50 / 75.' })
    ui.gMove:AddSlider('GPOHopMin', { Text = 'Hop when farther than', Default = 30, Min = 10, Max = 150, Rounding = 0,
        Tooltip = 'Geppo / Sky Walk mover only: closer than this it glides, so fights stay precise.' })
    ui.gMove:AddToggle('GPOSprint', { Text = 'Sprint while moving', Default = false,
        Tooltip = 'Runs the game\'s own Run callback. Hops then use 75 studs/s instead of 50 (ScaleWithHP(_G.running and 75 or 50)).' })
    ui.gMove:AddDivider()
    ui.gMove:AddToggle('GASafeMove', { Text = 'Limit speed / height (safe movement)', Default = false,
        Tooltip = 'Caps travel speed, vertical speed and height above floor, and never steps into terrain. Off by default.' })
    ui.gMove:AddSlider('GAMaxSpeed', { Text = 'Max travel speed', Default = 120, Min = 20, Max = 250, Rounding = 0 })
    ui.gMove:AddSlider('GAMaxVy', { Text = 'Max vertical speed', Default = 14, Min = 5, Max = 60, Rounding = 0,
        Tooltip = 'Observed alert before the skill remote was fired: "+Y Axis too fast: 34 / 17".' })
    ui.gMove:AddSlider('GAMaxHeight', { Text = 'Max height above floor', Default = 12, Min = 3, Max = 60, Rounding = 0,
        Tooltip = 'Observed alert before the skill remote was fired: Minor Flight Strike at 16.66 above floor.' })

    -- ---------- General Settings > Place ----------
    ui.gPlace:AddLabel('Mobs (every mob farm)')
    ui.gPlace:AddDropdown('GPOMobStyle', { Text = 'Stand', Values = STYLES, Default = 2 })
    ui.gPlace:AddSlider('GPOMobDist', { Text = 'Distance', Default = 4, Min = 1, Max = 20, Rounding = 0 })
    ui.gPlace:AddSlider('GPOMobHeight', { Text = 'Height (hover height for Above)', Default = 30, Min = -3, Max = 60, Rounding = 0 })
    ui.gPlace:AddDivider()
    ui.gPlace:AddLabel('Bosses (every boss farm)')
    ui.gPlace:AddDropdown('GPOBossStyle', { Text = 'Stand', Values = STYLES, Default = 2 })
    ui.gPlace:AddSlider('GPOBossDist', { Text = 'Distance / orbit radius', Default = 14, Min = 3, Max = 60, Rounding = 0 })
    ui.gPlace:AddSlider('GPOBossHeight', { Text = 'Height', Default = 35, Min = 2, Max = 60, Rounding = 0,
        Tooltip = 'M1 only reaches about 14 studs; use Skills above that. Missile Shower is aimed at the target from up here, so Law raid scientists\' fruit attacks stay below you. Untested height: the server may send a Flight Strike note above ~15 studs of floor distance.' })
    ui.gPlace:AddDivider()
    ui.gPlace:AddSlider('GPOTargetBand', { Text = 'Only targets within this height (studs)', Default = 80, Min = 0, Max = 400, Rounding = 0,
        Tooltip = 'Factory and Law raid farms ignore targets more than this far above or below you (0 = any). The raid platform is about 220 studs above the island Factory, and the Scientists down there are unreachable from it.' })
    ui.gPlace:AddToggle('GPOCapHover', { Text = 'Cap hover height unless Cyborg Flight', Default = true,
        Tooltip = 'The server sent "Greater Flight Strike ... Distance from Floor: >15" notes (then a kick) while hovering at 30 with the Velocity mover. With any other mover the hover height is limited to the cap below. The hover trial sets the cap.' })
    ui.gPlace:AddSlider('GPOHoverCap', { Text = 'Hover cap (studs above floor)', Default = 18, Min = 6, Max = 60, Rounding = 0 })
    ui.gPlace:AddToggle('GPOStayHigh', { Text = 'Stay high between attacks', Default = true,
        Tooltip = 'Hover at the Height above, dive to the strike height when an M1 is ready and the target is near, rise again after. Only used when the attack mode includes M1; skill-only fights just hover.' })
    ui.gPlace:AddToggle('GPOHighMobs', { Text = '  ...on mob farms', Default = true })
    ui.gPlace:AddToggle('GPOHighBosses', { Text = '  ...on boss farms', Default = true })
    ui.gPlace:AddSlider('GPOStrikeHeight', { Text = 'Strike height (when attacking)', Default = 6, Min = 0, Max = 20, Rounding = 0 })
    ui.gPlace:AddSlider('GPOOrbitSpeed', { Text = 'Orbit speed (rad/s)', Default = 1.2, Min = 0.2, Max = 6, Rounding = 1 })

    -- ---------- General Settings > Safety ----------
    ui.gSafe:AddSlider('GPOMinHealth', { Text = 'Pause below HP %', Default = 40, Min = 5, Max = 90, Rounding = 0 })
    ui.gSafe:AddSlider('GPOPlayerRadius', { Text = 'Pause if a player is within', Default = 45, Min = 0, Max = 150, Rounding = 0,
        Tooltip = '0 = never pause for players.' })
    ui.gSafe:AddToggle('GPOBossIgnorePlayers', { Text = 'Boss fights ignore nearby players', Default = true })
    ui.gSafe:AddToggle('GPOAdaptiveCap', { Text = 'Cap speed after a TP Check note', Default = true,
        Tooltip = 'A "TP Check: 126 your Threshold: 97" note caps travel speed at 90% of the named threshold for 15 s, then lets go. It only acts after a note.' })
    ui.gSafe:AddToggle('BG_AlertWatch', { Text = 'Also slow down after a server check note', Default = false,
        Tooltip = 'A note like "TP Check: 126 your Threshold: 97" always makes the skill fire every 0.2 s for 6 s. With this on it also cuts every speed by 15% (down to 50%) and pauses hops for 4 s; it recovers by 1% per second.' })
    ui.gSafe:AddToggle('GAMoveCursor', { Text = 'Move cursor to target (can lock the mouse)', Default = false,
        Callback = function(v) C.setCursorWarp(v) end })
    ui.gSafe:AddLabel('Panic key'):AddKeyPicker('GAPanicKey', { Default = 'RightControl', NoUI = true, Mode = 'Hold', Text = 'Panic key' })
    ui.gSafe:AddToggle('GPOIdleLand', { Text = 'Idle landing + Geppo fire above 13 studs', Default = true,
        Tooltip = 'When no fight or travel is moving you, sink to 7 above the floor; above 13 it keeps firing the real Geppo / Sky Walk skill remote. Answers "Greater Flight Strike ... >15" notes while standing still in the air.' })
    ui.gSafe:AddToggle('GPOFallGuard', { Text = 'Fall guard (brake a long fall)', Default = true,
        Tooltip = 'If you fall faster than 45 studs/s with more than 10 studs of floor under you (knocked out of the air, ragdoll, a failed hop), the downward speed is cut to 20 studs/s and a Geppo fire goes out, so you land without the fall damage. It only ever slows a fall.' })
    ui.gSafe:AddToggle('GPOAntiAFK', { Text = 'Anti-AFK (no 20 min idle kick)', Default = true,
        Tooltip = 'Answers Roblox\'s idle event with a virtual click, so a long farm is not kicked for inactivity.' })
    ui.gSafe:AddToggle('GALoopCounter', { Text = 'Loop counter box', Default = true, Callback = function(v) C.showCounter(v) end })
    ui.gSafe:AddButton({ Text = 'Reset counter', Func = function() C.resetCounter() end })

    -- ---------- Status ----------
    C.statusLabel = ui.status:AddLabel('Status: idle', true)
    ui.status:AddButton({ Text = 'Panic stop', Func = function() C.panicStop() end })
    ui.status:AddToggle('GPOAutoSaveLog', { Text = 'Write the log to GPO_log.txt as it happens', Default = true,
        Tooltip = 'Appends every log line to GPO_log.txt once a second, so the file is complete up to a kick or crash.' })
    ui.status:AddToggle('GPOLog', { Text = 'Record debug log', Default = true,
        Tooltip = 'Keeps the last 500 lines: skill casts, holds and releases, M1 state changes, server notes, mover trials.' })
    ui.status:AddToggle('GPOLogHumanoids', { Text = 'Log every nearby humanoid (xyz, hp)', Default = true,
        Tooltip = 'Every 3 s: up to 14 nearest NPCs and players within 350 studs with position, health and distance. About 0.5 MB of log per hour.' })
    ui.status:AddButton({ Text = 'Log combat snapshot', Tooltip = 'Writes stamina, canuse, M1 readiness, stun / block flags and leftover overrides into the log. Press it while the attack is stuck.', Func = function() if C.snapshot then C.log('snapshot: ' .. C.snapshot()) C.notify('Snapshot added to the log.') end end })
    ui.status:AddButton({ Text = 'Copy log', Func = function() C.copyLog() end })
    ui.status:AddButton({ Text = 'Save log to file', Func = function() C.saveLog() end })
    ui.status:AddButton({ Text = 'Clear log', Func = function() C.clearLog() end })

    -- ---------- Combat > Attack (settings every fight reads) ----------
    ui.attack:AddDropdown('GPOWeapon', { Text = 'Weapon', Values = {}, Default = nil, AllowNull = true })
    ui.attack:AddButton({ Text = 'Refresh weapons', Func = function()
        local names = {}
        local bp = C.LocalPlayer:FindFirstChildOfClass('Backpack')
        if bp then for _, t in ipairs(bp:GetChildren()) do if t:IsA('Tool') then names[#names + 1] = t.Name end end end
        Options.GPOWeapon:SetValues(names)
    end })
    ui.attack:AddDropdown('GPOAttack', { Text = 'Attack mode', Values = { 'M1', 'Skills', 'M1 + Skills' }, Default = 2 })
    ui.attack:AddToggle('GPOAimLock', { Text = 'Aim camera at target', Default = false,
        Tooltip = 'Off by default. On: your camera is turned to the target every swing. Skills and the laser aim without it.' })

    -- ---------- Combat > Skills ----------
    ui.skills:AddDropdown('GPOSkills', { Text = 'Skills to use', Values = C.skillNames(), Multi = true, Default = { ['Missle Shower'] = true },
        Tooltip = 'Read from PlayerGui.Keys.Frame (KeySetup). Press Refresh after you change style or tool. The game\'s own stamina, cooldown and key bindings still apply.' })
    ui.skills:AddToggle('GPOSkillHover', { Text = 'Stay in the air while a skill runs', Default = true,
        Tooltip = 'Holds your height after the Missile Shower lift (and during the laser) so you do not fall. Not used while a fight is placing you.' })
    ui.skills:AddToggle('GPOChainTargets', { Text = 'Missile Shower moves on to the next target', Default = true,
        Tooltip = 'When the target dies during a hold, the aim jumps to the nearest live one instead of releasing, so the next cast does not wait out the cooldown. Stops when nothing is left in range.' })
    ui.skills:AddToggle('GPOClusterAim', { Text = 'Aim at the densest group (mob farms)', Default = true,
        Tooltip = 'Aims the rain at the middle of the largest cluster of same-name mobs near you, so one hold hits as many as possible. Mobs are not pulled together; this only picks the best spot.' })
    ui.skills:AddSlider('GPOClusterRadius', { Text = 'Group radius (studs)', Default = 14, Min = 4, Max = 40, Rounding = 0,
        Tooltip = 'How close mobs must be to count as one group. The real Missile Shower splash radius is not in the dump, so this is a guess; tune it from what you see.' })
    ui.skills:AddSlider('GPOChainRange', { Text = 'Next-target range (studs)', Default = 120, Min = 30, Max = 400, Rounding = 0 })
    ui.skills:AddToggle('GAFightBlock', { Text = 'Hold block while waiting for a skill cooldown', Default = true,
        Tooltip = "Boss fights with M1 off: while every ticked skill is cooling down (more than 1.2 s left) and you are in range, the game's block (the F key: _G.HoldingBlockKey) is held, and let go before the next cast. Auto Buso Haki strengthens it. Released when the fight ends or the block is broken (a BlockBroken child on you; that name comes from Juzo, not yet seen on you). Not yet seen in game: whether the flag alone starts the block (the key is pressed as well when the window is focused)." })
    ui.skills:AddSlider('GPOLaserHold', { Text = 'Laser Pulsar charge (s)', Default = 1.5, Min = 0.5, Max = 10, Rounding = 1,
        Tooltip = 'Held after a 0.4 s windup. The laser fires on release, along the way your character faces; it is turned to the target while charging.' })
    ui.skills:AddSlider('GPOMissileRaise', { Text = 'Rise before a hold skill (studs)', Default = 6, Min = 0, Max = 6, Rounding = 1,
        Tooltip = 'During the 0.4 s windup of Missile Shower / Laser Pulsar the character is held from falling and rises this far (15 studs/s, under the server limit of 17 up). Log e480f02a: it fell about 10 studs there.' })
    ui.skills:AddSlider('GPOMissileClimb', { Text = 'Missile Shower: climb to (studs above the floor)', Default = 70, Min = 0, Max = 90, Rounding = 0,
        Tooltip = 'While Missile Shower is held the character climbs at 15 studs/s (server limit 17 up) to this height over the floor and stays there, out of the enemies\' reach. 0 = off. Capped by the ceiling above you. Log 6222557f: 60 studs up during the shower raised no Flight Strike; they only came after it ended. Whether the shower still hits from this high is not known: lower it if it misses.' })
    ui.skills:AddSlider('GPOMissileHold', { Text = 'Missile Shower hold limit (s)', Default = 13, Min = 2, Max = 14, Rounding = 1,
        Tooltip = 'Upper limit for the hold. Log 3a69d8e3: the full shower runs about 11 s, and the old 9.1 s hold cut the last ~2 s. The hold now ends when the game removes the CyborgUlting marker from your character, or at this limit.' })
    ui.skills:AddButton({ Text = 'Refresh skills', Func = function() Options.GPOSkills:SetValues(C.skillNames()) end })
end

-- ================================================================
--  BUILDER engine: helpers every farm and tool shares. No UI is made here.
-- ================================================================
-- Build-dependent values, all from the dump (placeId 7465136166, placeVersion 1662).
local CFG = {
    BUILD = { placeId = 7465136166, gameId = 648454481, placeVersion = 1662 },
    -- ReplicatedStorage.Replication.Bosses: ObjectValue.Value = boss Humanoid (same filter as BossHPs L1135).
    BOSS_FOLDER = { 'Replication', 'Bosses' },
    -- Boss MODEL names are UNCONFIRMED: no boss was spawned in the dumps. Patterns are substrings
    -- (case, apostrophes and spaces ignored). "Jozu" has no dump hits; "Juzo" is a Bounty Poster tool name.
    BAAL_PATTERNS = { "Ba'al", 'Baal' },
    JOZU_PATTERNS = { 'Jozu', 'Juzo', 'Diamondback' },
    -- Factory quests "Help Warren" / "Help Admiral Jackson": TargetNPC "Scientist" / "Law" (QuestHandle, QuestTracker).
    FACTORY_PATTERNS = { 'Scientist', 'Law' },
    BOUNTY_BOSS_DEFAULT = 'Ghost Princess, Ryuma, Borj', -- all three names seen as models in workspace.BountyCharacters (recording gpo_1796429502)
    -- Skills with a direct callback on Backpack.SkillCallbacks.Skills.<STYLE> (Cyborg.lua). Every other skill is
    -- used through its bound key. hold = how long the game's charge key is held, fallbackKey = its default key.
    STYLE = 'Cyborg',
    DIRECT = {
        ['Machine Gun Blows'] = { cd = 20, hold = 0.06, method = 'MachineGunBlows' },
        ['Laser Pulsar'] = { cd = 14, hold = 1.5, windup = 0.4, face = true, holdOption = 'GPOLaserHold', fallbackKey = 'R', method = 'LaserPulsar' },
        -- Cyborg.lua MissleShower: 0.4 s windup, Events.Skill:InvokeServer("Missle Shower", mouseCF), a 0.55 s lift
        -- (BodyVelocity "geppo", up 60), then a hold on X (up to 10 s) while AimStream.send(..., mouseCF.Position)
        -- every 0.09 s. lift = seconds from the call until the hold starts; holdOption = the slider that sets the hold.
        ['Missle Shower'] = { cd = 20, hold = 13, lift = 1.1, cdFromRelease = true, endMarker = 'CyborgUlting', holdOption = 'GPOMissileHold', fallbackKey = 'X', method = 'MissleShower' },
        -- Cyborg.lua SelfRepair: Grounded skill, 45 stamina, 25 s cooldown, a Z charge that heals gradually for up to 10 s and ends early when the
        -- game's own "inspect" check fails (a hit). hold 8 keeps Z down for most of that; it was 1.5, which ended the heal almost at once.
        ['Self Repair'] = { cd = 25, hold = 8, fallbackKey = 'Z', method = 'SelfRepair' },
    },
    DEFAULT_SKILLS = { 'Machine Gun Blows', 'Laser Pulsar', 'Missle Shower', 'Self Repair' },
    KEYS_GUI = 'Keys', -- PlayerGui.Keys.Frame.<skill>:GetAttribute('buttonKey') = "Enum.KeyCode.X" (KeySetup L274-L345)
    FRUIT_REMOTE = 'FruitStorage', FRUIT_MARKER = 'FruitEater', -- Guis.Core.StoreFruit L51-L90
    COMPASS = 'CompassGuider', MERCHANT_COMPASS = 'Traveling Merchant',
    MERCHANT_REMOTE = 'TravelingMerchentRemote', -- the game's own spelling; InvokeServer('OpenShop')
    HUB_URL = 'https://raw.githubusercontent.com/yahzuu/Yazu/main/main.lua',
}

local function buildEngine(C)
    local Players, RunService, RS, LP = C.Players, C.RunService, C.RS, C.LocalPlayer
    local Options, Toggles = C.Options, C.Toggles

    C.CFG = CFG
    C.status = 'idle'
    C.conns, C.cleanups, C.hb = {}, {}, {}
    C.jobs, C.exclusive, C.toggleIds = {}, {}, {}
    C.world = { boss = nil } -- set by the server-note watcher (tools)

    function C.setStatus(s) C.status = s end
    function C.notify(msg) pcall(function() C.Library:Notify('[GPO] ' .. msg, 4) end) end
    function C.onCleanup(fn) C.cleanups[#C.cleanups + 1] = fn end
    function C.onHeartbeat(fn) C.hb[#C.hb + 1] = fn end

    C.conns[#C.conns + 1] = RunService.Heartbeat:Connect(function(dt)
        for _, fn in ipairs(C.hb) do pcall(fn, dt) end
    end)

    -- ---------- character ----------
    function C.character() return LP.Character end
    function C.root()
        local c = LP.Character
        return c and c:FindFirstChild('HumanoidRootPart')
    end
    function C.humanoid()
        local c = LP.Character
        return c and c:FindFirstChildOfClass('Humanoid')
    end
    function C.toPos(v) return { x = v.X, y = v.Y, z = v.Z } end
    function C.toV3(p) return Vector3.new(p.x, p.y, p.z) end
    function C.statsFolder() return RS:FindFirstChild('Stats' .. LP.Name) end
    function C.stat(name)
        local sf = C.statsFolder()
        local s = sf and sf:FindFirstChild('Stats')
        return s and s:FindFirstChild(name)
    end
    function C.rootOf(m) return m and (m:FindFirstChild('HumanoidRootPart') or m.PrimaryPart) end
    function C.npcFolder() return workspace:FindFirstChild('NPCs') end
    function C.events() return RS:FindFirstChild('Events') end
    function C.remote(name)
        local ev = C.events()
        return ev and ev:FindFirstChild(name)
    end

    -- a hop owns the character while its BodyVelocity runs, so nothing may set the CFrame or zero the velocity
    C.faceTarget, C.faceUntil = nil, 0 -- set by a charging laser: placement faces this 3D point instead
    function C.placeAt(pos, lookAt)
        if GPOMove.flying() then return true end
        if os.clock() < (C.unclipUntil or 0) then return true end -- the unclip guard owns the character
        if C.faceTarget and os.clock() < C.faceUntil then lookAt = C.faceTarget end
        local hrp = C.root()
        if not hrp or not Pure.validPos(pos) then return false end
        if GPOMove.velocityOwned() then -- velocity travel moves us; only turn toward the target
            if lookAt and Pure.validPos(lookAt) then
                local here = hrp.Position
                local at = Vector3.new(lookAt.x, lookAt.y, lookAt.z)
                if (at - here).Magnitude > 1e-3 then hrp.CFrame = CFrame.lookAt(here, at) end
            end
            return true
        end
        local p = C.toV3(pos)
        if lookAt and Pure.validPos(lookAt) and Pure.dist(pos, lookAt) > 1e-3 then
            hrp.CFrame = CFrame.lookAt(p, C.toV3(lookAt))
        else
            hrp.CFrame = CFrame.new(p)
        end
        hrp.AssemblyLinearVelocity = Vector3.zero
        hrp.AssemblyAngularVelocity = Vector3.zero
        return true
    end

    -- walk or hop to goal. alive() ends it. lookAt (optional pos table) is what you face on the way.
    function C.glideRaw(goal, alive, timeout, lookAt)
        local t0 = os.clock()
        while alive() do
            local hrp = C.root()
            if not hrp then return false end
            local dt = RunService.Heartbeat:Wait()
            local nextPos, arrived = GPOSafe.step(C.toPos(hrp.Position), goal, optv('GPOSpeed', 44), dt)
            if not C.placeAt(nextPos, lookAt or { x = goal.x, y = nextPos.y, z = goal.z }) then return false end
            if arrived then return true end
            if timeout and os.clock() - t0 > timeout then return false end
        end
        return false
    end

    -- ---------- remotes (five failures in a row switch every automation off) ----------
    local remoteFailures = 0
    function C.callRemote(kind, remote, ...)
        local args = table.pack(...)
        local ok, res = pcall(function()
            if kind == 'invoke' then return remote:InvokeServer(table.unpack(args, 1, args.n)) end
            return remote:FireServer(table.unpack(args, 1, args.n))
        end)
        if ok then remoteFailures = 0 return true, res end
        remoteFailures = remoteFailures + 1
        if remoteFailures >= 5 then
            remoteFailures = 0
            C.stopAll()
            C.notify('Remote kept failing; all automation switched off.')
        end
        return false, res
    end

    -- ---------- smart pathing ----------
    -- Travel that does not fly into walls. The straight line is tested with a sphere cast (the body is about 5 studs wide, solid
    -- parts only, water and moving things ignored). If it is clear we fly it. If not, PathfindingService finds a route over the
    -- ground, flown 3 studs up, and each step aims at the farthest waypoint that can be seen without touching anything, so
    -- corners are cut but walls never are. Stuck for 1.5 s: re-plan; stuck three times: noclip for a few seconds as the last
    -- resort (Move > "Noclip when stuck"). Geometry that has not streamed in yet cannot be seen by a ray: the farm re-tests
    -- as you get closer. The server-side movement checks are not in the dump; staying out of walls and near the ground is
    -- what avoids the Noclip / Flight notes seen in the logs, and the usual speed caps still apply.
    local PathfindingService = game:GetService('PathfindingService')
    local navRay = RaycastParams.new()
    navRay.FilterType = Enum.RaycastFilterType.Exclude
    navRay.IgnoreWater = true
    pcall(function() navRay.RespectCanCollide = true end)
    local navList, navListAt = {}, -1e9
    local function navFilter()
        if os.clock() - navListAt > 2 then
            navListAt = os.clock()
            navList = { C.character() }
            for _, n in ipairs({ 'NPCs', 'PlayerCharacters', 'Effects', 'Ragdolls', 'BountyCharacters', 'Ships', 'ZipLines', 'Camera' }) do
                local f = workspace:FindFirstChild(n)
                if f then navList[#navList + 1] = f end
            end
        end
        return navList
    end
    function C.lineClear(a, b, radius)
        local from, to = C.toV3(a), C.toV3(b)
        local d = to - from
        if d.Magnitude < 1 then return true end
        navRay.FilterDescendantsInstances = navFilter()
        if radius then
            local okS, hitS = pcall(function() return workspace:Spherecast(from, radius, d, navRay) end)
            if okS then return hitS == nil end
        end
        local ok, hit = pcall(function() return workspace:Raycast(from, d, navRay) end)
        if not ok then return true end
        return hit == nil
    end
    local function groundBelow(p)
        navRay.FilterDescendantsInstances = navFilter()
        local ok, hit = pcall(function() return workspace:Raycast(Vector3.new(p.x, p.y + 4, p.z), Vector3.new(0, -400, 0), navRay) end)
        if ok and hit then return { x = p.x, y = hit.Position.Y, z = p.z } end
        return nil
    end
    -- Line of sight from the character to a target point: precise raycast (not bounding boxes) that ignores characters. A hit on the target's own model counts as clear.
    function C.sightClear(fromPos, toPos, ownModel)
        local from = typeof(fromPos) == 'Vector3' and fromPos or C.toV3(fromPos)
        local to = typeof(toPos) == 'Vector3' and toPos or C.toV3(toPos)
        local d = to - from
        if d.Magnitude < 2 then return true end
        navRay.FilterDescendantsInstances = navFilter()
        local ok, hit = pcall(function() return workspace:Raycast(from, d, navRay) end)
        if not ok then return true end
        if not hit then return true end
        if ownModel ~= nil and hit.Instance:IsDescendantOf(ownModel) then return true end
        local m = hit.Instance:FindFirstAncestorOfClass('Model')
        return m ~= nil and m:FindFirstChildOfClass('Humanoid') ~= nil -- another creature in the way is not a wall
    end
    -- room to stand: no wall within 2 studs sideways, 3 above, floor within 13 below (rays, so hollow meshes are not mistaken for solid)
    function C.openSpot(p)
        navRay.FilterDescendantsInstances = navFilter()
        local o = Vector3.new(p.x, p.y, p.z)
        local function hits(dir, len)
            local ok, h = pcall(function() return workspace:Raycast(o, dir * len, navRay) end)
            return ok and h ~= nil
        end
        if hits(Vector3.new(0, 1, 0), 3) or hits(Vector3.new(1, 0, 0), 2) or hits(Vector3.new(-1, 0, 0), 2)
            or hits(Vector3.new(0, 0, 1), 2) or hits(Vector3.new(0, 0, -1), 2) then return false end
        return hits(Vector3.new(0, -1, 0), 13)
    end
    -- Spots around a target with a clear line to it, room to stand, nearest to the target first.
    function C.vantagePoints(tp, ownModel, maxN)
        local out = {}
        local center = Vector3.new(tp.x, tp.y + 2, tp.z)
        for _, r in ipairs({ 8, 14, 22, 32 }) do
            for k = 0, 11 do
                local a = k / 12 * math.pi * 2
                for _, dy in ipairs({ 4, 9, 15 }) do
                    local c = { x = tp.x + math.cos(a) * r, y = tp.y + dy, z = tp.z + math.sin(a) * r }
                    if C.openSpot(c) and C.sightClear(Vector3.new(c.x, c.y + 1.5, c.z), center, ownModel) then
                        out[#out + 1] = { pos = c, r = r }
                        break
                    end
                end
            end
            if #out >= (maxN or 6) then break end
        end
        return out
    end
    -- free height above a point (studs, up to 60): the hover point must stay under the ceiling of the floor the target is on
    function C.headroom(p)
        navRay.FilterDescendantsInstances = navFilter()
        local ok, hit = pcall(function() return workspace:Raycast(Vector3.new(p.x, p.y + 2, p.z), Vector3.new(0, 60, 0), navRay) end)
        if ok and hit then return hit.Position.Y - p.y end
        return 60
    end
    local function computeRoute(here, goal, lift)
        local from = groundBelow(here) or here
        local to = groundBelow(goal) or goal
        local ok, path = pcall(function()
            local pth = PathfindingService:CreatePath({ AgentRadius = 3, AgentHeight = 6, AgentCanJump = true })
            pth:ComputeAsync(C.toV3(from), C.toV3(to))
            return pth
        end)
        if not ok or path.Status ~= Enum.PathStatus.Success then
            C.log('navigate: no path (' .. tostring(ok and path.Status or path) .. ')')
            return nil
        end
        local pts = {}
        for _, wp in ipairs(path:GetWaypoints()) do
            pts[#pts + 1] = { x = wp.Position.X, y = wp.Position.Y + lift, z = wp.Position.Z }
        end
        pts[#pts + 1] = { x = goal.x, y = goal.y, z = goal.z }
        return pts
    end
    local function setNoclip(on) if C.setNoclip then C.setNoclip(on) else C.log('navigate: noclip not available') end end
    function C.navigate(goal, alive, timeout, lookAt)
        -- the 3D route search (defined further down). Not while a skill runs or while hovering high on purpose (Missile Shower climb): the lattice
        -- only has nodes 3..13 over the floor, and a fight must not be dragged down (log 50968e9f: 'no way found' from 110 studs up, then 20 s of drifting).
        if C.planTo and tog('GPOPlanner', true) and os.clock() >= (C.skillBusyUntil or 0) then
            local hh = C.root()
            local fy = hh and GPOSafe.floorY(C.toPos(hh.Position))
            if hh and (not fy or hh.Position.Y - fy <= 20) then
                local r = C.planTo(goal, alive, timeout, lookAt)
                if r ~= nil then return r end
                if not alive() then return false end
            end
        end
        local t0 = os.clock()
        local wps, wi, goalAt = nil, 1, nil
        local checkAt, checkPos, stuck, ncUntil = os.clock(), nil, 0, 0
        local usedNoclip = false
        local function finish(result)
            if usedNoclip and not tog('GPONoclip', false) then setNoclip(false) end
            return result
        end
        while alive() and os.clock() - t0 < (timeout or 90) do
            while alive() and os.clock() < (C.acHoldUntil or 0) do task.wait(0.1) t0 = t0 + 0.1 end -- a Noclip Detection note just fired
            local hrp = C.root()
            if not hrp then return finish(false) end
            local here = C.toPos(hrp.Position)
            if Pure.dist(here, goal) <= 4 then return finish(true) end
            local now = os.clock()
            if usedNoclip and now > ncUntil then
                if not tog('GPONoclip', false) then setNoclip(false) end
                usedNoclip = false
            end
            -- stuck test every 1.5 s
            if now - checkAt >= 1.5 then
                if checkPos and Pure.dist(here, checkPos) < 2.5 then
                    stuck = stuck + 1
                    wps = nil
                    C.log(string.format('navigate: stuck (%d) at %.0f %.0f %.0f', stuck, here.x, here.y, here.z))
                    if stuck >= 3 and C.noNoclipNav then
                        C.log('navigate: stuck, and a boss fight never crosses geometry with noclip, giving up this trip')
                        return finish(false)
                    end
                    if stuck >= 3 and tog('GPOPathNoclip', true) and not usedNoclip then
                        if C.setNoclip(true) then
                            C.log('navigate: crossing with noclip for 5 s')
                            usedNoclip, ncUntil, stuck = true, now + 5, 0
                        else
                            C.log('navigate: stuck and noclip is not allowed, giving up this trip')
                            return finish(false)
                        end
                    end
                else
                    stuck = 0
                end
                checkPos, checkAt = here, now
            end
            local nextPt = goal
            if not usedNoclip and not C.lineClear(here, goal, 2.5) then
                if not wps or (goalAt and Pure.dist(goalAt, goal) > 15) then
                    wps, wi, goalAt = computeRoute(here, goal, 3), 1, { x = goal.x, y = goal.y, z = goal.z }
                    if not wps then
                        -- no route (a sealed room, a second floor with no stairs the nav mesh knows): crossing is the only way,
                        -- so noclip for the time the trip needs, then re-test from wherever that leaves us
                        if C.noNoclipNav then
                            C.log('navigate: no route, and a boss fight never crosses geometry with noclip: giving up this trip')
                            return finish(false)
                        end
                        wps = { { x = goal.x, y = goal.y, z = goal.z } }
                        if tog('GPOPathNoclip', true) and not usedNoclip then
                            local dur = math.clamp(Pure.dist(here, goal) / math.max(optv('GPOSpeed', 44), 20) + 2, 4, 15)
                            if C.setNoclip(true) then
                                C.log(string.format('navigate: no route, crossing with noclip for %.0fs', dur))
                                usedNoclip, ncUntil = true, now + dur
                            else
                                C.log('navigate: no route and noclip is not allowed, giving up this trip')
                                return finish(false)
                            end
                        end
                    else
                        C.log('navigate: route with ' .. #wps .. ' waypoints')
                    end
                end
                while wi < #wps and Pure.dist(here, wps[wi]) < 3 do wi = wi + 1 end
                nextPt = wps[wi]
                for j = math.min(#wps, wi + 8), wi + 1, -1 do
                    if C.lineClear(here, wps[j], 2.2) then nextPt, wi = wps[j], j break end
                end
            else
                wps = nil
            end
            C.navNote = string.format('goal=(%.0f %.0f %.0f) next=(%.0f %.0f %.0f) wp=%s/%s stuck=%d noclip=%s', goal.x, goal.y, goal.z, nextPt.x, nextPt.y, nextPt.z,
                tostring(wps and wi or '-'), tostring(wps and #wps or '-'), stuck, tostring(usedNoclip))
            C.navAt = os.clock()
            local legEnd = os.clock() + 0.25
            while alive() and os.clock() < legEnd do
                local h2 = C.root()
                if not h2 then return finish(false) end
                local dt = RunService.Heartbeat:Wait()
                local np, arrived = GPOSafe.step(C.toPos(h2.Position), nextPt, optv('GPOSpeed', 44), dt)
                if not C.placeAt(np, lookAt or { x = nextPt.x, y = np.y, z = nextPt.z }) then return finish(false) end
                if arrived then break end
            end
        end
        return finish(false)
    end

    -- the travel call every feature uses: smart over distance, the plain mover for short hops
    function C.glideTo(goal, alive, timeout, lookAt)
        local hrp = C.root()
        if tog('GPOSmartPath', true) and hrp and Pure.dist(C.toPos(hrp.Position), goal) > 25 then
            return C.navigate(goal, alive, timeout, lookAt)
        end
        return C.glideRaw(goal, alive, timeout, lookAt)
    end

    -- ---------- weapon, aim ----------
    -- ---------- debug log ----------
    local logLines = {}
    local t0Log = os.clock()
    local pending = {}
    function C.log(msg)
        if not tog('GPOLog', true) then return end
        local line = string.format('[%s %7.2f] %s', os.date('%H:%M:%S'), os.clock() - t0Log, tostring(msg))
        logLines[#logLines + 1] = line
        if #logLines > 1500 then table.remove(logLines, 1) end
        pending[#pending + 1] = line
        if #pending > 6000 then table.remove(pending, 1) end
    end
    -- Everything logged is appended to GPO_log.txt (executor workspace) once a second, so the file is complete up to the moment
    -- of a kick. A new run adds a "session start" line; the file restarts empty past 3 MB.
    local LOGFILE, sessionStarted = 'GPO_log.txt', false
    function C.flushLog()
        if #pending == 0 or type(writefile) ~= 'function' then return end
        local text = table.concat(pending, '\n') .. '\n'
        pending = {}
        if not sessionStarted then
            sessionStarted = true
            local keep = false
            if type(appendfile) == 'function' and type(isfile) == 'function' and type(readfile) == 'function' then
                local okE, ex = pcall(isfile, LOGFILE)
                if okE and ex then
                    local okR, body = pcall(readfile, LOGFILE)
                    keep = okR and type(body) == 'string' and #body < 3000000
                end
            end
            if not keep then pcall(writefile, LOGFILE, '') end
            text = string.format('\n===== session start %s | place %s | server %s =====\n', os.date('%Y-%m-%d %H:%M:%S'), tostring(game.PlaceId), tostring(game.JobId)) .. text
        end
        if type(appendfile) == 'function' then pcall(appendfile, LOGFILE, text)
        else pcall(writefile, LOGFILE, C.logText()) end
    end
    Guard.logFn = C.log
    function C.logText() return table.concat(logLines, '\n') end
    function C.clearLog() logLines = {} C.notify('Log cleared.') end
    function C.copyLog()
        if type(setclipboard) ~= 'function' then return C.notify('setclipboard is not available in this executor; use Save log to file.') end
        pcall(setclipboard, C.logText())
        C.notify('Copied ' .. #logLines .. ' log lines.')
    end
    function C.saveLog()
        if type(writefile) ~= 'function' then return C.notify('writefile is not available in this executor; use Copy log.') end
        local ok = pcall(writefile, 'GPO_log_manual.txt', C.logText())
        C.notify(ok and 'Saved to GPO_log_manual.txt (the live log is GPO_log.txt).' or 'Could not write GPO_log_manual.txt.')
    end

    -- M1 diagnostics shown in the status box
    C.m1 = { last = '', fired = 0 }
    local weaponTry = 0
    -- true when a tool is in hand. With no weapon chosen and an M1 mode on, a tool that is not a valid melee
    -- (InputCallbacks.Utils.holdingValidMelee == false, e.g. a fruit) is swapped for the next backpack tool.
    function C.equipWeapon(needMelee)
        local hum, char = C.humanoid(), C.character()
        if not hum or not char then return false end
        local want = Options.GPOWeapon and Options.GPOWeapon.Value
        local held = char:FindFirstChildWhichIsA('Tool')
        local bp = LP:FindFirstChildOfClass('Backpack')
        -- Cyborg skills check for a character child named after the style (the style tool in hand). With no weapon chosen,
        -- hold that one, so skills and M1 work from the same tool.
        if (not want or want == '') and bp and not char:FindFirstChild(CFG.STYLE) and os.clock() >= weaponTry then
            local st = bp:FindFirstChild(CFG.STYLE)
            if st and st:IsA('Tool') then
                weaponTry = os.clock() + 0.6
                pcall(function() hum:EquipTool(st) end)
                return true
            end
        end
        if held then
            if not needMelee or (want and want ~= '') then return true end
            local IC = GPOInput.backpackModule('InputCallbacks')
            local U = IC and IC.Utils
            local okM, valid = true, true
            if U and type(U.holdingValidMelee) == 'function' then okM, valid = pcall(U.holdingValidMelee) end
            if not okM or valid ~= false or not bp or os.clock() < weaponTry then return true end
            weaponTry = os.clock() + 0.6
            for _, t in ipairs(bp:GetChildren()) do
                if t:IsA('Tool') and t:GetAttribute('MeleeTool') ~= nil then pcall(function() hum:EquipTool(t) end) return true end
            end
            for _, t in ipairs(bp:GetChildren()) do
                if t:IsA('Tool') then pcall(function() hum:EquipTool(t) end) return true end
            end
            return true
        end
        if not bp then return false end
        local tool = want and want ~= '' and bp:FindFirstChild(want) or nil
        if not tool then
            for _, t in ipairs(bp:GetChildren()) do
                if t:IsA('Tool') and t:GetAttribute('MeleeTool') ~= nil then tool = t break end
            end
        end
        tool = tool or bp:FindFirstChildWhichIsA('Tool')
        if tool then pcall(function() hum:EquipTool(tool) end) end
        return char:FindFirstChildWhichIsA('Tool') ~= nil
    end

    function C.aimAt(p)
        local cam = workspace.CurrentCamera
        if not cam or not Pure.validPos(p) then return end
        local v = C.toV3(p)
        cam.CFrame = CFrame.lookAt(cam.CFrame.Position, v)
        local sp, onScreen = cam:WorldToViewportPoint(v)
        if onScreen then GPOInput.warp(sp.X, sp.Y) end
    end
    function C.setCursorWarp(v) GPOInput.cursorWarp = v end

    -- ---------- mobs and bosses ----------
    -- filter: nil = every living NPC, string = exact model name, table = name patterns
    C.ignored = setmetatable({}, { __mode = 'k' }) -- model -> os.clock() until which a stalled target is skipped
    function C.liveMobs(filter)
        local out, folder = {}, C.npcFolder()
        if not folder then return out end
        for _, d in ipairs(folder:GetDescendants()) do
            if d:IsA('Humanoid') and d.Health > 0 and not (C.ignored[d.Parent] and C.ignored[d.Parent] > os.clock()) then
                local model = d.Parent
                local r = model and model:IsA('Model') and C.rootOf(model)
                local okName = filter == nil
                    or (type(filter) == 'string' and model.Name == filter)
                    or (type(filter) == 'table' and Pure.matchesAny(model.Name, filter))
                if r and okName then
                    out[#out + 1] = { model = model, hum = d, name = model.Name, pos = C.toPos(r.Position) }
                end
            end
        end
        return out
    end

    -- StreamingEnabled is on in this game (dump): the client only holds the NPCs near the character, so no script can list
    -- every mob on the map at once. This remembers where each mob name was last seen (40-stud cells), so a farm can
    -- travel back to those spots and ask the engine to stream the area in (Player:RequestStreamAroundAsync, same call the
    -- game's own StreamingObjectsModule makes).
    C.mobMemory = {} -- name -> { [cellKey] = { x, y, z, seen = os.clock() } }
    local memoryNext = 0
    function C.rememberMobs()
        local now = os.clock()
        if now < memoryNext then return end
        memoryNext = now + 1.5
        for _, m in ipairs(C.liveMobs(nil)) do
            local bucket = C.mobMemory[m.name]
            if not bucket then bucket = {} C.mobMemory[m.name] = bucket end
            local key = math.floor(m.pos.x / 40) .. ':' .. math.floor(m.pos.z / 40)
            local n = 0
            for _ in pairs(bucket) do n = n + 1 end
            if bucket[key] or n < 120 then bucket[key] = { x = m.pos.x, y = m.pos.y, z = m.pos.z, seen = now } end
        end
    end
    -- remembered spots for a filter (nil = any name), nearest first, skipping spots in `skip` (key -> until time)
    function C.rememberedSpots(filter, from, skip, maxRange)
        local out, now = {}, os.clock()
        for name, bucket in pairs(C.mobMemory) do
            local okName = filter == nil
                or (type(filter) == 'string' and name == filter)
                or (type(filter) == 'table' and Pure.matchesAny(name, filter))
            if okName then
                for key, p in pairs(bucket) do
                    if not (skip and (skip[name .. key] or 0) > now) then
                        local d = Pure.dist(p, from)
                        if not maxRange or maxRange <= 0 or d <= maxRange then
                            out[#out + 1] = { name = name, key = name .. key, pos = { x = p.x, y = p.y, z = p.z }, dist = d }
                        end
                    end
                end
            end
        end
        table.sort(out, function(a, b) return a.dist < b.dist end)
        return out
    end
    function C.streamAround(pos, timeout)
        pcall(function() LP:RequestStreamAroundAsync(Vector3.new(pos.x, pos.y, pos.z), timeout or 4) end)
    end

    -- ---------- trip display + island travel ----------
    -- C.trip = { label, pts = { {x,z}... }, idx, startAt, total } is shown as a small bar at the top of the screen: what, which leg,
    -- studs left and an estimate from the speed actually measured over the last 3 s (the configured speed until we moved).
    C.trip = nil
    do
        local gui, frame, title, fill, sub
        local samples = {}
        local function ensureGui()
            if gui and gui.Parent then return true end
            local ok = pcall(function()
                gui = Instance.new('ScreenGui')
                gui.Name = 'GPOTrip'
                gui.ResetOnSpawn = false
                gui.DisplayOrder = 50
                local parent = (type(gethui) == 'function' and gethui()) or game:GetService('CoreGui')
                gui.Parent = parent
                frame = Instance.new('Frame')
                frame.AnchorPoint = Vector2.new(0.5, 0)
                frame.Position = UDim2.new(0.5, 0, 0, 84)
                frame.Size = UDim2.new(0, 340, 0, 50)
                frame.BackgroundColor3 = Color3.fromRGB(18, 18, 24)
                frame.BackgroundTransparency = 0.15
                frame.BorderSizePixel = 0
                frame.Parent = gui
                local corner = Instance.new('UICorner') corner.CornerRadius = UDim.new(0, 8) corner.Parent = frame
                title = Instance.new('TextLabel')
                title.BackgroundTransparency = 1
                title.Position = UDim2.new(0, 10, 0, 4)
                title.Size = UDim2.new(1, -20, 0, 18)
                title.Font = Enum.Font.GothamBold
                title.TextSize = 13
                title.TextColor3 = Color3.fromRGB(240, 240, 250)
                title.TextXAlignment = Enum.TextXAlignment.Left
                title.Parent = frame
                sub = Instance.new('TextLabel')
                sub.BackgroundTransparency = 1
                sub.Position = UDim2.new(0, 10, 0, 22)
                sub.Size = UDim2.new(1, -20, 0, 14)
                sub.Font = Enum.Font.Gotham
                sub.TextSize = 12
                sub.TextColor3 = Color3.fromRGB(190, 190, 210)
                sub.TextXAlignment = Enum.TextXAlignment.Left
                sub.Parent = frame
                local back = Instance.new('Frame')
                back.Position = UDim2.new(0, 10, 1, -10)
                back.Size = UDim2.new(1, -20, 0, 4)
                back.BackgroundColor3 = Color3.fromRGB(50, 50, 64)
                back.BorderSizePixel = 0
                back.Parent = frame
                fill = Instance.new('Frame')
                fill.Size = UDim2.new(0, 0, 1, 0)
                fill.BackgroundColor3 = Color3.fromRGB(120, 200, 255)
                fill.BorderSizePixel = 0
                fill.Parent = back
            end)
            return ok and gui ~= nil
        end
        local function remaining()
            local t, hrp = C.trip, C.root()
            if not t or not hrp then return nil end
            local here = C.toPos(hrp.Position)
            local left = Pure.flatDist(here, t.pts[t.idx] or here)
            for i = t.idx + 1, #t.pts do left = left + Pure.flatDist(t.pts[i - 1], t.pts[i]) end
            return left, here
        end
        function C.tripStart(label, pts)
            local hrp = C.root()
            if not hrp or #pts == 0 then C.trip = nil return end
            local here = C.toPos(hrp.Position)
            local total = Pure.flatDist(here, pts[1])
            for i = 2, #pts do total = total + Pure.flatDist(pts[i - 1], pts[i]) end
            C.trip = { label = label, pts = pts, idx = 1, startAt = os.clock(), total = math.max(total, 1), legNames = {} }
            samples = {}
            C.log(string.format('trip start: %s, %d leg(s), %.0f studs', label, #pts, total))
        end
        function C.tripLeg(i, name) if C.trip then C.trip.idx = i C.trip.leg = name end end
        function C.tripEnd(ok)
            local t = C.trip
            if t then C.log(string.format('trip end: %s %s after %.0f s', t.label, ok and 'arrived' or 'stopped', os.clock() - t.startAt)) end
            C.trip = nil
            -- Log f59aa9f0: this threw "cannot access 'Instance' (lacking capability Plugin)" and ended the Juzo job for 40 minutes. Cosmetic: never throw.
            if frame then pcall(function() frame.Visible = false end) end
        end
        task.spawn(function()
            while not C.unloaded do
                task.wait(0.25)
                local t = C.trip
                if not t then
                    if frame then frame.Visible = false end
                elseif ensureGui() then
                    local left, here = remaining()
                    if left then
                        local now = os.clock()
                        samples[#samples + 1] = { at = now, x = here.x, z = here.z }
                        while #samples > 1 and now - samples[1].at > 3 do table.remove(samples, 1) end
                        local speed = optv('GPOSpeed', 44)
                        if #samples >= 2 then
                            local a, b = samples[1], samples[#samples]
                            local m = Pure.flatDist(a, b) / math.max(b.at - a.at, 0.1)
                            if m > 8 then speed = m end
                        end
                        local eta = left / math.max(speed, 8)
                        frame.Visible = true
                        title.Text = string.format('%s  -  %s', t.label, t.leg or 'travelling')
                        sub.Text = string.format('%.0f studs left   ETA %s   %.0f studs/s   leg %d/%d', left, Pure.etaText(eta), speed, t.idx, #t.pts)
                        fill.Size = UDim2.new(math.clamp(1 - left / t.total, 0, 1), 0, 1, 0)
                        t.eta, t.left = eta, left
                    end
                end
            end
        end)
        C.onCleanup(function() C.trip = nil if gui then pcall(function() gui:Destroy() end) end end)
    end

    -- islands whose way in/out is a specific side (user: Impel Down's moat has two ring walls; Bomi stands on the open sea side). fallback = Bomi's
    -- position from the log (humanoids line at the board: Bomi (5939, 6, -9461)), used when the NPC is not streamed in.
    C.islandExits = { { match = 'impel', npc = 'Bomi', fallback = { x = 5939, z = -9461 } } }
    -- Turtleback Cave entrance: from the user, a Bomi NPC stands outside the cave mouth (there are two Bomis, this one and the one at Impel Down).
    -- Found by name in workspace.NPCs, nearest to `near` and within 600 studs of it; fallback is her position from the logs
    -- (humanoids lines: Bomi (1743, 20, -10561), logs e3d92690 / a492d39b). Returns a point 3 studs above her, or nil.
    function C.turtlebackEntrance(near)
        if not near then return nil end
        local best, bd
        local folder = C.npcFolder()
        for _, m in ipairs(folder and folder:GetDescendants() or {}) do
            if m:IsA('Model') and m.Name == 'Bomi' then
                local r = C.rootOf(m)
                if r then
                    local p = C.toPos(r.Position)
                    local d = math.sqrt((p.x - near.x) ^ 2 + (p.z - near.z) ^ 2)
                    if d <= 600 and (not bd or d < bd) then best, bd = p, d end
                end
            end
        end
        if not best then
            local fb = { x = 1743, y = 20, z = -10561 }
            if math.sqrt((fb.x - near.x) ^ 2 + (fb.z - near.z) ^ 2) <= 600 then best = fb end
        end
        return best and { x = best.x, y = best.y + 3, z = best.z } or nil
    end
    -- Water depth at (x, z): wave surface minus the first Islands/Ships part below it (rays ignore the water). math.huge: nothing within 440 studs
    -- down. Negative or small: land or shallows. nil: no wave height or no solid folders to ask.
    function C.waterDepth(x, z)
        local wy = GPOSafe.wave({ x = x, y = 0, z = z })
        if not wy then return nil end
        local inc = solidFolders()
        if #inc == 0 then return nil end
        local rp = RaycastParams.new()
        rp.FilterType = Enum.RaycastFilterType.Include
        rp.FilterDescendantsInstances = inc
        pcall(function() rp.IgnoreWater = true end)
        local okR, hit = pcall(function() return workspace:Raycast(Vector3.new(x, wy + 40, z), Vector3.new(0, -480, 0), rp) end)
        if not okR then return nil end
        if not hit then return math.huge end
        return wy - hit.Position.Y
    end
    -- Open deep water around `origin`: rings of 24 directions from 40 to 320 studs, nearest first. A spot counts when it and four points 15 studs
    -- round it are at least minDepth deep and it is 30 studs clear of every island footprint. Returns up to 3 spots at least 60 studs apart.
    function C.deepWaterNear(origin, minDepth, alive)
        local boxes = C.islandBoxes()
        local function nearIsland(x, z)
            for _, b in ipairs(boxes) do
                if math.abs(x - b.x) < b.hx + 30 and math.abs(z - b.z) < b.hz + 30 then return true end
            end
            return false
        end
        local out, n = {}, 0
        for _, r in ipairs({ 40, 70, 100, 140, 180, 230, 280, 320 }) do
            for i = 0, 23 do
                if alive and not alive() then return out end
                local a = i * math.pi / 12
                local x, z = origin.x + math.cos(a) * r, origin.z + math.sin(a) * r
                n = n + 1
                if n % 40 == 0 then task.wait() end
                if not nearIsland(x, z) then
                    local ok = true
                    for _, d in ipairs({ { 0, 0 }, { 15, 0 }, { -15, 0 }, { 0, 15 }, { 0, -15 } }) do
                        local dep = C.waterDepth(x + d[1], z + d[2])
                        if not dep or dep < minDepth then ok = false break end
                    end
                    if ok then
                        local apart = true
                        for _, o in ipairs(out) do
                            if math.sqrt((o.x - x) ^ 2 + (o.z - z) ^ 2) < 60 then apart = false end
                        end
                        if apart then out[#out + 1] = { x = x, z = z, r = r } end
                        if #out >= 3 then return out end
                    end
                end
            end
        end
        return out
    end
    local islandCache, islandCacheAt = {}, -1e9
    function C.islandBoxes()
        if os.clock() - islandCacheAt < 30 and #islandCache > 0 then return islandCache end
        local out = {}
        local f = workspace:FindFirstChild('Islands')
        for _, m in ipairs(f and f:GetChildren() or {}) do
            local p, sz = m:GetAttribute('islandPosition'), m:GetAttribute('islandSize')
            if typeof(p) == 'Vector3' and typeof(sz) == 'Vector3' then
                out[#out + 1] = { name = m.Name, x = p.X, z = p.Z, hx = sz.X / 2, hz = sz.Z / 2, y = p.Y }
            end
        end
        islandCache, islandCacheAt = out, os.clock()
        return out
    end
    -- the island whose name contains `pattern` (case-insensitive), as a footprint, or nil
    function C.findIsland(pattern)
        local pat = tostring(pattern or ''):lower()
        if pat == '' then return nil end
        for _, b in ipairs(C.islandBoxes()) do
            if b.name:lower():find(pat, 1, true) then return b end
        end
        return nil
    end

    -- Terrain-hugging leg. Every heartbeat the height of what is under you and under four points ahead (Islands and Ships parts, else the
    -- wave surface) sets the goal height: highest of them + lift, so hills, cliffs and ship decks are climbed over and the water is skimmed.
    -- The server flags "Distance from Floor: >15", "+Y too fast" and "TP Check", so: lift stays under 12, the vertical change is spread over a
    -- 60 stud lookahead, speed is capped (GAIslandSeaSpeed, default 50) and goes through GPOSafe.step (adaptive TP cap). No pathfinding and no
    -- noclip on these legs: a wall that is not on the height probes raises the lift 8 studs after 2 s without progress instead.
    local hugParams = RaycastParams.new()
    hugParams.FilterType = Enum.RaycastFilterType.Include
    hugParams.IgnoreWater = true
    local function hugTop(x, z, fromY)
        -- the ray starts only 20 studs over the body: a roof, bridge or floor 2 above you is not the ground you are flying over
        -- (log f2e98b91: from +150 it hit the Factory's bridge at Y 204 and the flight climbed 100+ studs into the wall)
        local list = {}
        for _, n in ipairs({ 'Islands', 'Ships' }) do
            local f = workspace:FindFirstChild(n)
            if f then list[#list + 1] = f end
        end
        local top
        if #list > 0 then
            hugParams.FilterDescendantsInstances = list
            local ok, hit = pcall(function() return workspace:Raycast(Vector3.new(x, fromY + 20, z), Vector3.new(0, -300, 0), hugParams) end)
            if ok and hit then top = hit.Position.Y end
        end
        local wy = GPOSafe.wave({ x = x, y = 0, z = z })
        if wy and (not top or wy > top) then top = wy end
        return top
    end
    -- ---- environment detection for long legs ----
    -- Free distance of a 5 stud wide body along (dx, dz) at height y. Floor-like hits (normal up, below the body) are not walls.
    local function hugCast(x, y, z, dx, dz, maxD)
        navRay.FilterDescendantsInstances = navFilter()
        local ok, hit = pcall(function()
            return workspace:Spherecast(Vector3.new(x, y, z), 2.5, Vector3.new(dx * maxD, 0, dz * maxD), navRay)
        end)
        if not ok or not hit then return maxD end
        if hit.Normal.Y > 0.75 and hit.Position.Y <= y - 0.5 then return maxD end
        return hit.Distance or (hit.Position - Vector3.new(x, y, z)).Magnitude, hit.Instance
    end
    local HUG_FAN = { 0, 15, -15, 30, -30, 45, -45, 60, -60, 80, -80, 100, -100, 125, -125, 150, -150, 180 }
    local function hugCell(x, z) return math.floor(x / 40) .. ':' .. math.floor(z / 40) end
    -- Heading: the direct line when 70 studs are free; else a fan of 18 headings, each scored by how far it is free, how much of it goes toward
    -- the goal and how often that cell was already visited (the memory is what breaks the circling of log 13356e64), with a bonus for the
    -- previous heading so it does not flip. Returns dx, dz, deg, blocker; deg 999 = boxed in (nothing has 30 studs free).
    local function hugPlan(cur, ux, uz, st, now)
        local function dirAt(deg)
            local r = math.rad(deg)
            return ux * math.cos(r) - uz * math.sin(r), ux * math.sin(r) + uz * math.cos(r)
        end
        local f0, blk0 = hugCast(cur.x, cur.y, cur.z, ux, uz, 70)
        if f0 >= 70 then
            st.deg = 0
            st.clearSince = st.clearSince or now
            if now - st.clearSince > 4 then st.visits = {} end
            return ux, uz, 0, nil
        end
        st.clearSince = nil
        local bx, bz, bdeg, bscore, bfree
        for _, deg in ipairs(HUG_FAN) do
            local dx, dz = dirAt(deg)
            local f = (deg == 0) and f0 or hugCast(cur.x, cur.y, cur.z, dx, dz, 70)
            local la = math.min(f, 40)
            local score = math.min(f, 70) * (0.55 + 0.45 * math.cos(math.rad(deg))) - 18 * (st.visits[hugCell(cur.x + dx * la, cur.z + dz * la)] or 0)
            if f < 25 then score = score - 40 end
            if st.deg and math.abs(deg - st.deg) <= 15 then score = score + 12 end
            if not bscore or score > bscore then bx, bz, bdeg, bscore, bfree = dx, dz, deg, score, f end
        end
        if bfree < 30 then return 0, 0, 999, blk0 end
        st.deg = bdeg
        return bx, bz, bdeg, blk0
    end
    -- height (0..60 above the body) at which the heading is free for 70 studs, or nil
    local function hugOverHeight(cur, ux, uz)
        for _, h in ipairs({ 12, 24, 36, 48, 60 }) do
            if hugCast(cur.x, cur.y + h, cur.z, ux, uz, 70) >= 70 then return h end
        end
        return nil
    end
    local function hugLeg(pt, alive, timeout, label)
        local t0 = os.clock()
        local cap = optv('GAIslandSeaSpeed', 46)
        local lift = math.min(optv('GAIslandSeaLift', 6), 11)
        local st = { visits = {} }
        local plan = { dx = 0, dz = 0, deg = 0 }
        local lastLog, lastBlkLog, lastPlanAt, lastVisitAt = 0, 0, -1e9, 0
        local winAt, winPos = os.clock(), nil
        local orbitAt, orbitD = os.clock(), nil
        local trouble, overUntil, overBase = 0, 0, 0
        local function escalate(why, cur, d)
            trouble = trouble + 1
            C.log(string.format('travel %s: %s at (%.0f, %.0f, %.0f), %.0f studs from the leg end (trouble %d)', label or '?', why, cur.x, cur.y, cur.z, d, trouble))
            if trouble >= 4 then return false end
            st.visits = {}
            if trouble % 2 == 1 then
                overUntil, overBase = os.clock() + 6, cur.y
                C.log('travel ' .. (label or '?') .. ': going over the obstacle')
            else
                st.deg = (st.deg and st.deg >= 0) and -90 or 90 -- the other way round
            end
            return true
        end
        while alive() do
            local h = C.root()
            if not h then return false end
            local dt = RunService.Heartbeat:Wait()
            C.navAt = os.clock()
            local now = os.clock()
            local cur = C.toPos(h.Position)
            local d = Pure.flatDist(cur, pt)
            if d < 8 then return true end
            local ux, uz = (pt.x - cur.x) / d, (pt.z - cur.z) / d
            if now - lastVisitAt > 0.5 then
                lastVisitAt = now
                local k = hugCell(cur.x, cur.z)
                st.visits[k] = math.min((st.visits[k] or 0) + 1, 8)
            end
            winPos = winPos or cur
            if now - winAt > 5 then
                local stuck = Pure.flatDist(winPos, cur) < 15
                winAt, winPos = now, nil
                if stuck and not escalate('stuck', cur, d) then return false end
            end
            orbitD = orbitD or d
            if now - orbitAt > 20 then
                local noGain = d > orbitD - 40
                orbitAt, orbitD = now, d
                if noGain and not escalate('no progress toward the goal in 20 s (circling)', cur, d) then return false end
            end
            if now - lastPlanAt >= 0.25 then
                lastPlanAt = now
                plan.dx, plan.dz, plan.deg, plan.blk = hugPlan(cur, ux, uz, st, now)
                if plan.deg == 999 and now >= overUntil then
                    overUntil, overBase = now + 6, cur.y
                    C.log(string.format('travel %s: boxed in at (%.0f, %.0f, %.0f), going up', label or '?', cur.x, cur.y, cur.z))
                end
                if plan.deg ~= 0 and plan.deg ~= 999 and now - lastBlkLog > 3 then
                    lastBlkLog = now
                    C.log(string.format('travel %s: blocked at (%.0f, %.0f, %.0f) by %s, taking %+d deg', label or '?', cur.x, cur.y, cur.z, plan.blk and plan.blk:GetFullName() or '?', plan.deg))
                end
            end
            local dx, dz, deg = plan.dx, plan.dz, plan.deg
            local want, la
            local top = hugTop(cur.x, cur.z, cur.y)
            if now < overUntil then
                -- over: straight up until the line to the goal is free at this height, then forward keeping the extra height
                dx, dz, deg = ux, uz, 0
                if hugCast(cur.x, cur.y, cur.z, ux, uz, 30) < 30 and cur.y < overBase + 62 then
                    want, la = cur.y + 12, 0
                else
                    for _, ahead in ipairs({ 15, 30, 45 }) do
                        local t = hugTop(cur.x + dx * ahead, cur.z + dz * ahead, cur.y)
                        if t and (not top or t > top) then top = t end
                    end
                    want, la = math.max((top or cur.y) + lift, cur.y), math.min(60, d)
                end
            elseif deg == 999 then
                want, la = cur.y + 8, 0
            else
                for _, ahead in ipairs({ 15, 30, 45, 60 }) do
                    local t = hugTop(cur.x + dx * ahead, cur.z + dz * ahead, cur.y)
                    if t and (not top or t > top) then top = t end
                end
                want, la = (top or cur.y) + lift, math.min(60, d)
            end
            top = top or cur.y
            local goal = { x = cur.x + dx * la, y = math.clamp(want, cur.y - 25, cur.y + 25), z = cur.z + dz * la }
            local nxt = GPOSafe.step(cur, goal, math.min(optv('GPOSpeed', 44), cap), dt)
            if not C.placeAt(nxt, { x = goal.x, y = nxt.y, z = goal.z }) then return false end
            if now - lastLog > 5 then
                lastLog = now
                C.log(string.format('travel %s: hug (%.0f, %.0f, %.0f) %.0f studs left, heading %+d deg off the line, ground %.0f, height over it %.1f%s', label or '?', cur.x, cur.y, cur.z, d, deg, top, cur.y - top, now < overUntil and ', over' or ''))
            end
            if timeout and now - t0 > timeout then return false end
        end
        return false
    end

    -- ---- planned flight: 3D weighted A* on a lattice, re-planned as you go (receding horizon) ----
    -- The world is probed with real engine queries: a node needs a floor 3..13 studs below it (raycast down, else the wave surface) and an edge
    -- needs a swept 4.5 stud block (Blockcast, Spherecast as fallback) that touches nothing. Tunnels, arches, doorways and gaps are simply free
    -- lattice nodes, a wall is a missing edge, so the search goes through them. Shapecasts ignore parts they start inside (the engine's
    -- default), so edges only start at nodes that were already tested. When the strict floor limit gives no way on, a second search allows
    -- up to 40 studs over the floor with a cost per stud, to climb over a facade (brief, the server flags only sustained height).
    local function floorUnder(x, y, z)
        navRay.FilterDescendantsInstances = navFilter()
        local ok, hit = pcall(function() return workspace:Raycast(Vector3.new(x, y, z), Vector3.new(0, -60, 0), navRay) end)
        local wy = GPOSafe.wave({ x = x, y = 0, z = z })
        -- the sea surface is a floor too: a seabed part 11 studs down must not let the planner sink you (log 1f868e02: it did, and you drowned)
        if ok and hit then
            if wy and wy > hit.Position.Y then return wy, true end
            return hit.Position.Y, false
        end
        if wy and y - wy < 60 then return wy, true end
        return nil
    end
    local function sweptFree(a, b)
        navRay.FilterDescendantsInstances = navFilter()
        local from, d = Vector3.new(a.x, a.y, a.z), Vector3.new(b.x - a.x, b.y - a.y, b.z - a.z)
        if d.Magnitude < 0.5 then return true end
        local ok, hit = pcall(function() return workspace:Blockcast(CFrame.new(from), Vector3.new(4.5, 4.5, 4.5), d, navRay) end)
        if not ok then ok, hit = pcall(function() return workspace:Spherecast(from, 3, d, navRay) end) end
        if not ok then return true end
        if hit and hit.Normal.Y > 0.75 and hit.Position.Y <= math.min(a.y, b.y) - 0.5 then return true end -- the floor under a low move, not a wall
        if hit then return false, hit.Instance end
        return true
    end
    local function planSearch(cur, ux, uz, horizon, maxAbove, visits, budget, goalY, weight)
        local g = { x = cur.x + ux * horizon, z = cur.z + uz * horizon, y = goalY }
        local floorCache, seaCache = {}, {}
        return Pure.astar3d({
            start = { x = cur.x, y = cur.y, z = cur.z }, goal = g, cell = 8, vcell = 6, weight = weight or 1.6, budget = budget,
            nodeCost = function(x, y, z)
                local k = math.floor(x / 4) .. ':' .. math.floor(z / 4) .. ':' .. math.floor(y / 6)
                local f = floorCache[k]
                if f == nil then
                    local fy, isSea = floorUnder(x, y, z)
                    f = fy or false
                    floorCache[k], seaCache[k] = f, isSea
                end
                if not f then return nil end
                local hgt = y - f
                if hgt < 3 or hgt > maxAbove then return nil end
                -- over open water cruise high (log a492d39b: 3 to 4 studs over the wave a shark followed at 11 studs and bit about 64 hp/s, one death):
                -- 10 to 13 over the wave stays under the server's ">15 from floor" Greater Flight Strike line
                -- Log 19dca1d3: with 0.6 per stud the planned flight cruised 3 to 8 over the wave for 1600 studs; a shark kept 12 to 13 studs behind
                -- (no damage at 16 and 22, about 65 hp/s at 12 to 13) and bit from 2008 hp to a grip. Each lattice node under 11 studs now costs
                -- 2.2 per missing stud (more than the step itself), so the search climbs to the 11 to 13 band first.
                local seaCost = (seaCache[k] and hgt < 11) and (11 - hgt) * 2.2 or 0
                return 0.35 * math.max(0, hgt - (seaCache[k] and 13 or 8)) / 8 + (hgt > 13 and 1.5 or 0) + seaCost
            end,
            edgeFree = sweptFree,
            visit = function(i, j, k) return 0 end,
            yield = function() local hh = C.root() if hh then C.placeAt(C.toPos(hh.Position)) end RunService.Heartbeat:Wait() end,
        })
    end
    -- come down to 8 studs over the floor without crossing geometry: straight down when that column is free, else slide sideways (20, 40, 70
    -- studs, 8 directions) to the nearest column that is, then drop. Log 50968e9f: 110 studs up over the cave with nowhere to go = kick.
    local function bandDescend(p0, alive, label)
        local function drop(q)
            local f = GPOSafe.floorY({ x = q.x, y = q.y, z = q.z })
            if not f then return false end
            local to = { x = q.x, y = f + 8, z = q.z }
            if sweptFree(q, to) then return to end
            return false
        end
        local to = drop(p0)
        if to then C.glideRaw(to, alive, 12) return true end
        for _, r in ipairs({ 20, 40, 70 }) do
            for i = 0, 7 do
                local a = i * math.pi / 4
                local q = { x = p0.x + math.cos(a) * r, y = p0.y, z = p0.z + math.sin(a) * r }
                if sweptFree(p0, q) then
                    local t2 = drop(q)
                    if t2 then
                        C.log(string.format('travel %s: dropping %.0f studs to the side first (the column under me is blocked)', label or '?', r))
                        C.glideRaw(q, alive, 6)
                        C.glideRaw(t2, alive, 12)
                        return true
                    end
                end
            end
        end
        return false
    end
    -- Last resort (you asked for it): a short noclip dash straight at the goal. C.setNoclip is the gated one: it refuses past the AC limit or
    -- while banned after Noclip Detection notes (3 in 10 s = 180 s ban). 40 studs/s, 3 s at most, floor + 6 high.
    local function noclipHop(pt, alive, label)
        if not tog('GPOPathNoclip', true) then return false end
        if not C.setNoclip(true) then C.log('travel ' .. (label or '?') .. ': wanted a noclip dash but noclip is not allowed right now (AC limit or ban)') return false end
        C.log('travel ' .. (label or '?') .. ': nothing else works, noclip dash toward the goal for up to 3 s')
        local t0 = os.clock()
        while alive() and os.clock() - t0 < 3 do
            local h = C.root()
            if not h then break end
            local dt = RunService.Heartbeat:Wait()
            C.navAt = os.clock()
            local cur = C.toPos(h.Position)
            if Pure.flatDist(cur, pt) < 8 then break end
            local f = floorUnder(cur.x, cur.y, cur.z) or cur.y - 6
            local nxt = GPOSafe.step(cur, { x = pt.x, y = f + 6, z = pt.z }, 40, dt)
            if not C.placeAt(nxt, { x = pt.x, y = nxt.y, z = pt.z }) then break end
        end
        if not tog('GPONoclip', false) then C.setNoclip(false) end
        return true
    end
    local function planLeg(pt, alive, timeout, label, quick)
        local t0 = os.clock()
        local speed = math.min(optv('GPOSpeed', 44), optv('GAIslandSeaSpeed', 46))
        local visits = {}
        local trouble, failStreak = 0, 0
        local orbitAt, orbitD = os.clock(), nil
        local lastLog, lastVisit = 0, 0
        local rng = Random.new(os.time())
        do -- after a fight you can be 100+ studs up (the skill lift): come down to 8 over the floor first, the lattice only has nodes 3 to 13 over it
            local h0 = C.root()
            local p0 = h0 and C.toPos(h0.Position)
            local f0 = p0 and GPOSafe.floorY(p0) -- 300 stud ray: after a Missile Shower you can be 100+ studs up
            if f0 and p0.y - f0 > 14 then
                C.log(string.format('travel %s: %.0f studs over the floor, descending first', label or '?', p0.y - f0))
                bandDescend(p0, alive, label)
            end
        end
        while alive() do
            local h = C.root()
            if not h then return false end
            local cur = C.toPos(h.Position)
            local d = Pure.flatDist(cur, pt)
            if d < 8 and (not pt.y or math.abs(cur.y - pt.y) < 20) then return true end
            if timeout and os.clock() - t0 > timeout then return false end
            do -- the lattice only holds nodes 3..13 over the floor (the sea counts): get back into that band first
                local fl = floorUnder(cur.x, cur.y, cur.z)
                if not fl then fl = GPOSafe.floorY(cur) end
                if fl and (cur.y - fl < 2.5 or cur.y - fl > 15) then
                    C.log(string.format('travel %s: %.1f over the floor/sea at (%.0f, %.0f, %.0f), moving into the flight band', label or '?', cur.y - fl, cur.x, cur.y, cur.z))
                    if cur.y - fl > 15 then bandDescend(cur, alive, label)
                    else C.glideRaw({ x = cur.x, y = fl + 5, z = cur.z }, alive, 6) end
                    h = C.root()
                    if not h then return false end
                    cur = C.toPos(h.Position)
                    d = Pure.flatDist(cur, pt)
                end
            end
            local now = os.clock()
            orbitD = orbitD or d
            if now - orbitAt > 25 then
                local noGain = d > orbitD - 40
                orbitAt, orbitD = now, d
                if noGain then
                    trouble = trouble + 1
                    C.log(string.format('travel %s: no progress toward the goal in 25 s at (%.0f, %.0f, %.0f), %.0f studs left (trouble %d)', label or '?', cur.x, cur.y, cur.z, d, trouble))
                    visits = {}
                    if trouble >= 3 and not quick and noclipHop(pt, alive, label) then trouble = 2
                    elseif trouble >= 4 then return false end
                end
            end
            local ux, uz = (pt.x - cur.x) / math.max(d, 0.001), (pt.z - cur.z) / math.max(d, 0.001)
            local horizon = math.min(d, 240)
            local tPlan = os.clock()
            local gY = (horizon >= d - 1) and pt.y or nil
            local res = planSearch(cur, ux, uz, horizon, 13, visits, 700, gY)
            local mode = 'strict'
            local progress = res.path[1] and Pure.flatDist(res.path[1], pt) - Pure.flatDist(res.path[#res.path], pt) or 0
            if not res.reached and progress < 120 and d > 120 then
                -- greedy (weight 1.6) got stuck against something big: a more careful search (weight 1.15, 3x the budget) finds the way round it
                local res2 = planSearch(cur, ux, uz, horizon, 13, visits, 2200, gY, 1.15)
                local prog2 = res2.path[1] and Pure.flatDist(res2.path[1], pt) - Pure.flatDist(res2.path[#res2.path], pt) or 0
                if res2.reached or prog2 > progress + 20 then res, progress, mode = res2, prog2, 'careful' end
            end
            if not res.reached and progress < 16 then
                res = planSearch(cur, ux, uz, horizon, 40, visits, 900, gY)
                mode = 'climb'
                progress = res.path[1] and Pure.flatDist(res.path[1], pt) - Pure.flatDist(res.path[#res.path], pt) or 0
            end
            local path = res.path
            if not res.reached and progress < 16 then
                -- Monte Carlo fallback
                local mc = Pure.mcRollout({
                    start = cur, goal = { x = cur.x + ux * horizon, z = cur.z + uz * horizon }, n = 80, segs = 5, rand = function() return rng:NextNumber() end,
                    segFree = sweptFree,
                    free = function(p) local f = floorUnder(p.x, p.y, p.z) return f ~= nil and p.y - f >= 3 and p.y - f <= 13 end,
                    visit = function(p) return 6 * (visits[hugCell(p.x, p.z)] or 0) end,
                })
                if mc then path, mode = mc, 'monte carlo' progress = Pure.flatDist(mc[1], pt) - Pure.flatDist(mc[#mc], pt) else path = nil end
            end
            C.log(string.format('travel %s: planned %s from (%.0f, %.0f, %.0f): %s, %d expansions, %.2f s, %d points, %.0f studs closer%s', label or '?', mode, cur.x, cur.y, cur.z,
                res.reached and 'reaches the horizon' or 'partial', res.expanded, os.clock() - tPlan, path and #path or 0, progress, path and '' or ' (no way found)'))
            if not path or #path < 2 then
                failStreak = failStreak + 1
                trouble = trouble + 1
                if failStreak >= 2 or trouble >= 4 then
                    if quick then
                        C.log('travel ' .. (label or '?') .. ': the planner found nothing twice, handing over to the old pathing')
                        return false
                    end
                    if noclipHop(pt, alive, label) then
                        failStreak, trouble = 0, math.max(trouble - 1, 0)
                    else
                        C.log('travel ' .. (label or '?') .. ': the planner found nothing twice, falling back to the reactive flight for 20 s')
                        return hugLeg(pt, alive, 20, label) or false
                    end
                end
                task.wait(0.2)
            else
                failStreak = 0
                if mode ~= 'monte carlo' then path = Pure.smoothPath(path, sweptFree) end
                -- fly it: up to 150 studs or 6 s, then plan again from where we are (the world is streamed in as we move)
                local flown, legStart, wp = 0, os.clock(), 2
                local last = cur
                local lastCheck = 0
                while alive() and wp <= #path and flown < 150 and os.clock() - legStart < 6 do
                    local hh = C.root()
                    if not hh then return false end
                    local dt = RunService.Heartbeat:Wait()
                    C.navAt = os.clock() -- a mover owns the character: the idle landing must not pull it down
                    local c2 = C.toPos(hh.Position)
                    local tgt = path[wp]
                    if Pure.dist(c2, tgt) < 4 then wp = wp + 1
                    else
                        local nxt = GPOSafe.step(c2, tgt, speed, dt)
                        if not C.placeAt(nxt, { x = tgt.x, y = nxt.y, z = tgt.z }) then return false end
                        flown = flown + Pure.dist(last, c2)
                        last = c2
                        local t = os.clock()
                        if t - lastCheck > 0.2 then
                            lastCheck = t
                            local dd = math.max(Pure.dist(c2, tgt), 1)
                            local free, blocker = sweptFree(c2, { x = c2.x + (tgt.x - c2.x) / dd * 14, y = c2.y + (tgt.y - c2.y) / dd * 14, z = c2.z + (tgt.z - c2.z) / dd * 14 })
                            if not free then
                                C.log(string.format('travel %s: %s is in the way ahead at (%.0f, %.0f, %.0f), re-planning', label or '?', blocker and blocker:GetFullName() or 'something', c2.x, c2.y, c2.z))
                                break
                            end
                        end
                        if t - lastVisit > 0.5 then
                            lastVisit = t
                            local k = hugCell(c2.x, c2.z)
                            visits[k] = math.min((visits[k] or 0) + 1, 8)
                        end
                        if t - lastLog > 5 then
                            lastLog = t
                            local fl = floorUnder(c2.x, c2.y, c2.z)
                            C.log(string.format('travel %s: at (%.0f, %.0f, %.0f), %.0f studs left, waypoint %d/%d, %s over the floor', label or '?', c2.x, c2.y, c2.z, Pure.flatDist(c2, pt), wp, #path, fl and string.format('%.1f', c2.y - fl) or '?'))
                        end
                    end
                end
            end
        end
        return false
    end

    -- the planner as the general travel: same signature as C.navigate (goal with y, alive, timeout, lookAt). Final metres are a straight glide.
    function C.planTo(goal, alive, timeout, lookAt)
        local ok = planLeg({ x = goal.x, y = goal.y, z = goal.z }, alive, timeout or 90, 'path', true)
        if not ok then return nil end -- nil = "no plan", the caller falls back to the old pathing
        return C.glideRaw(goal, alive, 12, lookAt)
    end

    -- Travel to goal (a position table). Short trips (under 150 studs) use the normal smart glide. Anything longer is flown by hugLeg: it
    -- never uses pathfinding or noclip. Between islands the route is shore point, sea waypoints round every other island box, shore point,
    -- goal (Pure.seaRoute). Box edges are only a guess for the shore, so the legs on land follow the terrain by raycast, not a straight line in the air.
    function C.travelTo(goal, alive, timeout, label)
        local hrp = C.root()
        if not hrp or not goal then return false end
        local here = C.toPos(hrp.Position)
        label = label or 'Travel'
        -- Islands you start on or fly to are not obstacles (their boxes are only footprints): only the OTHER islands in the way are routed round.
        -- Exception, from the user: Impel Down has a moat with two big ring walls and the way out/in that is open sea is on Bomi's side (Bomi is
        -- an NPC next to the board; Robo is the same spot but further in). Leaving or entering such an island goes through an "open sea" waypoint
        -- just beyond Bomi, and the island box is then an obstacle for the rest of the route (log 1990f57e: the straight line went into the moat).
        local boxes, others = C.islandBoxes(), {}
        local function inBox(b, p, m) return math.abs(p.x - b.x) <= b.hx + m and math.abs(p.z - b.z) <= b.hz + m end
        local startBox, endBox
        for _, b in ipairs(boxes) do
            if inBox(b, here, 30) and (not startBox or b.hx * b.hz < startBox.hx * startBox.hz) then startBox = b end
            if inBox(b, goal, 30) and (not endBox or b.hx * b.hz < endBox.hx * endBox.hz) then endBox = b end
            if not inBox(b, here, 30) and not inBox(b, goal, 30) then others[#others + 1] = b end
        end
        local function exitWaypoint(box)
            local lname = box.name:lower()
            for _, r in ipairs(C.islandExits) do
                if lname:find(r.match, 1, true) then
                    local npcs = workspace:FindFirstChild('NPCs')
                    local m = npcs and npcs:FindFirstChild(r.npc)
                    local rp = m and C.rootOf(m)
                    local np = rp and C.toPos(rp.Position) or r.fallback
                    local ox, oz = np.x - box.x, np.z - box.z
                    local ol = math.sqrt(ox * ox + oz * oz)
                    if ol < 1 then ox, oz, ol = 0, 1, 1 end
                    ox, oz = ox / ol, oz / ol
                    for t = 60, 3600, 60 do
                        local q = { x = np.x + ox * t, z = np.z + oz * t }
                        if not inBox(box, q, 100) then
                            return q, r.npc
                        end
                    end
                end
            end
            return nil
        end
        local wStart, wEnd, nStart, nEnd
        if startBox and startBox ~= endBox then wStart, nStart = exitWaypoint(startBox) end
        if endBox and startBox ~= endBox then wEnd, nEnd = exitWaypoint(endBox) end
        local blockers = {}
        for _, b in ipairs(others) do blockers[#blockers + 1] = b end
        if wStart then blockers[#blockers + 1] = startBox end
        if wEnd then blockers[#blockers + 1] = endBox end
        local pts, kinds = {}, {}
        if wStart then pts[#pts + 1] = wStart kinds[#kinds + 1] = 'out to open sea past ' .. nStart C.log(string.format('travel %s: leaving %s (box centre %.0f, %.0f, half sizes %.0f x %.0f) through the open sea past %s: waypoint (%.0f, %.0f)', label, startBox.name, startBox.x, startBox.z, startBox.hx, startBox.hz, nStart, wStart.x, wStart.z)) end
        local A, B = wStart or here, wEnd or goal
        local route = Pure.flatDist(A, B) > 400 and tog('GAIslandSea', true) and Pure.seaRoute(blockers, A, B, 90) or nil
        if route and #route.sea > 2 then
            for i = 2, #route.sea - 1 do pts[#pts + 1] = route.sea[i] kinds[#kinds + 1] = 'round an island' end
            C.log(string.format('travel %s: straight line blocked by %d island(s), %d waypoint(s) round them', label, #route.sea - 2, #route.sea - 2))
        end
        if wEnd then pts[#pts + 1] = wEnd kinds[#kinds + 1] = 'open sea in front of ' .. endBox.name C.log(string.format('travel %s: entering %s from the open sea past %s: waypoint (%.0f, %.0f)', label, endBox.name, nEnd, wEnd.x, wEnd.z)) end
        pts[#pts + 1] = { x = goal.x, y = nil, z = goal.z }
        kinds[#kinds + 1] = 'to the point'
        C.tripStart(label, pts)
        local ok = true
        local function legTimeout(a, b) return math.max(30, Pure.flatDist(a, b) / 12 + 15) end
        for i, p in ipairs(pts) do
            if not alive() then ok = false break end
            C.tripLeg(i, kinds[i])
            local cur = C.root() and C.toPos(C.root().Position) or here
            local tmo = timeout and math.min(timeout, legTimeout(cur, p)) or legTimeout(cur, p)
            local legOk = true
            if Pure.flatDist(cur, p) > 25 then
                legOk = planLeg(p, alive, tmo, label)
            end
            if legOk and i == #pts then
                legOk = C.glideRaw(goal, alive, 25) -- the last stretch is short and straight: no pathfinding, no noclip
            end
            if not legOk then ok = false C.log(string.format('travel %s: leg %d (%s) did not finish', label, i, kinds[i])) break end
        end
        C.tripEnd(ok)
        return ok
    end

    function C.bossFolder()
        local node = RS
        for _, n in ipairs(CFG.BOSS_FOLDER) do node = node and node:FindFirstChild(n) end
        return node
    end

    -- same filter as the visuals boss tracker (BossHPs L1135 in the game)
    function C.liveBosses()
        local out, npcs = {}, C.npcFolder()
        local folder = C.bossFolder()
        for _, ov in ipairs(folder and folder:GetChildren() or {}) do
            local hum = ov:IsA('ObjectValue') and ov.Value
            local model = hum and hum.Parent
            if hum and model and model.Parent == npcs and hum:GetAttribute('notNPC') == nil
                and model:GetAttribute('BossHPInactive') ~= true and hum.Health > 0 then
                local r = C.rootOf(model)
                if r then out[#out + 1] = { model = model, hum = hum, name = model.Name, pos = C.toPos(r.Position) } end
            end
        end
        return out
    end

    -- Only targets at your height. Log of the Law raid: the raid enemies stand on a platform at Y ~290 while Scientists of the island
    -- Factory stand at Y ~67; the nearest one by 3D distance was 220 studs below the platform, unreachable, and the farm stalled on it.
    -- GPOTargetBand = largest height difference accepted (0 = any). Returns the filtered list.
    function C.bandFilter(list)
        local band = optv('GPOTargetBand', 80)
        local hrp = C.root()
        if band <= 0 or not hrp then return list end
        local out = {}
        for _, m in ipairs(list) do
            if math.abs(m.pos.y - hrp.Position.Y) <= band then out[#out + 1] = m end
        end
        return out
    end
    function C.nearestOf(list)
        local hrp = C.root()
        if not hrp then return nil end
        return (Pure.nearest(list, C.toPos(hrp.Position)))
    end

    function C.playerNearby(radius)
        if not radius or radius <= 0 then return false end
        local hrp = C.root()
        if not hrp then return false end
        for _, p in ipairs(Players:GetPlayers()) do
            local c = p ~= LP and p.Character
            local r = c and c:FindFirstChild('HumanoidRootPart')
            if r and (r.Position - hrp.Position).Magnitude <= radius then return true end
        end
        return false
    end

    -- one pause rule for every farm. kind 'boss' may ignore players (crowded boss spots).
    function C.pauseReason(kind)
        if C.raid and C.raid.returning then return 'returning to the raid' end
        if C.raid and C.raid.retreating then return 'raid retreat (low HP)' end
        local hum = C.humanoid()
        if not hum or hum.Health <= 0 then return 'dead / no character' end
        local f = Pure.healthFraction(hum.Health, hum.MaxHealth)
        if f and f * 100 < optv('GPOMinHealth', 40) then return 'health below limit' end
        if not (kind == 'boss' and tog('GPOBossIgnorePlayers', true)) and C.playerNearby(optv('GPOPlayerRadius', 45)) then
            return 'player nearby'
        end
        return nil
    end

    -- ---------- loop counter box ----------
    local counter = { n = 0, label = 'Loops', gui = nil, text = nil }
    local function counterParent()
        if type(gethui) == 'function' then
            local ok, h = pcall(gethui)
            if ok and h then return h end
        end
        return game:GetService('CoreGui')
    end
    local function refreshCounter()
        -- Log 9801ab10: this threw "cannot access 'Instance' (lacking capability Plugin)" right after the Juzo kill, the error ended the job's
        -- thread, and the flow stopped (no return trip, no webhook) until the toggle was flipped. The counter is cosmetic: never let it throw.
        if counter.text then
            local ok = pcall(function() counter.text.Text = Pure.counterText(counter.label, counter.n) end)
            if not ok then counter.text = nil end
        end
    end
    function C.showCounter(on)
        if on and not counter.gui then
            local gui = Instance.new('ScreenGui')
            gui.Name = 'GALoopCounter'
            gui.ResetOnSpawn = false
            local t = Instance.new('TextLabel')
            t.Size = UDim2.new(0, 190, 0, 30)
            t.Position = UDim2.new(0.5, -95, 0, 8)
            t.BackgroundColor3 = Color3.fromRGB(25, 20, 35)
            t.BackgroundTransparency = 0.25
            t.TextColor3 = Color3.fromRGB(255, 160, 220)
            t.Font = Enum.Font.GothamBold
            t.TextSize = 16
            t.Parent = gui
            gui.Parent = counterParent()
            counter.gui, counter.text = gui, t
            refreshCounter()
        elseif not on and counter.gui then
            pcall(function() counter.gui:Destroy() end)
            counter.gui, counter.text = nil, nil
        end
    end
    function C.bump(label)
        counter.n = counter.n + 1
        counter.label = label or counter.label
        -- a report per boss kill; mob kills, Factory kills and raid kills are too many, Jozu reports itself
        if label and label ~= 'Mobs' and label ~= 'Factory' and label ~= 'Raid kills' and label ~= 'Jozu' and C.webhookReward then
            pcall(C.webhookReward, tostring(label) .. ' defeated')
        end
        refreshCounter()
    end
    function C.resetCounter() counter.n = 0 refreshCounter() end
    C.onCleanup(function() C.showCounter(false) end)

    -- ---------- skills (any style) ----------
    -- Names come from PlayerGui.Keys.Frame, which KeySetup fills for the equipped style / tool.
    function C.skillNames()
        local out, seen = {}, {}
        local gui = LP:FindFirstChild('PlayerGui')
        local keys = gui and gui:FindFirstChild(CFG.KEYS_GUI)
        local frame = keys and keys:FindFirstChild('Frame')
        for _, b in ipairs(frame and frame:GetChildren() or {}) do
            if b:GetAttribute('buttonKey') ~= nil and not seen[b.Name] then
                seen[b.Name] = true
                out[#out + 1] = b.Name
            end
        end
        table.sort(out)
        if #out == 0 then
            for _, n in ipairs(CFG.DEFAULT_SKILLS) do out[#out + 1] = n end -- Cyborg names, until the Keys GUI exists
        end
        return out
    end

    local SkillsModule
    pcall(function() SkillsModule = require(RS.Modules.Skills) end)
    local readyAt = {}

    local function skillCooldown(name)
        local ok, m = pcall(function() return SkillsModule and SkillsModule.GetM(name) end)
        if ok and type(m) == 'table' and type(m.cd) == 'number' then return m.cd end
        return CFG.DIRECT[name] and CFG.DIRECT[name].cd or 12
    end

    local function skillKey(name)
        local gui = LP:FindFirstChild('PlayerGui')
        gui = gui and gui:FindFirstChild(CFG.KEYS_GUI)
        local frame = gui and gui:FindFirstChild('Frame')
        local btn = frame and frame:FindFirstChild(name)
        local key = btn and Pure.parseKeyAttr(btn:GetAttribute('buttonKey'))
        return key or (CFG.DIRECT[name] and CFG.DIRECT[name].fallbackKey)
    end

    local function chosenSkills()
        local out, pick = {}, Options.GPOSkills and Options.GPOSkills.Value
        if type(pick) ~= 'table' then pick = {} end
        -- A multi dropdown's getValue returns an ARRAY of the ticked names
        -- (Dropdown.lua _selectedList builds out[#out + 1] = value), and this
        -- read indexed it as a set, so pick['Laser Pulsar'] was always nil and
        -- nothing the user ticked was ever cast. The comment below records the
        -- symptom being seen and answered with a default instead of a fix.
        -- Both shapes are accepted here, because a saved config can hold
        -- either.
        local ticked = {}
        for key, value in pairs(pick) do
            if type(key) == 'number' and type(value) == 'string' then
                ticked[value] = true
            elseif type(key) == 'string' and value == true then
                ticked[key] = true
            end
        end
        for _, n in ipairs(C.skillNames()) do
            if ticked[n] then out[#out + 1] = n end
        end
        -- Log of a Skills-only farm: skills=[] for the whole run, so Missile Shower never cast. Linoria multi-dropdowns can ignore a
        -- dictionary Default, which leaves nothing ticked. Nothing ticked now means Missile Shower (if the style has it).
        if #out == 0 then
            for _, n in ipairs(C.skillNames()) do
                if n == 'Missle Shower' then out[1] = n end
            end
            if #out == 0 and CFG.DIRECT['Missle Shower'] then out[1] = 'Missle Shower' end
            if not C.warnedNoSkill then C.warnedNoSkill = true C.log('no skill ticked in Combat > Skills: using Missile Shower') end
        end
        -- longest cooldown first: a short-cooldown skill (Laser Pulsar) must not starve Missile Shower
        local idx = {}
        for i, n in ipairs(out) do idx[n] = i end
        table.sort(out, function(a, b)
            local ca = CFG.DIRECT[a] and CFG.DIRECT[a].cd or 0
            local cb = CFG.DIRECT[b] and CFG.DIRECT[b].cd or 0
            if ca ~= cb then return ca > cb end
            return idx[a] < idx[b]
        end)
        return out
    end

    C.chosenSkills = chosenSkills

    -- Direct skills aim with inst:GetMouseCFrame() (it returns _G.MouseCF, the real mouse). While one runs we put an
    -- instance-level GetMouseCFrame on the Cyborg object that answers with the target, so the real mouse never moves.
    -- Removing the field gives the class method back.
    -- Cyborg.lua facts (dump): MissleShower sends AimStream.send(u39, GetMouseCFrame().Position) every 0.09 s while X is
    -- held. LaserPulsar sends GetMouseCFrame() once at the start, and on release FireServer(PrimaryPart.CFrame), so the
    -- laser goes where the CHARACTER faces: while it charges we turn the character to the target every frame.
    local aimDepth, aimTarget, aimFace = 0, nil, false
    local function aimOverride(inst, targetFn, face)
        aimDepth = aimDepth + 1
        aimTarget, aimFace = targetFn, face
        local okSet = pcall(rawset, inst, 'GetMouseCFrame', function(self)
            local p = aimTarget and aimTarget()
            if p and Pure.validPos(p) then
                if aimFace then
                    local hrp = C.root()
                    if hrp then return CFrame.lookAt(hrp.Position, C.toV3(p)) end
                end
                return CFrame.new(C.toV3(p))
            end
            return GG.MouseCF
        end)
        if not okSet then C.notify('Could not aim the skill without the mouse (object is locked); it will follow your mouse.') end
        C.log('aim override ' .. (okSet and 'installed' or 'FAILED (locked object)'))
        return function()
            aimDepth = math.max(0, aimDepth - 1)
            if aimDepth == 0 then pcall(rawset, inst, 'GetMouseCFrame', nil) aimTarget = nil end
        end
    end
    C.moveHoldUntil = 0 -- fights keep their hands off the character until then (the lift is a BodyVelocity)
    C.skillBusyUntil = 0 -- one held skill at a time: a second cast on top of a running one gets refused by the game

    -- Held skills: Cyborg's ChargeSkill runs SkillCallbacks.MobileBase._PCDefault as its activation handler (the name is
    -- "_PC" .. (PCInputType or "Default"), looked up on the skill object). _PCDefault asks UserInputService:IsKeyDown(Key)
    -- every RenderStepped and fires the release the moment it is false; the log showed it firing 0.5 s after the cast.
    -- With no real key held the hold ended at once. An IsKeyDown hook did not stop it, so while we run a held skill
    -- the object gets its own no-op _PCDefault / _ControllerDefault: nothing polls the key, and the hold lasts until
    -- we release it (FireInput) or the skill's own EndFunction ends it. No real key or mouse is used.
    local function disableKeyPoll(inst)
        local names = {}
        for _, nm in ipairs({ '_PCDefault', '_ControllerDefault' }) do
            if pcall(rawset, inst, nm, function() end) then names[#names + 1] = nm end
        end
        return names
    end
    local function restoreKeyPoll(inst, names)
        for _, nm in ipairs(names) do pcall(rawset, inst, nm, nil) end
    end
    C.inFight = 0 -- os.clock() of the last fight frame; skills keep the character up only when no fight is placing it

    -- Log finding: every refused Missile Shower and every Laser Pulsar that fired with no charge had
    -- marker "Cyborg" MISSING (no character child named Cyborg); every good cast had it. The skills' EndFunction
    -- ends at once without it (Character:FindFirstChild(script.Name) == nil), and the server refused Missile Shower.
    -- So the Cyborg style tool has to be in hand before a direct skill starts.
    function C.ensureStyleTool()
        local char, hum = C.character(), C.humanoid()
        if not char or not hum then return false, 'no character' end
        if char:FindFirstChild(CFG.STYLE) then return true end
        local bp = LP:FindFirstChildOfClass('Backpack')
        local tool = bp and bp:FindFirstChild(CFG.STYLE)
        if not tool then
            for _, t in ipairs(bp and bp:GetChildren() or {}) do
                if t:IsA('Tool') and t.Name:lower():find(CFG.STYLE:lower(), 1, true) then tool = t break end
            end
        end
        if not tool then return false, 'no tool named ' .. CFG.STYLE .. ' in the backpack (is the style tool unequipped elsewhere?)' end
        C.log('equipping the ' .. tool.Name .. ' tool (the skills need it in hand)')
        pcall(function() hum:EquipTool(tool) end)
        for _ = 1, 8 do
            task.wait(0.05)
            if char:FindFirstChild(CFG.STYLE) then return true end
        end
        return false, 'equipping ' .. tool.Name .. ' did not put it in the character'
    end

    -- Starts one skill by name. true when it was started. targetFn (optional) returns the live target position.
    local function startSkill(name, targetPos, targetFn)
        if C.blockHeld then C.blockRelease() end
        local now = os.clock()
        if type(GG.StamCheck) == 'function' then
            local ok, enough = pcall(GG.StamCheck, name)
            if ok and enough == false then readyAt[name] = now + 0.5 return false end
        end
        local def = CFG.DIRECT[name]
        if def and def.cdFromRelease then
            -- the hold ends the moment stamina hits 0 (game EndFunction), so wait for the bar to refill first
            local v, mx = GPOMove.stamina()
            if v and mx and v / mx >= 0.3 then C.stamWaitSince = nil end
            if v and mx and v / mx < 0.3 then
                C.stamWaitSince = C.stamWaitSince or now
                readyAt[name] = now + 1
                -- other skills yield to it for at most 6 s, so a bar that stays low can never lock every skill out
                if now - C.stamWaitSince < 6 then C.stamWaitUntil = now + 1 end
                if now - (C.stamWaitLogged or 0) > 4 then
                    C.stamWaitLogged = now
                    C.log(string.format('%s waits for stamina: %.0f / %.0f', name, v, mx))
                end
                return false
            end
        end
        if targetPos and tog('GPOAimLock', true) then C.aimAt(targetPos) end
        -- Direct path: Backpack.SkillCallbacks.Skills.<style> is the live object the game builds for your style.
        -- Charge skills end when Input:Fire(Key) runs (the game fires it on key release), so fire it after the hold.
        local SC = GPOInput.backpackModule('SkillCallbacks')
        local inst = SC and SC.Skills and SC.Skills[CFG.STYLE]
        if def and inst and def.method and type(inst[def.method]) == 'function' then
            local okTool, whyTool = C.ensureStyleTool()
            if not okTool then
                C.log('cast of ' .. name .. ' skipped: ' .. tostring(whyTool))
                readyAt[name] = os.clock() + 2
                return false
            end
            local hold = (C.holdOverride and C.holdOverride[name]) or (def.holdOption and optv(def.holdOption, def.hold) or def.hold)
            local total = (def.lift or 0) + (def.windup or 0) + hold
            readyAt[name] = now + 60 -- until the game's own call returns (it waits out the cooldown); set again below
            if def.lift then C.moveHoldUntil = now + def.lift end
            -- Log e480f02a: the first 0.4 s of a hold skill is a windup with nothing holding the character, and gravity took it
            -- from 21.3 to 10.8 studs above the floor (landed on the bridge) before the lift began, inside the enemies' reach.
            -- Hold the fall at zero for that window, and rise a little first (<= 15 studs/s: the server note limit is 17 up).
            if def.fallbackKey then
                local raise = math.clamp(optv('GPOMissileRaise', 6), 0, 6)
                C.dropGuard = { raiseUntil = now + raise / 15, windupUntil = now + 0.5, untilT = now + 1.2 }
            end
            Guard.pulseBlockUntil = now + total + 0.6 -- Geppo fires cost stamina; the laser also ends at 0 stamina
            if def.fallbackKey then C.skillBusyUntil = now + total + 1.5 end
            local fn = targetFn or (targetPos and function() return targetPos end) or nil
            local release = fn and aimOverride(inst, fn, def.face) or function() end
            local finished, started, releasedAt = false, os.clock(), nil
            local keyCode = def.fallbackKey and Enum.KeyCode[def.fallbackKey] or nil
            local polled = {}
            if keyCode then
                polled = disableKeyPoll(inst)
                C.log('hold ' .. def.fallbackKey .. ': key-held check disabled (' .. table.concat(polled, ', ') .. ')')
            end
            local char = C.character()
            C.log(string.format('cast %s: hold %.1fs, window focused=%s, canuse=%s, marker "%s" %s, PB %s', name, total, tostring(GPOInput.active()), tostring(GG.canuse),
                CFG.STYLE, (char and char:FindFirstChild(CFG.STYLE)) and 'present' or 'MISSING', (char and char:FindFirstChild('PB')) and 'present' or 'absent'))
            -- ChargeSkill ends a hold at once when Settings.InstantCastSkills is on (Laser Pulsar does not ignore it)
            local instant, instantWas = nil, nil
            do
                local st = RS:FindFirstChild('Stats' .. LP.Name)
                local set = st and st:FindFirstChild('Settings')
                instant = set and set:FindFirstChild('InstantCastSkills')
                if instant then
                    instantWas = instant.Value
                    C.log('Settings.InstantCastSkills = ' .. tostring(instantWas))
                    if instantWas == true and def.fallbackKey then pcall(function() instant.Value = false end) end
                end
            end
            local blocker
            pcall(function() blocker = require(RS.Modules.Client.GameplayInputBlocker) end)
            local function isBlocked()
                if not blocker or type(blocker.IsBlocked) ~= 'function' then return 'n/a' end
                local okB, v = pcall(blocker.IsBlocked)
                return okB and tostring(v) or 'error'
            end
            -- log who ends the hold: every FireInput on this object, with the caller
            local origFire, ours = inst.FireInput, false
            if def.fallbackKey and type(origFire) == 'function' then
                pcall(rawset, inst, 'FireInput', function(self, ...)
                    local k = ...
                    if not ours then
                        local tb = tostring(debug and debug.traceback and debug.traceback('', 2) or ''):gsub('\n', ' < ')
                        C.log(string.format('  game FireInput(%s) blocked=%s after %.2fs from %s', tostring(k), isBlocked(), os.clock() - started, tb:sub(1, 220)))
                    end
                    return origFire(self, ...)
                end)
            end
            task.spawn(function()
                local ok, err = pcall(inst[def.method], inst, nil) -- returns when the skill is over
                finished = true
                restoreKeyPoll(inst, polled)
                -- A refused call (server cooldown still running) returns within a second. Missile Shower's server cooldown
                -- counted from the end of the hold in the log (success 27.4 s after the previous cast = 9 s hold + 19 s).
                local took = os.clock() - started
                if took < 1 then
                    readyAt[name] = os.clock() + (def.cdFromRelease and 1.5 or 5)
                elseif def.cdFromRelease then
                    -- Log 3a69d8e3: the game's own call returns ~20 s after the cast started, and that is when the skill is ready
                    -- again (you re-cast every 20.3 s by hand). The old release+19+2.5 wait cost ~10 s per cycle.
                    readyAt[name] = os.clock() + 0.1
                else
                    readyAt[name] = os.clock() + 0.2
                end
                C.skillBusyUntil = math.min(C.skillBusyUntil, os.clock() + 0.3)
                pcall(rawset, inst, 'FireInput', nil)
                if instant and instantWas == true then pcall(function() instant.Value = true end) end
                release()
                C.log(string.format('%s returned after %.2fs (%s)%s', name, os.clock() - started, ok and 'ok' or 'ERROR',
                    ok and '' or (': ' .. tostring(err))))
                if os.clock() - started < (def.lift or 0) + 0.5 then C.log(name .. ' ended too early: the game refused or cancelled it') end
            end)
            if def.fallbackKey and type(inst.FireInput) == 'function' then
                task.spawn(function()
                    local t0, lost = os.clock(), nil
                    local minHold = (def.lift or 0) + (def.windup or 0)
                    local nextSample = t0 + 0.5
                    local seenMarker = false
                    local releaseWhen = C.releaseWhen and C.releaseWhen[name] -- optional: release early once this returns true
                    -- hold until the time is up, the skill ended by itself, the target has been gone 0.6 s, or stop
                    while os.clock() - t0 < total and not finished do
                        if fn and os.clock() - t0 > minHold then
                            if fn() then lost = nil else lost = lost or os.clock() if os.clock() - lost > 0.6 then C.log(name .. ': target lost, releasing') break end end
                        end
                        if def.endMarker then
                            local cm = C.character()
                            if cm and cm:FindFirstChild(def.endMarker) then seenMarker = true
                            elseif seenMarker and os.clock() - t0 > minHold then
                                C.log(string.format('%s: the game ended it itself after %.2fs (%s gone)', name, os.clock() - t0, def.endMarker))
                                C.skillBusyUntil = math.min(C.skillBusyUntil, os.clock() + 0.3)
                                Guard.pulseBlockUntil = math.min(Guard.pulseBlockUntil or 0, os.clock() + 0.3)
                                break
                            end
                        end
                        if releaseWhen and os.clock() - t0 > minHold then
                            local okR, yes = pcall(releaseWhen, os.clock() - t0)
                            if okR and yes then C.log(string.format('%s: release condition met after %.2fs', name, os.clock() - t0)) break end
                        end
                        if os.clock() >= nextSample then
                            nextSample = os.clock() + 0.5
                            local c2 = C.character()
                            local r2, h2 = C.root(), C.humanoid()
                            local fl = r2 and GPOSafe.floorY(C.toPos(r2.Position))
                            C.log(string.format('  %s holding %.1fs: canuse=%s marker=%s PB=%s Y=%s aboveFloor=%s state=%s anchored=%s', name, os.clock() - t0, tostring(GG.canuse),
                                (c2 and c2:FindFirstChild(CFG.STYLE)) and 'yes' or 'NO', (c2 and c2:FindFirstChild('PB')) and 'YES' or 'no',
                                r2 and string.format('%.1f', r2.Position.Y) or '?', (r2 and fl) and string.format('%.1f', r2.Position.Y - fl) or '?',
                                h2 and tostring(h2:GetState()) or '?', r2 and tostring(r2.Anchored) or '?'))
                        end
                        task.wait(0.05)
                    end
                    C.log(string.format('%s: releasing %s after %.2fs (finished=%s)', name, def.fallbackKey, os.clock() - t0, tostring(finished)))
                    ours = true
                    releasedAt = os.clock()
                    pcall(inst.FireInput, inst, Enum.KeyCode[def.fallbackKey])
                    ours = false
                    task.wait(0.4)
                    if not finished then
                        -- FireInput does nothing while GameplayInputBlocker is blocking; fire the signal itself
                        C.log(name .. ': still running 0.4s after release (blocked=' .. isBlocked() .. '); firing Input directly')
                        pcall(function() inst.Input:Fire(Enum.KeyCode[def.fallbackKey]) end)
                    end
                end)
            end
            -- ChargeSkill ends the hold at once when the Roblox window is not focused (its upvalue u3, set by
            -- WindowFocused / WindowFocusReleased). Hold that one boolean upvalue at true while the skill runs.
            if def.fallbackKey and type(inst.ChargeSkill) == 'function' then
                local getups = getupvalues or (debug and debug.getupvalues)
                local setup = setupvalue or (debug and debug.setupvalue)
                if type(getups) == 'function' and type(setup) == 'function' then
                    local okU, ups = pcall(getups, inst.ChargeSkill)
                    local idx, count = nil, 0
                    if okU and type(ups) == 'table' then
                        for i, v in pairs(ups) do if type(v) == 'boolean' then idx, count = i, count + 1 end end
                    end
                    if count == 1 then
                        C.log('focus fix: forcing ChargeSkill upvalue #' .. tostring(idx) .. ' true while ' .. name .. ' runs')
                        task.spawn(function()
                            while not finished and os.clock() - started < total + 1 do
                                pcall(setup, inst.ChargeSkill, idx, true)
                                RunService.Heartbeat:Wait()
                            end
                        end)
                    else
                        C.log('focus fix unavailable: ' .. tostring(count) .. ' boolean upvalues in ChargeSkill (expected 1)')
                    end
                else
                    C.log('focus fix unavailable: this executor has no getupvalues / setupvalue')
                end
            end
            -- Stay in the air while the skill runs: the lift (or the hover we were in) is not undone by gravity.
            -- Skipped while a fight is placing the character itself.
            if def.fallbackKey and tog('GPOSkillHover', true) then
                task.spawn(function()
                    task.wait(def.lift or 0)
                    if finished then return end -- refused by the server: nothing to hold
                    local hrp0 = C.root()
                    local y0 = hrp0 and hrp0.Position.Y
                    -- climb: up to GPOMissileClimb over the floor at 15 studs/s, but never into a ceiling (a CFrame through geometry is
                    -- what "OverlapHead Noclip Detection" counts): a ray straight up bounds it.
                    local climbY
                    local climb = optv('GPOMissileClimb', 70)
                    -- Log 52bfbc44: eight Missile Showers in the open each climbed to 70 studs over the floor (Y 103 over a floor at 33); the server noted
                    -- Greater Flight Strike (>15 from the floor) twice and kicked (DisconnectLuaKick) 0.03 s after the second. Same cap as the hover.
                    if tog('GPOCapHover', true) and GPOMove.mode() ~= 'flight' then climb = math.min(climb, 13) end
                    -- log 576e3895: with the fight goal far away (outside the cave) the ray up is clear and the climb carried the character 70 above the roof
                    local farFromGoal = false
                    if hrp0 and C.fightGoal and os.clock() - (C.fightAt or -1e9) < 1 then
                        local dx, dz = hrp0.Position.X - C.fightGoal.x, hrp0.Position.Z - C.fightGoal.z
                        farFromGoal = dx * dx + dz * dz > 40 * 40
                    end
                    -- a covered fight (cave: roof within 45 studs of the target) never climbs: the ray up from the character can find a gap in the roof
                    local covered = C.fightAt and os.clock() - C.fightAt < 1 and (C.fightRoom or 60) < 45
                    if covered then C.log(string.format('skill hover: roof %.0f studs over the target, no climb', C.fightRoom)) end
                    if y0 and climb > 0 and name == 'Missle Shower' and not farFromGoal and not covered then
                        local fl = GPOSafe.floorY(C.toPos(hrp0.Position))
                        climbY = (fl or y0) + climb
                        local okRay, hit = pcall(function()
                            local rp = RaycastParams.new()
                            rp.FilterType = Enum.RaycastFilterType.Exclude
                            rp.FilterDescendantsInstances = { C.character() }
                            return workspace:Raycast(hrp0.Position, Vector3.new(0, climbY - y0 + 8, 0), rp)
                        end)
                        if okRay and hit then climbY = math.max(y0, hit.Position.Y - 8) end
                        if climbY <= y0 + 1 then climbY = nil end
                    end
                    C.log(y0 and string.format('skill hover: holding Y=%.1f%s', y0, climbY and string.format(', climbing to Y=%.1f', climbY) or '') or 'skill hover: no character')
                    -- Log 6222557f: the hold kept restoring Y for ~10 s after the hold was released (60 studs up, 4 Greater Flight Strikes) and
                    -- it undid the server's door teleport (X/Z moved, Y put back to 493). It ends on release, and on any teleport/check hold.
                    local function teleported()
                        local ch = C.character()
                        return os.clock() < (C.acHoldUntil or 0) or (ch and (ch:GetAttribute('TPBypass') ~= nil or ch:GetAttribute('TeleportID') ~= nil))
                    end
                    local climbDt = 1 / 60
                    while y0 and not finished and not releasedAt and os.clock() - started < total + 0.8 and not teleported() do
                        local hrp = C.root()
                        if hrp and (os.clock() < (C.unclipUntil or 0) + 0.5 or os.clock() < (C.hoverFreeUntil or 0)) then
                            climbY = nil -- unclip guard or fight recovery moves us: follow the new height, do not restore the old one
                            y0 = hrp.Position.Y
                        elseif hrp and climbY and hrp.Position.Y < climbY - 0.5 then
                            hrp.AssemblyLinearVelocity = Vector3.new(0, 0, 0)
                            hrp.CFrame = hrp.CFrame + Vector3.new(0, math.min(15 * climbDt, climbY - hrp.Position.Y), 0)
                            y0 = hrp.Position.Y
                        elseif hrp and os.clock() - C.inFight > 0.25 then
                            local v = hrp.AssemblyLinearVelocity
                            hrp.AssemblyLinearVelocity = Vector3.new(v.X, 0, v.Z)
                            if hrp.Position.Y < y0 - 0.5 then
                                hrp.CFrame = hrp.CFrame + Vector3.new(0, y0 - hrp.Position.Y, 0)
                            end
                        end
                        climbDt = RunService.Heartbeat:Wait()
                    end
                    -- the game ends its platform-stand when the skill ends: come down at a steady pace to 8 above the
                    -- floor instead of falling the whole way (no fight placing us)
                    local t1 = os.clock()
                    while y0 and os.clock() - t1 < 4 and os.clock() - C.inFight > 0.25 and not teleported() do
                        local hrp = C.root()
                        if not hrp then break end
                        local fl = GPOSafe.floorY(C.toPos(hrp.Position))
                        if not fl or hrp.Position.Y - fl <= 8 then break end
                        local v = hrp.AssemblyLinearVelocity
                        hrp.AssemblyLinearVelocity = Vector3.new(v.X, -30, v.Z)
                        RunService.Heartbeat:Wait()
                    end
                end)
            end
            if def.face and fn then -- keep the character turned to the target while the laser charges
                task.spawn(function()
                    local t0 = os.clock()
                    while os.clock() - t0 < total + 0.6 and not finished do
                        local p, hrp = fn(), C.root()
                        if p and hrp then
                            GG.FaceMouse = false -- the game turns you to the real mouse while this is true
                            local here = hrp.Position
                            local at = C.toV3(p)
                            C.faceTarget, C.faceUntil = p, os.clock() + 0.2
                            if (at - here).Magnitude > 1 then hrp.CFrame = CFrame.lookAt(here, at) end
                        end
                        RunService.Heartbeat:Wait()
                    end
                    C.faceTarget = nil
                end)
            end
            return true
        end
        return nil -- no direct callback: caller falls back to the bound key
    end

    -- start one named skill now (Self Repair for the raid retreat). false when it is cooling down or the game says no.
    -- C.byNameWhy says why it returned false (the log of the Juzo retreat showed no Self Repair cast and no reason).
    function C.castByName(name)
        if os.clock() < C.skillBusyUntil then C.byNameWhy = string.format('another skill is running (%.1f s left)', C.skillBusyUntil - os.clock()) return false end
        if (readyAt[name] or 0) > os.clock() then C.byNameWhy = string.format('cooling down (%.1f s left)', readyAt[name] - os.clock()) return false end
        if type(GG.canuse) == 'boolean' and GG.canuse == false then C.byNameWhy = 'canuse is false' return false end
        local r = startSkill(name)
        if r == nil then -- no callbacks object: press the bound key like the auto skills do
            local def = CFG.DIRECT[name]
            local key = skillKey(name)
            if key and GPOInput.active() then
                readyAt[name] = os.clock() + skillCooldown(name) + 0.5
                GPOInput.key(key, def and def.hold or 0.06)
                return true
            end
            C.byNameWhy = 'no skill callbacks and no usable key'
            return false
        end
        if r ~= true then C.byNameWhy = 'the skill refused (stamina, style tool or game check)' end
        return r == true
    end

    -- Is the boss guarding? Signals (names only, unverified for Juzo): a child or attribute of the model or its Humanoid with block/guard in its
    -- name, or a playing animation with such a name (set by C.watchFight). Returns true and the signal's description.
    function C.bossGuarding(model)
        if not model then return false end
        local function scan(inst)
            for _, ch in ipairs(inst:GetChildren()) do
                if Pure.isGuardName(ch.Name) then return 'child ' .. ch.Name end
            end
            local ok, attrs = pcall(inst.GetAttributes, inst)
            if ok and type(attrs) == 'table' then
                for k, v in pairs(attrs) do
                    if v and v ~= 0 and v ~= '' and Pure.isGuardName(k) then return 'attribute ' .. k end
                end
            end
        end
        local how = scan(model)
        if not how then
            local hum = model:FindFirstChildOfClass('Humanoid')
            how = hum and scan(hum)
        end
        if not how and C.bossWatch and C.bossWatch.model == model and C.bossWatch.animGuard then how = 'animation ' .. tostring(C.bossWatch.animGuard) end
        return how ~= nil, how
    end

    -- Block hold. The game's block is the F key: Backpack.MeleeScript reads _G.HoldingBlockKey (set by F down, cleared by F up) and the character
    -- gets a Blocking child while it works (a Blocking child also stops skills: the game's own skill checks list it). We set the same flag and, when
    -- the window is focused, hold F through VirtualInputManager as well. Which of the two starts the block is not in the dump: the log says whether a
    -- Blocking child showed up after 0.8 s.
    C.blockHeld = false
    local blockChecks = 0
    function C.blockSet(want)
        local char = C.character()
        if want and (not char or char:FindFirstChild('BlockBroken')) then want = false end
        if want == C.blockHeld then return end
        C.blockHeld = want
        GG.HoldingBlockKey = want
        local code = Enum.KeyCode.F
        local VIM = game:GetService('VirtualInputManager')
        if want and GPOInput.active() then
            GPOInput.down[code] = true
            pcall(function() VIM:SendKeyEvent(true, code, false, game) end)
        elseif GPOInput.down[code] then
            pcall(function() VIM:SendKeyEvent(false, code, false, game) end)
            GPOInput.down[code] = nil
        end
        if want and blockChecks < 6 then
            blockChecks = blockChecks + 1
            task.delay(0.8, function()
                local c2 = C.character()
                if C.blockHeld and c2 then
                    C.log('block: holding for a skill cooldown, Blocking child ' .. (c2:FindFirstChild('Blocking') and 'PRESENT (the block works)' or 'ABSENT (the flag/key did not start it)') .. ', Buso ' .. tostring((function() for _, v in ipairs(c2:GetChildren()) do if v:IsA('NumberValue') and v.Name:match('Buso') then return true end end return false end)()))
                end
            end)
        end
    end
    -- let go and wait (at most 0.5 s) until the game has dropped the Blocking child: a skill is not usable while it is there
    function C.blockRelease()
        if not C.blockHeld then return end
        C.blockSet(false)
        local t = os.clock()
        while os.clock() - t < 0.5 do
            local c2 = C.character()
            if not c2 or not c2:FindFirstChild('Blocking') then break end
            task.wait(0.03)
        end
    end
    -- fail-safe: never keep the flag when no fight is placing the character
    C.onHeartbeat(function()
        if C.blockHeld and os.clock() - (C.inFight or 0) > 1.5 then C.blockSet(false) end
    end)
    C.onCleanup(function() if C.blockHeld then C.blockSet(false) end end)

    -- One guard-break attempt: when the boss guards and is within the beam's reach, bring the hover down, then start Laser Pulsar charged for
    -- GAJozuPulsarHold (the cast faces the body to the target in 3D, see def.face). true when it started. Cooldown, stamina and the game's own
    -- checks stay in charge. Untuned: the charge time, and whether his guard lasts long enough.
    function C.guardPulsarStep(target, tp, aimFn, on)
        local now = os.clock()
        local mode = Options.GAJozuPulsarMode and Options.GAJozuPulsarMode.Value or 'Missile Shower only'
        if mode == 'Missile Shower only' then return false end
        local reactive = mode ~= 'Charge, release on guard'
        if (readyAt['Laser Pulsar'] or 0) > now or now < C.skillBusyUntil or now < (C.stamWaitUntil or 0) then return false end
        local hrp = C.root()
        if not hrp or not tp then return false end
        local guarding, how = C.bossGuarding(target.model)
        if reactive and not guarding then return false end
        if not reactive then -- a ready Missile Shower goes first (about one cast a minute: the Pulsar must not hold it back)
            for _, n in ipairs(chosenSkills()) do
                if n == 'Missle Shower' and (readyAt[n] or 0) <= now then return false end
            end
        end
        local dist = Pure.dist(C.toPos(hrp.Position), tp)
        if dist > 44 then
            if now - (C.pulsarFarLogAt or -1e9) > 10 then
                C.pulsarFarLogAt = now
                C.log(string.format('guard break: %s is %.0f studs away, the beam reaches 48: no Pulsar', target.name, dist))
            end
            return false
        end
        local lowH = optv('GAJozuPulsarHover', 13)
        C.pulsarHoverUntil = now + 2
        local t0 = os.clock()
        while on() and os.clock() - t0 < 0.6 do
            local h2, tr = C.root(), C.rootOf(target.model)
            if not h2 or not tr then return false end
            if h2.Position.Y - tr.Position.Y <= lowH + 3 then break end
            task.wait(0.05)
        end
        if not on() then return false end
        if reactive and not C.bossGuarding(target.model) then
            C.pulsarHoverUntil = 0
            C.log('guard break: the guard dropped while lowering, no Pulsar')
            return false
        end
        local hold = reactive and optv('GAJozuPulsarHold', 1.0) or optv('GAJozuPulsarMaxCharge', 4)
        local brokenBefore = target.model:FindFirstChild('BlockBroken') ~= nil
        local seen
        C.holdOverride = { ['Laser Pulsar'] = hold }
        if not reactive then
            C.releaseWhen = { ['Laser Pulsar'] = function(elapsed)
                local g, why = C.bossGuarding(target.model)
                if g then
                    seen = { at = elapsed, how = why }
                    C.pulsarHoverUntil = os.clock() + 1.2
                    return true
                end
                return false
            end }
        end
        C.pulsarHoverUntil = os.clock() + 0.4 + hold + 1.0
        local castAt = os.clock()
        local started = startSkill('Laser Pulsar', tp, aimFn)
        C.holdOverride, C.releaseWhen = nil, nil
        C.log(string.format('guard break: %s Pulsar %s, mode "%s", dist %.0f, %s', target.name, started == true and 'started' or 'NOT started', mode, dist,
            reactive and string.format('guard already up (%s), charge %.1f s', tostring(how), hold) or string.format('charging up to %.1f s, release when he guards', hold)))
        if started ~= true then C.pulsarHoverUntil = 0 return false end
        C.stats = C.stats or {}
        C.stats.guardPulsars = (C.stats.guardPulsars or 0) + 1
        -- what the game answers: when his guard went up, and whether BlockBroken showed afterwards (it can persist on the model: then it proves nothing)
        task.spawn(function()
            local sawBroken, endLogged = false, false
            while os.clock() - castAt < hold + 8 and on() do
                local m = target.model
                if m.Parent then
                    if not sawBroken and not brokenBefore and m:FindFirstChild('BlockBroken') then
                        sawBroken = true
                        C.log(string.format('guard break: BlockBroken appeared %.2f s after the Pulsar started', os.clock() - castAt))
                    end
                    if seen and not endLogged and not m:FindFirstChild('Blocking') then
                        endLogged = true
                        C.log(string.format('guard break: Blocking ended %.2f s after the Pulsar started (released at %.2f s)', os.clock() - castAt, seen.at))
                    end
                end
                task.wait(0.1)
            end
            if not seen and not reactive then C.log('guard break: he did not guard during this charge (it was released at the time limit)') end
            if seen then C.log(string.format('guard break: he guarded %.2f s into the charge (%s); BlockBroken %s', seen.at, seen.how, sawBroken and 'appeared' or (brokenBefore and 'was already on the model' or 'did not appear'))) end
        end)
        return true
    end

    -- true when a skill was started. The game's own stamina / cooldown / canuse checks stay in charge.
    function C.castNextSkill(targetPos, targetFn)
        if os.clock() < C.skillBusyUntil then C.castWhy = 'a skill is already running' return false end
        if os.clock() < (C.stamWaitUntil or 0) then C.castWhy = 'waiting for stamina' return false end
        if type(GG.canuse) == 'boolean' and GG.canuse == false then C.castWhy = 'canuse is false' return false end
        local now = os.clock()
        local chosen = chosenSkills()
        if C.excludeSkill then -- held back for the guard-break logic
            local kept = {}
            for _, n in ipairs(chosen) do
                if n ~= C.excludeSkill then kept[#kept + 1] = n end
            end
            chosen = kept
        end
        local name = Pure.nextReady(chosen, readyAt, now)
        if not name then
            if #chosen == 0 then C.castWhy = 'no skill ticked in Combat > Skills'
            else
                local soon = math.huge
                for _, n in ipairs(chosen) do soon = math.min(soon, (readyAt[n] or 0) - now) end
                C.skillSoon, C.skillSoonAt = soon, now
                C.castWhy = string.format('all ticked skills on cooldown (next in %.1fs)', soon)
            end
            return false
        end
        local started = startSkill(name, targetPos, targetFn)
        C.castWhy = started and ('started ' .. name) or ('startSkill refused ' .. name)
        if started ~= nil then return started end
        local def = CFG.DIRECT[name]
        local key = skillKey(name)
        if not key or not GPOInput.active() then
            readyAt[name] = now + 5 -- no callbacks object and no usable key; retry later
            return false
        end
        readyAt[name] = now + skillCooldown(name) + 0.5
        GPOInput.key(key, def and def.hold or 0.06)
        return true
    end

    -- Aim for a held skill (Missile Shower). It follows the current target; when that one dies it moves on to the next
    -- live one by itself, so the hold is not released and the next cast does not wait out the cooldown. For mob farms it
    -- aims at the middle of the densest group of same-name mobs (Missile Shower rains on an area; its splash radius is not
    -- in the dump, so the group radius is a setting). nextList (optional) returns the live targets that may follow.
    function C.makeAimFn(target, kind, nextList)
        local cur = target
        local cache, cacheAt = nil, 0
        return function()
            local now = os.clock()
            local hrp = C.root()
            if not (cur and cur.model.Parent and cur.hum.Health > 0 and C.rootOf(cur.model)) then
                cur = nil
                if not tog('GPOChainTargets', true) or not hrp then return nil end
                local list = nextList and nextList() or C.liveMobs(target.name)
                local here = C.toPos(hrp.Position)
                local range = optv('GPOChainRange', 120)
                local near = {}
                for _, m in ipairs(list) do
                    if Pure.dist(m.pos, here) <= range then near[#near + 1] = m end
                end
                cur = Pure.nearest(near, here)
                if not cur then return nil end
                C.log('aim moved on to ' .. cur.name)
                cache = nil
            end
            local r = C.rootOf(cur.model)
            if not r then return nil end
            local pos = C.toPos(r.Position)
            if kind == 'mob' and tog('GPOClusterAim', true) then
                if not cache or now - cacheAt > 0.4 then
                    cacheAt = now
                    local pts = {}
                    for _, m in ipairs(C.liveMobs(cur.name)) do
                        if hrp and Pure.dist(m.pos, C.toPos(hrp.Position)) <= optv('GPOChainRange', 120) then pts[#pts + 1] = m.pos end
                    end
                    local c, n = Pure.clusterCenter(pts, optv('GPOClusterRadius', 14), pos)
                    cache = c and { pos = c, n = n } or { pos = pos, n = 1 }
                end
                return cache.pos
            end
            return pos
        end
    end

    -- ---------- fight telemetry: damage taken, what the boss does, and an estimate of when it repeats a move ----------
    -- Passive: reads only. Damage is summed from the drops of our own Humanoid.Health. For a boss it also polls its Animator for the animations
    -- it plays (unverified that a server-played animation shows on this client: the log says so after 20 s with none), and logs changes of
    -- its children and attributes, so the names of its moves and of its guard state end up in the log. Every hit taken is logged with the last
    -- boss move before it. C.bossMoves[name] keeps { key, t } events; Pure.moveEstimates turns them into an estimate.
    C.bossMoves = {}
    C.moveSummary = ''
    -- Juzo's moves, from log 052c542f: each animation id appeared with the telegraph attribute / rig folder of the move and the same hit size
    -- (RockTossHold + RockTossDiamondRig + 225, crystaldashHold + CrystalDashDiamondRig + 108, ShiningKickHold + SkillChargeName "Diamond Kick" + 113).
    -- The animations are all named "Animation", so the id is the key. 24-damage hits are his light attacks.
    local KNOWN_ANIM = { ['135302592663206'] = 'RockToss', ['106700313119224'] = 'CrystalDash', ['110432084683680'] = 'DiamondKick' }
    local KNOWN_HOLD = { RockTossHold = 'RockToss', crystaldashHold = 'CrystalDash', ShiningKickHold = 'DiamondKick' }
    local function moveText(est)
        local parts = {}
        for _, e in ipairs(est) do
            if e.every and #parts < 4 then
                local due = e.dueIn >= 0 and string.format('due in %.0fs', e.dueIn) or string.format('overdue %.0fs', -e.dueIn)
                parts[#parts + 1] = string.format('%s every %.1fs (%d uses) %s', e.key, e.every, e.uses, due)
            end
        end
        return table.concat(parts, ' | ')
    end
    function C.watchFight(target, stats, o, on)
        local boss = o.kind == 'boss'
        local model = target.model
        local conns, seen, lines = {}, {}, 0
        local hist = C.bossMoves[target.name]
        if not hist or (hist[#hist] and os.clock() - hist[#hist].t > 120) then hist = {} C.bossMoves[target.name] = hist end
        local lastMove
        local function note(text)
            lines = lines + 1
            if lines <= 80 then C.log('boss watch: ' .. text) end
        end
        local function addMove(key, t)
            hist[#hist + 1] = { key = key, t = t }
            if #hist > 200 then table.remove(hist, 1) end
        end
        if boss then
            C.bossWatch = { model = model, animGuard = false }
            pcall(function()
                for _, inst in ipairs({ model, model:FindFirstChildOfClass('Humanoid') }) do
                    conns[#conns + 1] = inst.ChildAdded:Connect(function(ch) note(inst.Name .. ' +' .. ch.ClassName .. ' ' .. ch.Name .. (Pure.isGuardName(ch.Name) and '  <- guard-like name' or '')) end)
                    conns[#conns + 1] = inst.ChildRemoved:Connect(function(ch) note(inst.Name .. ' -' .. ch.ClassName .. ' ' .. ch.Name) end)
                end
            end)
        end
        local lastHp, animator, anyTrack = nil, nil, false
        local attrs = {}
        local nextPoll, nextAttr, nextEst, animNoteAt = 0, 0, os.clock() + 6, os.clock() + 20
        while on() do
            local now = os.clock()
            local h = C.humanoid()
            if h then
                if lastHp and h.Health < lastHp - 0.5 then
                    local d = lastHp - h.Health
                    stats.dmg = stats.dmg + d
                    if d >= math.max(10, 0.01 * h.MaxHealth) then
                        stats.hits = stats.hits + 1
                        if d > stats.big then stats.big = d end
                        if boss then addMove('hit ' .. math.floor(d + 0.5), now) end
                        C.log(string.format('hit taken: %.0f (hp %d%%) | %s', d, Pure.pct(h.Health, h.MaxHealth) or -1,
                            lastMove and string.format('last %s move: %s %.1f s ago', target.name, lastMove.key, now - lastMove.t) or ('no ' .. target.name .. ' move seen')))
                    end
                end
                lastHp = h.Health
            end
            if boss and now >= nextPoll then
                nextPoll = now + 0.1
                pcall(function()
                    animator = animator or model:FindFirstChildWhichIsA('Animator', true)
                    if not animator then return end
                    local okT, tracks = pcall(animator.GetPlayingAnimationTracks, animator)
                    if not okT or type(tracks) ~= 'table' then return end
                    local present, guardAnim = {}, false
                    for _, tr in ipairs(tracks) do
                        present[tr] = true
                        anyTrack = true
                        local nm = tr.Name
                        if Pure.isGuardName(nm) then guardAnim = nm end
                        if not seen[tr] then
                            seen[tr] = true
                            local looped = tr.Looped
                            local id = tr.Animation and tr.Animation.AnimationId or '?'
                            if not looped then
                                local idn = tostring(id):match('(%d+)')
                                local key = (idn and KNOWN_ANIM[idn]) or ('anim ' .. (nm ~= 'Animation' and nm or tostring(idn or '?')))
                                addMove(key, now)
                                lastMove = { key = key, t = now }
                            end
                            note(string.format('animation %s id=%s length=%.2f looped=%s priority=%s%s', nm, tostring(id), tr.Length or 0, tostring(looped), tostring(tr.Priority), guardAnim == nm and '  <- guard-like name' or ''))
                        end
                    end
                    for tr in pairs(seen) do if not present[tr] then seen[tr] = nil end end
                    if C.bossWatch then C.bossWatch.animGuard = guardAnim end
                end)
            end
            if boss and now >= nextAttr then
                nextAttr = now + 0.25
                pcall(function()
                    for _, inst in ipairs({ model, model:FindFirstChildOfClass('Humanoid') }) do
                        local okA, a = pcall(inst.GetAttributes, inst)
                        if okA and type(a) == 'table' then
                            local old = attrs[inst] or {}
                            for k, v in pairs(a) do
                                if old[k] ~= v then
                                    note(string.format('%s attribute %s = %s', inst.Name, tostring(k), tostring(v)))
                                    if KNOWN_HOLD[k] and v then addMove(KNOWN_HOLD[k], now) lastMove = { key = KNOWN_HOLD[k], t = now } end
                                    if k == 'PossibleDrops' and type(v) == 'string' then
                                        pcall(function()
                                            local t = game:GetService('HttpService'):JSONDecode(v)
                                            for item, d in pairs(t) do
                                                if type(d) == 'table' and tonumber(d.Rate) and tonumber(d.MaxRate) then C.dropOdds[item] = { rate = tonumber(d.Rate), max = tonumber(d.MaxRate) } end
                                            end
                                        end)
                                    end
                                end
                            end
                            for k in pairs(old) do if a[k] == nil then note(string.format('%s attribute %s removed', inst.Name, tostring(k))) end end
                            attrs[inst] = a
                        end
                    end
                end)
            end
            if boss and not anyTrack and now >= animNoteAt then
                animNoteAt = math.huge
                C.log('boss watch: no animation track ever seen on ' .. target.name .. (animator and '' or ' (no Animator found)') .. ': animation telemetry is unavailable here, the estimate uses hit sizes only')
            end
            if boss and now >= nextEst then
                nextEst = now + 10
                local text = moveText(Pure.moveEstimates(hist, now, 3))
                C.moveSummary = text
                if text ~= '' then C.log('boss moves (estimate from observed gaps, not the game cooldowns): ' .. text) end
            end
            task.wait(0.05)
        end
        for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
        if boss then C.moveSummary = moveText(Pure.moveEstimates(hist, os.clock(), 3)) C.bossWatch = nil end
    end

    -- ---------- one fight routine for every farm ----------
    -- kind: 'mob' or 'boss' picks the position settings from General Settings > Place.
    function C.fightOptions(kind, extra)
        local boss = kind == 'boss'
        local mode = optv('GPOAttack', 'Skills')
        local hover = boss and optv('GPOBossHeight', 35) or optv('GPOMobHeight', 30)
        -- server log: "Greater Flight Strike ... Distance from Floor: >15" came after a few seconds of hovering above ~15 studs
        -- with the Velocity mover. Only the Cyborg Flight mover is allowed past the cap until a hover trial says otherwise.
        if tog('GPOCapHover', true) and GPOMove.mode() ~= 'flight' then hover = math.min(hover, optv('GPOHoverCap', 18)) end
        local o = {
            kind = kind,
            style = boss and optv('GPOBossStyle', 'Above') or optv('GPOMobStyle', 'Above'),
            dist = boss and optv('GPOBossDist', 14) or optv('GPOMobDist', 4),
            height = hover,
            strike = optv('GPOStrikeHeight', 6),
            orbitSpeed = optv('GPOOrbitSpeed', 1.2),
            m1 = mode ~= 'Skills', skills = mode ~= 'M1', m1Range = 14,
            aim = tog('GPOAimLock', true),
        }
        -- stay high between attacks: only where it is switched on, and only when M1 is part of the attack
        o.dive = o.m1 and tog('GPOStayHigh', true) and (boss and tog('GPOHighBosses', true) or (not boss and tog('GPOHighMobs', true)))
        for k, v in pairs(extra or {}) do o[k] = v end
        return o
    end

    -- target = { model, hum, name }. Returns true when the target died.
    function C.fight(target, alive, o)
        if o.sight == nil then o.sight = (o.kind == 'boss') end -- line-of-sight rule: bosses only
        C.noNoclipNav = (o.kind == 'boss') -- log e3d92690: the 4 to 5 s noclip crossings of navigate carried the character out through the cave roof
        local fighting = true
        local function on() return fighting and alive() end
        local function tpos()
            local r = C.rootOf(target.model)
            return r and C.toPos(r.Position)
        end
        local strikeUntil = 0 -- while this is in the future the fight height is the strike height
        if o.m1 then
            task.spawn(function()
              local okLoop, errLoop = pcall(function()
                while on() do
                    local tp, hrp = tpos(), C.root()
                    if tp and hrp and C.noSight and o.sight ~= false then
                        C.m1.last = 'no line of sight'
                    elseif tp and hrp and C.equipWeapon(true) then
                        local here = C.toPos(hrp.Position)
                        local near = Pure.dist(tp, here) <= o.m1Range
                        local flat = math.sqrt((tp.x - here.x) ^ 2 + (tp.z - here.z) ^ 2)
                        if GPOInput.m1Ready() and flat <= o.m1Range then strikeUntil = os.clock() + 0.5 end
                        if near then
                            if o.aim then C.aimAt(tp) end
                            local fired, why = GPOInput.click()
                            if (why or '') ~= C.m1.last then C.log('M1: ' .. tostring(why)) end
                            C.m1.last = why or ''
                            if fired then C.m1.fired = C.m1.fired + 1 end
                        else
                            if C.m1.last ~= 'target out of M1 range' then C.log('M1: target out of range') end
                            C.m1.last = 'target out of M1 range'
                        end
                    else
                        if C.m1.last ~= 'no tool in hand' then C.log('M1: no tool in hand') end
                        C.m1.last = 'no tool in hand'
                    end
                    task.wait(0.06 + math.random() * 0.04)
                end
              end)
              if not okLoop then C.log('M1 loop error: ' .. tostring(errLoop)) end
            end)
        end
        local aimFn
        if o.skills then
            task.spawn(function()
                local okLoop, errLoop = pcall(function()
                    while on() do
                        local tp = tpos()
                        local hrpC = C.root()
                        if tp and hrpC and Pure.dist(C.toPos(hrpC.Position), tp) > optv('GASkillRange', 120) then
                            -- arriving at the cave mouth (Bomi) the target is 300 studs away: do not waste the cast and its cooldown
                            C.castWhy = 'target out of cast range'
                        elseif tp and C.noSight and o.sight ~= false then
                            C.castWhy = 'no line of sight to the target'
                        elseif tp and C.equipWeapon() then
                            aimFn = aimFn or C.makeAimFn(target, o.kind, o.nextList)
                            C.skillSoon = nil
                            if not (o.guardPulsar and C.guardPulsarStep(target, tp, aimFn, on)) then C.castNextSkill(tp, aimFn) end
                        elseif not tp then C.castWhy = 'target has no root part' else C.castWhy = 'equipWeapon failed' end
                        -- waiting out the cooldowns in range, no M1: hold block (released before the cast by startSkill)
                        do
                            local waiting = o.kind == 'boss' and not o.m1 and tog('GAFightBlock', true) and tp
                                and tostring(C.castWhy or ''):find('^all ticked skills on cooldown') and C.skillSoon and C.skillSoon > 1.2
                                and os.clock() >= C.skillBusyUntil and not C.noSight
                            local okB, errB = pcall(C.blockSet, waiting and true or false)
                            if not okB then C.log('block error: ' .. tostring(errB)) end
                        end
                        task.wait(0.25)
                    end
                end)
                if not okLoop then C.log('skills loop error: ' .. tostring(errLoop)) end
            end)
        end
        local angle, killed, navCool = 0, false, 0
        local roomAt, roomClear, lineAt, lineBlocked = 0, 60, 0, false
        local hpMark, hpAt = target.hum.Health, os.clock()
        local fightT0 = os.clock()
        local lastTargetPct, lastTargetPos
        local awayAt, recoverCool = nil, 0
        local sightAt, sightBadAt, vantageCool, sightOk, lastSightLog = 0, nil, 0, true, -1e9
        C.noSight = false
        -- Log 052c542f: one Juzo kill was 2 to 7 fight segments (a stall, a retreat, a recover each end one), and the report showed only the last
        -- segment. For a boss the figures now run across the whole life: the same name, and the last activity less than 10 minutes ago.
        local stats
        local life = C.lifeStats
        if o.kind == 'boss' and life and life.target == target.name and os.clock() - (life.lastSeen or 0) < 600 then
            stats = life
        else
            stats = { t0 = os.clock(), dmg = 0, hits = 0, big = 0, target = target.name, segments = 0 }
            if o.kind == 'boss' then C.lifeStats = stats end
        end
        stats.segments = (stats.segments or 0) + 1
        stats.lastSeen = os.clock()
        C.fightStats = stats
        if o.guardPulsar == nil then
            local pm = Options.GAJozuPulsarMode and Options.GAJozuPulsarMode.Value
            o.guardPulsar = (o.kind == 'boss' and o.label and o.label:find('^Jozu') and pm ~= nil and pm ~= 'Missile Shower only') and true or false
        end
        C.pulsarHoverUntil = 0
        task.spawn(function()
            local okW, errW = pcall(C.watchFight, target, stats, o, on)
            if not okW then C.log('fight watch error: ' .. tostring(errW)) end
        end)
        do
            local r0 = C.rootOf(target.model)
            local p0 = r0 and C.toPos(r0.Position)
            C.log(string.format('fight start: %s hp %s/%s at %s | kind=%s style=%s dist=%s height=%s m1=%s skills=%s dive=%s', target.name,
                tostring(target.hum.Health), tostring(target.hum.MaxHealth), p0 and string.format('%.0f %.0f %.0f', p0.x, p0.y, p0.z) or '?',
                tostring(o.kind), tostring(o.style), tostring(o.dist), tostring(o.height), tostring(o.m1), tostring(o.skills), tostring(o.dive)))
        end
        while alive() do
            if not target.model.Parent or target.hum.Health <= 0 then
                -- Log f59aa9f0: after a grip death and respawn the boss model streamed out, this counted as a kill, and the Juzo job flew a 5000 stud
                -- drown trip from Impel Down. A removed model is a kill only when it was nearly dead and we were close to it.
                if target.hum.Health <= 0 then killed = true
                else
                    local hrpK = C.root()
                    local near = hrpK and lastTargetPos and Pure.dist(C.toPos(hrpK.Position), lastTargetPos) < 300
                    killed = (lastTargetPct or 1) <= 0.15 and near and true or false
                    C.log(string.format('fight: %s left the world at %s%% hp, %s: %s', target.name, tostring(math.floor((lastTargetPct or 1) * 100)), near and 'close by' or 'far away', killed and 'counted as a kill' or 'NOT counted as a kill'))
                end
                break
            end
            lastTargetPct = Pure.healthFraction(target.hum.Health, target.hum.MaxHealth)
            do local rr = C.rootOf(target.model) lastTargetPos = rr and C.toPos(rr.Position) or lastTargetPos end
            local reason = C.pauseReason(o.kind)
            if reason then C.setStatus('paused: ' .. reason) task.wait(0.5) break end
            -- stall: no damage landed for 25 s (other floor, unreachable, invulnerable until something else dies): skip it for 45 s
            if target.hum.Health < hpMark - 0.5 then hpMark, hpAt = target.hum.Health, os.clock() C.frozenStalls = 0 stats.firstDmg = stats.firstDmg or hpAt stats.lastDmg = hpAt
            elseif os.clock() - hpAt > 25 and not (C.castWhy and tostring(C.castWhy):find('^all ticked skills on cooldown') and os.clock() - hpAt < 75) then
                -- (log 052c542f: with only Missile Shower ticked and M1 off, 21 stalls were just the wait for its cooldown: 'all ticked skills on cooldown')
                -- Log 8274bb2d: after a Missile Shower that never released, the character sat at one spot for 2.5 hours, every cast refused in
                -- 0.00 s, no damage. Two stalls in a row (about 80 s) without moving 4 studs: reset the character (respawns at the set spawn).
                local hrpS, humS = C.root(), C.humanoid()
                if hrpS and humS and o.kind == 'boss' then
                    local m = C.frozenMark
                    if m and (hrpS.Position - m).Magnitude < 4 then C.frozenStalls = (C.frozenStalls or 0) + 1 else C.frozenStalls = 0 end
                    C.frozenMark = hrpS.Position
                    if (C.frozenStalls or 0) >= 2 then
                        C.log(string.format('fight frozen: no damage and no movement (%.0f, %.0f, %.0f) through %d stalls, resetting the character', hrpS.Position.X, hrpS.Position.Y, hrpS.Position.Z, C.frozenStalls))
                        C.frozenStalls, C.frozenMark = 0, nil
                        humS.Health = 0
                        break
                    end
                end
                C.ignored[target.model] = os.clock() + 45
                C.log(string.format('fight stalled: %s took no damage for 25 s, skipping it for 45 s', target.name))
                break
            end
            while os.clock() < C.moveHoldUntil and alive() do task.wait() end -- the skill's own lift is running
            C.inFight = os.clock()
            local hrp, tr = C.root(), C.rootOf(target.model)
            if not hrp or not tr then break end
            local dt = RunService.Heartbeat:Wait()
            local tp = C.toPos(tr.Position)
            -- Out-of-column watchdog (log 576e3895: standing on the cave roof, 20-100 studs from the boss, no damage for minutes): when the
            -- character is far from the target for 5 s, or far and unproductive for 10 s, fly back to the target through the planner.
            do
                local hp0 = hrp.Position
                local flat = math.sqrt((hp0.X - tp.x) ^ 2 + (hp0.Z - tp.z) ^ 2)
                local farFlat = flat > math.max(40, (o.dist or 10) + 30)
                -- above the target through rock (log 8274bb2d: 105 studs over Juzo's cave): only counts when no damage lands
                local far = farFlat or (hp0.Y - tp.y > 70)
                if farFlat then awayAt = awayAt or os.clock() else awayAt = nil end
                if os.clock() >= recoverCool and tog('GPOSmartPath', true)
                    and ((awayAt and os.clock() - awayAt > 5) or (far and os.clock() - hpAt > 10)) then
                    recoverCool = os.clock() + 10
                    C.log(string.format('fight recover: %s is %.0f studs away (flat), no damage for %.0f s, planning back into its column', target.name, flat, os.clock() - hpAt))
                    C.setStatus('returning to ' .. target.name)
                    C.hoverFreeUntil = os.clock() + 60
                    local goalR = { x = tp.x, y = tp.y + math.min(6, math.max(2, roomClear - 4)), z = tp.z }
                    local still = function() return alive() and target.model.Parent ~= nil and target.hum.Health > 0 end
                    local okP = C.planTo(goalR, still, 45)
                    if not okP and still() and (C.root() and C.root().Position.Y - (GPOSafe.floorY(C.toPos(C.root().Position)) or 0) <= 20) then
                        okP = C.navigate(goalR, still, 25)
                    end
                    if not okP and still() then -- go round by the cave mouth (the Bomi NPC outside it), then in from there
                        local ent = C.turtlebackEntrance(tp)
                        if ent then
                            C.log(string.format('fight recover: no direct way, going in by the cave mouth at (%.0f, %.0f, %.0f)', ent.x, ent.y, ent.z))
                            if C.planTo(ent, still, 60) and still() then okP = C.planTo(goalR, still, 60) end
                        end
                    end
                    C.hoverFreeUntil = 0
                    awayAt = nil
                    if okP then hpAt = os.clock() - 8 end
                    C.log('fight recover: ' .. (okP and 'back at the target' or 'no way found, trying again in 10 s'))
                    hrp, tr = C.root(), C.rootOf(target.model)
                    if not hrp or not tr then break end
                    tp = C.toPos(tr.Position)
                end
            end
            -- Line of sight (log 859abf6a: skills fired from inside / above the cave rock did no damage). Every 0.2 s: ray from the head to the
            -- target's chest. No sight: hold fire and stop pushing through the rock; after 1.5 s look for a spot around the target with a clear line,
            -- room to stand, and fly there with the planner. Skills and M1 stay off until sight is back.
            if o.sight ~= false and os.clock() >= sightAt then
                sightAt = os.clock() + 0.2
                sightOk = C.sightClear(hrp.Position + Vector3.new(0, 1.5, 0), Vector3.new(tp.x, tp.y + 2, tp.z), target.model)
                C.noSight = not sightOk
                if sightOk then sightBadAt = nil else sightBadAt = sightBadAt or os.clock() end
                if not sightOk and os.clock() - lastSightLog > 5 then
                    lastSightLog = os.clock()
                    C.log(string.format('no line of sight to %s (dist %.0f): holding fire', target.name, Pure.dist(C.toPos(hrp.Position), tp)))
                end
            end
            if not sightOk and sightBadAt and os.clock() - sightBadAt > 1.5 and os.clock() >= vantageCool and tog('GPOSmartPath', true) then
                vantageCool = os.clock() + 8
                local cands = C.vantagePoints(tp, target.model, 6)
                C.log(string.format('line of sight: %d vantage spots around %s', #cands, target.name))
                C.setStatus('moving to see ' .. target.name)
                C.hoverFreeUntil = os.clock() + 40
                local still = function() return alive() and target.model.Parent ~= nil and target.hum.Health > 0 end
                for i = 1, math.min(#cands, 3) do
                    local c = cands[i].pos
                    if C.planTo({ x = c.x, y = c.y, z = c.z }, still, 25) then
                        local h2, t2 = C.root(), C.rootOf(target.model)
                        if h2 and t2 and C.sightClear(h2.Position + Vector3.new(0, 1.5, 0), t2.Position + Vector3.new(0, 2, 0), target.model) then
                            C.log(string.format('line of sight: clear from vantage %d (%.0f studs out)', i, cands[i].r))
                            break
                        end
                    end
                    if not still() then break end
                end
                C.hoverFreeUntil = 0
                hrp, tr = C.root(), C.rootOf(target.model)
                if not hrp or not tr then break end
                tp = C.toPos(tr.Position)
                sightAt = 0
            end
            angle = angle + o.orbitSpeed * dt
            local look = tr.CFrame.LookVector
            local h = Pure.fightHeight(o.dive, os.clock() < strikeUntil, o.height, o.strike)
            -- Log e3d92690: Juzo geppo-jumps (target Y 67 to 115 over a cave floor at 36) and the fight goal followed him up through a ceiling that is only
            -- 5 to 19 studs over the floor. Aim at where he stands on the ground: a target more than 8 studs over its floor is treated as 6 over it.
            if o.kind == 'boss' then
                local fT = GPOSafe.floorY(tp)
                if fT and tp.y - fT > 8 then tp = { x = tp.x, y = fT + 6, z = tp.z } end
            end
            if os.clock() >= roomAt then
                roomAt = os.clock() + 0.5
                roomClear = C.headroom(tp)
                C.fightRoom, C.fightRoomAt = roomClear, os.clock()
            end
            -- Juzo farm: hover higher over him (the ceiling cap below still applies), out of the reach of his geppo jumps and swings
            if o.label and o.label:find('^Jozu') then
                h = math.max(h, optv('GAJozuHover', 16))
                -- the general hover cap (Greater Flight Strike starts above 15 studs) also holds for this slider unless the Cyborg Flight mover is on
                if tog('GPOCapHover', true) and GPOMove.mode() ~= 'flight' then h = math.min(h, optv('GPOHoverCap', 18)) end
            end
            -- Log 340a2876: standing still 25 studs over the floor with the stamina reserve hit ("fires paused": no air-fire Geppo) drew 8 Flight
            -- Strike notes in 55 s and a kick with Juzo at 8%. After a note, or while fires are paused, hold low instead.
            if o.kind == 'boss' and (os.clock() - (C.flightNoteAt or -1e9) < 30 or GPOMove.stamLocked) then h = math.min(h, 10) end
            -- the guard-break Pulsar is the one cast that wants a low hover (the beam is 48 long, 6 to 9 wide): only while it charges and fires
            if os.clock() < (C.pulsarHoverUntil or 0) then h = math.min(h, optv('GAJozuPulsarHover', 13)) end
            local hWanted = h
            h = math.min(h, math.max(3, roomClear - 4)) -- never aim into the ceiling (second floor) above the target
            -- the hover is over the target, and the target is held 6 over its floor: the character sat 24 over the floor with a hover of 18. The cap
            -- (GPOHoverCap, Greater Flight Strike starts at 15) now counts from the floor under the target.
            if o.kind == 'boss' and tog('GPOCapHover', true) and GPOMove.mode() ~= 'flight' then
                local fT2 = GPOSafe.floorY(tp)
                if fT2 then h = math.min(h, math.max(3, optv('GPOHoverCap', 18) - math.max(0, tp.y - fT2))) end
            end
            if h < hWanted - 1 and os.clock() - (C.hoverCapLogAt or -1e9) > 10 then
                C.hoverCapLogAt = os.clock()
                C.log(string.format('hover limited by the ceiling: wanted %.0f, headroom %.0f -> %.0f above %s', hWanted, roomClear, h, tostring(target.name)))
            end
            local goal = Pure.fightGoal(o.style, tp, { x = look.X, z = look.Z }, C.toPos(hrp.Position), o.dist, h, angle)
            local hereP = C.toPos(hrp.Position)
            C.fightTarget, C.fightGoal, C.fightAt = target, goal, os.clock()
            local routed = false
            if not sightOk and o.sight ~= false then routed = true lineBlocked = false end -- no sight: do not push through the rock, wait for the vantage search
            if routed then
                C.placeAt(hereP, { x = tp.x, y = hereP.y, z = tp.z }) -- hold position: no straight approach into the geometry, no falling
            elseif tog('GPOSmartPath', true) and os.clock() >= navCool then
                if os.clock() >= lineAt then
                    lineAt = os.clock() + 0.35
                    lineBlocked = Pure.dist(hereP, goal) > 6 and not C.lineClear(hereP, goal, 2.5)
                end
            else
                lineBlocked = false
            end
            if lineBlocked then
                routed = true
                lineBlocked = false
                C.setStatus('routing around obstacles to ' .. target.name)
                local okNav = C.navigate(goal, function() return alive() and target.model.Parent ~= nil and target.hum.Health > 0 end, 25)
                navCool = os.clock() + (okNav and 0 or 3) -- a failed route: fly the straight approach for 3 s, then try again
            end
            if not routed then
                local nextPos = GPOSafe.step(hereP, goal, optv('GPOSpeed', 44), dt)
                C.placeAt(nextPos, { x = tp.x, y = nextPos.y, z = tp.z })
            end
            local pct = Pure.pct(target.hum.Health, target.hum.MaxHealth)
            C.setStatus((o.label or 'fighting ') .. target.name .. (pct and (' ' .. pct .. '%') or ''))
        end
        fighting = false
        C.noNoclipNav, C.noSight = false, false
        C.excludeSkill, C.pulsarHoverUntil, C.holdOverride = nil, 0, nil
        if C.blockHeld then C.blockSet(false) end
        stats.lastSeen = os.clock()
        if killed and C.lifeStats == stats then C.lifeStats = nil end
        -- fight time = first damage dealt to the target until the last one (travel, waiting and hovering before the first hit do not count)
        stats.secs = (stats.firstDmg and stats.lastDmg and stats.lastDmg > stats.firstDmg) and (stats.lastDmg - stats.firstDmg) or (os.clock() - fightT0)
        stats.killed = killed
        C.lastFight = stats
        C.log(string.format('fight end: %s killed=%s after %.1fs', target.name, tostring(killed), os.clock() - fightT0))
        C.log(string.format('fight stats (whole life of %s, %d segments): first to last damage dealt %.1fs, damage taken %.0f in %d hits (biggest %.0f)%s', target.name, stats.segments or 1, stats.secs or 0, stats.dmg, stats.hits, stats.big,
            C.moveSummary ~= '' and (' | moves: ' .. C.moveSummary) or ''))
        return killed
    end

    -- ---------- toggles, jobs, panic ----------
    -- toggle that is tracked by Panic stop (and gets a keybind)
    function C.T(group, id, text, default, tip)
        local t = group:AddToggle(id, { Text = text, Default = default or false, Tooltip = tip })
        C.toggleIds[#C.toggleIds + 1] = id
        return t
    end

    -- A job runs body(alive) while its toggle is on. Movement-owning jobs are exclusive: starting one
    -- switches the others off.
    function C.job(id, body, exclusive)
        C.jobs[id] = 0
        if exclusive then C.exclusive[#C.exclusive + 1] = id end
        Toggles[id]:OnChanged(function()
            C.jobs[id] = C.jobs[id] + 1
            local mine = C.jobs[id]
            C.log('job ' .. id .. (Toggles[id].Value and ' ON' or ' OFF'))
            if Toggles[id].Value then
                if exclusive then
                    for _, other in ipairs(C.exclusive) do
                        if other ~= id and Toggles[other] and Toggles[other].Value then Toggles[other]:SetValue(false) end
                    end
                end
                task.spawn(function()
                    -- An error in a job body used to end the job silently (log f59aa9f0: 40 minutes frozen after a GUI error). It is logged with a
                    -- traceback and the body is started again after 2 s, up to 25 times, while the toggle stays on.
                    local function aliveFn() return C.jobs[id] == mine and Toggles[id].Value end
                    local restarts = 0
                    while aliveFn() do
                        local ok, err = xpcall(body, function(e)
                            local tb = (debug and debug.traceback) and debug.traceback('', 2) or ''
                            return tostring(e) .. ' | ' .. tostring(tb):gsub('\n', ' / '):sub(1, 700)
                        end, aliveFn)
                        if ok then break end
                        restarts = restarts + 1
                        C.log(string.format('job %s: error %s (restart %d/25)', id, tostring(err), restarts))
                        if restarts >= 25 then C.log('job ' .. id .. ': too many errors, stopping it') break end
                        task.wait(2)
                    end
                    if C.jobs[id] == mine then C.setStatus('idle') end
                end)
            end
        end)
    end

    C.travelGen = 0
    function C.stopAll()
        C.travelGen = C.travelGen + 1
        for _, id in ipairs(C.toggleIds) do
            if Toggles[id] and Toggles[id].Value then Toggles[id]:SetValue(false) end
        end
        if Toggles.GPOHitbox and Toggles.GPOHitbox.Value then Toggles.GPOHitbox:SetValue(false) end
        GPOInput.releaseAll()
        C.setStatus('stopped')
    end
    function C.panicStop() C.stopAll() end

    -- status label: what the farm says, plus what the mover is doing
    do
        local fgNext = 0
        C.onHeartbeat(function()
            if not C.Toggles.GPOFallGuard or not C.Toggles.GPOFallGuard.Value then return end
            local char, hum, hrp = C.character(), C.humanoid(), C.root()
            if not char or not hum or not hrp or hum.Health <= 0 then return end
            local v = hrp.AssemblyLinearVelocity
            if v.Y > -45 then return end
            -- the log showed the guard braking our own deliberate descent (-80 studs/s travel, skill lift): only unplanned falls count
            if GPOMove.velocityOwned() or os.clock() < C.skillBusyUntil or GPOMove.flying() or (GPOMove.flightActive and GPOMove.flightActive()) then return end
            if C.noclipOn then return end
            local floor = GPOSafe.floorY(C.toPos(hrp.Position))
            local h = floor and hrp.Position.Y - floor
            if not h or h < 10 then return end
            hrp.AssemblyLinearVelocity = Vector3.new(v.X, -20, v.Z)
            GPOMove.pulse(Vector3.new(0, -1, 0))
            local now = os.clock()
            if now >= fgNext then
                fgNext = now + 2
                C.log(string.format('fall guard: braked %.0f studs/s at %.0f studs above the floor (state %s)', v.Y, h, tostring(hum:GetState())))
            end
        end)
    end

    -- Log 576e3895 (Juzo cave): the fight placed the character into the cave roof and through the wall, outside the cave, where it hit nothing
    -- for minutes. Unclip guard: while fighting or casting, keep a trail of clear positions; when the body sits inside island geometry for 3
    -- frames, walk back along that trail at 40 studs/s (under the speed cap) until clear, then hand control back. Other movers yield to it.
    do
        local trail, lastSample, bad, fix, cool, lastT = {}, 0, 0, nil, 0, nil
        C.unclipUntil = 0
        C.onHeartbeat(function()
            local now = os.clock()
            local dt = math.min(now - (lastT or now), 0.1)
            lastT = now
            local hrp, hum, ch = C.root(), C.humanoid(), C.character()
            local active = now - (C.inFight or -1e9) < 1 or now < (C.skillBusyUntil or 0)
            if not hrp or not hum or hum.Health <= 0 or C.noclipOn or not active
                or now < (C.acHoldUntil or 0) or (ch and (ch:GetAttribute('TPBypass') ~= nil or ch:GetAttribute('TeleportID') ~= nil)) then
                if fix then fix = nil C.unclipUntil = 0 end
                trail, bad = {}, 0
                return
            end
            local p = hrp.Position
            local emb = GPOSafe.embedded(C.toPos(p))
            if not fix then
                if not emb then
                    bad = 0
                    if now - lastSample >= 0.15 then
                        lastSample = now
                        trail[#trail + 1] = p
                        if #trail > 40 then table.remove(trail, 1) end
                    end
                    return
                end
                bad = bad + 1
                if bad < 3 or now < cool then return end
                fix = { t0 = now, clear = 0 }
                C.log(string.format('UNCLIP: inside map geometry at (%.0f, %.0f, %.0f), %d clear points on the trail, stepping back', p.X, p.Y, p.Z, #trail))
            end
            C.unclipUntil = now + 0.3
            if not emb then
                fix.clear = fix.clear + 1
                if fix.clear >= 4 then
                    C.log(string.format('UNCLIP: clear again after %.1fs at (%.0f, %.0f, %.0f)', now - fix.t0, p.X, p.Y, p.Z))
                    C.unclipUntil = now + 0.1
                    fix, bad, cool = nil, 0, now + 1
                end
                return
            end
            fix.clear = 0
            if now - fix.t0 > 3 then
                C.log('UNCLIP: still inside geometry after 3 s, giving up for 6 s')
                C.unclipUntil = 0
                fix, bad, cool, trail = nil, 0, now + 6, {}
                return
            end
            local tgt = trail[math.max(1, #trail - 3)] or fix.free
            if not tgt then -- nothing on the trail (we started inside the rock): nearest point that is not inside geometry
                fix.free = GPOSafe.freeNear(C.toPos(p))
                tgt = fix.free
                if not tgt then
                    C.log('UNCLIP: no clear trail and no free point within 40 studs, leaving it')
                    C.unclipUntil = 0
                    fix, bad, cool = nil, 0, now + 6
                    return
                end
                C.log(string.format('UNCLIP: no trail, heading to the nearest free point (%.0f, %.0f, %.0f)', tgt.X, tgt.Y, tgt.Z))
            end
            local d = tgt - p
            if d.Magnitude < 1.5 then
                if #trail > 0 then table.remove(trail) else fix.free = nil end
                return
            end
            local step = math.min(d.Magnitude, 40 * math.max(dt, 1 / 120))
            if step > 1e-3 then
                hrp.CFrame = hrp.CFrame + d.Unit * step
                hrp.AssemblyLinearVelocity = Vector3.zero
            end
        end)
    end

    -- Log e480f02a: after a fight the character stayed ~36 studs above the floor (the Missile Shower lift) and, standing still,
    -- fired no Geppo, so "Greater Flight Strike ... Distance from Floor: >15" came every ~2.5 s. Two answers:
    --  * idle landing: when nothing is moving or fighting, sink at 25 studs/s to 7 above the floor;
    --  * air fire: above 13 studs, keep firing the real Geppo / Sky Walk skill remote (the same call the movers use).
    do
        C.onHeartbeat(function()
            local dg = C.dropGuard
            if not dg then return end
            local now = os.clock()
            if now >= dg.untilT then C.dropGuard = nil return end
            local hrp = C.root()
            if not hrp or C.noclipOn then return end
            local v = hrp.AssemblyLinearVelocity
            if now < dg.raiseUntil then
                hrp.AssemblyLinearVelocity = Vector3.new(v.X, 15, v.Z)
            elseif now < dg.windupUntil and v.Y < 0 then
                hrp.AssemblyLinearVelocity = Vector3.new(v.X, 0, v.Z)
            elseif v.Y < -8 then -- after the windup the skill's own lift pushes up; only a real fall is stopped
                hrp.AssemblyLinearVelocity = Vector3.new(v.X, 0, v.Z)
            end
        end)
        C.onHeartbeat(function(dt)
            if C.unloaded or not C.Toggles.GPOIdleLand or not C.Toggles.GPOIdleLand.Value then return end
            local char, hum, hrp = C.character(), C.humanoid(), C.root()
            if not char or not hum or not hrp or hum.Health <= 0 then return end
            local now = os.clock()
            if now < (C.acHoldUntil or 0) then return end -- a teleport or check note: the game takes over, we touch nothing
            local floor = GPOSafe.floorY(C.toPos(hrp.Position))
            local h = floor and hrp.Position.Y - floor
            if not h or h <= 6 then return end
            if C.noclipOn or GPOMove.flying() or (GPOMove.flightActive and GPOMove.flightActive()) then return end
            local idle = now - (C.inFight or -1e9) > 1.5 and now >= C.skillBusyUntil and not GPOMove.velocityOwned()
                and now - (C.navAt or -1e9) > 0.6 and now - (C.fightAt or -1e9) > 1.5
            if not idle then
                if h > 13 then GPOMove.pulse() end -- rate-limited and stamina-gated inside; blocked while a charge skill runs
            else
                -- Log 9aa7951d: pulse() before landing is a Geppo UPWARD boost; at the door it threw the character up again and again
                -- (vel +43 / -18, 20 studs above the floor for 30 s: ac 7 -> 10, kick). While idle we only fall, never pulse.
                -- Log 14dea576: a 486 stud descent written as CFrame moves at 25 studs/s with zero velocity read as hovering: "Greater
                -- Flight Strike" every 2 s, AntiCheatTriggers 5 -> 10, kick. A real downward velocity is an ordinary fall (the game
                -- itself never flagged the guarded falls of earlier logs); it eases off near the ground to stay under fall damage.
                local vy = -math.clamp(h * 0.9, 6, 40)
                hrp.AssemblyLinearVelocity = Vector3.new(0, vy, 0)
                if now - (C.idleLandLogged or -1e9) > 4 then
                    C.idleLandLogged = now
                    C.log(string.format('idle landing: %.0f studs above the floor, falling at %.0f studs/s', h, -vy))
                end
            end
        end)
    end

    do
        local okIdle, conn = pcall(function()
            return LP.Idled:Connect(function()
                if not C.Toggles.GPOAntiAFK or not C.Toggles.GPOAntiAFK.Value then return end
                pcall(function()
                    local VU = game:GetService('VirtualUser')
                    VU:CaptureController()
                    VU:ClickButton2(Vector2.new(0, 0))
                end)
                C.log('anti-AFK: answered the idle event')
            end)
        end)
        if okIdle and conn then C.conns[#C.conns + 1] = conn end
    end

    -- Cyborg Flight mover. The game's own T flight (SkillCallbacks.FistStyles.Cyborg, CyborgFlight in the dump): it needs
    -- _G.grounded == false, then calls Events.Skill:InvokeServer("Cyborg Flight") (the server answer is its flight object),
    -- puts a BodyVelocity named "geppo" and a BodyGyro under LowerTorso, sets PlatformStand, and runs until stamina is 0,
    -- _G.grounded is true or the key is pressed again. We start it by calling the game's own function, then write the
    -- BodyVelocity every Stepped (after the game's RenderStepped write, before physics) so we steer. Whether the server's
    -- Flight Strike check exempts it is NOT in the dump: the hover trial measures it.
    do
        local fl = { vel = nil, velAt = 0, nextTry = 0 }
        local function flightBV()
            local char = C.character()
            local lt = char and char:FindFirstChild('LowerTorso')
            local bv = lt and lt:FindFirstChild('geppo')
            return (bv and bv:IsA('BodyVelocity')) and bv or nil
        end
        function GPOMove.flightActive() return flightBV() ~= nil end
        local stepConn = C.RunService.Stepped:Connect(function()
            local bv = flightBV()
            if bv and fl.vel and os.clock() - fl.velAt < 0.1 then bv.Velocity = fl.vel end
        end)
        C.conns[#C.conns + 1] = stepConn
        function GPOMove.flightStep(cur, goal, speed, dt)
            local now = os.clock()
            if flightBV() then
                local d = Vector3.new(goal.x - cur.x, goal.y - cur.y, goal.z - cur.z)
                local dist = d.Magnitude
                local v = Vector3.zero
                if now >= C.skillBusyUntil and dist > 1 then v = d.Unit * math.min(speed, 70, dist / math.max(dt, 1e-3)) end
                -- server note "+Y Axis too fast: 25 | 17 | Not Grounded": upward speed in the air must stay under 17
                v = Vector3.new(v.X, math.clamp(v.Y, -30, 16), v.Z)
                fl.vel, fl.velAt = v, now
                GPOMove.velAt = now
                GPOMove.why = 'Cyborg Flight'
                return cur, dist <= 3, true
            end
            if now >= fl.nextTry then
                if GG.grounded == false then
                    local SC = GPOInput.backpackModule('SkillCallbacks')
                    local inst = SC and SC.Skills and SC.Skills[CFG.STYLE]
                    if inst and type(inst.CyborgFlight) == 'function' then
                        fl.nextTry = now + 2.5
                        C.log('cyborg flight: starting')
                        task.spawn(function()
                            local okT, whyT = C.ensureStyleTool() -- the flight is a Cyborg skill: the style tool must be in hand
                            if not okT then C.log('cyborg flight: ' .. tostring(whyT)) return end
                            local t0 = os.clock()
                            local ok, err = pcall(inst.CyborgFlight, inst)
                            C.log(string.format('cyborg flight: ended after %.2fs%s', os.clock() - t0, ok and '' or (' with error: ' .. tostring(err))))
                            if os.clock() - t0 < 0.3 then
                                -- the game's function returns silently when a precondition fails; show them
                                local char = C.character()
                                local okI, insp = false, nil
                                if type(GG.check) == 'table' and char then okI, insp = pcall(function() return GG.check:inspect(char) end) end
                                local okS, stam = false, nil
                                if type(GG.StamCheck) == 'function' then okS, stam = pcall(GG.StamCheck, 'Cyborg Flight') end
                                C.log(string.format('  flight refused: grounded=%s canuse=%s inspect=%s stamcheck=%s cooldownFlight=%s lowerTorso=%s tool=%s',
                                    tostring(GG.grounded), tostring(GG.canuse), tostring(okI and insp), tostring(okS and stam),
                                    tostring(inst.Cooldowns and inst.Cooldowns.Flight), tostring(char and char:FindFirstChild('LowerTorso') ~= nil),
                                    tostring(char and char:FindFirstChildWhichIsA('Tool') and char:FindFirstChildWhichIsA('Tool').Name)))
                            end
                        end)
                    else
                        fl.nextTry = now + 5
                        C.log('cyborg flight: CyborgFlight method not found on the ' .. CFG.STYLE .. ' skill object')
                    end
                else
                    GPOMove.why = 'Cyborg Flight: lifting off first (velocity)'
                end
            end
            return nil -- no flight yet: the velocity mover moves us this frame (it also gets us off the ground)
        end
        -- when nothing has moved us for 3 s (or the mover changed), land the flight: fall slowly until the game ends it
        C.onHeartbeat(function()
            local bv = flightBV()
            if not bv then return end
            local now = os.clock()
            if GPOMove.mode() ~= 'flight' or now - (GPOMove.stepAt or 0) > 3 then
                fl.vel, fl.velAt = Vector3.new(0, -30, 0), now
            end
        end)
    end

    -- flush the log file once a second (and at once on a kick message, see the telemetry builder)
    do
        local nextFlush = 0
        C.onHeartbeat(function()
            local now = os.clock()
            if now < nextFlush or not tog('GPOAutoSaveLog', true) then return end
            nextFlush = now + 1
            C.flushLog()
        end)
    end

    -- Combat snapshot: everything that can make the game refuse M1 or a skill, in one log line.
    local RESTRICT = { Stun = 1, Stunned = 1, Blocking = 1, Cuffed = 1, Ragdoll = 1, Ragdolled = 1, Knocked = 1, Frozen = 1, Slowed = 1, Exhausted = 1, PB = 1, Cooldown = 1 }
    function C.snapshot()
        local parts = {}
        local char, hum = C.character(), C.humanoid()
        local v, mx = GPOMove.stamina()
        parts[#parts + 1] = string.format('stamina=%s/%s%s', v and math.floor(v) or '?', mx and math.floor(mx) or '?', GPOMove.stamLocked and ' (fires paused)' or '')
        parts[#parts + 1] = 'canuse=' .. tostring(GG.canuse)
        local IC = GPOInput.backpackModule('InputCallbacks')
        local U = IC and IC.Utils
        if U and type(U.canAutoM1) == 'function' then local ok, r = pcall(U.canAutoM1) parts[#parts + 1] = 'canAutoM1=' .. tostring(ok and r or 'err') end
        if U and type(U.holdingValidMelee) == 'function' then local ok, r = pcall(U.holdingValidMelee) parts[#parts + 1] = 'validMelee=' .. tostring(ok and r or 'err') end
        if hum then
            parts[#parts + 1] = string.format('state=%s ws=%.0f plat=%s sit=%s', tostring(hum:GetState()), hum.WalkSpeed, tostring(hum.PlatformStand), tostring(hum.Sit))
        end
        if char then
            local tool = char:FindFirstChildWhichIsA('Tool')
            parts[#parts + 1] = 'tool=' .. (tool and tool.Name or 'none')
            local flags = {}
            for _, ch in ipairs(char:GetChildren()) do
                if RESTRICT[ch.Name] then flags[#flags + 1] = ch.Name end
            end
            for k in pairs(char:GetAttributes()) do flags[#flags + 1] = '@' .. k end
            if #flags > 0 then parts[#parts + 1] = 'flags=' .. table.concat(flags, ',') end
        end
        local SC = GPOInput.backpackModule('SkillCallbacks')
        local inst = SC and SC.Skills and SC.Skills[CFG.STYLE]
        if inst then
            local leaks = {}
            for _, nm in ipairs({ '_PCDefault', '_ControllerDefault', 'GetMouseCFrame', 'FireInput' }) do
                if rawget(inst, nm) ~= nil then leaks[#leaks + 1] = nm end
            end
            if #leaks > 0 then parts[#parts + 1] = 'overrides=' .. table.concat(leaks, ',') end
        end
        parts[#parts + 1] = string.format('busy=%.1fs fires=%d', math.max(0, C.skillBusyUntil - os.clock()), GPOMove.pulses)
        parts[#parts + 1] = string.format('mover=%s ac=%s attack=%s', GPOMove.mode(), tostring(char and char:GetAttribute('AntiCheatTriggers')), tostring(optv('GPOAttack', 'Skills')))
        parts[#parts + 1] = 'skills=[' .. table.concat(C.chosenSkills and C.chosenSkills() or {}, ',') .. '] cast=' .. tostring(C.castWhy)
        return table.concat(parts, ' | ')
    end
    -- Our rawset overrides on the Cyborg skill object (no-op key poll, mouse aim, FireInput) are only meant to live while
    -- a hold runs. If a cast never returned they would block your own skills; clear any that outlive the hold.
    local nextSnap, nextDog = 0, 0
    C.onHeartbeat(function()
        local now = os.clock()
        if now >= nextDog and now > C.skillBusyUntil + 2 then
            nextDog = now + 2
            local SC = GPOInput.backpackModule('SkillCallbacks')
            local inst = SC and SC.Skills and SC.Skills[CFG.STYLE]
            if inst then
                for _, nm in ipairs({ '_PCDefault', '_ControllerDefault', 'GetMouseCFrame', 'FireInput' }) do
                    if rawget(inst, nm) ~= nil then
                        pcall(rawset, inst, nm, nil)
                        C.log('cleared a leftover override: ' .. nm)
                    end
                end
            end
        end
        if now >= nextSnap and now - C.inFight < 1 then
            nextSnap = now + 4
            C.log('combat: ' .. C.snapshot())
        end
    end)

    -- Zipline guard. The game's Modules["GPO Zipline"] (dump) checks every 0.07 s while we are jumping or falling: a rail
    -- part of workspace.ZipLines within 5 studs of the root, _G.canuse, no Blocking, no flyMode attribute, stamina >= 8%.
    -- It reads u2._validate / u2._detectZiplinePart through the module table, so while a farm or travel is moving us we
    -- replace both with "no zipline", and if a ride already started we leave it the way the jump button does
    -- (Zipline:Exit(true)). Originals come back a few seconds after we stop moving, and on unload.
    local zip = { mod = nil, patched = false, validate = nil, detect = nil, lastTry = 0, exits = 0 }
    local function zipUnpatch()
        if zip.patched and zip.mod then
            zip.mod._validate, zip.mod._detectZiplinePart = zip.validate, zip.detect
        end
        zip.patched = false
    end
    local function zipGuard()
        local now = os.clock()
        local want = (C.Toggles.GPOAvoidZipline == nil or C.Toggles.GPOAvoidZipline.Value) and now - (GPOMove.stepAt or 0) < 3
        if not zip.mod then
            if now - zip.lastTry < 5 then return end
            zip.lastTry = now
            local mods = RS:FindFirstChild('Modules')
            local ms = mods and mods:FindFirstChild('GPO Zipline')
            if not ms then return end
            local okReq, m = pcall(require, ms)
            if okReq and type(m) == 'table' and type(m._validate) == 'function' and type(m._detectZiplinePart) == 'function' then
                zip.mod = m
                C.log('zipline guard: Modules["GPO Zipline"] found')
            else
                C.log('zipline guard: require failed: ' .. tostring(m))
                return
            end
        end
        local m = zip.mod
        if want and not zip.patched then
            zip.validate, zip.detect = m._validate, m._detectZiplinePart
            m._validate = function() return false end
            m._detectZiplinePart = function() return nil end
            zip.patched = true
        elseif not want and zip.patched then
            zipUnpatch()
        end
        if want and m._currentZipline then
            local cur = m._currentZipline
            local okExit = pcall(function() cur:Exit(true) end)
            zip.exits = zip.exits + 1
            C.log('left a zipline (' .. (okExit and 'ok' or 'Exit failed') .. ')')
        end
    end
    C.onCleanup(zipUnpatch)
    C.onHeartbeat(function() zipGuard() end)

    local shown = ''
    C.onHeartbeat(function(dt)
        C.rememberMobs()
        Guard.scale = Pure.scaleRecover(Guard.scale, dt)
        local text = 'Status: ' .. C.status
        text = text .. '\nMove: ' .. GPOMove.why .. ' (' .. GPOMove.count .. ' hops, ' .. GPOMove.pulses .. ' skill fires)'
        do
            local v, mx = GPOMove.stamina()
            if v and mx then text = text .. string.format('\nStamina: %d / %d%s', math.floor(v), math.floor(mx), GPOMove.stamLocked and ' (fires paused)' or '') end
        end
        if C.m1.last ~= '' then text = text .. '\nM1: ' .. C.m1.last .. ' (' .. C.m1.fired .. ' fired)' end
        if Guard.scale < 0.99 then text = text .. string.format('\nSlowed to %d%% (%d server notes)', math.floor(Guard.scale * 100), Guard.alerts) end
        if text ~= shown and C.statusLabel then
            shown = text
            C.statusLabel:SetText(text)
        end
    end)

    local panicConn = C.UIS.InputBegan:Connect(function(input)
        local k = Options.GAPanicKey and Options.GAPanicKey.Value
        if type(k) == 'string' and k ~= 'None' and input.KeyCode.Name == k then C.panicStop() end
    end)
    C.conns[#C.conns + 1] = panicConn
end

-- ================================================================
--  BUILDER farms: every automatic loop that fights or hunts. Position, attack mode, speed and safety
--  come from General Settings and Combat, so a farm only owns what is about that farm.
-- ================================================================
local function buildFarms(C)
    local RS, LP, Options, Toggles = C.RS, C.LocalPlayer, C.Options, C.Toggles
    local CFG, ui = C.CFG, C.ui
    local T, job, notify, setStatus = C.T, C.job, C.notify, C.setStatus
    local ANY_MOB = '(any mob)'
    local ITEM_QUEST_MOBS = { Necklace = true } -- item quests, no mob to farm

    local function mobFight(target, alive, label)
        return C.fight(target, alive, C.fightOptions('mob', { label = label or 'fighting ' }))
    end
    local function bossFight(target, alive, label)
        return C.fight(target, alive, C.fightOptions('boss', { label = label }))
    end
    local function compassValue(name)
        local f = RS:FindFirstChild(CFG.COMPASS)
        return f and name and f:FindFirstChild(name)
    end

    -- ---------- quest routes (Auto Level) ----------
    local function loadRoutes()
        local ok, mod = pcall(function()
            local node = RS
            for _, n in ipairs({ 'Modules', 'Client', 'UIController', 'Guis', 'Core', 'QuestTracker', 'Recommended' }) do
                node = node:WaitForChild(n, 5)
                if not node then return nil end
            end
            return require(node)
        end)
        if not ok or type(mod) ~= 'table' or type(mod.Routes) ~= 'table' then return nil end
        return mod.Routes
    end
    local function currentSea()
        return RS:FindFirstChild('2ndSea') == nil and 'FirstSea' or 'SecondSea'
    end
    local function questNpcPosition(npcName, locations)
        local folder = C.npcFolder()
        local m = folder and folder:FindFirstChild(npcName, true)
        local part = m and (m:IsA('BasePart') and m or m:FindFirstChild('HumanoidRootPart') or m.PrimaryPart)
        if part then return C.toPos(part.Position) end
        local loc = type(locations) == 'table' and locations[npcName]
        if typeof(loc) == 'CFrame' then return C.toPos(loc.Position) end
        if typeof(loc) == 'Vector3' then return C.toPos(loc) end
        return nil
    end

    -- ================================================================
    --  MOBS tab
    -- ================================================================
    local M = ui.farmMobs
    T(M, 'GPOAutoLevel', 'Auto Level', false, 'Quest route from QuestTracker.Recommended, walks to the quest NPC, takes the quest, fights its mob.')
    M:AddButton({ Text = 'Print my level route', Func = function()
        local routes = loadRoutes()
        local lv = C.stat('Level')
        if not routes or not lv then return notify('Route table or Level not found.') end
        local sea = currentSea()
        for _, e in ipairs(routes[sea] or {}) do
            if type(e) == 'table' and type(e.LevelRequirement) == 'number' and lv.Value >= e.LevelRequirement
                and (e.UntilLevel == nil or lv.Value < e.UntilLevel) then
                print(string.format('[GPO] %s | %s -> %s | lvl %d..%s', sea, tostring(e.QuestName), tostring(e.MobName),
                    e.LevelRequirement, tostring(e.UntilLevel)))
            end
        end
    end })
    M:AddDivider()
    T(M, 'GPOTargetFarm', 'Target Farm')
    M:AddInput('GPOTargetName', { Text = 'Target name', Default = '', Placeholder = 'exact model name' })
    M:AddButton({ Text = 'Print nearby mob names', Func = function()
        local seen = {}
        for _, t in ipairs(C.liveMobs(nil)) do seen[t.model.Name] = (seen[t.model.Name] or 0) + 1 end
        for n, c in pairs(seen) do print('[GPO] ' .. n .. ' x' .. c) end
    end })
    M:AddDivider()
    T(M, 'GAAutoMob', 'Auto Mob (chase + fight)')
    M:AddDropdown('GAMobPick', { Text = 'Mob', Values = { ANY_MOB }, Default = 1, AllowNull = true })
    M:AddButton({ Text = 'Refresh mob list', Func = function()
        C.rememberMobs()
        local seen, names = {}, {}
        for _, m in ipairs(C.liveMobs(nil)) do
            if not seen[m.name] then seen[m.name] = true names[#names + 1] = m.name end
        end
        for n in pairs(C.mobMemory) do
            if not seen[n] then seen[n] = true names[#names + 1] = n end
        end
        table.sort(names)
        table.insert(names, 1, ANY_MOB)
        Options.GAMobPick:SetValues(names)
    end })
    M:AddToggle('GAMobRoam', { Text = 'Roam to remembered mob spots', Default = true,
        Tooltip = 'The game streams the map, so the client only holds mobs near you. Mobs you have seen are remembered; when none is loaded the farm travels to the nearest remembered spot and asks the engine to stream it in. Spots that turn out empty are skipped for 45 s.' })
    M:AddSlider('GAMobMaxRange', { Text = 'Mob max range (0 = whole map)', Default = 0, Min = 0, Max = 3000, Rounding = 0,
        Tooltip = 'Only fight mobs, and only roam to remembered spots, within this many studs. 0 means no limit.' })
    M:AddDivider()
    T(M, 'GAKillAuraMob', 'Kill Aura Mob (M1 anything near)')
    M:AddSlider('GAAuraRange', { Text = 'Aura range', Default = 25, Min = 5, Max = 120, Rounding = 0 })
    M:AddToggle('GATpBehind', { Text = 'TP behind target', Default = false })
    M:AddSlider('GABehindDist', { Text = 'Behind distance', Default = 4, Min = 1, Max = 15, Rounding = 0 })
    M:AddSlider('GARetreatDist', { Text = 'Retreat distance', Default = 12, Min = 4, Max = 40, Rounding = 0 })
    M:AddDivider()
    T(M, 'GAFactory', 'Factory farm (Scientist / Law)')
    M:AddDivider()
    T(M, 'GPOGunAura', 'Gun Aura (needs a gun equipped)', false,
        'Fires Events.GunManager "fire" at the nearest mob. Argument layout copied from Modules.GunHandle.Fire. The server decides if it counts: not tested.')
    M:AddSlider('GPOGunDelay', { Text = 'Shot delay (s)', Default = 0.8, Min = 0.3, Max = 3, Rounding = 1 })
    M:AddSlider('GPOGunRange', { Text = 'Gun range', Default = 150, Min = 20, Max = 400, Rounding = 0 })
    M:AddToggle('GPOGunReload', { Text = 'Auto reload', Default = true })

    -- ---------- Auto Level ----------
    job('GPOAutoLevel', function(alive)
        local routes = loadRoutes()
        if not routes then
            notify('Quest route table not found (Recommended module). Auto Level stopped.')
            Toggles.GPOAutoLevel:SetValue(false)
            return
        end
        local questRemote = C.remote('Quest')
        if not questRemote then
            notify('Events.Quest not found. Auto Level stopped.')
            Toggles.GPOAutoLevel:SetValue(false)
            return
        end
        local okLoc, locations = C.callRemote('invoke', questRemote, { 'getQuestLocations' })
        if not okLoc then locations = nil end

        while alive() do
            local reason = C.pauseReason('mob')
            if reason then setStatus('paused: ' .. reason) task.wait(1)
            else
                local levelV, questV = C.stat('Level'), C.statsFolder() and C.statsFolder():FindFirstChild('Quest')
                local current = questV and questV:FindFirstChild('CurrentQuest')
                if not levelV or not current then
                    setStatus('stats folder not ready') task.wait(1)
                else
                    local route = routes[currentSea()]
                    local list = Pure.candidates(route, levelV.Value, ITEM_QUEST_MOBS)
                    local entry = Pure.findByQuestName(route, current.Value) or list[1]
                    if not entry then
                        setStatus('no farmable quest for level ' .. tostring(levelV.Value)) task.wait(2)
                    else
                        if current.Value == 'None' then
                            setStatus('going to ' .. entry.NPC)
                            local npcPos = questNpcPosition(entry.NPC, locations)
                            if not npcPos then
                                setStatus('no position for ' .. entry.NPC) task.wait(2)
                            else
                                local hrp0 = C.root()
                                local arrived = hrp0 and C.glideTo(Pure.approachPoint(npcPos, C.toPos(hrp0.Position), 4, 1), alive, 60, npcPos)
                                if alive() and arrived then
                                    C.callRemote('invoke', questRemote, { 'takequest', entry.QuestName })
                                    task.wait(0.8)
                                elseif alive() then
                                    setStatus('could not reach ' .. entry.NPC) task.wait(2)
                                end
                            end
                        end
                        if alive() and current.Value ~= 'None' then
                            local hrp = C.root()
                            local target = hrp and Pure.nearest(C.liveMobs(entry.MobName), C.toPos(hrp.Position))
                            if target then
                                mobFight(target, alive, 'fighting ')
                            else
                                setStatus('waiting for ' .. entry.MobName .. ' to stream in')
                                local npcPos = questNpcPosition(entry.NPC, locations)
                                if npcPos and hrp and Pure.dist(npcPos, C.toPos(hrp.Position)) > 40 then
                                    C.glideTo(Pure.approachPoint(npcPos, C.toPos(hrp.Position), 6, 3), alive, 60, npcPos)
                                end
                                task.wait(1.5)
                            end
                        end
                    end
                end
            end
        end
    end, true)

    -- ---------- Target Farm ----------
    job('GPOTargetFarm', function(alive)
        while alive() do
            local name = Options.GPOTargetName.Value
            local reason = C.pauseReason('mob')
            if reason then setStatus('paused: ' .. reason) task.wait(1)
            elseif not name or name == '' then setStatus('pick a target name') task.wait(1)
            else
                local hrp = C.root()
                local target = hrp and Pure.nearest(C.liveMobs(name), C.toPos(hrp.Position))
                if target then
                    mobFight(target, alive, 'fighting ')
                else
                    setStatus('no living ' .. name .. ' found') task.wait(1.5)
                end
            end
        end
    end, true)

    -- ---------- Auto Mob ----------
    local roamSkip = {}
    job('GAAutoMob', function(alive)
        while alive() do
            local pick = Options.GAMobPick.Value
            if not pick or (pick:sub(1, 1) == '(' and pick ~= ANY_MOB) then setStatus('pick a mob first') task.wait(1)
            else
                local any = pick == ANY_MOB
                local maxRange = optv('GAMobMaxRange', 0)
                local hrp0 = C.root()
                local list = C.liveMobs(any and nil or { pick })
                if maxRange > 0 and hrp0 then
                    local near = {}
                    for _, m in ipairs(list) do
                        if Pure.dist(m.pos, C.toPos(hrp0.Position)) <= maxRange then near[#near + 1] = m end
                    end
                    list = near
                end
                local target = C.nearestOf(list)
                if target then
                    if mobFight(target, alive, 'Mob: ') then C.bump('Mobs') end
                elseif tog('GAMobRoam', true) and hrp0 then
                    -- nothing streamed in near us: walk to the nearest remembered spot and let the engine stream it in
                    local from = C.toPos(hrp0.Position)
                    local spots = C.rememberedSpots(any and nil or { pick }, from, roamSkip, maxRange)
                    local spot = spots[1]
                    if not spot then
                        setStatus('no ' .. (any and 'mob' or pick) .. ' loaded or remembered yet (walk past one first)') task.wait(1.5)
                    else
                        setStatus(string.format('roaming to remembered %s (%d studs)', spot.name, spot.dist))
                        C.streamAround(spot.pos, 3)
                        local arrived = C.glideTo(spot.pos, alive, 90)
                        if alive() then
                            C.streamAround(spot.pos, 3)
                            task.wait(0.8)
                            -- reached it and nothing living there: do not come back for 45 s
                            if #C.liveMobs(any and nil or { pick }) == 0 or not arrived then roamSkip[spot.key] = os.clock() + 45 end
                        end
                    end
                else
                    setStatus('no live ' .. pick .. ' loaded') task.wait(1.5)
                end
            end
        end
    end, true)

    -- ---------- Kill Aura (mobs) ----------
    job('GAKillAuraMob', function(alive)
        local retreat = false
        while alive() do
            local reason = C.pauseReason('mob')
            local hrp = C.root()
            if reason or not hrp then task.wait(0.5)
            else
                local inRange = {}
                for _, m in ipairs(C.liveMobs(nil)) do
                    if Pure.dist(m.pos, C.toPos(hrp.Position)) <= Options.GAAuraRange.Value then inRange[#inRange + 1] = m end
                end
                local target = C.nearestOf(inRange)
                if target and C.equipWeapon() then
                    local tr = C.rootOf(target.model)
                    if tr then
                        if Toggles.GATpBehind.Value then
                            local look = { x = tr.CFrame.LookVector.X, z = tr.CFrame.LookVector.Z }
                            local d = retreat and Options.GARetreatDist.Value or Options.GABehindDist.Value
                            C.placeAt(Pure.attachPoint(C.toPos(tr.Position), look, 'Behind', d, 0), C.toPos(tr.Position))
                            retreat = not retreat
                        end
                        C.aimAt(C.toPos(tr.Position))
                        GPOInput.click()
                        setStatus('aura: ' .. target.name)
                    end
                else
                    setStatus('aura: nothing in range')
                end
                task.wait(0.22 + math.random() * 0.1)
            end
        end
    end, true)

    -- ---------- Factory ----------
    job('GAFactory', function(alive)
        while alive() do
            local reason = C.pauseReason('mob')
            if reason then setStatus('paused: ' .. reason) task.wait(1)
            else
                local target = C.nearestOf(C.bandFilter(C.liveMobs(CFG.FACTORY_PATTERNS)))
                if target then
                    if mobFight(target, alive, 'Factory: ') then C.bump('Factory') end
                else
                    setStatus('no Scientist / Law at your height (enter the Factory when it opens)')
                    task.wait(2)
                end
            end
        end
    end, true)

    -- ---------- Gun Aura ----------
    -- Modules.GunHandle.Fire sends Events.GunManager:FireServer("fire", { Gun, Position, Start, joe = "true" })
    -- and Reload calls Events.GunManager.gunFunctions:InvokeServer("reload", { Gun }). The equipped gun is the
    -- character child "<Name>Gun" that has a Hole part.
    local function equippedGun(char)
        for _, ch in ipairs(char and char:GetChildren() or {}) do
            local n = ch.Name:match('^(.+)Gun$')
            if n and ch:FindFirstChild('Hole') then return n, ch end
        end
        return nil
    end
    job('GPOGunAura', function(alive)
        while alive() do
            local char = C.character()
            local gunName, gunModel = equippedGun(char)
            local hrp = C.root()
            local reason = C.pauseReason('mob')
            if reason then setStatus('paused: ' .. reason) task.wait(1)
            elseif not gunName or not hrp then setStatus('gun aura: equip a gun') task.wait(1)
            else
                local inRange = {}
                for _, m in ipairs(C.liveMobs(nil)) do
                    if Pure.dist(m.pos, C.toPos(hrp.Position)) <= Options.GPOGunRange.Value then inRange[#inRange + 1] = m end
                end
                local target = C.nearestOf(inRange)
                local ev = C.remote('GunManager')
                if target and ev then
                    pcall(function()
                        ev:FireServer('fire', { Gun = gunName, Position = C.toV3(target.pos), Start = gunModel.Hole.CFrame, joe = 'true' })
                    end)
                    setStatus('gun aura: ' .. target.name)
                    task.wait(Options.GPOGunDelay.Value)
                    if Toggles.GPOGunReload.Value and ev:FindFirstChild('gunFunctions') then
                        pcall(function() ev.gunFunctions:InvokeServer('reload', { Gun = gunName }) end)
                        task.wait(0.3)
                    end
                else
                    setStatus('gun aura: nothing in range')
                    task.wait(0.5)
                end
            end
        end
    end, false)

    -- ================================================================
    --  BOSSES tab
    -- ================================================================
    local B = ui.farmBoss
    B:AddDropdown('GABossPick', { Text = 'Boss (Boss Loop)', Values = { '(press Scan)' }, Default = 1, AllowNull = true })
    B:AddButton({ Text = 'Scan live bosses', Func = function()
        local seen, names = {}, {}
        for _, b in ipairs(C.liveBosses()) do
            if not seen[b.name] then seen[b.name] = true names[#names + 1] = b.name end
        end
        table.sort(names)
        if #names == 0 then names = { '(none loaded)' } end
        Options.GABossPick:SetValues(names)
        notify(#names .. ' boss name(s): ' .. table.concat(names, ', '))
    end })
    T(B, 'GABossLoop', 'Boss Loop (picked boss)')
    B:AddInput('GAWaitSpot', { Text = 'Wait spot x,y,z', Default = '', Placeholder = '12,34,56' })
    B:AddButton({ Text = 'Save my position as wait spot', Func = function()
        local hrp = C.root()
        if hrp then Options.GAWaitSpot:SetValue(string.format('%.1f,%.1f,%.1f', hrp.Position.X, hrp.Position.Y, hrp.Position.Z)) end
    end })
    B:AddDivider()
    T(B, 'GAAutoBaal', "Auto Ba'al family")
    B:AddInput('GABaalNames', { Text = "Ba'al name patterns", Default = table.concat(CFG.BAAL_PATTERNS, ', '),
        Placeholder = "Ba'al, Baal", Tooltip = 'Substring match on the boss model name. Unconfirmed names: Scan first.' })
    T(B, 'GAAutoJozu', 'Auto Jozu')
    B:AddInput('GAJozuNames', { Text = 'Jozu name patterns', Default = table.concat(CFG.JOZU_PATTERNS, ', '), Placeholder = 'Jozu, Juzo, Diamondback' })
    T(B, 'GARotation', 'Rotation Boss Farm')
    B:AddInput('GARotationList', { Text = 'Rotation patterns', Default = "Ba'al, Juzo, Ryuma, Ghost Princess",
        Placeholder = 'comma separated', Tooltip = 'Tries each pattern in order; the first live boss that matches is fought.' })
    B:AddDivider()
    T(B, 'GPOEventBoss', 'World boss from the server announcement', false,
        'Reads Events.note ("<boss> has arrived at <island>!"), travels to that island (it must be in CompassGuider) and fights it. Boss model names are unconfirmed.')
    T(B, 'GABounty', 'Auto Bounty')
    B:AddInput('GABountyBosses', { Text = 'Bounty boss names', Default = CFG.BOUNTY_BOSS_DEFAULT, Placeholder = 'comma separated' })

    local function waitSpot()
        local x, y, z = tostring(Options.GAWaitSpot.Value or ''):match('^%s*(-?[%d%.]+)%s*,%s*(-?[%d%.]+)%s*,%s*(-?[%d%.]+)%s*$')
        x, y, z = tonumber(x), tonumber(y), tonumber(z)
        if x and y and z then return { x = x, y = y, z = z } end
        return nil
    end

    local function bossLoop(alive, getPatterns, label, useWaitSpot)
        while alive() do
            local reason = C.pauseReason('boss')
            if reason then setStatus('paused: ' .. reason) task.wait(1)
            else
                local patterns = getPatterns()
                local matches = {}
                for _, b in ipairs(C.liveBosses()) do
                    if Pure.matchesAny(b.name, patterns) then matches[#matches + 1] = b end
                end
                local target = C.nearestOf(matches)
                if target then
                    if bossFight(target, alive, label .. ': ') then C.bump(label) end
                else
                    local spot = waitSpot()
                    if spot and useWaitSpot then
                        setStatus('waiting at spot for ' .. label)
                        C.glideTo(spot, alive, 60)
                    else
                        setStatus('no live ' .. label .. ' (names unconfirmed: Scan live bosses)')
                    end
                    task.wait(1.5)
                end
            end
        end
    end

    job('GAAutoBaal', function(alive)
        bossLoop(alive, function() return Pure.splitList(Options.GABaalNames.Value) end, "Ba'al")
    end, true)
    -- ---------- Auto Jozu: Juzo the Diamondback at Turtleback Cove ----------
    -- Spawn place and the ~15 minute respawn are from the user, not from a dump: the name patterns, the island pattern and the
    -- respawn minutes are inputs. Juzo may not be streamed in while you are away: the farm waits at the island and asks the engine to
    -- stream the area (Player:RequestStreamAroundAsync). A Bounty Poster pickup is not in any dump we have: it looks for a part named
    -- "...Poster..." near the island / the kill, tries its ProximityPrompt, ClickDetector or touch, and logs what it found.
    local juzo = { lastSeen = nil, lastKill = nil, killPos = nil, posterTries = 0 }
    do
        local g = ui.farmJozu
        g:AddLabel('Where and when')
        g:AddInput('GAJozuIsland', { Text = 'Jozu island (name contains)', Default = 'Turtleback', Placeholder = 'Turtleback',
            Tooltip = 'Looked up in CompassGuider first, then in workspace.Islands (islandPosition).' })
        g:AddSlider('GAJozuRespawn', { Text = 'Jozu respawn (minutes, for the timer)', Default = 15, Min = 5, Max = 30, Rounding = 0 })
        g:AddToggle('GAJozuHome', { Text = 'Wait at Impel Down, go when the board shows Juzo', Default = true,
            Tooltip = "Juzo's poster only appears on the Impel Down board while he is alive (BountyCharacters). The farm waits at the board, takes the poster, then flies to him." })
        g:AddToggle('GAJozuSetSpawn', { Text = 'Set my spawn at Impel Down (Robo) when Auto Jozu starts', Default = true,
            Tooltip = 'Walks to the Robo NPC and fires the same SetSpawn call as his dialog, once per start, and again when a drown respawn lands somewhere else. Needed for the drown to bring you back to Impel Down.' })
        g:AddToggle('GAJozuPoster', { Text = "Grab Juzo's bounty poster when it is there", Default = true })
        g:AddDivider()
        g:AddLabel('Fight')
        g:AddSlider('GAJozuHover', { Text = 'Hover height over Juzo (studs)', Default = 16, Min = 10, Max = 60, Rounding = 0,
            Tooltip = 'How far above Juzo the fight holds you. Log 9801ab10: 33 to 34 studs over the floor drew Greater Flight Strike notes, 21 to 26 drew none. The cave ceiling still caps it (4 studs under the roof). Higher = fewer hits, but the skills need a clear line to him.' })
        g:AddSlider('GAJozuResumeHP', { Text = 'Resume the fight at HP %', Default = 75, Min = 50, Max = 100, Rounding = 0,
            Tooltip = 'After a low-HP retreat the farm heals at the cave mouth (Self Repair) and goes back at this HP. Juzo regenerates while you are away, so lower = faster return.' })
        g:AddDivider()
        g:AddLabel('Guard (Laser Pulsar)')
        g:AddDropdown('GAJozuPulsarMode', { Text = 'Laser Pulsar vs his guard', Values = { 'Charge, release on guard', 'Cast when he guards', 'Missile Shower only' }, Default = 3,
            Tooltip = "Charge, release on guard: charge the Pulsar when it is ready (he sees an attack coming and guards), release the moment his guard (the child Blocking) is up, so it should break it. Cast when he guards: wait for the guard first, then cast. Missile Shower only: no guard logic, the old flow. Works whether or not Laser Pulsar is ticked in Combat > Skills. Not yet seen in game: whether the charge makes him guard and whether the release breaks and stuns him; the fight log records both." })
        g:AddSlider('GAJozuPulsarMaxCharge', { Text = 'Pulsar: longest wait for his guard (s)', Default = 4, Min = 1, Max = 8, Rounding = 1,
            Tooltip = 'Charge, release on guard: if he has not guarded after this long, the Pulsar is released anyway (it is a hit, and the hold cannot hang).' })
        g:AddSlider('GAJozuPulsarHold', { Text = 'Guard-break Pulsar charge (s)', Default = 1.0, Min = 0.5, Max = 10, Rounding = 1,
            Tooltip = 'Cast when he guards mode only: how long the Pulsar charges for a guard break (the game allows up to 10 s). Log 052c542f: his guard (Blocking) lasted 4 to 6 s, so the cast has to land within about 2 s of seeing it. Longer charges outlast the guard.' })
        g:AddSlider('GAJozuPulsarHover', { Text = 'Hover during the Pulsar (studs)', Default = 13, Min = 2, Max = 18, Rounding = 0,
            Tooltip = 'Hover height over Juzo only while the Pulsar charges and fires, so the beam (48 studs long, 6 to 9 wide) lines up with him. The normal hover applies the rest of the time.' })
        g:AddDivider()
        g:AddLabel('Low HP retreat')
        g:AddInput('GAJozuSafeSpot', { Text = 'Retreat spot x,y,z (empty: cave mouth)', Default = '', Placeholder = '1700,40,-10700',
            Tooltip = 'A position you recorded where Juzo cannot reach you but stays on you (so he does not regenerate). The low-HP retreat flies here and heals with Self Repair instead of going to the Bomi NPC at the cave mouth. Empty = the cave mouth.' })
        g:AddButton({ Text = 'Save my position as the retreat spot', Func = function()
            local hrp = C.root()
            if hrp then
                local text = string.format('%.1f,%.1f,%.1f', hrp.Position.X, hrp.Position.Y, hrp.Position.Z)
                Options.GAJozuSafeSpot:SetValue(text)
                -- its own file, like the webhook: a config only keeps it when you save the config
                local okW = type(writefile) == 'function' and pcall(writefile, 'GPO_jozu_retreat_spot.txt', text)
                C.notify(okW and 'Retreat spot saved (also to GPO_jozu_retreat_spot.txt).' or 'Retreat spot set for this session (no writefile here).')
            end
        end })
        task.defer(function()
            if type(readfile) == 'function' and type(isfile) == 'function' then
                local okF, exists = pcall(isfile, 'GPO_jozu_retreat_spot.txt')
                if okF and exists then
                    local okR, text = pcall(readfile, 'GPO_jozu_retreat_spot.txt')
                    if okR and type(text) == 'string' and text:match('%d') and tostring(Options.GAJozuSafeSpot.Value or '') == '' then
                        pcall(function() Options.GAJozuSafeSpot:SetValue(text:match('^%s*(.-)%s*$')) end)
                        C.log('jozu: retreat spot loaded from GPO_jozu_retreat_spot.txt: ' .. text)
                    end
                end
            end
        end)
        g:AddToggle('GAJozuSpotClamp', { Text = 'Retreat spot: stay under the flight limit', Default = true,
            Tooltip = 'The server kicks for Greater Flight Strike (more than 15 studs over the floor; log 52bfbc44 ended in a kick). A recorded spot higher than 13 over the floor is held 12 over it instead. Off: held exactly where you recorded it, kick risk.' })
        g:AddToggle('GAJozuSpotLand', { Text = 'Retreat spot: land on the floor before Self Repair', Default = false,
            Tooltip = 'Self Repair is a Grounded skill. Off (default): you are held at the exact x, y, z you recorded, and Self Repair is tried from there (the log says if the game refuses it). On: drops to the floor under the spot first, which changes Y if you recorded it in the air.' })
        g:AddDivider()
        g:AddLabel('After the kill: drown')
        g:AddToggle('GAJozuDrown', { Text = 'After the kill: drown to respawn at Impel Down', Default = true,
            Tooltip = 'Needs your spawn point set at Impel Down (Robo NPC). Flies out to the drown spot and sinks; the shark executes you and the game respawns you at your spawn. If you respawn anywhere else, it flies back and stops using this.' })
        g:AddToggle('GAJozuDrownAuto', { Text = 'Drown in deep water next to Bomi (auto)', Default = true,
            Tooltip = 'After the kill, scans rings around the Bomi NPC at the cave mouth (40 to 320 studs) for open water at least the depth below, flies to the nearest such spot, checks the depth again on arrival, and lets go there. Off, or nothing found: the spot below is used.' })
        g:AddSlider('GAJozuDrownDepth', { Text = 'Drown spot: least water depth (studs)', Default = 40, Min = 15, Max = 120, Rounding = 0,
            Tooltip = 'Depth from the wave surface down to the first seabed part (or none within 440 studs). Shallow water near an island is skipped.' })
        g:AddInput('GAJozuDrownSpot', { Text = 'Drown spot (x, z)', Default = '2362, -10399', Placeholder = 'x, z',
            Tooltip = 'Open deep water near Turtleback Cove (from your recording: the splash at 2362, -5, -10399).' })
    end
    local function posterCount()
        local n, LPx = 0, C.LocalPlayer
        for _, holder in ipairs({ LPx:FindFirstChildOfClass('Backpack'), LPx.Character }) do
            for _, t in ipairs(holder and holder:GetChildren() or {}) do
                if t:IsA('Tool') and t.Name:lower():find('bounty poster', 1, true) then n = n + 1 end
            end
        end
        return n
    end
    local function jozuLocation()
        local pat = tostring(Options.GAJozuIsland.Value or ''):lower()
        if pat == '' then return nil end
        local f = RS:FindFirstChild(CFG.COMPASS)
        for _, v in ipairs(f and f:GetChildren() or {}) do
            if v:IsA('Vector3Value') and v.Name:lower():find(pat, 1, true) then
                return Pure.arrivalPoint(C.toPos(v.Value), 8), v.Name, 'CompassGuider'
            end
        end
        local b = C.findIsland(pat)
        if b then return { x = b.x, y = b.y + 40, z = b.z }, b.name, 'workspace.Islands (centre of the footprint: a guess, set a wait spot to be exact)' end
        return nil
    end
    local function findPosters(center, radius)
        local found, seen = {}, {}
        local ok, parts = pcall(function()
            local op = OverlapParams.new()
            op.FilterType = Enum.RaycastFilterType.Exclude
            op.FilterDescendantsInstances = { C.character() }
            op.MaxParts = 4000
            return workspace:GetPartBoundsInRadius(Vector3.new(center.x, center.y, center.z), radius, op)
        end)
        if not ok or type(parts) ~= 'table' then return found end
        for _, part in ipairs(parts) do
            local root, chain = part, part.Name:lower()
            local par = part.Parent
            if par and par ~= workspace then chain = chain .. ' ' .. par.Name:lower() end
            if chain:find('poster', 1, true) then
                if par and par ~= workspace and (par:IsA('Model') or par:IsA('Tool')) then root = par end
                if not seen[root] then
                    seen[root] = true
                    found[#found + 1] = { root = root, part = part, named = (chain:find('juzo', 1, true) or chain:find('jozu', 1, true) or chain:find('diamondback', 1, true)) ~= nil }
                end
            end
        end
        return found
    end
    local function tryPoster(p, alive)
        local part = p.part
        if not part or not part.Parent then return false end
        local before = posterCount()
        local pos = C.toPos(part.Position)
        C.log(string.format('poster: found "%s" (%s) at (%.0f, %.0f, %.0f), named for Juzo: %s', p.root.Name, part.ClassName, pos.x, pos.y, pos.z, tostring(p.named)))
        C.glideTo({ x = pos.x, y = pos.y + 3, z = pos.z }, alive, 40)
        local prompt = p.root:FindFirstChildWhichIsA('ProximityPrompt', true) or (part.Parent and part.Parent:FindFirstChildWhichIsA('ProximityPrompt', true))
        local click = p.root:FindFirstChildWhichIsA('ClickDetector', true)
        local how
        if prompt and type(fireproximityprompt) == 'function' then
            how = 'ProximityPrompt "' .. tostring(prompt.ActionText) .. '"'
            pcall(fireproximityprompt, prompt)
            task.wait(math.max(0.5, (prompt.HoldDuration or 0) + 0.4))
        elseif click and type(fireclickdetector) == 'function' then
            how = 'ClickDetector'
            pcall(fireclickdetector, click)
        elseif type(firetouchinterest) == 'function' and C.root() then
            how = 'touch'
            pcall(function() firetouchinterest(C.root(), part, 0) task.wait(0.15) firetouchinterest(C.root(), part, 1) end)
        else
            C.log('poster: no way to pick it up here (no ProximityPrompt / ClickDetector found and the executor lacks fireproximityprompt / fireclickdetector / firetouchinterest)')
            return false
        end
        task.wait(1)
        local got = posterCount() > before
        C.log(string.format('poster: tried %s -> %s (posters carried %d -> %d)', how, got and 'GOT IT' or 'nothing new in the backpack', before, posterCount()))
        if got and C.webhook then C.webhook('notes', "Jozu: got Juzo's bounty poster") end
        return got
    end
    local function posterSweep(alive, center, radius, seconds)
        local untilT = os.clock() + seconds
        local tried = {}
        while alive() and os.clock() < untilT do
            for _, p in ipairs(findPosters(center, radius)) do
                if not tried[p.root] and (p.named or Pure.dist(C.toPos(p.part.Position), center) < 80) then
                    tried[p.root] = true
                    if tryPoster(p, alive) then return true end
                end
            end
            task.wait(1.5)
        end
        return false
    end
    -- ---------- Impel Down board (recording gpo_1796332209 + the game's BountyHuntingClient Board/Poster scripts) ----------
    -- Clicking Juzo's poster on the board calls ReplicatedStorage.BountyHunting.Remotes.Interact:FireServer({ ID = board:GetAttribute("ID"),
    -- Board = <the Board part>, Wanted = <the model in workspace.BountyCharacters> }); the client refuses it from 25 studs or more, so the
    -- farm stands next to the board first. The model exists in BountyCharacters only while Juzo is alive.
    local IMPEL_FALLBACK = { x = 5925, y = 6, z = -9485 } -- where the recording fired Interact (player position), used until the board is streamed in
    local function juzoPatterns() return Pure.splitList(Options.GAJozuNames.Value) end
    local function bountyJuzo()
        local bc = workspace:FindFirstChild('BountyCharacters')
        for _, m in ipairs(bc and bc:GetChildren() or {}) do
            if Pure.matchesAny(m.Name, juzoPatterns()) then return m end
        end
        return nil
    end
    local function findBoard()
        local boards = workspace:FindFirstChild('Boards')
        local best
        for _, grp in ipairs(boards and boards:GetChildren() or {}) do
            local part = grp:FindFirstChild('Board') or (grp:IsA('BasePart') and grp) or nil
            if part and part:IsA('BasePart') then
                if grp.Name:lower():find('impel', 1, true) then return part end
                best = best or part
            end
        end
        return nil
    end
    -- nearest board part to `pos` among ALL workspace.Boards groups (Impel Down is not the only one: Thriller Park has another)
    local function boardNear(pos)
        local boards, best, bd = workspace:FindFirstChild('Boards'), nil, math.huge
        for _, grp in ipairs(boards and boards:GetChildren() or {}) do
            local part = grp:FindFirstChild('Board') or (grp:IsA('BasePart') and grp) or nil
            if part and part:IsA('BasePart') then
                local d = (part.Position - Vector3.new(pos.x, pos.y, pos.z)).Magnitude
                if d < bd then best, bd = part, d end
            end
        end
        return best, bd
    end
    local function hasJuzoPoster()
        local LPx = C.LocalPlayer
        for _, holder in ipairs({ LPx:FindFirstChildOfClass('Backpack'), LPx.Character }) do
            for _, t in ipairs(holder and holder:GetChildren() or {}) do
                local n = t.Name:lower()
                if t:IsA('Tool') and n:find('poster', 1, true) and Pure.matchesAny(t.Name, juzoPatterns()) then return true end
            end
        end
        return false
    end
    local function homePoint()
        local board = findBoard()
        if board then
            local bp = C.toPos(board.Position)
            return { x = bp.x, y = IMPEL_FALLBACK.y, z = bp.z }, board
        end
        return IMPEL_FALLBACK, nil
    end
    -- Impel Down spawn point. The Robo NPC's talk (dump, Talks.Misc.Robo) ends in
    -- ReplicatedStorage.Events.SetSpawn:FireServer(nil, <the NPC model that was talked to>), so the farm stands next to Robo and fires the
    -- same call. Whether the server accepts it (marine/pirate refusals exist in that talk) is only visible from where the next respawn
    -- lands. The current spawn cannot be read: "SpawnPoint" is only a key name in the player-data list in the dumps.
    local ROBO_FALLBACK = { x = 5937, y = 6, z = -9471 } -- from log 10fc3d0b (humanoids line), used until Robo is streamed in
    local function findRobo()
        local npcs = workspace:FindFirstChild('NPCs')
        local m = npcs and npcs:FindFirstChild('Robo')
        return (m and m:IsA('Model')) and m or nil
    end
    local function setImpelSpawn(alive)
        local ev = RS:FindFirstChild('Events') and RS.Events:FindFirstChild('SetSpawn')
        if not ev then C.log('jozu: spawn: ReplicatedStorage.Events.SetSpawn not found, cannot set the Impel Down spawn') return false end
        local robo = findRobo()
        local goal = ROBO_FALLBACK
        if robo and C.rootOf(robo) then goal = C.toPos(C.rootOf(robo).Position) end
        setStatus('Jozu: setting the spawn point at Impel Down (Robo)')
        local hrp = C.root()
        if not hrp or Pure.flatDist(C.toPos(hrp.Position), goal) > 12 then
            if not C.travelTo({ x = goal.x + 4, y = goal.y + 3, z = goal.z }, alive, 300, 'Jozu: Robo (spawn)') or not alive() then return false end
        end
        local t0 = os.clock()
        while alive() and not findRobo() and os.clock() - t0 < 8 do task.wait(0.5) end -- StreamingEnabled: Robo appears once you are close
        robo = findRobo()
        if not robo then C.log('jozu: spawn: Robo is not streamed in next to ' .. string.format('(%.0f, %.0f, %.0f)', goal.x, goal.y, goal.z) .. ', not firing') return false end
        local ok, err = pcall(function() ev:FireServer(nil, robo) end)
        C.log(ok and 'jozu: spawn: fired SetSpawn(nil, Robo) at Impel Down; the next respawn shows if the server took it'
            or ('jozu: spawn: SetSpawn failed: ' .. tostring(err)))
        task.wait(1.5)
        return ok
    end
    -- Any board target: the model is in workspace.BountyCharacters while that boss is alive, the poster tool is "<name>'s Bounty Poster".
    local function hasPosterNamed(name)
        local LPx, want = C.LocalPlayer, tostring(name or ''):lower()
        if want == '' then return false end
        for _, holder in ipairs({ LPx:FindFirstChildOfClass('Backpack'), LPx.Character }) do
            for _, t in ipairs(holder and holder:GetChildren() or {}) do
                local n = t.Name:lower()
                if t:IsA('Tool') and n:find('poster', 1, true) and n:find(want, 1, true) then return true end
            end
        end
        return false
    end
    local function takePosterOf(model, alive, boardPart)
        local board = boardPart or findBoard()
        if not model then return false, 'the boss is not on the board (not spawned)' end
        if not board then return false, 'the Impel Down board is not streamed in yet' end
        local id = board:GetAttribute('ID')
        if id == nil then return false, 'the board has no ID attribute' end
        local hrp = C.root()
        if hrp and (hrp.Position - board.Position).Magnitude >= 22 then return false, 'too far from the board (' .. math.floor((hrp.Position - board.Position).Magnitude) .. ' studs, the game wants under 25)' end
        local remotes = RS:FindFirstChild('BountyHunting') and RS.BountyHunting:FindFirstChild('Remotes')
        local interact = remotes and remotes:FindFirstChild('Interact')
        if not interact then return false, 'BountyHunting.Remotes.Interact not found' end
        for try = 1, 3 do
            if not alive() then return false, 'stopped' end
            local ok, err = C.callRemote('fire', interact, { ID = id, Board = board, Wanted = model })
            C.log(string.format('poster: Interact fired for "%s" (try %d, ok=%s, board ID %s)%s', model.Name, try, tostring(ok), tostring(id), ok and '' or (' error ' .. tostring(err))))
            task.wait(1.2)
            if hasPosterNamed(model.Name) then return true, 'poster in the backpack' end
        end
        return false, 'fired Interact 3 times, no "' .. model.Name .. '" poster showed up in the backpack'
    end
    local function takeJuzoPoster(alive) return takePosterOf(bountyJuzo(), alive) end
    -- Auto Bounty: fly to the Impel Down board, take the poster of this boss, come back for the fight
    local function takeAtSpot(model, alive, spot, label)
        setStatus('bounty: going to the ' .. label .. ' board for ' .. model.Name .. "'s poster")
        if not C.travelTo({ x = spot.x, y = spot.y + 3, z = spot.z }, alive, 400, 'Bounty: ' .. label) or not alive() then return false end
        local t0, part = os.clock(), nil
        while alive() and os.clock() - t0 < 8 do
            local hrp = C.root()
            local pb, d = nil, math.huge
            if hrp then pb, d = boardNear(C.toPos(hrp.Position)) end
            if pb and d < 25 then part = pb break end
            task.wait(0.5)
        end
        if not part then C.log('bounty: no board within 25 studs at the ' .. label .. ' spot') return false end
        do -- the game refuses Interact from 25 studs or more and takePosterOf wants under 22: stand right next to the board
            local hrp = C.root()
            if hrp and (hrp.Position - part.Position).Magnitude >= 15 then
                local bp = C.toPos(part.Position)
                C.travelTo({ x = bp.x + 3, y = bp.y + 2, z = bp.z }, alive, 60, 'Bounty: ' .. label .. ' board')
            end
        end
        local ok, why = takePosterOf(model, alive, part)
        C.log('bounty: ' .. label .. ' board, poster for ' .. model.Name .. ': ' .. tostring(why))
        return ok
    end
    -- Every Bounty Boards board shows EVERY model in workspace.BountyCharacters (dump: BountyHuntingServiceClient.AddBoard / Board._main add
    -- each BountyCharacters child as a poster on each board), so any board works for any boss: use the nearest one. Boards in the dump:
    -- Workspace.Boards has Desert Kingdom, Impel Down, Rose Kingdom, Thriller Bark (tag "Bounty Boards", attribute ID). Positions known from
    -- recordings: Impel Down (5925, 6, -9485) and Thriller Bark (9404, 17, -7024), both where the player stood when firing Interact.
    -- Boards that are streamed in are taken from their real part position; Desert Kingdom and Rose Kingdom have no known position yet.
    local KNOWN_BOARDS = {
        { label = 'Thriller Bark', pos = { x = 9404, y = 17, z = -7024 } },
        { label = 'Impel Down', pos = IMPEL_FALLBACK },
    }
    C.takeBoardPoster = function(model, alive)
        if not model or model.Parent == nil or hasPosterNamed(model.Name) then return true end
        local hrp = C.root()
        local here = hrp and C.toPos(hrp.Position)
        local cands = {}
        for _, kb in ipairs(KNOWN_BOARDS) do cands[#cands + 1] = { label = kb.label, pos = kb.pos } end
        local ok0, tagged = pcall(function() return game:GetService('CollectionService'):GetTagged('Bounty Boards') end)
        for _, part in ipairs(ok0 and tagged or {}) do
            if part:IsA('BasePart') then
                local grp = part.Parent and part.Parent.Name or 'board'
                local pp = C.toPos(part.Position)
                for i = #cands, 1, -1 do
                    if cands[i].label == grp then table.remove(cands, i) end
                end
                cands[#cands + 1] = { label = grp, pos = { x = pp.x, y = pp.y, z = pp.z } }
            end
        end
        if here then table.sort(cands, function(a, b) return Pure.flatDist(here, a.pos) < Pure.flatDist(here, b.pos) end) end
        for i = 1, math.min(2, #cands) do
            if not alive() then return false end
            if takeAtSpot(model, alive, cands[i].pos, cands[i].label) then return true end
        end
        return false
    end
    -- sink at sea so the shark executes you and the game respawns you at your spawn point (devil fruit users cannot swim)
    local function drownToSpawn(alive)
        local x, z
        setStatus('Jozu: flying out to deep water to drown and respawn at the spawn point')
        -- auto: deep open water next to Bomi (checked twice: when picked and again on arrival, before letting go)
        if tog('GAJozuDrownAuto', true) then
            local bomi = C.turtlebackEntrance(jozuLocation())
            local minDepth = optv('GAJozuDrownDepth', 40)
            if not bomi then
                C.log('jozu: drown auto: Bomi not found, using the written spot')
            else
                setStatus('Jozu: looking for deep water next to Bomi')
                local cands = C.deepWaterNear(bomi, minDepth, alive)
                C.log(string.format('jozu: drown auto: %d deep spot(s) (>= %d studs) near Bomi%s', #cands, minDepth, #cands > 0 and string.format(', nearest (%.0f, %.0f) %.0f studs out', cands[1].x, cands[1].z, cands[1].r) or ''))
                for i, c in ipairs(cands) do
                    if not alive() then return false end
                    local wyc = GPOSafe.wave({ x = c.x, y = 0, z = c.z }) or 0
                    setStatus('Jozu: flying out to deep water to drown and respawn at the spawn point')
                    if C.travelTo({ x = c.x, y = wyc + 3, z = c.z }, alive, 300, 'Jozu: drown spot ' .. i) and alive() then
                        local h = C.root()
                        local dep = h and C.waterDepth(h.Position.X, h.Position.Z)
                        if dep and dep >= minDepth then
                            x, z = c.x, c.z
                            C.log(string.format('jozu: drown auto: depth under me %s studs, deep enough', dep == math.huge and '440+' or string.format('%.0f', dep)))
                            break
                        end
                        C.log(string.format('jozu: drown auto: spot %d is only %s studs deep on arrival, trying the next', i, dep and string.format('%.0f', dep) or '?'))
                    end
                end
            end
        end
        if not x then
            x, z = tostring(Options.GAJozuDrownSpot.Value or ''):match('^%s*(-?[%d%.]+)%s*,%s*(-?[%d%.]+)%s*$')
            x, z = tonumber(x), tonumber(z)
            if not x then C.log('jozu: the drown spot is not written "x, z"') return false end
            local wy = GPOSafe.wave({ x = x, y = 0, z = z }) or 0
            if not C.travelTo({ x = x, y = wy + 3, z = z }, alive, 300, 'Jozu: drown spot') or not alive() then return false end
        end
        local startChar, t0 = C.character(), os.clock()
        C.drowning = true
        C.log(string.format('jozu: at the drown spot (%.0f, %.0f), letting go', x, z))
        local respawned = false
        while alive() and os.clock() - t0 < 90 do
            task.wait(0.5)
            local ch, hum = C.character(), C.humanoid()
            if ch and ch ~= startChar and C.root() and hum and hum.Health > 0 then respawned = true break end
            setStatus(string.format('Jozu: drowning, waiting for the respawn (%.0f s)', os.clock() - t0))
        end
        C.drowning = false
        if respawned then
            task.wait(2)
            local hp = C.root() and C.toPos(C.root().Position)
            C.log(string.format('jozu: respawned after %.0f s at (%.0f, %.0f, %.0f)', os.clock() - t0, hp and hp.x or 0, hp and hp.y or 0, hp and hp.z or 0))
            if hp and Pure.flatDist(hp, IMPEL_FALLBACK) > 250 then
                C.log('jozu: that is NOT Impel Down: set your spawn there (Robo NPC) or turn the drown off; flying back and not drowning again (unless the spawn setter retries)')
                if tog('GAJozuSetSpawn', true) and (juzo.spawnRetries or 0) < 1 then
                    juzo.spawnRetries, juzo.spawnSet = (juzo.spawnRetries or 0) + 1, false
                    C.log('jozu: that is NOT Impel Down: setting the spawn at Robo and trying the drown once more')
                else
                    juzo.drownOff = true
                end
            end
            return true
        end
        C.log('jozu: no respawn within 90 s, flying back instead')
        return false
    end
    -- cool-down after a failed trip; ends at once when the character was replaced (died and respawned): log 19b9ac85 stood at the respawn for 20 s
    local function failWait(alive, char0, secs)
        local t0 = os.clock()
        while alive() and os.clock() - t0 < secs and C.character() == char0 do task.wait(0.25) end
    end
    -- Log f59aa9f0: HP went 2000 to 80 over 25 s next to Juzo while the fight sat paused ("health below limit"), then a grip killed the character.
    -- Low HP now flies to the cave mouth (the Bomi NPC outside it) and waits there until HP is back to 80%.
    -- the recorded retreat spot (Jozu group), or nil
    local function safeSpot()
        local x, y, z = tostring(Options.GAJozuSafeSpot and Options.GAJozuSafeSpot.Value or ''):match('^%s*(-?[%d%.]+)%s*,%s*(-?[%d%.]+)%s*,%s*(-?[%d%.]+)%s*$')
        x, y, z = tonumber(x), tonumber(y), tonumber(z)
        if x and y and z and Pure.validPos({ x = x, y = y, z = z }) then return { x = x, y = y, z = z } end
        return nil
    end
    local function recoverHpInner(alive, near)
        local spot = safeSpot()
        -- Y of a recorded spot: the old code always dropped to the floor before Self Repair (it is a Grounded skill), which moved you off a spot
        -- recorded in the air. Now a recorded spot is held at its own x, y, z unless "land first" is ticked.
        if spot and tog('GAJozuSpotClamp', true) and GPOMove.mode() ~= 'flight' then
            local fl = GPOSafe.floorY(spot)
            if fl and spot.y - fl > 13 then
                C.log(string.format('jozu: the retreat spot is %.0f studs over the floor (%.0f): over the 15-stud flight limit, holding %.0f studs over it instead', spot.y - fl, fl, 12))
                spot = { x = spot.x, y = fl + 12, z = spot.z }
            end
        end
        local land = (not spot) or tog('GAJozuSpotLand', false)
        C.retreatHold = nil -- set only once I am at the spot (log d04daf07: holding from the start put the character 120 studs away in one frame)
        local ent = spot or (near and C.turtlebackEntrance(near))
        local hrp = C.root()
        local what = spot and 'your recorded retreat spot' or 'the cave mouth'
        local function farFromSpot()
            local h = C.root()
            if not h or not ent then return false end
            if spot then return Pure.dist(C.toPos(h.Position), ent) > 8 end
            return Pure.flatDist(C.toPos(h.Position), ent) > 40
        end
        if ent and hrp and farFromSpot() then
            C.log('jozu: HP low, retreating to ' .. what .. ' to recover')
            setStatus('Jozu: low HP, retreating to ' .. what)
            local okP = C.planTo(ent, alive, 60)
            -- a spot above the cave entrance, with the fight inside the cave: out through the cave mouth (the Bomi NPC), then on to the spot
            if not okP and spot and alive() then
                local mouth = near and C.turtlebackEntrance(near)
                if mouth then
                    C.log(string.format('jozu: no direct way to the spot, going out by the cave mouth at (%.0f, %.0f, %.0f) first', mouth.x, mouth.y, mouth.z))
                    if C.planTo(mouth, alive, 60) and alive() then okP = C.planTo(ent, alive, 60) end
                end
            end
            if not okP then C.log('jozu: the retreat found no way, recovering where I stand') end
        end
        if spot and not land and ent and not farFromSpot() then C.retreatHold = spot end
        -- Self Repair is a Grounded skill (Cyborg.lua): stand on the floor first
        hrp = C.root()
        if hrp and alive() and land then
            local fl = GPOSafe.floorY(C.toPos(hrp.Position))
            if fl and hrp.Position.Y - fl > 3.5 then C.glideRaw({ x = hrp.Position.X, y = fl + 2.5, z = hrp.Position.Z }, alive, 8) end
        end
        -- Heal with Self Repair. Juzo can follow to Bomi and hit during the charge, which ends it (and the skill's 25 s cooldown still runs);
        -- he is pulled back to his spawn afterwards, so the next cast is tried as soon as it is ready and no hit landed in the last 2.5 s.
        local resume = optv('GAJozuResumeHP', 75) / 100
        local t0, lastHp, lastHitAt, lastLog = os.clock(), nil, -1e9, 0
        while alive() and os.clock() - t0 < 150 do
            local h = C.humanoid()
            if not h or h.Health <= 0 then return end
            local f = Pure.healthFraction(h.Health, h.MaxHealth) or 1
            if f >= resume then return end
            if lastHp and h.Health < lastHp - 1 then lastHitAt = os.clock() end
            lastHp = h.Health
            -- a recorded spot: knocked off it (a hit, a grip) and not under attack at the moment: go back
            if spot and os.clock() - lastHitAt > 2 and os.clock() >= (C.safeBackAt or 0) and farFromSpot() then
                C.safeBackAt = os.clock() + 10
                C.log('jozu: knocked off the retreat spot, going back')
                C.planTo(ent, alive, 30)
            end
            if os.clock() - lastHitAt > 2.5 and C.castByName('Self Repair') then
                C.log(string.format('jozu: Self Repair started at %d%% hp', math.floor(f * 100)))
            end
            if os.clock() - lastLog > 10 then
                lastLog = os.clock()
                C.log(string.format('jozu: recovering, hp %d%%, last hit %.0f s ago, Self Repair: %s', math.floor(f * 100), os.clock() - lastHitAt, tostring(C.byNameWhy or 'not tried yet')))
            end
            setStatus(string.format('Jozu: recovering HP (%d%%)', math.floor(f * 100)))
            task.wait(0.5)
        end
    end
    local function recoverHp(alive, near)
        local ok, err = pcall(recoverHpInner, alive, near)
        C.retreatHold = nil
        if not ok then error(err, 0) end
    end
    -- hold the recorded retreat spot's exact position (x, y, z) while recovering there
    C.onHeartbeat(function()
        local sp = C.retreatHold
        local h = sp and C.root()
        if sp and h and os.clock() >= (C.unclipUntil or 0)
            and (h.Position - Vector3.new(sp.x, sp.y, sp.z)).Magnitude <= 10 then -- only trims drift: never a jump across the map
            local lv = h.CFrame.LookVector
            pcall(C.placeAt, { x = sp.x, y = sp.y, z = sp.z }, { x = sp.x + lv.X, y = sp.y, z = sp.z + lv.Z })
        end
    end)
    job('GAAutoJozu', function(alive)
        local nextPosterAt, lastStream, deadSince, failedTrips = 0, 0, nil, 0
        while alive() do
            local charAtStart = C.character()
            local reason = C.pauseReason('boss')
            if not reason and not juzo.spawnSet and tog('GAJozuSetSpawn', true) then
                if setImpelSpawn(alive) then juzo.spawnSet = true else juzo.spawnFails = (juzo.spawnFails or 0) + 1 if juzo.spawnFails >= 3 then juzo.spawnSet = true C.log('jozu: spawn: giving up after 3 tries (Robo not reachable); set it by hand') end end
            end
            if reason == 'health below limit' then
                local goal0 = jozuLocation()
                recoverHp(alive, goal0)
            elseif reason then setStatus('paused: ' .. reason) task.wait(1)
            else
                local patterns = juzoPatterns()
                local matches = {}
                for _, b in ipairs(C.liveBosses()) do
                    if Pure.matchesAny(b.name, patterns) then matches[#matches + 1] = b end
                end
                if #matches == 0 then matches = C.liveMobs(patterns) end -- not listed under Replication.Bosses
                local target = C.nearestOf(matches)
                if target then -- a model that is streamed in but 700+ studs away is not a fight yet: travel first (log f59aa9f0: fight started at 4292 studs)
                    local hrpT = C.root()
                    if hrpT and Pure.flatDist(C.toPos(hrpT.Position), target.pos) > 700 then target = nil end
                end
                if target then
                    deadSince = nil
                    if not juzo.lastSeen or os.clock() - juzo.lastSeen > 60 then C.log(string.format('jozu: "%s" is live at (%.0f, %.0f, %.0f)', target.name, target.pos.x, target.pos.y, target.pos.z)) end
                    juzo.lastSeen = os.clock()
                    if bossFight(target, alive, 'Jozu: ') then
                        C.bump('Jozu')
                        juzo.lastKill, juzo.killPos, juzo.needReturn = os.clock(), target.pos, true
                        C.log('jozu: killed')
                        if C.webhookReward then pcall(C.webhookReward, 'Juzo the Diamondback defeated', nil, C.lastFight) end
                    end
                else
                    local goal, where, src = jozuLocation()
                    local spot = waitSpot()
                    local dest = spot or goal
                    -- Turtleback: arrive at the cave mouth (the Bomi NPC outside it, from the user) instead of on the rock above the cave
                    local tdest = dest
                    if not spot and dest then
                        local ent = C.turtlebackEntrance(dest)
                        if ent then tdest = ent end
                    end
                    local hrp = C.root()
                    local home, board = homePoint()
                    local homeMode = tog('GAJozuHome', true)
                    local here = hrp and C.toPos(hrp.Position)
                    local board_juzo = bountyJuzo()
                    if not dest then
                        setStatus('Jozu: island "' .. tostring(Options.GAJozuIsland.Value) .. '" not found: set a wait spot (Bosses tab)')
                        task.wait(2)
                    elseif not here then
                        task.wait(1)
                    elseif homeMode and juzo.needReturn then
                        -- after a kill: drown to respawn at the spawn point, or fly back to Impel Down
                        local done = false
                        if tog('GAJozuDrown', true) and not juzo.drownOff then done = drownToSpawn(alive) end
                        if not done and alive() and Pure.flatDist(C.toPos((C.root() or hrp).Position), home) > 60 then
                            setStatus('Jozu: flying back to Impel Down')
                            if not C.travelTo(home, alive, 900, 'Jozu: back to Impel Down') and alive() then
                                C.log('jozu: the trip back failed, waiting up to 10 s (not after a respawn)')
                                failWait(alive, charAtStart, 10)
                            end
                        end
                        if alive() then juzo.needReturn = false deadSince = nil juzo.posterAt = nil end
                    elseif homeMode and not board_juzo and Pure.flatDist(here, home) > 60 and Pure.flatDist(here, dest) > 400 then
                        -- not at the board and Juzo is not spawned: go to the board and wait there
                        setStatus('Jozu: going to the Impel Down board to wait for Juzo to spawn')
                        if not C.travelTo(home, alive, 900, 'Jozu: Impel Down') and alive() then
                            failedTrips = failedTrips + 1
                            C.log(string.format('jozu: the trip to Impel Down failed (%d), waiting up to 10 s (not after a respawn)', failedTrips))
                            failWait(alive, charAtStart, 10)
                        else
                            failedTrips = 0
                        end
                    elseif homeMode and not board_juzo and Pure.flatDist(here, dest) > 400 then
                        -- at Impel Down: wait for the board to show him
                        local eta = ''
                        if juzo.lastKill then
                            local left = optv('GAJozuRespawn', 15) * 60 - (os.clock() - juzo.lastKill)
                            eta = left > 0 and ('  (about ' .. Pure.etaText(left) .. ' until the next spawn)') or '  (spawn is due)'
                        end
                        setStatus('Jozu: waiting at the Impel Down board for Juzo to spawn' .. eta)
                        task.wait(1)
                    elseif homeMode and board_juzo and Pure.flatDist(here, dest) > 400 then
                        -- he is alive: poster first (needs the board within 25 studs), then the trip
                        if tog('GAJozuPoster', true) and not hasJuzoPoster() and (juzo.posterAt == nil or os.clock() - juzo.posterAt > 60) then
                            if Pure.flatDist(here, home) > 14 then
                                setStatus('Jozu: Juzo is on the board, going next to it for the poster')
                                C.glideRaw({ x = home.x, y = here.y, z = home.z }, alive, 30)
                            end
                            juzo.posterAt = os.clock()
                            local got, why = takeJuzoPoster(alive)
                            C.log('poster: ' .. (got and 'GOT IT, ' or 'not taken, ') .. tostring(why))
                            if got and C.webhook then C.webhook('notes', "Jozu: took Juzo's bounty poster at Impel Down") end
                        end
                        if alive() then
                            setStatus('Jozu: Juzo is alive, flying to him')
                            if not juzo.locLogged then juzo.locLogged = true C.log(string.format('jozu: waiting place %s from %s', where or 'wait spot', src or 'wait spot')) end
                            if not C.travelTo(tdest, alive, 900, 'Jozu: ' .. (where or 'wait spot')) and alive() then
                                failedTrips = failedTrips + 1
                                C.log(string.format('jozu: the trip failed (%d), waiting up to 10 s (not after a respawn) before trying again from where I stand', failedTrips))
                                failWait(alive, charAtStart, 10)
                            else
                                failedTrips = 0
                            end
                        end
                    elseif Pure.flatDist(here, tdest) > 150 then
                        if not juzo.locLogged then juzo.locLogged = true C.log(string.format('jozu: waiting place %s from %s', where or 'wait spot', src or 'wait spot')) end
                        setStatus('Jozu: travelling to ' .. (where or 'the wait spot'))
                        if not C.travelTo(tdest, alive, 900, 'Jozu: ' .. (where or 'wait spot')) and alive() then
                            C.log('jozu: the trip failed, waiting up to 10 s (not after a respawn) before trying again from where I stand')
                            failWait(alive, charAtStart, 10)
                        end
                    else
                        -- at Turtleback: he is not streamed in yet, or he is dead
                        setStatus('Jozu: at ' .. tostring(where or 'the wait spot') .. ', waiting for Juzo to stream in')
                        if os.clock() - lastStream > 4 then
                            lastStream = os.clock()
                            C.streamAround(dest, 3) -- he is not streamed in while you are far; this asks the engine for the area
                        end
                        if homeMode then
                            if board_juzo then deadSince = nil
                            else
                                deadSince = deadSince or os.clock()
                                if os.clock() - deadSince > 25 then
                                    C.log('jozu: Juzo left the board while I was at Turtleback (someone else killed him?), going back')
                                    juzo.needReturn = true
                                end
                            end
                        elseif tog('GAJozuPoster', true) and os.clock() >= nextPosterAt then
                            nextPosterAt = os.clock() + 12
                            local seen = findPosters(dest, 400)
                            if #seen > 0 then posterSweep(alive, dest, 400, 6) end
                        end
                        task.wait(1)
                    end
                end
            end
        end
    end, true)
    job('GABossLoop', function(alive)
        bossLoop(alive, function()
            local v = Options.GABossPick.Value
            return (v and v:sub(1, 1) ~= '(') and { v } or {}
        end, 'Boss Loop', true)
    end, true)

    job('GARotation', function(alive)
        local idx = 0
        while alive() do
            local list = Pure.splitList(Options.GARotationList.Value)
            if #list == 0 then setStatus('rotation list is empty') task.wait(1)
            else
                idx = Pure.nextIndex(idx, #list)
                local target
                for step = 0, #list - 1 do
                    local pat = list[((idx - 1 + step) % #list) + 1]
                    local matches = {}
                    for _, b in ipairs(C.liveBosses()) do
                        if Pure.matchesAny(b.name, { pat }) then matches[#matches + 1] = b end
                    end
                    target = C.nearestOf(matches)
                    if target then idx = ((idx - 1 + step) % #list) + 1 break end
                end
                if target then
                    if bossFight(target, alive, 'Rotation: ') then C.bump('Rotation') end
                else
                    setStatus('rotation: none of the listed bosses is live')
                    task.wait(2)
                end
            end
        end
    end, true)

    -- World boss: the server announces "<boss> has arrived at <island>!" through Events.note (Record session:
    -- "Hawk Eyes has arrived at Umi Island!"). The tools builder stores it in C.world.boss.
    job('GPOEventBoss', function(alive)
        while alive() do
            local w = C.world.boss
            if w and os.clock() - w.at > 1800 then C.world.boss = nil w = nil end
            local reason = C.pauseReason('boss')
            if reason then setStatus('paused: ' .. reason) task.wait(1)
            elseif not w then setStatus('waiting for a world boss announcement') task.wait(1)
            else
                local pat = { w.name }
                local matches = {}
                for _, b in ipairs(C.liveBosses()) do
                    if Pure.matchesAny(b.name, pat) then matches[#matches + 1] = b end
                end
                if #matches == 0 then matches = C.liveMobs(pat) end -- not listed under Replication.Bosses
                local target = C.nearestOf(matches)
                if target then
                    if bossFight(target, alive, w.name .. ': ') then C.bump(w.name) end
                else
                    local v = compassValue(w.island)
                    if v then
                        setStatus('going to ' .. w.island .. ' for ' .. w.name)
                        C.travelTo(Pure.arrivalPoint(C.toPos(v.Value), 8), alive, 600, w.name)
                        setStatus(w.name .. ' not loaded yet at ' .. w.island)
                        task.wait(2)
                    else
                        setStatus(w.island .. ' is not in CompassGuider: travel there yourself')
                        task.wait(2)
                    end
                end
            end
        end
    end, true)

    -- ---------- bounty ----------
    -- Auto Bounty. Logs fbfef557 and c05ecbe6: the models in workspace.BountyCharacters are parked stubs at (0, 99999, 0) (the recording's
    -- snapshots show the same for Borj, Ryuma and Ghost Princess), so flying to them goes into the void. The real hunted NPC has to be found
    -- another way: a live boss of that name (like Auto Jozu, which waits for Juzo to stream in), or the poster's own Hunting ObjectValue
    -- (the poster script reads Hunting.Value:GetPivot() for its marker), which is empty until the server fills it.
    local bountyProbeAt = {}
    local function realPos(model)
        local r = model and model.Parent and C.rootOf(model)
        if not r then return nil end
        local p = C.toPos(r.Position)
        if p.y > 5000 or p.y < -2000 or (p.x == 0 and p.z == 0) then return nil end
        return p
    end
    local function posterTool(name)
        local LPx, want = C.LocalPlayer, tostring(name):lower()
        for _, holder in ipairs({ LPx:FindFirstChildOfClass('Backpack'), LPx.Character }) do
            for _, t in ipairs(holder and holder:GetChildren() or {}) do
                if t:IsA('Tool') and t.Name:lower():find('poster', 1, true) and t.Name:lower():find(want, 1, true) then return t end
            end
        end
        return nil
    end
    -- Where the user met them by hand (log c25e204e, humanoids lines 18:58 to 19:10): Ryuma (10900, 58, -7797) hp 8400, Ghost Princess
    -- (10574, 73, -6429) hp 4800 and she roams about 100 studs (x 10554 to 10611, z -6433 to -6309), Borj (10858, 232, -6721) hp 8400 on a high
    -- platform (the player stood at y 226.8, 3.1 over the floor). These are where they were seen, not spawn points taken from the game.
    local BOUNTY_SPOTS = {
        ['ryuma'] = { x = 10900, y = 58, z = -7797 },
        ['ghost princess'] = { x = 10574, y = 73, z = -6429 },
        ['borj'] = { x = 10858, y = 232, z = -6721 },
    }
    -- where the real boss is: { model, hum, name, pos } or nil (with the reason logged at most every 30 s)
    local function resolveBounty(name, alive)
        for _, b in ipairs(C.liveBosses()) do -- a live boss of that name that is not the stub
            if b.name:lower() == name:lower() and b.model.Parent ~= workspace:FindFirstChild('BountyCharacters') and realPos(b.model) then return b end
        end
        local mobs = C.liveMobs and C.liveMobs({ name }) or {}
        for _, b in ipairs(mobs) do
            if b.model.Parent ~= workspace:FindFirstChild('BountyCharacters') and realPos(b.model) then return b end
        end
        local tool = posterTool(name)
        local function fromPoster()
            local hv = tool and tool:FindFirstChild('Hunting')
            local m = hv and hv.Value
            local p = m and realPos(m)
            if p then return { model = m, hum = m:FindFirstChildOfClass('Humanoid'), name = name, pos = p } end
            return nil, hv and hv.Value
        end
        local hit, hval = fromPoster()
        if hit then return hit end
        if tool and tool.Parent ~= C.character() then -- the poster's own script only shows its marker while it is equipped
            local hum = C.humanoid()
            if hum then pcall(function() hum:EquipTool(tool) end) task.wait(1.2) end
            hit, hval = fromPoster()
            if hit then return hit end
        end
        if os.clock() - (bountyProbeAt[name] or -99) > 30 then
            bountyProbeAt[name] = os.clock()
            local render = tool and tool:FindFirstChild('Render')
            local rm = render and render.Value
            C.log(string.format('bounty: where is %s? poster=%s, Hunting.Value=%s, Render.Value=%s at %s, no live boss of that name outside BountyCharacters',
                name, tool and tool.Name or 'none', hval and hval:GetFullName() or 'empty', rm and rm:GetFullName() or 'none',
                (rm and C.rootOf(rm)) and string.format('(%.0f, %.0f, %.0f)', rm.PrimaryPart and rm.PrimaryPart.Position.X or 0, rm.PrimaryPart and rm.PrimaryPart.Position.Y or 0, rm.PrimaryPart and rm.PrimaryPart.Position.Z or 0) or '?'))
        end
        return nil
    end
    job('GABounty', function(alive)
        while alive() do
            local reason = C.pauseReason('boss')
            if reason then setStatus('paused: ' .. reason) task.wait(1)
            else
                local bc = workspace:FindFirstChild('BountyCharacters')
                local named = Pure.splitList(Options.GABountyBosses.Value)
                local names, seen = {}, {}
                for _, m in ipairs(bc and bc:GetChildren() or {}) do
                    -- BountyCharacters also holds a copy of every PLAYER with a bounty (attribute NPC = false, your own name included)
                    local isNpc = m:GetAttribute('NPC') ~= false and m.Name ~= C.LocalPlayer.Name and not game:GetService('Players'):FindFirstChild(m.Name)
                    local h = m:FindFirstChildOfClass('Humanoid')
                    if isNpc and h and h.Health > 0 and not seen[m.Name] then
                        seen[m.Name] = true
                        names[#names + 1] = { name = m.Name, stub = m, named = Pure.matchesAny(m.Name, named) }
                    end
                end
                for _, nm in ipairs(named) do -- the stubs leave BountyCharacters while you hunt (log c25e204e), the poster in the backpack is what is left
                    if not seen[nm] and posterTool(nm) then
                        seen[nm] = true
                        names[#names + 1] = { name = nm, stub = nil, named = true }
                    end
                end
                table.sort(names, function(a, b) if a.named ~= b.named then return a.named end return a.name < b.name end)
                local fought, unresolved = false, {}
                for _, n in ipairs(names) do
                    if not alive() then break end
                    if tog('GABountyBoard', true) and C.takeBoardPoster and n.stub then
                        if not C.takeBoardPoster(n.stub, alive) then C.log('bounty: no poster for ' .. n.name) end
                        if not alive() then break end
                    end
                    local tgt = resolveBounty(n.name, alive)
                    local spot = BOUNTY_SPOTS[n.name:lower()]
                    if not tgt and spot and posterTool(n.name) then
                        tgt = { model = nil, name = n.name, pos = spot, spotOnly = true }
                        C.log(string.format('bounty: %s not streamed in, going to where you met it (%.0f, %.0f, %.0f)', n.name, spot.x, spot.y, spot.z))
                    end
                    if tgt then
                        local here = C.root() and C.toPos(C.root().Position)
                        if tgt.spotOnly or (here and Pure.flatDist(here, tgt.pos) > 250) then
                            setStatus('bounty: flying to ' .. n.name)
                            C.log(string.format('bounty: %s at (%.0f, %.0f, %.0f), %.0f studs away, travelling', n.name, tgt.pos.x, tgt.pos.y, tgt.pos.z, here and Pure.flatDist(here, tgt.pos) or -1))
                            C.travelTo({ x = tgt.pos.x, y = tgt.pos.y + 6, z = tgt.pos.z }, alive, 400, 'Bounty: ' .. n.name)
                            local t0 = os.clock()
                            tgt = nil
                            while alive() and os.clock() - t0 < 12 and not tgt do -- it streams in once you are close
                                tgt = resolveBounty(n.name, alive)
                                if not tgt then task.wait(1) end
                            end
                        end
                        if tgt and alive() then
                            if bossFight(tgt, alive, 'Bounty: ') then C.bump('Bounty') end
                            fought = true
                            break
                        end
                    else
                        unresolved[#unresolved + 1] = n.name
                    end
                end
                if not fought and alive() then
                    if #names == 0 then setStatus('bounty: no NPC bounty loaded (BountyCharacters has none)')
                    elseif #unresolved > 0 then setStatus('bounty: location of ' .. table.concat(unresolved, ', ') .. ' not revealed yet (see the log)')
                    else setStatus('bounty: waiting') end
                    task.wait(5)
                end
            end
        end
    end, true)

    -- ================================================================
    --  WORLD tab
    -- ================================================================
    local W = ui.farmWorld
    T(W, 'GAMerchant', 'Hunt the Traveling Merchant', false, 'Follows its CompassGuider point.')
    W:AddToggle('GAMerchantShop', { Text = 'Open shop on arrival', Default = false })
    T(W, 'GAStoreFruit', 'Auto Store Fruits', false, 'On from the start. Stores any fruit in your backpack (the Law raid reward) through Events.FruitStorage, only while no fight is running.')
    T(W, 'GARejoin', 'Rejoin after timer')
    W:AddSlider('GARejoinHours', { Text = 'Hours', Default = 1, Min = 1, Max = 12, Rounding = 0 })
    W:AddToggle('GARejoinReload', { Text = 'Reload hub after rejoin', Default = true })

    job('GAMerchant', function(alive)
        local opened = false
        while alive() do
            local v = compassValue(CFG.MERCHANT_COMPASS)
            if not v then
                setStatus('merchant: CompassGuider entry missing') task.wait(2)
            else
                local hrp = C.root()
                local mp = C.toPos(v.Value)
                if hrp and Pure.dist(C.toPos(hrp.Position), mp) > 18 then
                    opened = false
                    setStatus('chasing Traveling Merchant')
                    C.glideTo(Pure.arrivalPoint(mp, 4), alive, 12)
                else
                    setStatus('at the merchant')
                    if Toggles.GAMerchantShop.Value and not opened then
                        local r = C.remote(CFG.MERCHANT_REMOTE)
                        if r then pcall(function() r:InvokeServer('OpenShop') end) opened = true end
                    end
                    task.wait(1)
                end
            end
        end
    end, true)

    -- Events.FruitStorage:InvokeServer(true) with a Tool that has a "FruitEater" child (Guis.Core.StoreFruit L51-L90)
    job('GAStoreFruit', function(alive)
        while alive() do
            task.wait(1.5)
            local char, hum = C.character(), C.humanoid()
            local remote = C.remote(CFG.FRUIT_REMOTE)
            if char and hum and hum.Health > 0 and remote and os.clock() - C.inFight > 2.5 then
                local fruit
                local bp = LP:FindFirstChildOfClass('Backpack')
                for _, c in ipairs({ char, bp }) do
                    for _, t in ipairs(c and c:GetChildren() or {}) do
                        if t:IsA('Tool') and t:FindFirstChild(CFG.FRUIT_MARKER) then fruit = t break end
                    end
                    if fruit then break end
                end
                if fruit then
                    if fruit.Parent ~= char then pcall(function() hum:EquipTool(fruit) end) task.wait(0.4) end
                    local marker = fruit:FindFirstChild(CFG.FRUIT_MARKER)
                    local busy = marker and marker:FindFirstChild('Busy')
                    if fruit.Parent == char and not (busy and busy.Value == true) then
                        C.log('auto store: storing ' .. fruit.Name)
                        local okS, res = pcall(function() return remote:InvokeServer(true) end)
                        C.log('auto store: ' .. fruit.Name .. ' -> ' .. (okS and tostring(res) or ('error ' .. tostring(res))))
                        if C.webhook then C.webhook('notes', 'Stored fruit: ' .. fruit.Name) end
                        task.wait(1)
                    elseif fruit.Parent ~= char then
                        C.log('auto store: could not equip ' .. fruit.Name)
                    end
                end
            end
        end
    end, false)

    Toggles.GAStoreFruit:SetValue(true) -- the job starts from the toggle change
    job('GARejoin', function(alive)
        local started = os.clock()
        while alive() do
            task.wait(5)
            if Pure.rejoinDue(started, os.clock(), Options.GARejoinHours.Value) then
                if Toggles.GARejoinReload.Value and type(queue_on_teleport) == 'function' then
                    pcall(queue_on_teleport, "loadstring(game:HttpGet('" .. CFG.HUB_URL .. "'))()")
                end
                setStatus('rejoining')
                pcall(function() game:GetService('TeleportService'):Teleport(game.PlaceId, LP) end)
                return
            end
        end
    end, false)
end

-- ================================================================
--  BUILDER tools: stats, hitbox, mob ESP, auto skills, travel, ship, server notes
-- ================================================================
local function buildTools(C)
    local RS, LP, Options, Toggles, ui = C.RS, C.LocalPlayer, C.Options, C.Toggles, C.ui
    local CFG = C.CFG
    local T, job, notify, setStatus = C.T, C.job, C.notify, C.setStatus

    -- ---------- Combat > Attack: hitbox extender ----------
    -- The game's hit test runs on the client (Modules.Hitbox over _G.getTargets) and then calls
    -- Events.CombatRegister:InvokeServer({'damage', ...}). This grows each mob's HumanoidRootPart on YOUR client only.
    -- Unknown: whether the server re-checks distance. Server scripts are not in the dump: test with a small size.
    local extended = {}
    local function restoreHitboxes()
        for part, o in pairs(extended) do
            if part.Parent then
                pcall(function()
                    part.Size, part.CanCollide, part.Transparency, part.Massless = o.size, o.canCollide, o.transparency, o.massless
                end)
            end
            extended[part] = nil
        end
    end
    local function applyHitboxes(size)
        for _, t in ipairs(C.liveMobs(nil)) do
            local part = t.model:FindFirstChild('HumanoidRootPart')
            if part and not extended[part] then
                extended[part] = { size = part.Size, canCollide = part.CanCollide,
                    transparency = part.Transparency, massless = part.Massless }
            end
            if part and extended[part] then
                part.Size = Vector3.new(size, size, size)
                part.CanCollide = false
                part.Massless = true
                part.Transparency = 0.9
            end
        end
        for part in pairs(extended) do
            if not part.Parent then extended[part] = nil end
        end
    end
    T(ui.attack, 'GPOHitbox', 'Hitbox extender', false, 'Riskiest feature: test with a small size first.')
    ui.attack:AddSlider('GPOHitboxSize', { Text = 'Hitbox size', Default = 8, Min = 3, Max = 20, Rounding = 0 })
    job('GPOHitbox', function(alive)
        while alive() do
            applyHitboxes(optv('GPOHitboxSize', 8))
            task.wait(0.5)
        end
        restoreHitboxes()
    end, false)
    C.onCleanup(restoreHitboxes)

    -- ---------- Combat > Skills: standalone auto skills ----------
    ui.skills:AddDivider()
    T(ui.skills, 'GAAutoSkills', 'Auto Skills (loop, no farm)')
    ui.skills:AddSlider('GASkillRange', { Text = 'Cast range (fights and auto skills)', Default = 120, Min = 20, Max = 400, Rounding = 0,
        Tooltip = 'Skills are cast only when the target is within this many studs. The real range of each skill is not in the data I have: in your logs Missile Shower first did damage at about 105 studs and none at 141.' })
    job('GAAutoSkills', function(alive)
        while alive() do
            local hrp = C.root()
            if hrp and not C.pauseReason('boss') and C.equipWeapon() then
                local near = {}
                for _, m in ipairs(C.liveMobs(nil)) do
                    if Pure.dist(m.pos, C.toPos(hrp.Position)) <= Options.GASkillRange.Value then near[#near + 1] = m end
                end
                local t = C.nearestOf(near)
                local tm = t and t.model
                C.castNextSkill(t and t.pos or nil, tm and function()
                    local r = tm.Parent and C.rootOf(tm)
                    return r and C.toPos(r.Position) or nil
                end or nil)
            end
            task.wait(0.3)
        end
    end, false)

    -- ---------- Combat > Misc: auto stats ----------
    -- Events.stats:FireServer(statName, nil, amount) while Stats.SkillPoints > 0
    local function statNamesFromUi()
        local out = {}
        pcall(function()
            local main = LP.PlayerGui:FindFirstChild('Statistics')
            main = main and main:FindFirstChild('Main')
            local list = main and main:FindFirstChild('Stats')
            if list then
                for _, c in ipairs(list:GetChildren()) do
                    if c:IsA('ImageLabel') then out[#out + 1] = c.Name end
                end
            end
        end)
        table.sort(out)
        return out
    end
    T(ui.misc, 'GPOAutoStats', 'Auto stats')
    ui.misc:AddDropdown('GPOStatPick', { Text = 'Stats to raise', Values = statNamesFromUi(), Multi = true, Default = {} })
    ui.misc:AddButton({ Text = 'Refresh stats', Func = function() Options.GPOStatPick:SetValues(statNamesFromUi()) end })
    job('GPOAutoStats', function(alive)
        while alive() do
            task.wait(1.5)
            local points, statsRemote = C.stat('SkillPoints'), C.remote('stats')
            local chosen, weights = {}, {}
            -- Over an array, pairs yields n = 1, 2, 3 and on = 'Strength', and
            -- every truthy string passed the test, so this filled `chosen`
            -- with integers and then fired the stats remote with a number
            -- where the stat name belongs. Worse than inert: it sent junk.
            for key, value in pairs(Options.GPOStatPick.Value or {}) do
                local name = nil
                if type(key) == 'number' and type(value) == 'string' then
                    name = value
                elseif type(key) == 'string' and value == true then
                    name = key
                end
                if name then chosen[#chosen + 1] = name weights[name] = 1 end
            end
            table.sort(chosen)
            if points and statsRemote and points.Value > 0 and #chosen > 0 then
                for n, amt in pairs(Pure.splitPoints(points.Value, chosen, weights)) do
                    if not alive() then break end
                    C.callRemote('fire', statsRemote, n, nil, amt)
                    task.wait(0.6)
                end
            end
        end
    end, false)

    -- ---------- Visuals > ESP: highlight every mob ----------
    local espObjects = {}
    local function clearEsp()
        for m, o in pairs(espObjects) do
            for _, i in ipairs(o) do pcall(function() i:Destroy() end) end
            espObjects[m] = nil
        end
    end
    T(ui.esp, 'GPOMobEsp', 'Mob ESP (every mob)')
    job('GPOMobEsp', function(alive)
        while alive() do
            local seen, count = {}, 0
            for _, t in ipairs(C.liveMobs(nil)) do
                if count >= 60 then break end
                count = count + 1
                seen[t.model] = true
                if not espObjects[t.model] then
                    local hl = Instance.new('Highlight')
                    hl.FillTransparency = 0.7
                    hl.OutlineColor = Color3.fromRGB(255, 120, 200)
                    hl.Adornee = t.model
                    hl.Parent = t.model
                    espObjects[t.model] = { hl }
                end
            end
            for m, o in pairs(espObjects) do
                if not seen[m] or not m.Parent then
                    for _, i in ipairs(o) do pcall(function() i:Destroy() end) end
                    espObjects[m] = nil
                end
            end
            task.wait(1)
        end
        clearEsp()
    end, false)
    C.onCleanup(clearEsp)

    -- ---------- Go > Travel ----------
    local compassNames = {}
    do
        local f = RS:FindFirstChild(CFG.COMPASS)
        for _, v in ipairs(f and f:GetChildren() or {}) do
            if v:IsA('Vector3Value') then compassNames[#compassNames + 1] = v.Name end
        end
        table.sort(compassNames)
    end
    ui.travel:AddDropdown('GAIsland', { Text = 'Location', Values = compassNames, Default = nil, AllowNull = true,
        Tooltip = 'ReplicatedStorage.CompassGuider (20 Vector3Values: islands, Traveling Merchant, Impel Base ...).' })
    ui.travel:AddSlider('GAIslandLift', { Text = 'Arrive height above point', Default = 8, Min = 2, Max = 16, Rounding = 0 })
    ui.travel:AddToggle('GAIslandSea', { Text = 'Cross open water low (island to island)', Default = true,
        Tooltip = 'Between islands: to the shore, over the sea hugging the wave surface and round other islands, then to the point. Off = the old straight glide.' })
    ui.travel:AddSlider('GAIslandSeaLift', { Text = 'Height over the water (studs)', Default = 11, Min = 2, Max = 12, Rounding = 0,
        Tooltip = 'The server flags "Greater Flight Strike ... Distance from Floor: >15". Over water the floor is the wave surface.' })
    ui.travel:AddSlider('GAIslandSeaSpeed', { Text = 'Speed over the water (studs/s)', Default = 46, Min = 20, Max = 120, Rounding = 0 })
    ui.travel:AddButton({ Text = 'Travel', Func = function()
        local f = RS:FindFirstChild(CFG.COMPASS)
        local v = f and Options.GAIsland.Value and f:FindFirstChild(Options.GAIsland.Value)
        if not v then return notify('Pick a location first.') end
        C.travelGen = C.travelGen + 1
        local mine = C.travelGen
        task.spawn(function()
            setStatus('travelling to ' .. v.Name)
            local ok = C.travelTo(Pure.arrivalPoint(C.toPos(v.Value), Options.GAIslandLift.Value),
                function() return C.travelGen == mine end, 600, v.Name)
            setStatus(ok and ('arrived at ' .. v.Name) or 'travel stopped')
        end)
    end })
    ui.travel:AddButton({ Text = 'Cancel travel', Func = function() C.travelGen = C.travelGen + 1 setStatus('travel cancelled') end })
    -- Kraken stack spots, marked by hand (no coordinates exist in any dump): where Rough Waters starts, and the top of the cake tower.
    -- Saved to GPO_kraken_spots.json in the executor workspace (shared by every instance on this PC) and written to the log.
    do
        local KFILE = 'GPO_kraken_spots.json'
        local HS = game:GetService('HttpService')
        local function parse(text)
            local x, y, z = tostring(text or ''):match('^%s*(-?[%d%.]+)%s*,%s*(-?[%d%.]+)%s*,%s*(-?[%d%.]+)%s*$')
            x, y, z = tonumber(x), tonumber(y), tonumber(z)
            if x and y and z then return { x = x, y = y, z = z } end
            return nil
        end
        function C.krakenSpots() -- { rough = boundary, tower = cake tower top, sitter = sitter spot well inside Rough Waters, held high }; each {x,y,z} or nil
            return { rough = parse(Options.GAKrakenRough and Options.GAKrakenRough.Value), tower = parse(Options.GAKrakenTower and Options.GAKrakenTower.Value),
                sitter = parse(Options.GAKrakenSitter and Options.GAKrakenSitter.Value) }
        end
        local function save()
            if type(writefile) ~= 'function' then return false end
            local sp = C.krakenSpots()
            return pcall(writefile, KFILE, HS:JSONEncode({ rough = sp.rough, tower = sp.tower, sitter = sp.sitter }))
        end
        local function mark(optId, label)
            local hrp = C.root()
            if not hrp then return C.notify('No character.') end
            local text = string.format('%.1f,%.1f,%.1f', hrp.Position.X, hrp.Position.Y, hrp.Position.Z)
            Options[optId]:SetValue(text)
            local ok = save()
            local hum = C.humanoid()
            C.log(string.format('kraken spot: %s = %s | place %s | state %s | aboveFloor %s | saved=%s', label, text, tostring(game.PlaceId), hum and tostring(hum:GetState()) or '?',
                tostring((GPOSafe.floorY(C.toPos(hrp.Position)) and string.format('%.1f', hrp.Position.Y - GPOSafe.floorY(C.toPos(hrp.Position)))) or '?'), tostring(ok)))
            C.notify(label .. ' marked: ' .. text .. (ok and ' (saved to ' .. KFILE .. ')' or ''))
        end
        ui.travel:AddInput('GAKrakenRough', { Text = 'Rough Waters starts at (x,y,z)', Default = '', Placeholder = 'x,y,z' })
        ui.travel:AddButton({ Text = 'Mark: Rough Waters starts HERE', Func = function() mark('GAKrakenRough', 'Rough Waters start') end })
        ui.travel:AddInput('GAKrakenSitter', { Text = 'Sitter spot, inside Rough Waters (x,y,z)', Default = '', Placeholder = 'x,y,z',
            Tooltip = 'Mark it well inside the zone and HIGH, out of the Krakens and Megalodons reach. The height is saved too. Over water the server flags more than 15 studs over the surface (Greater Flight Strike): see the log after marking.' })
        ui.travel:AddButton({ Text = 'Mark: sitter spot HERE (inside, high)', Func = function() mark('GAKrakenSitter', 'Sitter spot') end })
        ui.travel:AddInput('GAKrakenTower', { Text = 'Cake tower top (x,y,z)', Default = '', Placeholder = 'x,y,z' })
        ui.travel:AddButton({ Text = 'Mark: cake tower top HERE', Func = function() mark('GAKrakenTower', 'Cake tower top') end })
        task.defer(function()
            if type(readfile) == 'function' and type(isfile) == 'function' then
                local okF, exists = pcall(isfile, KFILE)
                if okF and exists then
                    local okR, text = pcall(readfile, KFILE)
                    local okJ, t = pcall(function() return HS:JSONDecode(text) end)
                    if okR and okJ and type(t) == 'table' then
                        for key, opt in pairs({ rough = 'GAKrakenRough', tower = 'GAKrakenTower', sitter = 'GAKrakenSitter' }) do
                            local v = t[key]
                            if type(v) == 'table' and tonumber(v.x) and tonumber(v.y) and tonumber(v.z) and tostring(Options[opt].Value or '') == '' then
                                pcall(function() Options[opt]:SetValue(string.format('%.1f,%.1f,%.1f', v.x, v.y, v.z)) end)
                            end
                        end
                        C.log('kraken spots loaded from ' .. KFILE)
                    end
                end
            end
        end)
    end

    -- ---------- World > Events: ship and announcements ----------
    -- Record session: Events.ShipEvents.Spawn:InvokeServer("true") spawns the ship ("Caravel successfully spawned!"),
    -- or despawns it when it is out ("Despawned Caravel!"). Events.Tools:InvokeServer("equip" | "unequip", "Caravel").
    ui.ship:AddInput('GPOShipName', { Text = 'Ship name', Default = 'Caravel', Placeholder = 'Caravel' })
    ui.ship:AddButton({ Text = 'Spawn / despawn ship', Func = function()
        local r = C.events() and C.events():FindFirstChild('ShipEvents')
        r = r and r:FindFirstChild('Spawn')
        if not r then return notify('Events.ShipEvents.Spawn not found.') end
        task.spawn(function() C.callRemote('invoke', r, 'true') end)
    end })
    ui.ship:AddButton({ Text = 'Equip ship tool', Func = function()
        local r = C.remote('Tools')
        if r then task.spawn(function() C.callRemote('invoke', r, 'equip', Options.GPOShipName.Value) end) end
    end })
    ui.ship:AddButton({ Text = 'Unequip ship tool', Func = function()
        local r = C.remote('Tools')
        if r then task.spawn(function() C.callRemote('invoke', r, 'unequip', Options.GPOShipName.Value) end) end
    end })
    ui.ship:AddDivider()
    ui.ship:AddToggle('BG_WorldAlert', { Text = 'Announce world events', Default = true,
        Tooltip = 'Boss arrivals and defeats, fruit drops, lava, Soul King (texts from Events.note).' })

    -- ---------- Events.note watcher ----------
    -- Server texts seen in the Record sessions:
    --   "TP Check: 126 your Threshold: 97"  (88 / 85 a few seconds later)
    --   "Hawk Eyes has arrived at Umi Island!" / "... has been defeated!"
    --   "YOU GOT A DEVIL FRUIT DROP, CHECK YOUR BACKPACK!", "!!! LAVA HAS STARTED RISING !!!", "THE SOUL KING PERFORMS ..."
    local noteRemote = C.remote('note')
    if noteRemote then
        C.conns[#C.conns + 1] = noteRemote.OnClientEvent:Connect(function(text)
            C.log('server note: ' .. Pure.stripTags(tostring(text)))
            if C.raid and C.raid.onNote then C.raid.onNote(Pure.stripTags(tostring(text))) end
            local kind, a, b = Pure.parseNote(text)
            if not kind then return end
            C.log('note: ' .. kind .. ' | ' .. Pure.stripTags(text) .. ' | mover=' .. GPOMove.mode() .. ' fire=' .. tostring(tog('GPOFireSkill', true)))
            local alertOn = tog('BG_WorldAlert', true)
            if kind == 'fruitdrop' then
                if C.webhookReward then C.webhookReward('Devil Fruit drop') end
            elseif C.webhook and (kind == 'arrived' or kind == 'defeated' or kind == 'lava' or kind == 'soulking') then
                C.webhook('world', Pure.stripTags(text)) -- off by default (spawns like Brook)
            end
            if kind == 'noclip' then
                -- a wall is 2-3 notes thick; stopping at the very first one would leave you inside it
                local now = os.clock()
                C.noclipNotes = C.noclipNotes or {}
                C.noclipNotes[#C.noclipNotes + 1] = now
                while #C.noclipNotes > 0 and now - C.noclipNotes[1] > 10 do table.remove(C.noclipNotes, 1) end
                -- a note while NOT in noclip means our own movement clipped geometry: stand still for 2.5 s, and past the
                -- AntiCheatTriggers limit stop every farm (kicks came after 17 and after 12 triggers)
                if not C.noclipOn then C.acHoldUntil = now + 2.5 end
                task.delay(0.4, function()
                    local ch = C.character()
                    local ac = ch and tonumber(ch:GetAttribute('AntiCheatTriggers')) or 0
                    if ac >= optv('GPOACStop', 6) and not C.acStopped then
                        C.acStopped = true
                        -- Log a492d39b: the stop switched the Juzo farm off and left you to re-toggle it. The AC counter resets on respawn, so the Juzo
                        -- farm resets the character instead and carries on from Impel Down (the flow already handles a respawn).
                        if Toggles.GAAutoJozu and Toggles.GAAutoJozu.Value and tog('GPOACReset', true) then
                            C.log(string.format('AntiCheatTriggers is %d (limit %d): resetting the character instead of stopping the Juzo farm', ac, optv('GPOACStop', 6)))
                            C.notify('AntiCheatTriggers reached ' .. ac .. ': resetting the character, the Juzo farm continues.')
                            if C.webhook then C.webhook('raid', 'AntiCheatTriggers ' .. ac .. ': reset the character, Juzo farm continues.') end
                            local hum0 = C.humanoid()
                            if hum0 then hum0.Health = 0 end
                            task.delay(8, function() C.acStopped = false end)
                            return
                        end
                        C.log(string.format('AntiCheatTriggers is %d (stop limit %d): stopping every farm to avoid a kick', ac, optv('GPOACStop', 6)))
                        C.notify('AntiCheatTriggers reached ' .. ac .. ': farms stopped to avoid a kick.')
                        if C.webhook then C.webhook('raid', 'Stopped every farm at AntiCheatTriggers ' .. ac .. ' to avoid a kick.') end
                        C.stopAll()
                        -- Log b2991b20: stopping left the character hovering 60 studs up, standing still: two more strikes, kick. Land at once.
                        task.spawn(function()
                            local t0 = os.clock()
                            while os.clock() - t0 < 8 do
                                local hrp = C.root()
                                if not hrp then break end
                                local fl = GPOSafe.floorY(C.toPos(hrp.Position))
                                local h = fl and hrp.Position.Y - fl
                                if not h or h <= 5 then break end
                                hrp.AssemblyLinearVelocity = Vector3.new(0, -math.clamp(h * 0.9, 6, 40), 0)
                                C.RunService.Heartbeat:Wait()
                            end
                        end)
                        task.delay(5, function() C.acStopped = false end)
                    end
                end)
                if #C.noclipNotes >= 3 then
                    C.noclipBanUntil = now + 180
                    if C.noclipOn then
                        C.setNoclip(false)
                        C.log('noclip switched OFF after 3 Noclip Detection notes in 10 s; automatic noclip banned for 180 s')
                    end
                end
            end
            if kind == 'flight' then C.flightNoteAt = os.clock() end
            if kind == 'tpcheck' or kind == 'axis' or kind == 'flight' or kind == 'noclip' then
                Guard.alerts = Guard.alerts + 1
                Guard.last = Pure.stripTags(text)
                Guard.counts[kind] = (Guard.counts[kind] or 0) + 1
                Guard.fastUntil = os.clock() + 6 -- the skill was not fired in time: fire faster
                if kind == 'tpcheck' and type(b) == 'number' and b > 0 then
                    -- the note names the limit it measured against: stay under it for a while
                    Guard.cap, Guard.capUntil = math.max(20, b * 0.9), os.clock() + 15
                end
                GPOMove.lastPulse = -1e9
                if tog('BG_AlertWatch', false) then
                    Guard.scale = Pure.scaleAfterAlert(Guard.scale)
                    Guard.noHopUntil = os.clock() + 4
                    notify('Server check: ' .. Guard.last .. '. Slowing to ' .. math.floor(Guard.scale * 100) .. '%.')
                end
            elseif kind == 'arrived' then
                if not Pure.norm(a):find('merchant', 1, true) then C.world.boss = { name = a, island = b, at = os.clock() } end
                if alertOn then notify(a .. ' has arrived at ' .. b) end
            elseif kind == 'defeated' then
                if C.world.boss and Pure.norm(C.world.boss.name) == Pure.norm(a) then C.world.boss = nil end
                if alertOn then notify(a .. ' was defeated') end
            elseif kind == 'fruitdrop' then
                if alertOn then notify('Devil fruit drop: check your backpack') end
            elseif kind == 'lava' then
                if C.raid then C.raid.lavaNote = os.clock() end
                if alertOn then notify('Lava is rising') end
            elseif kind == 'soulking' then
                if alertOn then notify('The Soul King is performing') end
            end
        end)
    end
end

-- ================================================================
--  BUILDER visuals: ESP, boss tracker, island names, streamer mode, Auto Buso, performance, servers
--  Info and quality of life only. Every path, attribute and remote below comes from the dump.
--  Unknowns are marked UNCONFIRMED. Nothing here touches the mouse.
-- ================================================================
local function buildVisuals(C)
    local Library, Services = C.Library, C.Services
    local Options, Toggles = C.Options, C.Toggles

    local RunService  = Services.RunService
    local Players     = Services.Players
    local LocalPlayer = Services.LocalPlayer
    local RepStorage  = game:GetService('ReplicatedStorage')
    local HttpService = game:GetService('HttpService')
    local TeleportService = game:GetService('TeleportService')
    local Lighting    = game:GetService('Lighting')
    local StarterGui  = game:GetService('StarterGui')

    local cleanups = {}
    local function onCleanup(fn) cleanups[#cleanups + 1] = fn end
    if type(Library.OnUnload) == 'function' then
        Library:OnUnload(function() for i = #cleanups, 1, -1 do pcall(cleanups[i]) end end)
    end
    local function connect(sig, fn) local c = sig:Connect(fn); onCleanup(function() c:Disconnect() end); return c end
    local function on(n) return Toggles and Toggles[n] and Toggles[n].Value == true end
    local function opt(n, d) local o = Options and Options[n]; if o and o.Value ~= nil then return o.Value end; return d end
    local function notify(t, d) pcall(function() Library:Notify(t, d or 4) end) end

    -- ================================================================
    --  GAME OBJECTS (dump)
    -- ================================================================
    -- workspace.PlayerCharacters.<name>          player characters (Humanoid, realPos)
    -- workspace.NPCs                              streamed NPC models (attrs Sea, SpawnIsland)
    -- ReplicatedStorage.Replication.Bosses        ObjectValues: .Value = boss Humanoid,
    --     boss model = Value.Parent, live only while Parent == workspace.NPCs and it has a
    --     PrimaryPart. Attrs: viewRange (ObjectValue); BossHPInactive (model);
    --     notNPC (Humanoid) excludes it. Same filter as BossHPs L1135.
    -- workspace.Effects.BossRespawnTimers         server BillboardGuis (template
    --     Assets.MiscUI.BossRespawnTimer -> Frame.TextLabel). Empty in the dump: UNCONFIRMED names.
    -- workspace.BountyCharacters                  hunted characters; attrs Bounty, NPC
    -- Poster tools "<name>'s Bounty Poster" with Render (ObjectValue -> hunted character)
    -- workspace.Islands.<name>                    attrs islandPosition, islandSize
    -- PlayerGui.HealthBars.<name>                 overhead: NameT, CrewName, CrewFlag, Level,
    --     TotalBounty, Ping (TextLabels), Ocu (StringValue "Marine"/..., child Color)
    -- ReplicatedStorage["Stats"..Name]            Stats.BusoMastery, BusoBar (Value/MaxValue)
    -- ReplicatedStorage.Events.Haki:FireServer("Buso")   the game's own J key
    -- Buso is on when the character holds a NumberValue whose name has "Buso" (MeleeScript getBuso)
    local Replication = RepStorage:FindFirstChild('Replication')
    local BossFolder = Replication and Replication:FindFirstChild('Bosses')
    local Events = RepStorage:FindFirstChild('Events')
    local HakiRemote = Events and Events:FindFirstChild('Haki')

    local function playerChars() return workspace:FindFirstChild('PlayerCharacters') end
    local function npcFolder() return workspace:FindFirstChild('NPCs') end
    local function humOf(m) return m and m:FindFirstChildOfClass('Humanoid') end
    local function rootOf(m)
        if not m then return nil end
        return m.PrimaryPart or m:FindFirstChild('HumanoidRootPart') or m:FindFirstChild('Head')
    end
    local function posOf(m)
        local r = rootOf(m)
        if r then return r.Position end
        local rp = m and m:FindFirstChild('realPos')
        if rp and rp:IsA('CFrameValue') then return rp.Value.Position end
        return nil
    end
    local function charOf(p)
        local pc = playerChars()
        return p.Character or (pc and pc:FindFirstChild(p.Name))
    end
    local function myPos()
        return posOf(charOf(LocalPlayer)) or workspace.CurrentCamera.CFrame.Position
    end
    local function overhead(name)
        local pg = LocalPlayer:FindFirstChildOfClass('PlayerGui')
        local hb = pg and pg:FindFirstChild('HealthBars')
        return hb and hb:FindFirstChild(name)
    end
    local function bountyOf(p)
        local ls = p:FindFirstChild('leaderstats')
        local v = ls and ls:FindFirstChild('Bounty')
        if v and tonumber(v.Value) then return v.Value end
        local oh = overhead(p.Name)
        local tb = oh and oh:FindFirstChild('TotalBounty')
        if tb and tb:IsA('TextLabel') then return Pure.parseBounty(tb.Text) end
        local c = charOf(p)
        return c and tonumber(c:GetAttribute('Bounty')) or nil
    end
    local function factionOf(p)
        local oh = overhead(p.Name)
        local o = oh and oh:FindFirstChild('Ocu')
        if not o then return nil, nil end
        local col = o:FindFirstChild('Color')
        return o.Value, col and col.Value or nil
    end

    local islands = {}
    local function loadIslands()
        islands = {}
        local f = workspace:FindFirstChild('Islands')
        for _, m in ipairs(f and f:GetChildren() or {}) do
            local p, s = m:GetAttribute('islandPosition'), m:GetAttribute('islandSize')
            if typeof(p) == 'Vector3' and typeof(s) == 'Vector3' then
                islands[#islands + 1] = { name = m.Name, pos = { x = p.X, y = p.Y, z = p.Z }, size = { x = s.X, y = s.Y, z = s.Z } }
            end
        end
    end
    pcall(loadIslands)
    local function whereIs(v3, model)
        if v3 then return Pure.where(islands, { x = v3.X, y = v3.Y, z = v3.Z }) end
        local si = model and model:GetAttribute('SpawnIsland')
        return si and ('spawns ' .. si) or '?'
    end

    local function uiParent()
        if type(gethui) == 'function' then
            local ok, h = pcall(gethui)
            if ok and h then return h end
        end
        local ok, cg = pcall(function() return game:GetService('CoreGui') end)
        if ok and cg then return cg end
        return LocalPlayer:FindFirstChildOfClass('PlayerGui')
    end

    local COL = {
        boss = Color3.fromRGB(255, 120, 40),
        bounty = Color3.fromRGB(255, 215, 60),
        player = Color3.fromRGB(235, 235, 235),
        hpHi = Color3.fromRGB(80, 220, 120), hpMid = Color3.fromRGB(240, 200, 60), hpLo = Color3.fromRGB(235, 70, 70),
    }
    local function hpColor(f) return f > 0.6 and COL.hpHi or (f > 0.3 and COL.hpMid or COL.hpLo) end

    -- ================================================================
    --  ESP OBJECTS (one billboard + optional highlight per target)
    -- ================================================================
    local tags = {} -- [key] = { gui, title, info, fill, hl, adornee }

    local function makeTag(key, color)
        local gui = Instance.new('BillboardGui')
        gui.Name, gui.AlwaysOnTop, gui.LightInfluence = 'YazuTag', true, 0
        gui.Size, gui.StudsOffset = UDim2.fromOffset(190, 44), Vector3.new(0, 3.2, 0)
        gui.MaxDistance = 1e6
        local title = Instance.new('TextLabel')
        title.BackgroundTransparency, title.Size = 1, UDim2.new(1, 0, 0, 16)
        title.Font, title.TextSize, title.TextColor3, title.TextStrokeTransparency = Enum.Font.GothamBold, 13, color, 0.35
        title.Parent = gui
        local info = Instance.new('TextLabel')
        info.BackgroundTransparency, info.Position, info.Size = 1, UDim2.fromOffset(0, 16), UDim2.new(1, 0, 0, 14)
        info.Font, info.TextSize, info.TextColor3, info.TextStrokeTransparency = Enum.Font.Gotham, 12, Color3.new(1, 1, 1), 0.35
        info.Parent = gui
        local bg = Instance.new('Frame')
        bg.Position, bg.Size = UDim2.fromOffset(35, 33), UDim2.new(1, -70, 0, 4)
        bg.BackgroundColor3, bg.BorderSizePixel = Color3.fromRGB(35, 35, 40), 0
        bg.Parent = gui
        local fill = Instance.new('Frame')
        fill.Size, fill.BorderSizePixel = UDim2.fromScale(1, 1), 0
        fill.Parent = bg
        gui.Parent = uiParent()
        local t = { gui = gui, title = title, info = info, fill = fill, bar = bg }
        tags[key] = t
        return t
    end
    local function dropTag(key)
        local t = tags[key]
        if not t then return end
        pcall(function() t.gui:Destroy() end)
        if t.hl then pcall(function() t.hl:Destroy() end) end
        tags[key] = nil
    end
    onCleanup(function() for k in pairs(tags) do dropTag(k) end end)

    local function setHighlight(t, model, color, want)
        if want and model then
            if not t.hl or t.hl.Parent == nil then
                t.hl = Instance.new('Highlight')
                t.hl.Name, t.hl.DepthMode = 'YazuHL', Enum.HighlightDepthMode.AlwaysOnTop
                t.hl.FillTransparency, t.hl.OutlineTransparency = 0.8, 0.1
                t.hl.Parent = uiParent()
            end
            t.hl.Adornee, t.hl.FillColor, t.hl.OutlineColor = model, color, color
        elseif t.hl then
            pcall(function() t.hl:Destroy() end)
            t.hl = nil
        end
    end

    -- ================================================================
    --  BOSSES
    -- ================================================================
    local function liveBosses()
        local out = {}
        local npcs = npcFolder()
        for _, ov in ipairs(BossFolder and BossFolder:GetChildren() or {}) do
            local hum = ov:IsA('ObjectValue') and ov.Value
            local model = hum and hum.Parent
            if hum and model and model.Parent == npcs and hum:GetAttribute('notNPC') == nil
                and model:GetAttribute('BossHPInactive') ~= true then
                out[ov] = { hum = hum, model = model, name = model.Name }
            end
        end
        return out
    end

    local seenBosses = {} -- [ObjectValue] = name
    local function stepBossAlerts()
        if not BossFolder then return end
        local now = {}
        local live = liveBosses()
        for ov, b in pairs(live) do if b.hum.Health > 0 then now[ov] = b.name end end
        local added, removed = Pure.diff(seenBosses, now)
        if on('BG_BossAlert') then
            for _, n in ipairs(added) do
                local b
                for ov, x in pairs(live) do if x.name == n and not seenBosses[ov] then b = x end end
                local p = b and posOf(b.model)
                notify(string.format('Boss up: %s (%s%s)', n, whereIs(p, b and b.model),
                    p and string.format(', %dm', math.floor((p - myPos()).Magnitude)) or ''), 7)
                if on('BG_BossSound') then
                    pcall(function()
                        local s = Instance.new('Sound')
                        s.SoundId, s.Volume = 'rbxassetid://4590657391', 0.6 -- UNCONFIRMED asset, any short ping works
                        s.Parent = workspace.CurrentCamera
                        s:Play()
                        game:GetService('Debris'):AddItem(s, 4)
                    end)
                end
            end
            for _, n in ipairs(removed) do notify('Boss gone: ' .. n, 4) end
        end
        seenBosses = now
    end

    local function respawnTimers()
        local out = {}
        local fx = workspace:FindFirstChild('Effects')
        local f = fx and fx:FindFirstChild('BossRespawnTimers')
        for _, g in ipairs(f and f:GetChildren() or {}) do
            local lbl = g:FindFirstChildWhichIsA('TextLabel', true)
            local txt = lbl and lbl.Text or ''
            if txt ~= '' then out[#out + 1] = string.format('%s  %s', g.Name, txt) end
        end
        table.sort(out)
        return out
    end

    -- ================================================================
    --  ESP STEP
    -- ================================================================
    local function bountyTargets()
        -- name -> bounty, from BountyCharacters and from posters I carry
        local out = {}
        local bc = workspace:FindFirstChild('BountyCharacters')
        for _, c in ipairs(bc and bc:GetChildren() or {}) do
            out[c.Name] = tonumber(c:GetAttribute('Bounty')) or out[c.Name] or 0
        end
        if on('BG_PosterTargets') then
            local function scan(holder)
                for _, t in ipairs(holder and holder:GetChildren() or {}) do
                    if t:IsA('Tool') then
                        local r = t:FindFirstChild('Render')
                        local who = (r and r:IsA('ObjectValue') and r.Value and r.Value.Name) or Pure.posterTarget(t.Name)
                        if who then out[who] = out[who] or (r and r.Value and tonumber(r.Value:GetAttribute('Bounty'))) or 0 end
                    end
                end
            end
            scan(LocalPlayer:FindFirstChildOfClass('Backpack'))
            scan(charOf(LocalPlayer))
        end
        return out
    end

    local function stepEsp()
        local me = myPos()
        local range = opt('BG_EspRange', 3000)
        local wanted = {}  -- [key] = { model, color, title, info, frac, prio, dist }
        local bounties = (on('BG_BountyEsp') or on('BG_PlayerEsp')) and bountyTargets() or {}

        if on('BG_BossEsp') then
            for ov, b in pairs(liveBosses()) do
                local p = posOf(b.model)
                if p and b.hum.Health > 0 then
                    local d = (p - me).Magnitude
                    local max = math.max(1, b.hum.MaxHealth)
                    wanted[ov] = { model = b.model, color = COL.boss, prio = 3, dist = d,
                        title = b.name .. (bounties[b.name] and '  [WANTED]' or ''),
                        info = string.format('%s / %s  |  %dm  |  %s', Pure.fmtNum(b.hum.Health), Pure.fmtNum(max), math.floor(d), whereIs(p)),
                        frac = b.hum.Health / max }
                end
            end
        end

        if on('BG_PlayerEsp') or on('BG_BountyEsp') then
            for _, p in ipairs(Players:GetPlayers()) do
                if p ~= LocalPlayer then
                    local c = charOf(p)
                    local h, pos = humOf(c), posOf(c)
                    local isTarget = bounties[p.Name] ~= nil
                    if h and pos and h.Health > 0 and (on('BG_PlayerEsp') or isTarget) then
                        local d = (pos - me).Magnitude
                        if (d <= range and d >= opt('BG_EspMinRange', 0)) or isTarget then
                            local fac, facCol = factionOf(p)
                            local b = bountyOf(p)
                            local streamer = on('BG_Streamer')
                            local name = streamer and 'player' or p.DisplayName
                            wanted[p] = { model = c, prio = isTarget and 2 or 1, dist = d,
                                color = isTarget and COL.bounty or (on('BG_FactionColor') and facCol) or COL.player,
                                title = (isTarget and 'WANTED ' or '') .. name .. (fac and (' [' .. fac .. ']') or ''),
                                info = string.format('%s%dm  |  %d hp', (b and not streamer) and ('B ' .. Pure.fmtNum(b) .. '  |  ') or '',
                                    math.floor(d), math.floor(h.Health)),
                                frac = h.Health / math.max(1, h.MaxHealth) }
                        end
                    end
                end
            end
        end

        -- bounty NPC targets (not players, not already tagged as bosses)
        if on('BG_BountyEsp') then
            local npcs = npcFolder()
            for name, bounty in pairs(bounties) do
                if not Players:FindFirstChild(name) then
                    local m = npcs and npcs:FindFirstChild(name)
                    local key = m and ('npc:' .. name)
                    local h, p = humOf(m), posOf(m)
                    if m and h and p and h.Health > 0 then
                        local dup = false
                        for _, w in pairs(wanted) do if w.model == m then dup = true; w.color = COL.bounty end end
                        if not dup then
                            local d = (p - me).Magnitude
                            wanted[key] = { model = m, color = COL.bounty, prio = 2, dist = d,
                                title = 'WANTED ' .. name,
                                info = string.format('B %s  |  %dm  |  %s', Pure.fmtNum(bounty), math.floor(d), whereIs(p)),
                                frac = h.Health / math.max(1, h.MaxHealth) }
                        end
                    end
                end
            end
        end

        -- highlights for the most important / nearest
        local items = {}
        for k, w in pairs(wanted) do items[#items + 1] = { key = k, dist = w.dist, prio = w.prio } end
        local hlKeep = on('BG_Highlight') and Pure.pickHighlights(items, 28) or {}

        for k, w in pairs(wanted) do
            local t = tags[k] or makeTag(k, w.color)
            local root = rootOf(w.model)
            t.gui.Adornee = root or w.model:FindFirstChildWhichIsA('BasePart')
            t.gui.Enabled = t.gui.Adornee ~= nil
            t.title.Text, t.title.TextColor3 = w.title, w.color
            t.info.Text = w.info
            local f = math.clamp(w.frac or 0, 0, 1)
            t.fill.Size, t.fill.BackgroundColor3 = UDim2.fromScale(f, 1), hpColor(f)
            setHighlight(t, w.model, w.color, hlKeep[k] == true)
        end
        for k in pairs(tags) do if not wanted[k] then dropTag(k) end end
    end

    -- ================================================================
    --  BOSS TRACKER PANEL (draggable list, no input capture)
    -- ================================================================
    local panel = {}
    local function buildPanel()
        local sg = Instance.new('ScreenGui')
        sg.Name, sg.ResetOnSpawn, sg.ZIndexBehavior = 'YazuBossPanel', false, Enum.ZIndexBehavior.Sibling
        local fr = Instance.new('Frame')
        fr.Position, fr.Size = UDim2.new(1, -330, 0, 140), UDim2.fromOffset(310, 40)
        fr.BackgroundColor3, fr.BackgroundTransparency, fr.BorderSizePixel = Color3.fromRGB(18, 18, 22), 0.2, 0
        fr.Active, fr.Draggable = true, true
        fr.Parent = sg
        Instance.new('UICorner', fr).CornerRadius = UDim.new(0, 6)
        local txt = Instance.new('TextLabel')
        txt.BackgroundTransparency, txt.Position, txt.Size = 1, UDim2.fromOffset(10, 6), UDim2.new(1, -20, 1, -12)
        txt.Font, txt.TextSize, txt.TextColor3 = Enum.Font.Code, 13, Color3.new(1, 1, 1)
        txt.TextXAlignment, txt.TextYAlignment, txt.RichText = Enum.TextXAlignment.Left, Enum.TextYAlignment.Top, true
        txt.Parent = fr
        sg.Parent = uiParent()
        panel = { gui = sg, frame = fr, text = txt }
    end
    local function stepPanel()
        if not on('BG_BossPanel') then
            if panel.gui then panel.gui.Enabled = false end
            return
        end
        if not panel.gui or panel.gui.Parent == nil then buildPanel() end
        panel.gui.Enabled = true
        local me = myPos()
        local rows = {}
        for _, b in pairs(liveBosses()) do
            local p = posOf(b.model)
            rows[#rows + 1] = { name = b.name, hp = b.hum.Health, max = b.hum.MaxHealth,
                dist = p and (p - me).Magnitude or nil, where = whereIs(p, b.model) }
        end
        local lines = { '<b>BOSSES</b> (' .. #rows .. ' up)' }
        for _, l in ipairs(Pure.bossLines(rows)) do lines[#lines + 1] = l end
        if #rows == 0 then lines[#lines + 1] = BossFolder and 'none loaded right now' or 'Replication.Bosses not found' end
        local timers = respawnTimers()
        if #timers > 0 then
            lines[#lines + 1] = '<b>RESPAWNS</b>'
            for _, l in ipairs(timers) do lines[#lines + 1] = l end
        end
        panel.text.Text = table.concat(lines, '\n')
        panel.frame.Size = UDim2.fromOffset(310, 14 + 16 * #lines)
    end
    onCleanup(function() if panel.gui then pcall(function() panel.gui:Destroy() end) end panel = {} end)

    -- ================================================================
    --  STREAMER MODE (local only: hides overhead names, crews, bounties)
    -- ================================================================
    local HIDE = { 'NameT', 'CrewName', 'CrewFlag', 'TotalBounty', 'Level' }
    local hidden = {} -- [GuiObject] = true
    local playerListWas
    local function stepStreamer()
        local pg = LocalPlayer:FindFirstChildOfClass('PlayerGui')
        local hb = pg and pg:FindFirstChild('HealthBars')
        if on('BG_Streamer') then
            for _, bb in ipairs(hb and hb:GetChildren() or {}) do
                if not on('BG_StreamerOnlyMe') or bb.Name == LocalPlayer.Name then
                    for _, n in ipairs(HIDE) do
                        local g = bb:FindFirstChild(n)
                        if g and g:IsA('GuiObject') and g.Visible then g.Visible = false; hidden[g] = true end
                    end
                end
            end
            if on('BG_StreamerList') and playerListWas == nil then
                playerListWas = StarterGui:GetCoreGuiEnabled(Enum.CoreGuiType.PlayerList)
                pcall(function() StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.PlayerList, false) end)
            end
        end
        if not on('BG_Streamer') or not on('BG_StreamerList') then
            if playerListWas ~= nil then
                pcall(function() StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.PlayerList, playerListWas) end)
                playerListWas = nil
            end
        end
        if not on('BG_Streamer') and next(hidden) then
            for g in pairs(hidden) do pcall(function() g.Visible = true end) end
            hidden = {}
        end
    end
    onCleanup(function()
        for g in pairs(hidden) do pcall(function() g.Visible = true end) end
        if playerListWas ~= nil then pcall(function() StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.PlayerList, playerListWas) end) end
    end)

    -- ================================================================
    --  AUTO BUSO (same checks as the game's J key)
    -- ================================================================
    local lastBuso
    local function busoActive(c)
        for _, v in ipairs(c:GetChildren()) do
            if v:IsA('NumberValue') and v.Name:match('Buso') then return true end
        end
        return false
    end
    local function gameCanUse()
        if type(getrenv) ~= 'function' then return nil end
        local ok, v = pcall(function() return getrenv()._G.canuse end)
        if ok and type(v) == 'boolean' then return v end
        return nil
    end
    -- BusoBar is a constrained value: MaxValue is a number property (Buso.lua: BusoBar.MaxValue * 0.1)
    local function barMax(bar)
        if not bar then return nil end
        local ok, v = pcall(function() return bar.MaxValue end)
        if ok and typeof(v) == 'Instance' then v = v.Value end
        return ok and tonumber(v) or nil
    end
    local function stepBuso()
        if not on('BG_AutoBuso') or not HakiRemote then return end
        local c = charOf(LocalPlayer)
        local h = humOf(c)
        if not c or not h or h.Health <= 0 then return end
        local st = RepStorage:FindFirstChild('Stats' .. LocalPlayer.Name)
        local inner = st and st:FindFirstChild('Stats')
        local mastery = inner and inner:FindFirstChild('BusoMastery')
        local bar = st and st:FindFirstChild('BusoBar')
        local ok = Pure.shouldBuso({
            tool = c:FindFirstChildWhichIsA('Tool') ~= nil,
            active = busoActive(c),
            mastery = mastery and mastery.Value,
            bar = bar and bar.Value,
            maxBar = barMax(bar),
            canuse = gameCanUse(),
            now = os.clock(), last = lastBuso, cooldown = opt('BG_BusoCooldown', 3),
            minFrac = on('BG_BusoFull') and 0.98 or 0.1,
        })
        if ok then
            lastBuso = os.clock()
            pcall(function() HakiRemote:FireServer('Buso') end)
        end
    end

    -- ================================================================
    --  PERFORMANCE
    -- ================================================================
    local function lowGfx()
        Lighting.GlobalShadows = false
        Lighting.FogEnd = 1e6
        for _, d in ipairs(workspace:GetDescendants()) do
            if d:IsA('ParticleEmitter') or d:IsA('Trail') or d:IsA('Smoke') or d:IsA('Fire') or d:IsA('Sparkles') or d:IsA('Beam') then
                d.Enabled = false
            elseif d:IsA('BasePart') and d.Material ~= Enum.Material.Air then
                d.CastShadow = false
            end
        end
        for _, e in ipairs(Lighting:GetChildren()) do
            if e:IsA('PostEffect') then e.Enabled = false end
        end
        pcall(function() workspace.Terrain.WaterWaveSize, workspace.Terrain.WaterReflectance = 0, 0 end)
        pcall(function() settings().Rendering.QualityLevel = Enum.QualityLevel.Level01 end)
        notify('Low GFX applied: shadows, particles and post effects off (rejoin to undo)', 5)
    end
    local function applyFpsCap()
        if type(setfpscap) ~= 'function' then notify('Your executor has no setfpscap', 4) return end
        local v = on('BG_FpsUnlock') and opt('BG_FpsCap', 240) or 60
        pcall(setfpscap, v >= 1000 and 0 or v)
    end

    -- ================================================================
    --  ANTI-AFK (no clicks, no mouse: just turns off the idle kick hook)
    -- ================================================================
    local afkDone = false
    local function applyAntiAfk()
        if not on('BG_AntiAfk') or afkDone then return end
        if type(getconnections) ~= 'function' then notify('Anti-AFK needs getconnections in your executor', 5) return end
        local ok = pcall(function()
            for _, c in ipairs(getconnections(LocalPlayer.Idled)) do
                if c.Disable then c:Disable() elseif c.Disconnect then c:Disconnect() end
            end
        end)
        afkDone = ok
        if ok then notify('Anti-AFK on (rejoin to turn it back off)', 4) end
    end
    task.defer(applyAntiAfk) -- on by default: a default value does not fire the toggle's callback

    -- ================================================================
    --  SERVERS
    -- ================================================================
    local serverList = {}
    local function fetchServers(pages)
        local list, cursor = {}, nil
        for _ = 1, pages or 3 do
            local url = string.format('https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=Asc&limit=100%s',
                game.PlaceId, cursor and ('&cursor=' .. cursor) or '')
            local ok, raw = pcall(function() return game:HttpGet(url) end)
            if not ok then return list, 'could not reach the server list' end
            local ok2, data = pcall(HttpService.JSONDecode, HttpService, raw)
            if not ok2 or type(data) ~= 'table' then return list, 'bad server list reply' end
            for _, sv in ipairs(data.data or {}) do list[#list + 1] = sv end
            cursor = data.nextPageCursor
            if not cursor then break end
        end
        return list
    end
    local function joinServer(sv)
        notify(string.format('Joining server with %d/%d players', sv.playing, sv.maxPlayers), 4)
        pcall(function() TeleportService:TeleportToPlaceInstance(game.PlaceId, sv.id, LocalPlayer) end)
    end
    local function findServers(join)
        task.spawn(function()
            notify('Looking for servers...', 3)
            local list, err = fetchServers(opt('BG_ServerPages', 3))
            serverList = Pure.smallServers(list, game.JobId, opt('BG_ServerMax', 5), 20)
            local names = {}
            for i, sv in ipairs(serverList) do
                names[i] = string.format('%d) %d/%d players%s', i, sv.playing, sv.maxPlayers,
                    tonumber(sv.ping) and string.format(', %dms', math.floor(sv.ping)) or '')
            end
            if Options.BG_ServerPick then
                Options.BG_ServerPick:SetValues(#names > 0 and names or { '(none found)' })
                Options.BG_ServerPick:SetValue(names[1] or '(none found)')
            end
            if #serverList == 0 then
                notify('No small server found' .. (err and (' (' .. err .. ')') or ''), 5)
            elseif join then
                joinServer(serverList[1])
            else
                notify(string.format('%d small servers, smallest has %d players', #serverList, serverList[1].playing), 5)
            end
        end)
    end

    -- ================================================================
    --  CAMERA FOV + ISLAND LABELS
    -- ================================================================
    local fovWas
    local function stepFov()
        local cam = workspace.CurrentCamera
        if not cam then return end
        if on('BG_Fov') then
            if fovWas == nil then fovWas = cam.FieldOfView end
            local want = opt('BG_FovValue', 90)
            if math.abs(cam.FieldOfView - want) > 0.5 then cam.FieldOfView = want end
        elseif fovWas ~= nil then
            cam.FieldOfView = fovWas
            fovWas = nil
        end
    end
    onCleanup(function() if fovWas and workspace.CurrentCamera then workspace.CurrentCamera.FieldOfView = fovWas end end)

    -- One label per island, from workspace.Islands islandPosition (same list the
    -- "where" text uses). Shows name + distance; far islands stay visible.
    local islandTags = {}
    local function clearIslandTags()
        for _, t in pairs(islandTags) do pcall(function() t.gui:Destroy(); t.anchor:Destroy() end) end
        islandTags = {}
    end
    onCleanup(clearIslandTags)
    local function stepIslands()
        if not on('BG_IslandEsp') then
            if next(islandTags) then clearIslandTags() end
            return
        end
        if not next(islandTags) then
            if #islands == 0 then pcall(loadIslands) end
            for _, isl in ipairs(islands) do
                local anchor = Instance.new('Part')
                anchor.Name, anchor.Anchored, anchor.CanCollide, anchor.CanQuery, anchor.CanTouch = 'YazuIsland', true, false, false, false
                anchor.Transparency, anchor.Size = 1, Vector3.new(1, 1, 1)
                anchor.Position = Vector3.new(isl.pos.x, isl.pos.y + isl.size.y / 2 + 20, isl.pos.z)
                anchor.Parent = workspace.CurrentCamera
                local gui = Instance.new('BillboardGui')
                gui.AlwaysOnTop, gui.LightInfluence, gui.MaxDistance = true, 0, 1e6
                gui.Size, gui.Adornee = UDim2.fromOffset(180, 30), anchor
                local lbl = Instance.new('TextLabel')
                lbl.BackgroundTransparency, lbl.Size = 1, UDim2.fromScale(1, 1)
                lbl.Font, lbl.TextSize, lbl.TextColor3, lbl.TextStrokeTransparency = Enum.Font.GothamBold, 13, Color3.fromRGB(120, 210, 255), 0.3
                lbl.Parent = gui
                gui.Parent = uiParent()
                islandTags[isl.name] = { gui = gui, anchor = anchor, lbl = lbl }
            end
        end
        local me = myPos()
        for name, t in pairs(islandTags) do
            t.lbl.Text = string.format('%s  %dm', name, math.floor((t.anchor.Position - me).Magnitude))
        end
    end

    -- ================================================================
    --  LOOP
    -- ================================================================
    local acc, accSlow, last = 0, 0, os.clock()
    connect(RunService.Heartbeat, function()
        local now = os.clock()
        local dt = now - last
        last = now
        acc, accSlow = acc + dt, accSlow + dt
        if acc < 0.15 then return end
        acc = 0
        pcall(stepEsp)
        pcall(stepBuso)
        pcall(stepStreamer)
        pcall(stepFov)
        if accSlow >= 0.5 then
            accSlow = 0
            pcall(stepBossAlerts)
            pcall(stepPanel)
            pcall(stepIslands)
        end
    end)
    -- the first scan only records what is already up, so joining doesn't spam alerts
    pcall(function()
        for ov, b in pairs(liveBosses()) do if b.hum.Health > 0 then seenBosses[ov] = b.name end end
    end)

    -- ================================================================

    -- ================================================================
    --  UI (the groups come from the layout builder)
    -- ================================================================
    local EspG = C.ui.esp
    EspG:AddToggle('BG_BossEsp', { Text = 'Boss ESP', Default = false })
    EspG:AddToggle('BG_PlayerEsp', { Text = 'Player ESP', Default = false })
    EspG:AddToggle('BG_BountyEsp', { Text = 'Bounty Targets', Default = false })
    EspG:AddToggle('BG_PosterTargets', { Text = 'Include My Posters', Default = true })
    EspG:AddToggle('BG_FactionColor', { Text = 'Faction Colors', Default = true })
    EspG:AddToggle('BG_Highlight', { Text = 'Highlights', Default = true })
    EspG:AddSlider('BG_EspRange', { Text = 'Max Range', Default = 3000, Min = 100, Max = 20000, Rounding = 0 })
    EspG:AddSlider('BG_EspMinRange', { Text = 'Min Range', Default = 0, Min = 0, Max = 50, Rounding = 0, Tooltip = 'Hide players closer than this.' })
    EspG:AddToggle('BG_IslandEsp', { Text = 'Island Names', Default = false })

    local BossG = C.ui.bossTrack
    BossG:AddToggle('BG_BossPanel', { Text = 'Boss List', Default = false })
    BossG:AddToggle('BG_BossAlert', { Text = 'Spawn Alerts', Default = true })
    BossG:AddToggle('BG_BossSound', { Text = 'Alert Sound', Default = true })
    BossG:AddButton({ Text = 'Who Is Up?', Func = function()
        local me, parts = myPos(), {}
        for _, b in pairs(liveBosses()) do
            local p = posOf(b.model)
            parts[#parts + 1] = string.format('%s (%s%s)', b.name, whereIs(p, b.model), p and string.format(', %dm', math.floor((p - me).Magnitude)) or '')
        end
        table.sort(parts)
        notify(#parts > 0 and table.concat(parts, '  |  ') or 'No bosses loaded right now', 8)
    end })
    if not BossFolder then BossG:AddLabel('!! Replication.Bosses not found: boss features idle', true) end

    local MeG = C.ui.streamer
    MeG:AddToggle('BG_Streamer', { Text = 'Streamer Mode', Default = false })
    MeG:AddToggle('BG_StreamerOnlyMe', { Text = 'Only My Tag', Default = false })
    MeG:AddToggle('BG_StreamerList', { Text = 'Hide Player List', Default = true })

    -- Auto Buso (Combat > Misc): same checks as the game's J key
    local MiscG = C.ui.misc
    MiscG:AddDivider()
    MiscG:AddToggle('BG_AutoBuso', { Text = 'Auto Buso Haki', Default = true })
    MiscG:AddToggle('BG_BusoFull', { Text = 'Wait for a full Buso bar first', Default = true,
        Tooltip = 'Activates Buso only once the bar is full (98% or more) so the mastery gain is not cut short. Off = the game\'s own rule, 10% of the bar.' })
    MiscG:AddSlider('BG_BusoCooldown', { Text = 'Retry Every (s)', Default = 3, Min = 2, Max = 15, Rounding = 1 })
    if not HakiRemote then MiscG:AddLabel('!! Events.Haki not found: auto Buso off', true) end
    C.toggleIds[#C.toggleIds + 1] = 'BG_AutoBuso'

    local PerfG = C.ui.perf
    PerfG:AddButton({ Text = 'Low GFX', Func = lowGfx })
    PerfG:AddToggle('BG_Fov', { Text = 'FOV Changer', Default = false })
    PerfG:AddSlider('BG_FovValue', { Text = 'FOV', Default = 90, Min = 30, Max = 120, Rounding = 0 })
    PerfG:AddToggle('BG_FpsUnlock', { Text = 'FPS Unlock', Default = false, Callback = applyFpsCap })
    PerfG:AddSlider('BG_FpsCap', { Text = 'FPS Cap', Default = 240, Min = 30, Max = 1000, Rounding = 0,
        Callback = function() if on('BG_FpsUnlock') then applyFpsCap() end end })
    PerfG:AddToggle('BG_AntiAfk', { Text = 'Anti-AFK', Default = true, Callback = applyAntiAfk })

    local SrvG = C.ui.servers
    SrvG:AddSlider('BG_ServerMax', { Text = 'Max Players', Default = 5, Min = 0, Max = 30, Rounding = 0 })
    SrvG:AddSlider('BG_ServerPages', { Text = 'Pages To Scan', Default = 3, Min = 1, Max = 10, Rounding = 0 })
    SrvG:AddButton({ Text = 'Join Smallest Server', Func = function() findServers(true) end })
    SrvG:AddButton({ Text = 'Find Small Servers', Func = function() findServers(false) end })
    SrvG:AddDropdown('BG_ServerPick', { Text = 'Small Servers', Values = { '(press Find)' }, Default = 1 })
    SrvG:AddButton({ Text = 'Join Selected', Func = function()
        local i = tonumber(tostring(Options.BG_ServerPick.Value or ''):match('^(%d+)%)'))
        if not i or not serverList[i] then notify('Press Find Small Servers first', 4) return end
        joinServer(serverList[i])
    end })
    SrvG:AddButton({ Text = 'Rejoin', Func = function()
        pcall(function() TeleportService:TeleportToPlaceInstance(game.PlaceId, game.JobId, LocalPlayer) end)
    end })

    -- A keybind on every main toggle (press to flip it). Obsidian/Linoria API.
    for _, id in ipairs({ 'BG_BossEsp', 'BG_PlayerEsp', 'BG_BountyEsp', 'BG_IslandEsp', 'BG_BossPanel', 'BG_BossAlert',
        'BG_AutoBuso', 'BG_Streamer', 'BG_Fov', 'BG_FpsUnlock' }) do
        local t = Toggles[id]
        if t and type(t.AddKeyPicker) == 'function' then
            pcall(function() t:AddKeyPicker(id .. 'Key', { Default = 'None', SyncToggleState = true, Mode = 'Toggle', Text = t.Text or id }) end)
        end
    end
end

-- ================================================================
--  BUILDER movement: anti-stun, jump tricks, speed, fly, water walk, sprint
-- ================================================================
local function buildMovement(C)
    local UIS, Options, Toggles, ui = C.UIS, C.Options, C.Toggles, C.ui
    local G = ui.moveTools

    local T = function(id, text, default, tip) return C.T(G, id, text, default, tip) end
    T('GAAntiStun', 'Anti-Stun')
    T('GAInfJump', 'Infinite Jump')
    T('GAFakeGeppo', 'Air dash on jump (fires Geppo skill)', false,
        'Local velocity plus one skill fire. For longer moves use Fly or the Mover in General Settings.')
    G:AddSlider('GAGeppoPower', { Text = 'Air dash power', Default = 60, Min = 20, Max = 150, Rounding = 0 })
    T('GASpeedHack', 'Speed Hack (fires Geppo skill)')
    G:AddSlider('GASpeedBoost', { Text = 'Speed Boost', Default = 30, Min = 15, Max = 100, Rounding = 0 })
    T('GAFly', 'Fly')
    G:AddDropdown('GAFlyMode', { Text = 'Fly mode', Values = { 'Geppo hops', 'Velocity' }, Default = 2,
        Tooltip = 'Geppo hops: W A S D and Space / Ctrl choose the direction, each hop goes through the game\'s Geppo skill remote. Velocity: sets the character velocity every frame (what the server flagged before).' })
    G:AddSlider('GAFlySpeed', { Text = 'Velocity fly speed', Default = 70, Min = 10, Max = 250, Rounding = 0 })
    G:AddToggle('GAFlySafe', { Text = 'Apply the limits to Velocity fly', Default = false })
    T('GAJesus', 'Water walk (Jesus)')

    local function character() return C.character() end

    -- Anti-Stun: Modules.HumanoidChecks.inspect treats any ObjectValue child of the character (except playerOwner or
    -- one with attribute NoStun) as "stunned"; _G.allowJumpWhileStunned lets Movements jump through it.
    -- Client-side only: whether the SERVER also stuns is unconfirmed.
    local function antiStunTick()
        local char = character()
        if not char then return end
        GG.allowJumpWhileStunned = true
        for _, c in ipairs(char:GetChildren()) do
            if c:IsA('ObjectValue') and c.Name ~= 'playerOwner' and c:GetAttribute('NoStun') == nil then
                pcall(function() c:Destroy() end)
            end
        end
    end

    local lastDash = 0
    C.conns[#C.conns + 1] = UIS.JumpRequest:Connect(function()
        local hum, hrp = C.humanoid(), C.root()
        if not hum or not hrp or hum.Health <= 0 then return end
        local airborne = hum.FloorMaterial == Enum.Material.Air
        if Toggles.GAInfJump.Value and airborne then
            hum:ChangeState(Enum.HumanoidStateType.Jumping)
        elseif Toggles.GAFakeGeppo.Value and airborne and os.clock() - lastDash > 0.45 then
            lastDash = os.clock()
            GPOMove.lastPulse = -1e9
            local cam = workspace.CurrentCamera
            local dir = hum.MoveDirection.Magnitude > 0.1 and hum.MoveDirection or (cam and cam.CFrame.LookVector * Vector3.new(1, 0, 1)) or Vector3.zero
            local p = Options.GAGeppoPower.Value
            local vy = GPOSafe.on() and math.min(p * 0.9, GPOSafe.maxVy()) or p * 0.9
            hrp.AssemblyLinearVelocity = Vector3.new(dir.X * p, vy, dir.Z * p)
            GPOMove.pulse(Vector3.new(dir.X, 0, dir.Z))
        end
    end)

    -- Water walk. The sea is not Terrain water: SwimClientV2 puts you in the water when HumanoidRootPart.Y + 1 <
    -- _G.getWavePosition(position). So an invisible platform sits exactly at the wave height under you and you are
    -- lifted to standing height (bounded vertical speed). Unconfirmed in game.
    local jesusPart
    local function jesusOff()
        if jesusPart then pcall(function() jesusPart:Destroy() end) jesusPart = nil end
    end
    local function jesusTick(dt)
        local hrp, hum = C.root(), C.humanoid()
        if not hrp or not hum then return end
        local pos = C.toPos(hrp.Position)
        local wave = GPOSafe.wave(pos)
        if not wave then return jesusOff() end
        local floorY, kind = GPOSafe.floorY(pos)
        if kind == 'ground' and floorY and floorY >= wave - 1.5 then return jesusOff() end -- on an island or ship
        local stand = hum.HipHeight + hrp.Size.Y / 2
        if pos.y > wave + stand + 8 then return jesusOff() end -- high in the air
        if not jesusPart then
            jesusPart = Instance.new('Part')
            jesusPart.Name = 'GAWaterWalk'
            jesusPart.Size = Vector3.new(18, 1, 18)
            jesusPart.Anchored = true
            jesusPart.Transparency = 1
            jesusPart.Parent = workspace
        end
        jesusPart.CanCollide = true
        jesusPart.CFrame = CFrame.new(pos.x, wave - 0.5, pos.z)
        local w = Pure.waterStand(wave, pos.y, stand)
        if w.swimming or w.lift > 0.3 then
            local step = math.min(w.lift, (GPOSafe.on() and GPOSafe.maxVy() or 40) * dt)
            hrp.CFrame = hrp.CFrame + Vector3.new(0, step, 0)
            local v = hrp.AssemblyLinearVelocity
            hrp.AssemblyLinearVelocity = Vector3.new(v.X, 0, v.Z)
        end
    end

    local function flyInput()
        local cam = workspace.CurrentCamera
        if not cam then return Vector3.zero end
        local d = Vector3.zero
        local function down(k) return UIS:IsKeyDown(k) end
        if down(Enum.KeyCode.W) then d = d + cam.CFrame.LookVector end
        if down(Enum.KeyCode.S) then d = d - cam.CFrame.LookVector end
        if down(Enum.KeyCode.D) then d = d + cam.CFrame.RightVector end
        if down(Enum.KeyCode.A) then d = d - cam.CFrame.RightVector end
        if down(Enum.KeyCode.Space) then d = d + Vector3.yAxis end
        if down(Enum.KeyCode.LeftControl) then d = d - Vector3.yAxis end
        return d
    end

    local function flyTick(dt)
        local hrp, hum = C.root(), C.humanoid()
        if not hrp or not hum then return end
        local d = flyInput()
        if Options.GAFlyMode.Value == 'Geppo hops' then
            if d.Magnitude > 0 then GPOMove.hopDir(d.Unit) end
            if not GPOMove.flying() then hrp.AssemblyLinearVelocity = Vector3.zero end -- hover between hops
            return
        end
        local v = d.Magnitude > 0 and d.Unit * Options.GAFlySpeed.Value or Vector3.zero
        GPOMove.pulse(d.Magnitude > 0 and d or nil) -- the server must see the skill while we are off the ground
        if GPOSafe.on() and Toggles.GAFlySafe.Value then
            local vy = math.clamp(v.Y, -GPOSafe.maxVy() * 2.5, GPOSafe.maxVy())
            local floorY = GPOSafe.floorY({ x = hrp.Position.X, y = hrp.Position.Y, z = hrp.Position.Z })
            if floorY and hrp.Position.Y > floorY + GPOSafe.maxHeight() and vy > 0 then vy = 0 end
            v = Vector3.new(v.X, vy, v.Z)
        end
        hrp.AssemblyLinearVelocity = v
    end

    C.onHeartbeat(function(dt)
        if Toggles.GAAntiStun.Value then antiStunTick() end
        if Toggles.GASpeedHack.Value and not Toggles.GAFly.Value then
            local hrp, hum = C.root(), C.humanoid()
            if hrp and hum and hum.MoveDirection.Magnitude > 0.1 then
                hrp.CFrame = hrp.CFrame + hum.MoveDirection * (Options.GASpeedBoost.Value * dt)
                GPOMove.pulse(hum.MoveDirection)
            end
        end
        if Toggles.GAFly.Value then flyTick(dt) end
        if Toggles.GAJesus.Value then jesusTick(dt) else jesusOff() end
    end)

    -- ---------- mover trial ----------
    -- Walks the same out-and-back route (120 studs each way along +X) once per setting and counts the server notes
    -- (TP Check, Axis, Flight, Noclip) each one earned, then keeps the best setting. Stand in open space.
    local TRIALS = {
        { 'Hops (game Geppo)', 'Geppo / Sky Walk', true, 0.3, 60 },
        { 'Velocity, fire 0.3 s, 60', 'Velocity', true, 0.3, 60 },
        { 'Velocity, fire 0.2 s, 60', 'Velocity', true, 0.2, 60 },
        { 'Velocity, fire 0.2 s, 80', 'Velocity', true, 0.2, 80 },
        { 'Body velocity, fire 0.3 s, 60', 'Body velocity', true, 0.3, 60 },
        { 'Body velocity, fire 0.2 s, 80', 'Body velocity', true, 0.2, 80 },
        { 'Glide, fire 0.2 s, 60', 'Glide', true, 0.2, 60 },
        { 'Glide, NO fire, 60 (control)', 'Glide', false, 0.3, 60 },
    }
    local trialBusy = false
    local function runTrial()
        if trialBusy then return C.notify('A mover trial is already running.') end
        local hrp0 = C.root()
        if not hrp0 then return C.notify('No character.') end
        trialBusy = true
        local gen = C.travelGen
        task.spawn(function()
            local saved = {
                mode = Options.GPOMoveMode.Value, fire = Toggles.GPOFireSkill.Value, pulse = Options.GPOPulse.Value,
                speed = Options.GPOSpeed.Value, cap = Toggles.GPOAdaptiveCap and Toggles.GPOAdaptiveCap.Value,
            }
            local origin = C.toPos(hrp0.Position)
            local out = { x = origin.x + 120, y = origin.y, z = origin.z }
            local results = {}
            C.log('=== mover trial: origin ' .. string.format('%.0f %.0f %.0f', origin.x, origin.y, origin.z) .. ' ===')
            C.notify('Mover trial started: ' .. #TRIALS .. ' runs, about 2 minutes. Panic stop cancels it.')
            if Toggles.GPOAdaptiveCap then Toggles.GPOAdaptiveCap:SetValue(false) end -- measure the raw setting
            local function alive() return trialBusy and C.travelGen == gen end
            for _, t in ipairs(TRIALS) do
                if not alive() then break end
                Options.GPOMoveMode:SetValue(t[2])
                Toggles.GPOFireSkill:SetValue(t[3])
                Options.GPOPulse:SetValue(t[4])
                Options.GPOSpeed:SetValue(t[5])
                Guard.cap, Guard.capUntil, Guard.scale = nil, 0, 1
                local a0, p0, t0 = Guard.alerts, GPOMove.pulses, os.clock()
                for _, pt in ipairs({ out, origin }) do
                    if alive() then C.glideRaw(pt, alive, 14) end
                end
                local dur = os.clock() - t0
                task.wait(4) -- late notes
                local r = { label = t[1], notes = Guard.alerts - a0, dur = dur, fires = GPOMove.pulses - p0, t = t }
                results[#results + 1] = r
                C.log(string.format('trial "%s": %d server notes, %.1fs, %d skill fires', r.label, r.notes, r.dur, r.fires))
                task.wait(4) -- let the server threshold fall back
            end
            -- restore, then keep the best finished run: fewest notes, then fastest
            Options.GPOMoveMode:SetValue(saved.mode)
            Toggles.GPOFireSkill:SetValue(saved.fire)
            Options.GPOPulse:SetValue(saved.pulse)
            Options.GPOSpeed:SetValue(saved.speed)
            if Toggles.GPOAdaptiveCap then Toggles.GPOAdaptiveCap:SetValue(saved.cap ~= false) end
            Guard.cap, Guard.capUntil = nil, 0
            trialBusy = false
            if #results == 0 then return C.notify('Mover trial cancelled.') end
            table.sort(results, function(a, b)
                if a.notes ~= b.notes then return a.notes < b.notes end
                return a.dur < b.dur
            end)
            local best = results[1]
            local t = best.t
            Options.GPOMoveMode:SetValue(t[2])
            Toggles.GPOFireSkill:SetValue(t[3])
            Options.GPOPulse:SetValue(t[4])
            Options.GPOSpeed:SetValue(t[5])
            for i, r in ipairs(results) do C.log(string.format('rank %d: %s | %d notes | %.1fs', i, r.label, r.notes, r.dur)) end
            C.notify(string.format('Trial done. Best: %s (%d notes, %.1fs). Applied it; full ranking is in the log.', best.label, best.notes, best.dur))
        end)
    end
    G:AddButton({ Text = 'Run mover trial (8 runs, 240 studs each)', Func = runTrial,
        Tooltip = 'Stand in open space or air. Tries each mover and skill-fire setting on the same route, counts the server notes each one earns, then applies the best. Results go to the debug log.' })

    -- ---------- hover trial ----------
    -- Holds one point in the air for 10 s per mover and height, counts the server notes (Flight Strike, TP Check ...) each one
    -- earns, and aborts a run at 2 notes so it cannot reach a kick. Heights go up only while the mover stays clean. At the end
    -- it applies the mover with the highest clean height and sets the hover cap to it. Everything is written to the log.
    local HOVER_MODES = {
        { 'Velocity', 'Velocity', true, 0.3 },
        { 'Body velocity', 'Body velocity', true, 0.3 },
        { 'Glide', 'Glide', true, 0.3 },
        { 'Cyborg Flight', 'Cyborg Flight', false, 0.3 },
    }
    local HOVER_HEIGHTS = { 12, 20, 30, 40 }
    local hoverBusy = false
    local function runHoverTrial()
        if hoverBusy or trialBusy then return C.notify('A trial is already running.') end
        local hrp0 = C.root()
        if not hrp0 then return C.notify('No character.') end
        hoverBusy = true
        local gen = C.travelGen
        task.spawn(function()
            local saved = {
                mode = Options.GPOMoveMode.Value, fire = Toggles.GPOFireSkill.Value,
                cap = Toggles.GPOAdaptiveCap and Toggles.GPOAdaptiveCap.Value,
            }
            local origin = C.toPos(hrp0.Position)
            local floorY = GPOSafe.floorY(origin) or origin.y
            local function alive() return hoverBusy and C.travelGen == gen end
            C.log(string.format('=== hover trial: origin %.0f %.0f %.0f, floor %.1f ===', origin.x, origin.y, origin.z, floorY))
            C.notify('Hover trial started. Stand in open space; it aborts a run at 2 server notes. Panic stop cancels.')
            if Toggles.GPOAdaptiveCap then Toggles.GPOAdaptiveCap:SetValue(false) end
            local best, results = nil, {}
            for _, m in ipairs(HOVER_MODES) do
                if not alive() then break end
                Options.GPOMoveMode:SetValue(m[2])
                Toggles.GPOFireSkill:SetValue(m[3])
                Options.GPOPulse:SetValue(m[4])
                local cleanTop = 0
                for _, h in ipairs(HOVER_HEIGHTS) do
                    if not alive() then break end
                    local point = { x = origin.x, y = floorY + h, z = origin.z }
                    Guard.cap, Guard.capUntil, Guard.scale = nil, 0, 1
                    local a0, ac0 = Guard.alerts, (C.character() and C.character():GetAttribute('AntiCheatTriggers')) or 0
                    C.glideRaw(point, alive, 14)
                    local t0, aborted = os.clock(), false
                    while alive() and os.clock() - t0 < 10 do
                        local hrp = C.root()
                        if not hrp then break end
                        local dt = C.RunService.Heartbeat:Wait()
                        local nextPos = GPOSafe.step(C.toPos(hrp.Position), point, 40, dt)
                        if not C.placeAt(nextPos, nil) then break end
                        if Guard.alerts - a0 >= 2 then aborted = true break end
                    end
                    task.wait(2)
                    local notes = Guard.alerts - a0
                    local ac1 = (C.character() and C.character():GetAttribute('AntiCheatTriggers')) or 0
                    C.log(string.format('hover "%s" at %d: %d notes, AntiCheatTriggers %s -> %s%s, stamina %s', m[1], h, notes, tostring(ac0), tostring(ac1), aborted and ' (aborted)' or '',
                        (function() local v, mx = GPOMove.stamina() return v and string.format('%d/%d', v, mx or 0) or '?' end)()))
                    results[#results + 1] = { mode = m, height = h, notes = notes }
                    if notes == 0 then cleanTop = h else break end
                    task.wait(5) -- let the server thresholds fall back
                end
                C.log(string.format('hover result: %s is clean up to %d studs', m[1], cleanTop))
                if cleanTop > 0 and (not best or cleanTop > best.top) then best = { mode = m, top = cleanTop } end
                task.wait(6)
            end
            Options.GPOMoveMode:SetValue(saved.mode)
            Toggles.GPOFireSkill:SetValue(saved.fire)
            if Toggles.GPOAdaptiveCap then Toggles.GPOAdaptiveCap:SetValue(saved.cap ~= false) end
            Guard.cap, Guard.capUntil = nil, 0
            hoverBusy = false
            if not best then return C.notify('Hover trial ended with no clean height (see the log).') end
            Options.GPOMoveMode:SetValue(best.mode[2])
            Toggles.GPOFireSkill:SetValue(best.mode[3])
            Options.GPOHoverCap:SetValue(best.top)
            C.log(string.format('hover trial best: %s at %d studs (applied; hover cap set to %d)', best.mode[1], best.top, best.top))
            C.notify(string.format('Hover trial done. Best: %s, clean up to %d studs. Applied. Details are in the log.', best.mode[1], best.top))
        end)
    end
    -- ---------- Cyborg Flight stamina trials ----------
    -- Question: can Cyborg Flight stay on while stamina regenerates? The client loop of CyborgFlight (SkillCallbacks.FistStyles.Cyborg) never
    -- touches stamina; the server object that Events.Skill:InvokeServer("Cyborg Flight") returns is what the client closes at the end with
    -- obj:InvokeServer(). Each trial holds 11 studs over the floor (under the 15 stud Flight Strike limit) for 10 s, samples stamina every
    -- 0.5 s and counts server notes. NOTHING here is known to work: the log lines "cyborg trial" are the result.
    local cybBusy = false
    local function stamNow() local v = GPOMove.stamina() return v end
    -- Log 10fc... 71442114 and the recording gpo_1796433687: the flight costs 55 stamina once (395 -> 340) and then nothing per second (flat for
    -- 80 s), but the server adds a BoolValue "SuppressPassiveStaminaRegen" and the attribute flyMode = "Cyborg" to the character, so nothing
    -- regenerates and skills answer "Cant use this skill while flying with Cyborg". The server flight object is the RemoteFunction
    -- ReplicatedStorage["<player>|ServerScriptService.Skills.Skills.SkillContainer.Cyborg.Cyborg Flight"] (attribute skillRemote), which the game's
    -- client closes at the end of a flight with :InvokeServer(). Calling Skill("Cyborg Flight") again answers "Cant use 2 flight skills!" and costs
    -- another 55 stamina, so the trials no longer do that.
    local function findFlightRemote()
        local RSx = game:GetService('ReplicatedStorage')
        for _, d in ipairs(RSx:GetChildren()) do
            if d:IsA('RemoteFunction') and d.Name:find('Cyborg Flight', 1, true) and d.Name:find(C.LocalPlayer.Name, 1, true) then return d end
        end
        for _, d in ipairs(RSx:GetChildren()) do
            if d:IsA('RemoteFunction') and d.Name:find('Cyborg Flight', 1, true) then return d end
        end
        return nil
    end
    local function flightFlags()
        local ch = C.character()
        if not ch then return 'no character' end
        return string.format('flyMode=%s suppressRegen=%s geppoBV=%s platformStand=%s', tostring(ch:GetAttribute('flyMode')),
            tostring(ch:FindFirstChild('SuppressPassiveStaminaRegen') ~= nil), tostring(GPOMove.flightActive()),
            tostring(C.humanoid() and C.humanoid().PlatformStand))
    end
    local function runCyborgTrials()
        if cybBusy or hoverBusy or trialBusy then return C.notify('A trial is already running.') end
        local hrp0 = C.root()
        if not hrp0 then return C.notify('No character.') end
        cybBusy = true
        local gen = C.travelGen
        task.spawn(function()
            local saved = { mode = Options.GPOMoveMode.Value, fire = Toggles.GPOFireSkill.Value, cap = Toggles.GPOAdaptiveCap and Toggles.GPOAdaptiveCap.Value }
            local origin = C.toPos(hrp0.Position)
            local floorY = GPOSafe.floorY(origin) or origin.y
            local function alive() return cybBusy and C.travelGen == gen end
            C.log(string.format('=== cyborg trials: origin %.0f %.0f %.0f, floor %.1f ===', origin.x, origin.y, origin.z, floorY))
            C.notify('Cyborg trials started: stand in open space. Panic stop cancels; a trial aborts at 2 server notes.')
            if Toggles.GPOAdaptiveCap then Toggles.GPOAdaptiveCap:SetValue(false) end
            local results = {}
            local function closeServerFlight(why)
                local rf = findFlightRemote()
                if not rf then C.log('  ' .. why .. ': no Cyborg Flight RemoteFunction in ReplicatedStorage') return false end
                local ok, err = pcall(function() return rf:InvokeServer() end)
                C.log(string.format('  %s: closed %s ok=%s%s | after: %s', why, rf.Name, tostring(ok), ok and '' or (' ' .. tostring(err)), flightFlags()))
                return ok
            end
            local function hold(name, seconds, onTick, modeName, height, maxNotes)
                local point = { x = origin.x, y = floorY + (height or 11), z = origin.z }
                Options.GPOMoveMode:SetValue(modeName or 'Cyborg Flight')
                Toggles.GPOFireSkill:SetValue(false)
                Guard.cap, Guard.capUntil, Guard.scale = nil, 0, 1
                local a0 = Guard.alerts
                local ac0 = (C.character() and C.character():GetAttribute('AntiCheatTriggers')) or 0
                -- log 104958d8: "Strike: +Y Axis too fast: 20 | 17 | Not Grounded" fired during the lift to 36 studs: upward speed has to stay under 17,\n                -- so the first lift only goes to 11 studs and every later climb is capped at 10 studs/s below\n                C.glideRaw({ x = point.x, y = math.min(point.y, floorY + 11), z = point.z }, alive, 14)
                -- log 74b7533f: the 10 studs/s steps were under 1 stud per frame, and the flight mover ignores goals closer than 1 stud, so the
                -- character stayed at 9 studs and trials 7 to 9 never reached 36 or 48. In flight a 1.5 stud step makes it fly up at its own
                -- capped 16 studs/s; with the other movers the step is 10 studs/s.
                local function climbLimited(cur, dt)
                    if cur.y >= point.y - 0.3 then return { x = point.x, y = point.y, z = point.z } end
                    local stepUp = GPOMove.flightActive() and 1.5 or (10 * dt)
                    return { x = point.x, y = math.min(point.y, cur.y + stepUp), z = point.z }
                end
                local t0, samples, aborted = os.clock(), {}, false
                local sPre = stamNow()
                C.log(string.format('cyborg trial "%s" start: %s', name, flightFlags()))
                if (modeName or 'Cyborg Flight') == 'Cyborg Flight' then
                    -- log 0a963104: the game refuses a new flight while the last client loop still holds Cooldowns.Flight (up to 25 s), so the
                    -- trial clock only starts when the flight is really on
                    local w0 = os.clock()
                    while alive() and not GPOMove.flightActive() and os.clock() - w0 < 40 do
                        local hrp = C.root()
                        if not hrp then break end
                        local dt = C.RunService.Heartbeat:Wait()
                        C.placeAt(climbLimited(C.toPos(hrp.Position), dt), nil)
                    end
                    C.log(string.format('  flight %s after %.1f s of waiting: %s', GPOMove.flightActive() and 'is on' or 'did NOT start', os.clock() - w0, flightFlags()))
                    if not GPOMove.flightActive() then results[#results + 1] = { name = name .. ' (flight never started)', notes = 0 } return nil end
                end
                t0 = os.clock()
                local s0 = stamNow()
                local nextSample = 0
                while alive() and os.clock() - t0 < seconds do
                    local hrp = C.root()
                    if not hrp then break end
                    local dt = C.RunService.Heartbeat:Wait()
                    if not C.placeAt(climbLimited(C.toPos(hrp.Position), dt), nil) then break end
                    local el = os.clock() - t0
                    if onTick then pcall(onTick, el) end
                    if el >= nextSample then
                        nextSample = nextSample + 0.5
                        samples[#samples + 1] = string.format('%.1f:%s', el, tostring(stamNow() and math.floor(stamNow()) or '?'))
                    end
                    if Guard.alerts - a0 >= (maxNotes or 2) then aborted = true break end
                end
                local s1 = stamNow()
                local el = math.max(os.clock() - t0, 0.1)
                local ac1 = (C.character() and C.character():GetAttribute('AntiCheatTriggers')) or 0
                local rate = (s0 and s1) and (s1 - s0) / el or nil
                C.log(string.format('cyborg trial "%s": stamina %s (before the flight %s) -> %s over %.1f s, notes %d, AntiCheatTriggers %s -> %s | end: %s%s',
                    name, tostring(s0 and math.floor(s0)), tostring(sPre and math.floor(sPre)), tostring(s1 and math.floor(s1)), el, Guard.alerts - a0, tostring(ac0), tostring(ac1), flightFlags(), aborted and ' (ABORTED)' or ''))
                C.log('  samples ' .. table.concat(samples, ' '))
                results[#results + 1] = { name = name, rate = rate, notes = Guard.alerts - a0 }
                return rate
            end
            -- end any flight and land before the next trial: close the server object, switch to the Velocity mover and wait for the BodyVelocity to go
            local function land()
                closeServerFlight('landing')
                Options.GPOMoveMode:SetValue('Velocity')
                local t0 = os.clock()
                while alive() and os.clock() - t0 < 12 do
                    local ch = C.character()
                    local grounded = ch and (C.humanoid() and C.humanoid().FloorMaterial ~= Enum.Material.Air)
                    if not GPOMove.flightActive() and grounded then break end
                    task.wait(0.5)
                end
                C.log('  landed: ' .. flightFlags())
                local t1 = os.clock()
                while alive() and os.clock() - t1 < 6 do task.wait(0.5) end -- the flight cooldown and stamina settle
            end
            if alive() then hold('0 no flight reference (Velocity hover)', 8, nil, 'Velocity') end
            land()
            if alive() then hold('1 game flight, nothing else', 10, nil) land() end
            if alive() then
                local done = false
                hold('2 game flight, server flight closed at 2 s (client loop keeps flying)', 10, function(el)
                    if not done and el >= 2 and GPOMove.flightActive() then done = true closeServerFlight('trial 2') Options.GPOMoveMode:SetValue('Velocity') end
                end)
                land()
            end
            if alive() then
                local done = false
                hold('3 game flight, SuppressPassiveStaminaRegen destroyed on the client at 2 s', 10, function(el)
                    if not done and el >= 2 and GPOMove.flightActive() then
                        done = true
                        local ch = C.character()
                        local bv = ch and ch:FindFirstChild('SuppressPassiveStaminaRegen')
                        C.log('  trial 3: ' .. (bv and 'destroying the BoolValue on the client' or 'no SuppressPassiveStaminaRegen present'))
                        if bv then pcall(function() bv:Destroy() end) end
                    end
                end)
                land()
            end
            -- 4 and 5: the question that matters. Close the server flight (flyMode and the regen block go away, log 0a963104: stamina refills in
            -- about 3 s) and keep flying on our own BodyVelocity (Body velocity mover). 4 at 11 studs, 5 at 24 studs where the server's Flight
            -- Strike check (more than 15 studs over the floor) applies; 6 is the same height with the game flight left on, for comparison.
            if alive() then
                local done = false
                hold('4 server flight closed at 1.5 s, own BodyVelocity keeps flying at 11 studs', 10, function(el)
                    if not done and el >= 1.5 then
                        done = true
                        closeServerFlight('trial 4')
                        Options.GPOMoveMode:SetValue('Body velocity')
                    end
                end)
                land()
            end
            if alive() then hold('6 game flight left on, 24 studs (aborts at the first note)', 8, nil, nil, 24, 1) land() end
            if alive() then
                local done = false
                hold('5 server flight closed, own BodyVelocity at 24 studs (aborts at the first note)', 8, function(el)
                    if not done and el >= 1.5 then
                        done = true
                        closeServerFlight('trial 5')
                        Options.GPOMoveMode:SetValue('Body velocity')
                    end
                end, nil, 24, 1)
                land()
            end
            -- 7 to 9 (log de204461: 24 studs drew no note with the flight on or off, and 33 to 34 studs drew notes in older logs, so 24 says nothing):
            -- 36 and 48 studs with the game flight on, then 36 studs with the server flight closed, each aborting at the first note. The closed run
            -- only happens when 36 with the flight on was clean, because a note there would already show the flight state is no shield.
            if alive() then
                local before = #results
                hold('7 game flight left on, 36 studs (aborts at the first note)', 8, nil, nil, 36, 1)
                local clean36 = results[#results] and results[#results].notes == 0 and #results > before and not results[#results].name:find('never started', 1, true)
                land()
                if clean36 and alive() then
                    hold('8 game flight left on, 48 studs (aborts at the first note)', 8, nil, nil, 48, 1)
                    land()
                end
                if clean36 and alive() then
                    local done = false
                    hold('9 server flight closed, own mover at 36 studs (aborts at the first note)', 8, function(el)
                        if not done and el >= 1.5 then
                            done = true
                            closeServerFlight('trial 9')
                            Options.GPOMoveMode:SetValue('Velocity')
                        end
                    end, nil, 36, 1)
                    land()
                elseif not clean36 then
                    C.log('cyborg trial: a note at 36 studs with the game flight on, so the flight state is no shield there; trial 9 skipped')
                end
            end
            Options.GPOMoveMode:SetValue(saved.mode)
            Toggles.GPOFireSkill:SetValue(saved.fire)
            if Toggles.GPOAdaptiveCap then Toggles.GPOAdaptiveCap:SetValue(saved.cap ~= false) end
            Guard.cap, Guard.capUntil = nil, 0
            cybBusy = false
            for _, r in ipairs(results) do
                C.log(string.format('cyborg trial summary: %-76s %s/s, notes %d', r.name, r.rate and string.format('%+.1f', r.rate) or '?', r.notes))
            end
            C.notify('Cyborg trials done. Send me the log: lines starting with "cyborg trial".')
        end)
    end
    G:AddButton({ Text = 'Run Cyborg flight stamina trials', Func = runCyborgTrials,
        Tooltip = 'Hovers 11 studs over the floor (and 24 studs in the last two trials, which abort at the first server note): no flight, game flight, server flight closed, SuppressPassiveStaminaRegen removed on the client, own BodyVelocity after the server flight is closed. Logs stamina every 0.5 s, flyMode and server notes. Results are in the log as "cyborg trial".' })
    G:AddButton({ Text = 'Run hover trial (holds heights 12-40)', Func = runHoverTrial,
        Tooltip = 'Holds a point in the air for 10 s per mover and height, counts server notes, aborts at 2 notes, then applies the mover with the highest clean height and sets the hover cap to it. Stand in open space.' })

    -- Sprint through the game's own Run callback (General Settings > Move)
    Toggles.GPOSprint:OnChanged(function()
        if not GPOMove.setSprint(Toggles.GPOSprint.Value) and Toggles.GPOSprint.Value then
            C.notify('Run callback not found (Backpack.InputCallbacks.Callbacks.Run).')
        end
    end)

    C.onCleanup(function()
        jesusOff()
        GPOMove.setSprint(false)
    end)
end

-- ================================================================
--  BUILDER raid: survive the Law raid (and anything else with rising lava)
--  Dump facts (Universal_7465136166_1796188449): Workspace.Islands["Rose Kingdom"].Factory holds Lava (a MeshPart with a
--  TouchInterest), BossSpawn, FactoryEntrence, factoryArea, FrontDoor, NPCSpawns. The Slime Core itself is not in the
--  dump (it only exists during the raid), so its name is a setting. The rest is generic:
--    * low-HP retreat: rise to 13 above the floor (>15 trips Flight Strike) and Self Repair until healed
--    * lava: parts whose own or parent name contains "lava" set a floor the movement never goes under
--      (the part names are an ASSUMPTION; the log prints the surface height it found so you can check it)
--    * return: you save the door and arena points yourself, and after a respawn it noclips back to them
-- ================================================================
local function buildRaid(C)
    local Options, Toggles, ui, LP, RunService = C.Options, C.Toggles, C.ui, C.LocalPlayer, C.RunService
    local g = ui.farmRaid
    local raid = { door = nil, arena = nil, returning = false, retreating = false, retreatY = nil, lavaNote = -1e9 }
    C.raid = raid

    -- exact paths from the dump (the whole tree is streamed, so each one can be nil until you are close)
    local function factoryModel()
        local isl = workspace:FindFirstChild('Islands')
        local rk = isl and isl:FindFirstChild('Rose Kingdom')
        return rk and rk:FindFirstChild('Factory')
    end
    local function factoryPoint(name)
        local f = factoryModel()
        local part = f and f:FindFirstChild(name)
        return part and part:IsA('BasePart') and C.toPos(part.Position) or nil
    end
    raid.coreStand, raid.coreAim = nil, nil
    -- Saved points survive a rejoin or re-execute: they are written to GPO_raid_points.json in the executor workspace.
    local POINTS_FILE = 'GPO_raid_points.json'
    local POINT_KEYS = { 'door', 'arena', 'coreStand', 'coreAim' }
    function raid.savePoints()
        if type(writefile) ~= 'function' then return false end
        local data = {}
        for _, k in ipairs(POINT_KEYS) do
            local pt = raid[k]
            if pt then data[k] = { x = pt.x, y = pt.y, z = pt.z } end
        end
        local ok = pcall(function() writefile(POINTS_FILE, game:GetService('HttpService'):JSONEncode(data)) end)
        if not ok then C.log('raid points: could not write ' .. POINTS_FILE) end
        return ok
    end
    function raid.loadPoints()
        if type(readfile) ~= 'function' or type(isfile) ~= 'function' then return end
        local okF, exists = pcall(isfile, POINTS_FILE)
        if not okF or not exists then return end
        local ok, data = pcall(function() return game:GetService('HttpService'):JSONDecode(readfile(POINTS_FILE)) end)
        if not ok or type(data) ~= 'table' then C.log('raid points: ' .. POINTS_FILE .. ' unreadable') return end
        for _, k in ipairs(POINT_KEYS) do
            local pt = data[k]
            if type(pt) == 'table' and Pure.validPos(pt) then raid[k] = { x = pt.x, y = pt.y, z = pt.z } end
        end
        C.log('raid points: loaded from ' .. POINTS_FILE)
    end
    -- is a raid running? Lava risen above its resting height, a "LAVA HAS STARTED RISING" note, or live raid targets. Latched
    -- for the session once seen, so a death far from the Factory (no targets streamed in) still counts. Log cd52ede7: with the
    -- toggle on and no raid running, the script crossed the whole map toward BossSpawn through walls and was kicked.
    function raid.isActive(nTargets)
        local f = factoryModel()
        local lava = f and f:FindFirstChild('Lava')
        if lava and lava:IsA('BasePart') then
            local y = lava.Position.Y
            if not raid.lavaBase or y < raid.lavaBase then raid.lavaBase = y end
            -- while the Factory is loaded the answer is live (so the latch drops when the raid has ended); streamed out, it is kept
            raid.wasActive = raid.noteOpen == true or (y > raid.lavaBase + 3) or os.clock() - raid.lavaNote < 1500 or (nTargets or 0) > 0
        elseif os.clock() - raid.lavaNote < 1500 or (nTargets or 0) > 0 then
            raid.wasActive = true
        end
        return raid.wasActive == true
    end
    raid.loadPoints() -- was never called before: saved door/arena/core points were ignored after a re-execute
    -- lava above its resting height right now (covers starting the script in the middle of a raid, when no note was seen)
    function raid.lavaRisen()
        local f = factoryModel()
        local lava = f and f:FindFirstChild('Lava')
        if not (lava and lava:IsA('BasePart')) then return false end
        local y = lava.Position.Y
        if not raid.lavaBase or y < raid.lavaBase then raid.lavaBase = y end
        if raid.ignoreLava then return false end -- the stage is over: the lava stays high after the core dies
        return y > raid.lavaBase + 3
    end
    function raid.doorPoint() return raid.door or factoryPoint('FactoryEntrence') end
    function raid.arenaPoint() return raid.arena or factoryPoint('BossSpawn') end

    -- walk the real map: PathfindingService waypoints (through doors that are open), flown 3 studs above the ground.
    -- No wall is crossed, so no Noclip Detection note. false when there is no path.
    function C.pathTo(goal, alive, timeout) return C.navigate(goal, alive, timeout) end

    g:AddLabel('Law raid farm')
    C.T(g, 'GALawRaid', 'Law raid farm', false,
        'Fights the Slime Core of each stage, then Law, near the Factory. Turn on Raid survival (below) too: it keeps you above Factory.Lava and retreats at low HP.')
    g:AddInput('GPORaidTargets', { Text = 'Raid target names', Default = 'Slime, Core, Law', Placeholder = 'comma separated',
        Tooltip = 'A guess: the real Slime Core name is not in the dumps. Read it off the health bar in the raid and fix it here.' })
    g:AddDivider()
    g:AddLabel('Raid safety')
    g:AddToggle('GPORaidGuard', { Text = 'Raid survival', Default = true,
        Tooltip = 'Low HP: rise to 13 studs above the floor and Self Repair until healed. Lava: never go under the lava surface. Not in the dumps, so unverified in game.' })
    g:AddSlider('GPORaidHP', { Text = 'Retreat below HP %', Default = 35, Min = 10, Max = 90, Rounding = 0 })
    g:AddToggle('GPORaidLava', { Text = 'Stay above lava (finds parts named lava)', Default = true })
    g:AddToggle('GPORaidReturn', { Text = 'Return to the raid after dying', Default = true,
        Tooltip = 'After a respawn: walks the map (pathfinding) to the door, then the arena, and farms resume. Points you saved win; otherwise Factory.FactoryEntrence and Factory.BossSpawn are used. Noclip only if there is no path.' })
    g:AddButton({ Text = 'Save door point here', Func = function()
        local hrp = C.root()
        if hrp then raid.door = C.toPos(hrp.Position) raid.savePoints() C.notify(string.format('Door point saved: %.0f %.0f %.0f', raid.door.x, raid.door.y, raid.door.z)) C.log('raid door saved') end
    end })
    g:AddButton({ Text = 'Save arena point here', Func = function()
        local hrp = C.root()
        if hrp then raid.arena = C.toPos(hrp.Position) raid.savePoints() C.notify(string.format('Arena point saved: %.0f %.0f %.0f', raid.arena.x, raid.arena.y, raid.arena.z)) C.log('raid arena saved') end
    end })
    g:AddButton({ Text = 'Save core STAND point here', Func = function()
        local hrp = C.root()
        if hrp then raid.coreStand = C.toPos(hrp.Position) raid.savePoints() C.notify(string.format('Core stand point saved: %.0f %.0f %.0f', raid.coreStand.x, raid.coreStand.y, raid.coreStand.z)) C.log('raid core stand saved') end
    end })
    g:AddButton({ Text = 'Save core AIM point (my position)', Func = function()
        local hrp = C.root()
        if hrp then raid.coreAim = C.toPos(hrp.Position) raid.savePoints() C.notify(string.format('Core aim point saved: %.0f %.0f %.0f', raid.coreAim.x, raid.coreAim.y, raid.coreAim.z)) C.log('raid core aim saved (position)') end
    end })
    g:AddButton({ Text = 'Save core AIM point (cursor, in 5 s)', Func = function()
        C.notify('Put the cursor on the Slime Core now. Saving in 5 s.')
        task.delay(5, function()
            local hit = LP:GetMouse().Hit
            if hit then
                raid.coreAim = C.toPos(hit.Position)
                raid.savePoints()
                C.notify(string.format('Core aim point saved: %.0f %.0f %.0f', raid.coreAim.x, raid.coreAim.y, raid.coreAim.z))
                C.log('raid core aim saved (cursor)')
            end
        end)
    end })
    g:AddInput('GPORaidIgnore', { Text = 'Never target (quest NPC names)', Default = 'Warren, Jackson, AE10', Placeholder = 'comma separated',
        Tooltip = 'Quest givers near the Factory door. Any name that contains one of these is skipped by the Law raid farm.' })
    g:AddToggle('GPORaidLure', { Text = 'Lure Scientists out from under cover', Default = true, Tooltip = 'A Scientist under a roof or bridge: go to open sky next to it, wait up to 6 s for it to come out, then fight.' })
    g:AddSlider('GPORaidTopWait', { Text = 'Seconds the bottom must be empty before floor 2', Default = 10, Min = 0, Max = 30, Rounding = 0,
        Tooltip = 'Floor 2 enemies are not attacked until no ground or bridge enemy has been seen for this long (they spawn in waves and stream in late).' })
    g:AddSlider('GPORaidGroundSplit', { Text = 'Ground / bridge split (Y)', Default = 150, Min = 80, Max = 220, Rounding = 0,
        Tooltip = 'Enemies at or below this height are the ground floor and are cleared first (ground ~66, bridge ~206).' })
    g:AddSlider('GPORaidFloorSplit', { Text = 'Bridge / floor 2 split (Y)', Default = 250, Min = 100, Max = 400, Rounding = 0,
        Tooltip = 'Scientists at or below this height (ground and the bridge) are cleared before any above it. Logs: ground ~66, bridge ~206, floor 2 ~290.' })
    g:AddSlider('GPORaidRagdollLift', { Text = 'While ragdolled: climb back to (studs over floor)', Default = 30, Min = 10, Max = 36, Rounding = 0,
        Tooltip = 'Devil Fruit moves stun and ragdoll you and you fall next to the enemies. While RagdollTrigger is set during a raid the character is pushed up to this height.' })
    -- Logs b2991b20 / adfa25fc / 1f1f2c63 (about 700 state samples): standing still 20-30 studs over the floor drew 0 Flight Strikes in 40 samples,
    -- 40-50 studs drew one in about every two samples (a strike every ~3 s, kick at 10-12). 60-90 is safe only while a skill (Missile Shower) runs.
    -- So the stationary hover is capped at 34 whatever the slider or a saved config says.
    g:AddSlider('GPORaidHighHover', { Text = 'Hover over Law / Fruit Scientists (studs)', Default = 30, Min = 8, Max = 36, Rounding = 0,
        Tooltip = 'Used for Law and for every target while the raid is in stage 3. Other stages use the usual hover. The hover trial was clean up to about 20 above the floor and noted ("Greater Flight Strike") at 30.' })
    g:AddButton({ Text = 'Log what is near the core (scan)', Func = function() raid.coreScan('button') end })
    g:AddToggle('GPORaidBottomFirst', { Text = 'Bottom floor enemies first', Default = true,
        Tooltip = 'Splits live targets by floor (Factory.floor1 / 2floor heights, or a 14 stud height gap) and clears the bottom floor before going up. The log shows "raid floors: split at Y=...".' })
    g:AddToggle('GPORaidSpot', { Text = 'Shoot the saved core spot when no core is detected', Default = true,
        Tooltip = 'Needs a STAND and an AIM point. With no target found in the Factory, you fly to the stand point and cast your skills at the aim point.' })
    g:AddSlider('GPORaidCoreHP', { Text = 'Treat Factory targets with at least this much max HP as the core', Default = 7500, Min = 1000, Max = 60000, Rounding = 0,
        Tooltip = 'The Slime Core name is not in any dump. In the video its HP bars read 8000, 16000, 24000, 32000. Scientists are far below that. The first big target found is written to the log with its name.' })
    g:AddButton({ Text = 'Return to the raid now', Func = function() C.raidReturn() end })

    -- ---------- recorded route (door -> stairs -> arena) ----------
    -- The Factory's second floor is reached by a staircase only. Instead of trusting the navmesh for that, you walk it once
    -- while recording; the breadcrumbs are saved to GPO_raid_route.json and replayed (forwards to go up, backwards to come down).
    local ROUTE_FILE = 'GPO_raid_route.json'
    raid.route = nil
    function raid.saveRoute()
        if type(writefile) ~= 'function' or not raid.route then return false end
        return pcall(function() writefile(ROUTE_FILE, game:GetService('HttpService'):JSONEncode(raid.route)) end)
    end
    do
        if type(readfile) == 'function' and type(isfile) == 'function' then
            local okF, exists = pcall(isfile, ROUTE_FILE)
            if okF and exists then
                local ok, data = pcall(function() return game:GetService('HttpService'):JSONDecode(readfile(ROUTE_FILE)) end)
                if ok and type(data) == 'table' then
                    local r = {}
                    for _, pt in ipairs(data) do if type(pt) == 'table' and Pure.validPos(pt) then r[#r + 1] = { x = pt.x, y = pt.y, z = pt.z } end end
                    if #r >= 2 then raid.route = r C.log('raid route: loaded ' .. #r .. ' points from ' .. ROUTE_FILE) end
                end
            end
        end
    end
    local recordGen = 0
    g:AddButton({ Text = 'Route: start recording (walk door > stairs > arena)', Func = function()
        recordGen = recordGen + 1
        local mine = recordGen
        local rec = {}
        raid.recording = true
        C.notify('Recording the raid route: walk yourself from the door up the stairs to the arena, then press "stop and save".')
        C.log('raid route: recording started')
        task.spawn(function()
            while raid.recording and recordGen == mine and #rec < 800 do
                local hrp = C.root()
                if hrp then
                    local p = C.toPos(hrp.Position)
                    local last = rec[#rec]
                    if not last or Pure.dist(p, last) >= 3 then rec[#rec + 1] = p end
                end
                task.wait(0.3)
            end
            raid.recordBuf = rec
        end)
        raid.recordBuf = rec
    end })
    g:AddButton({ Text = 'Route: stop and save', Func = function()
        raid.recording = false
        recordGen = recordGen + 1
        local rec = raid.recordBuf
        if not rec or #rec < 4 then return C.notify('Route too short, nothing saved.') end
        raid.route = rec
        local ok = raid.saveRoute()
        C.notify(string.format('Route saved: %d points%s', #rec, ok and '' or ' (could not write the file, kept for this session only)'))
        C.log(string.format('raid route: saved %d points (%s -> %s)', #rec, string.format('%.0f %.0f %.0f', rec[1].x, rec[1].y, rec[1].z),
            string.format('%.0f %.0f %.0f', rec[#rec].x, rec[#rec].y, rec[#rec].z)))
    end })
    -- walk the recorded route from the closest breadcrumb to its end (toEnd = true, up) or to its start (false, down).
    -- false when there is no route, you are more than 60 studs from every breadcrumb, or a leg fails twice.
    function raid.walkRoute(alive, toEnd, targetPos)
        local r = raid.route
        if not r or #r < 2 then return false end
        local hrp = C.root()
        if not hrp then return false end
        local here = C.toPos(hrp.Position)
        local bi, bd = 1, math.huge
        for i, pt in ipairs(r) do
            local d = Pure.dist(here, pt)
            if d < bd then bi, bd = i, d end
        end
        if bd > 60 then C.log(string.format('raid route: %.0f studs from the nearest breadcrumb, not used', bd)) return false end
        local endIdx = toEnd and #r or 1
        if targetPos then
            -- Log 2a34c3f4: the nearest crumb in 3D to a floor-2 target was on the core, 150 studs above it, and the walk
            -- overshot to Y 477. Prefer crumbs on the target's own level (within 30 studs of its height), nearest sideways.
            local ed = math.huge
            for j, pt in ipairs(r) do
                if math.abs(pt.y - targetPos.y) <= 30 then
                    local d = math.sqrt((pt.x - targetPos.x) ^ 2 + (pt.z - targetPos.z) ^ 2)
                    if d < ed then endIdx, ed = j, d end
                end
            end
            if ed == math.huge then
                for j, pt in ipairs(r) do
                    local d = Pure.dist(targetPos, pt)
                    if d < ed then endIdx, ed = j, d end
                end
            end
            toEnd = endIdx >= bi
        end
        if endIdx == bi then return true end
        C.log(string.format('raid route: replaying %s from breadcrumb %d to %d of %d', toEnd and 'up' or 'down', bi, endIdx, #r))
        -- A plain replay: every crumb in order, exactly where you stood, no shortcuts, no pathfinding, no noclip. Log 2a34c3f4:
        -- the shortcut walker cut corners through Factory.structure and the server counted 12 "OverlapHead Noclip Detection"
        -- notes in 37 s before kicking. Your own walk was collision-free, so the crumbs are too.
        local speed = math.min(optv('GPOSpeed', 44), 60)
        local i, step = bi, toEnd and 1 or -1
        while alive() and ((toEnd and i <= endIdx) or (not toEnd and i >= endIdx)) do
            local pt = r[i]
            local legEnd = os.clock() + 3
            while alive() and os.clock() < legEnd do
                if os.clock() < (C.acHoldUntil or 0) then task.wait(0.1) legEnd = legEnd + 0.1 -- a check note just fired: stand still
                else
                    local h2 = C.root()
                    if not h2 then return false end
                    local dt = RunService.Heartbeat:Wait()
                    local pos = C.toPos(h2.Position)
                    -- Log 14dea576: the character floats ~4.4 studs over the crumb's height, a 3D arrival test never passed and every
                    -- crumb cost its whole timeout ("inching", 33 s to cross the first 40 studs). Sideways distance decides.
                    if math.sqrt((pos.x - pt.x) ^ 2 + (pos.z - pt.z) ^ 2) <= 3.5 and math.abs(pos.y - pt.y) <= 9 then break end
                    local np = GPOSafe.step(pos, { x = pt.x, y = pt.y + 2, z = pt.z }, speed, dt)
                    if not C.placeAt(np, nil) then return false end
                end
            end
            i = i + step
        end
        return alive()
    end

    -- ---------- noclip (client): parts of the character stop colliding ----------
    local noclipConn, noclipPS
    -- Log cd52ede7: every noclip step through a wall made the server note "OverlapHead Noclip Detection" about every 0.35 s,
    -- AntiCheatTriggers climbed 1..17 in under a minute and the 17th was followed by DisconnectLuaKick. Automation therefore may
    -- only noclip while the counter is low and no such note was seen recently; one note switches noclip off and bans it for a while.
    C.noclipBanUntil = -1e9
    function C.noclipAllowed()
        if os.clock() < C.noclipBanUntil then return false, 'banned after a Noclip Detection note' end
        local char = C.character()
        local ac = char and tonumber(char:GetAttribute('AntiCheatTriggers')) or 0
        local maxAc = optv('GPONoclipMaxAC', 6)
        if ac >= maxAc then return false, string.format('AntiCheatTriggers is %d (limit %d)', ac, maxAc) end
        return true
    end
    function C.setNoclip(on, force)
        if on and not noclipConn and not force then
            local okNc, why = C.noclipAllowed()
            if not okNc then
                if os.clock() - (C.noclipRefusedAt or -1e9) > 10 then C.noclipRefusedAt = os.clock() C.log('noclip refused: ' .. why) end
                return false
            end
        end
        -- Log of the Law raid: noclip crossing never moved the character down through a floor, because the Humanoid keeps standing
        -- on parts it can raycast (state Running, velocity -80, position unchanged). PlatformStand switches that off while crossing.
        local hum = C.humanoid()
        if on and not noclipConn then
            if hum then noclipPS = hum.PlatformStand hum.PlatformStand = true end
            C.noclipOn = true
            C.log('noclip ON (PlatformStand set so floors do not hold you)')
            noclipConn = RunService.Stepped:Connect(function()
                local char = C.character()
                if not char then return end
                for _, d in ipairs(char:GetDescendants()) do
                    if d:IsA('BasePart') and d.CanCollide then d.CanCollide = false end
                end
            end)
        elseif not on and noclipConn then
            noclipConn:Disconnect()
            noclipConn = nil
            if hum and noclipPS ~= nil and os.clock() >= C.skillBusyUntil then hum.PlatformStand = noclipPS end
            noclipPS = nil
            C.noclipOn = false
            C.log('noclip OFF')
        end
        return true
    end
    ui.moveTools:AddToggle('GPONoclip', { Text = 'Noclip (client)', Default = false,
        Tooltip = 'The server has a "Noclip Detection" note and kicked a run after 17 of them; the script switches it off at the first note.',
        Callback = function(v) C.setNoclip(v, true) end })
    ui.moveTools:AddSlider('GPOACStop', { Text = 'Stop every farm at AntiCheatTriggers', Default = 6, Min = 4, Max = 16, Rounding = 0,
        Tooltip = 'Kicks (DisconnectLuaKick) came after 17, 12 and (log 340a2876) 8 triggers. At this count every farm switches off, except the Juzo farm, which resets the character.' })
    ui.moveTools:AddToggle('GPOACReset', { Text = 'Juzo farm: reset character instead of stopping at the AC limit', Default = true,
        Tooltip = 'At the AntiCheatTriggers limit the Juzo farm kills the character (the counter resets on respawn) and carries on from Impel Down, instead of switching off.' })
    ui.moveTools:AddSlider('GPONoclipMaxAC', { Text = 'Automatic noclip allowed below AntiCheatTriggers', Default = 6, Min = 1, Max = 16, Rounding = 0,
        Tooltip = 'The automatic noclip (pathing last resort, return after death) refuses once the character attribute AntiCheatTriggers reaches this.' })

    -- ---------- lava floor ----------
    local scanning = false
    local function scanLava()
        local fac = factoryModel()
        local lavaPart = fac and fac:FindFirstChild('Lava')
        if lavaPart and lavaPart:IsA('BasePart') then -- the exact part from the dump: Factory.Lava
            local top = lavaPart.Position.Y + lavaPart.Size.Y / 2
            local was = Guard.minY
            Guard.minY = top + 12
            if not was or math.abs(was - Guard.minY) > 2 then C.log(string.format('Factory.Lava top at Y=%.1f; floor set to %.1f', top, Guard.minY)) end
            return
        end
        if scanning then return end
        scanning = true
        task.spawn(function()
            local top, n = nil, 0
            for _, d in ipairs(workspace:GetDescendants()) do
                n = n + 1
                if n % 4000 == 0 then task.wait() end
                if d:IsA('BasePart') and d.Size.X > 15 and d.Size.Z > 15 then
                    local nm = d.Name:lower()
                    local pn = d.Parent and d.Parent.Name:lower() or ''
                    if nm:find('lava', 1, true) or pn:find('lava', 1, true) then
                        local y = d.Position.Y + d.Size.Y / 2
                        if not top or y > top then top = y end
                    end
                end
            end
            local was = Guard.minY
            Guard.minY = top and (top + 12) or nil
            if top and (not was or math.abs(was - (top + 12)) > 2) then
                C.log(string.format('lava surface found at Y=%.1f; floor set to %.1f', top, top + 12))
            elseif not top and was then
                C.log('no lava parts found any more; floor cleared')
            end
            scanning = false
        end)
    end

    local scanAt, healAt = 0, 0
    C.onHeartbeat(function(dt)
        local on = Toggles.GPORaidGuard.Value
        if not on then
            if raid.retreating then raid.retreating = false end
            Guard.minY = nil
            return
        end
        local now = os.clock()
        if Toggles.GPORaidLava.Value and not raid.ignoreLava then
            local gap = (now - raid.lavaNote < 90) and 1 or 4
            if now >= scanAt then scanAt = now + gap scanLava() end
        else
            Guard.minY = nil
        end
        -- Log 620a6b3a: after dying, the returning walk was clamped above the (rising) lava top, 28 studs over the floor: 8 Greater Flight
        -- Strikes and a kick. Walking back from the spawn there is no lava to avoid.
        if raid.returning or raid.holdOutside or raid.ignoreLava then Guard.minY = nil end
        -- Log f507e200: after the 3-deaths give-up the lava clamp (minY = lava top + 12, lava rising to 470) stayed on at the CAFE, 1000 studs
        -- from the Factory: it lifted the character to 200 studs over the floor and held it there for 2 hours (AntiCheatTriggers 12, a storm of
        -- "OverlapHead Noclip Detection" from the lift into buildings). The clamp only belongs to a character inside the Factory.
        if Guard.minY then
            local h0, area = C.root(), factoryPoint('factoryArea')
            if h0 and area then
                local p0 = C.toPos(h0.Position)
                local outside = math.sqrt((p0.x - area.x) ^ 2 + (p0.z - area.z) ^ 2) > 650
                local door = raid.doorPoint()
                if door and math.sqrt((p0.x - door.x) ^ 2 + (p0.z - door.z) ^ 2) <= 60 and p0.y < door.y + 40 then outside = true end
                if outside then Guard.minY = nil end
            end
        end
        local hrp, hum = C.root(), C.humanoid()
        if not hrp or not hum or hum.Health <= 0 or raid.returning then return end
        local frac = Pure.healthFraction(hum.Health, hum.MaxHealth) or 1
        local limit = Options.GPORaidHP.Value / 100
        if not raid.retreating and frac < limit and now >= (raid.retreatCoolUntil or 0) and not C.drowning and Toggles.GALawRaid and Toggles.GALawRaid.Value then
            raid.retreating = true
            -- the server flags "Greater Flight Strike ... Distance from Floor: >15" (a few are survivable, dying is not): climb well above the enemies
            local floorY = GPOSafe.floorY(C.toPos(hrp.Position))
            raid.retreatY = (floorY and floorY + 14) or (hrp.Position.Y + 14)
            raid.retreatStartAt = now
            -- Log b2991b20: 60 over the floor did not keep the Scientists off (they hit at 1 stud up there) and standing still that high cost 3
            -- Flight Strikes in 70 s; the retreat is capped at 12 s and stays under the 15-stud flag.
            C.log(string.format('raid retreat: HP %.0f%%, moving to Y=%.0f', frac * 100, raid.retreatY))
        elseif raid.retreating and (frac >= math.max(limit + 0.2, 0.8) or now - (raid.retreatStartAt or now) > 12
            or not (Toggles.GALawRaid and Toggles.GALawRaid.Value)
            or (tonumber(C.character() and C.character():GetAttribute('AntiCheatTriggers')) or 0) >= 8) then
            raid.retreating = false
            raid.retreatCoolUntil = now + 25 -- no endless retreat: fight on for a while before the next one
            C.log(string.format('raid retreat over: HP %d%%, %.0f s', math.floor(frac * 100), now - (raid.retreatStartAt or now)))
        end
        -- Log e4f104cc: "gripped" is the execution of a knocked (HP ~0) character. Record every knock with who is next to you.
        if hum.Health <= 5 and now - (raid.knockLoggedAt or -1e9) > 15 then
            raid.knockLoggedAt = now
            local here, bits = C.toPos(hrp.Position), {}
            local okM, mobs = pcall(C.liveMobs, nil)
            if okM and type(mobs) == 'table' then
                table.sort(mobs, function(a, b) return Pure.dist(a.pos, here) < Pure.dist(b.pos, here) end)
                for i = 1, math.min(4, #mobs) do bits[#bits + 1] = string.format('%s d=%.0f', mobs[i].name, Pure.dist(here, mobs[i].pos)) end
            end
            C.log(string.format('KNOCKED: HP %d at (%.0f, %.0f, %.0f), %.0f above the floor | nearest: %s', hum.Health, here.x, here.y, here.z,
                here.y - (GPOSafe.floorY(here) or here.y), table.concat(bits, '; ')))
        end
        local below = Guard.minY and hrp.Position.Y < Guard.minY - 2
        if raid.retreating or below then
            local targetY = raid.retreating and raid.retreatY or (Guard.minY + 10)
            if Guard.minY and targetY < Guard.minY then targetY = Guard.minY + 10 end
            local vy = math.clamp((targetY - hrp.Position.Y) * 4, -20, 70)
            hrp.AssemblyLinearVelocity = Vector3.new(0, vy, 0)
            GPOMove.velAt = now
            GPOMove.pulse(Vector3.new(0, 1, 0))
            if raid.retreating and now >= healAt then
                healAt = now + 2
                if C.castByName('Self Repair') then C.log('raid retreat: Self Repair started') end
            end
        end
    end)

    -- Log e4f104cc + user: the Devil Fruit Scientists' long-range moves stun and ragdoll you (attribute RagdollTrigger = true, humanoid
    -- Physics, the server hands out FlyBypass/NoclipBypass at that moment), you drop to the floor next to the enemies, get knocked and
    -- executed. While ragdolled during a raid we push upward every frame, back toward the fight height, and log it.
    do
        local ragLoggedAt = -1e9
        C.onHeartbeat(function()
            if C.unloaded or raid.returning then return end
            if not (raid.noteOpen or raid.between == false and raid.lavaRisen()) then return end
            local ch, hrp, hum = C.character(), C.root(), C.humanoid()
            if not ch or not hrp or not hum or hum.Health <= 0 then return end
            if ch:GetAttribute('RagdollTrigger') ~= true then return end
            local floorY = GPOSafe.floorY(C.toPos(hrp.Position))
            local want = math.min(optv('GPORaidRagdollLift', 30), 34)
            if not floorY or hrp.Position.Y - floorY >= want then return end
            local v = hrp.AssemblyLinearVelocity
            hrp.AssemblyLinearVelocity = Vector3.new(v.X * 0.5, 45, v.Z * 0.5)
            GPOMove.velAt = os.clock()
            if os.clock() - ragLoggedAt > 3 then
                ragLoggedAt = os.clock()
                C.log(string.format('ragdoll recovery: stunned %.0f above the floor, pushing up to %d', hrp.Position.Y - floorY, want))
            end
        end)
    end

    -- ---------- return after dying ----------
    local returnGen = 0
    function C.raidReturn()
        if not raid.doorPoint() and not raid.arenaPoint() then
            return C.notify('No door or arena point: save them, or be close enough to the Factory for it to load.')
        end
        if not (raid.noteOpen or raid.between or raid.isActive(0)) then
            return C.log('raid return: skipped, no raid has been seen running this session')
        end
        -- Log e4f104cc: after "filled with lava" the return still walked the route into the flooded Factory (Greater Flight Strikes, kick).
        if raid.ignoreLava and not raid.noteOpen and not raid.between then
            return C.log('raid return: skipped, the raid is over (lava filled it or the last core fell); waiting at the door instead')
        end
        do
            local now = os.clock()
            raid.returnTimes = raid.returnTimes or {}
            local keep = {}
            for _, t in ipairs(raid.returnTimes) do if now - t < 200 then keep[#keep + 1] = t end end
            keep[#keep + 1] = now
            raid.returnTimes = keep
            if #keep >= 3 then
                raid.holdOutside = true
                C.log(string.format('raid return: %d returns in 200 s, each ended dead: not going back in, waiting at the door for the next raid', #keep))
                C.notify('Law raid: died 3 times in a row, waiting outside for the next raid.')
                if C.webhook then C.webhook('raid', 'Law raid: died 3 times in a row, waiting outside for the next raid.') end
                return
            end
        end
        returnGen = returnGen + 1
        local mine, travel = returnGen, C.travelGen
        raid.returning = true
        task.spawn(function()
            C.log('raid return: started')
            if C.webhook then C.webhook('raid', 'Law raid: you died, walking back to the raid.') end
            task.wait(1.5) -- let the respawn settle
            local userNoclip = Toggles.GPONoclip.Value
            local function alive() return returnGen == mine and C.travelGen == travel and raid.returning end
            for pi, pt in ipairs({ raid.doorPoint(), raid.arenaPoint() }) do
                if pi == 2 and raid.route and alive() then
                    if raid.walkRoute(alive, true) then break end
                end
                if pt and alive() then
                    -- the real map first (no wall crossed); only if there is no path, cross walls with noclip
                    if not C.pathTo(pt, alive, 90) and alive() then
                        if C.setNoclip(true) then
                            C.log('raid return: no walkable path, crossing with noclip')
                            C.glideTo(pt, alive, 60)
                            if not userNoclip then C.setNoclip(false) end
                        else
                            C.log('raid return: no walkable path and noclip is not allowed, stopping here')
                            break
                        end
                    end
                end
            end
            if returnGen == mine then raid.returning = false end
            C.log('raid return: finished')
            if C.webhook then C.webhook('raid', 'Law raid: back at the raid.') end
        end)
    end
    C.conns[#C.conns + 1] = LP.CharacterAdded:Connect(function()
        if Toggles.GPORaidReturn.Value and (raid.doorPoint() or raid.arenaPoint()) then
            raid.retreating = false
            C.raidReturn()
        end
    end)

    -- ---------- Law raid farm ----------
    -- Each stage has a Slime Core (HP grows per stage: 8000 / 16000 / 24000 / 32000 on the video), then Law. The Slime Core
    -- name is not in the dump, so the target names are a setting; anything whose name contains one of them counts.
    -- live raid targets inside the Factory: names from the setting, Scientists and Law, and anything with at least the big-HP
    -- threshold (the Slime Core). Returns all of them and the Scientists alone (they make the core vulnerable, so they go first).
    -- Which Y separates the Factory's two floors. Factory.floor1 and Factory["2floor"] (dump) give it directly; if either is
    -- missing, a gap of at least 14 studs between the lowest and highest live target splits them. nil = one floor.
    local function partY(name)
        local f = factoryModel()
        local o = f and f:FindFirstChild(name)
        if not o then return nil end
        if o:IsA('BasePart') then return o.Position.Y end
        local ok, y = pcall(function() local cf = o:GetBoundingBox() return cf.Position.Y end)
        return ok and y or nil
    end
    function raid.floorSplit(live, area)
        local y1, y2 = partY('floor1'), partY('2floor')
        local thr
        if y1 and y2 and math.abs(y2 - y1) > 8 then thr = (y1 + y2) / 2 end
        if not thr then
            local lo, hi = math.huge, -math.huge
            for _, m in ipairs(live) do
                if not area or math.sqrt((m.pos.x-area.x)^2 + (m.pos.z-area.z)^2) <= 450 then lo, hi = math.min(lo, m.pos.y), math.max(hi, m.pos.y) end
            end
            if hi - lo >= 14 then thr = (hi + lo) / 2 end
        end
        if thr and raid.floorLogged ~= math.floor(thr) then
            raid.floorLogged = math.floor(thr)
            C.log(string.format('raid floors: split at Y=%.1f (floor1=%s, 2floor=%s)', thr, tostring(y1), tostring(y2)))
        end
        return thr
    end
    local function raidTargets()
        local area = factoryPoint('factoryArea')
        local pats = Pure.splitList(Options.GPORaidTargets.Value)
        for _, p in ipairs(CFG.FACTORY_PATTERNS) do pats[#pats + 1] = p end
        local bigHP = optv('GPORaidCoreHP', 7500)
        local list, sci = {}, {}
        -- Log 3a69d8e3: stage-1 Scientists stood on the ground floor (Y~66) while the player was at the core (Y~454), the 80 stud
        -- band dropped all of them, and the farm sat on targets=0 for the whole stage. With a recorded route the levels are reachable.
        local live = C.liveMobs(nil)
        if not raid.route then live = C.bandFilter(live) end
        local thr = raid.floorSplit(live, area)
        raid.lastSplit = thr
        for _, m in ipairs(live) do
            m.floor = (thr and m.pos.y > thr) and 'top' or 'bottom'
            if not area or math.sqrt((m.pos.x-area.x)^2 + (m.pos.z-area.z)^2) <= 450 then -- only inside the Factory
                local big = m.hum.MaxHealth >= bigHP
                if big and not raid.bigSeen then
                    raid.bigSeen = true
                    C.log(string.format('raid: big target "%s" maxHP %.0f at %.0f %.0f %.0f', m.name, m.hum.MaxHealth, m.pos.x, m.pos.y, m.pos.z))
                end
                -- Log 14dea576: two ground-floor units were never targeted although Mob ESP (every Humanoid in workspace.NPCs)
                -- showed them. Only names containing Scientist/Law/Slime/Core matched. Inside the Factory, every live Humanoid
                -- counts now; unknown names are treated like Scientists and logged once.
                local lname = m.name:lower()
                local isLawName = lname:find('law', 1, true) ~= nil or lname:find('trafalgar', 1, true) ~= nil
                -- Warren is the quest giver who stands outside, at the door start: never an enemy (by name, and anything that is
                -- not a Scientist/Law standing within 25 studs of the door)
                local doorPt = raid.doorPoint()
                local ignoreNames = Pure.splitList(Options.GPORaidIgnore and Options.GPORaidIgnore.Value or 'Warren, Jackson, AE10')
                local isWarren = Pure.matchesAny(m.name, ignoreNames)
                    or (doorPt and not isLawName and not lname:find('scientist', 1, true) and Pure.dist(m.pos, doorPt) <= 25)
                if isWarren then
                    -- skipped
                elseif big and not isLawName and not lname:find('scientist', 1, true) then
                    list[#list + 1] = m -- a big-HP target that is not Law: the core-like one
                else
                    list[#list + 1] = m
                    if not isLawName then
                        sci[#sci + 1] = m
                        if not lname:find('scientist', 1, true) and not (raid.unknownLogged and raid.unknownLogged[m.name]) then
                            raid.unknownLogged = raid.unknownLogged or {}
                            raid.unknownLogged[m.name] = true
                            C.log(string.format('raid: counting "%s" (not named Scientist) as a Scientist-class enemy, hp %.0f at %.0f %.0f %.0f', m.name, m.hum.MaxHealth, m.pos.x, m.pos.y, m.pos.z))
                        end
                    end
                end
            end
        end
        -- bottom floor first: a second floor above the first cannot be reached cleanly while enemies below are still shooting
        -- Levels (your words): ground floor (Y~66) first, then the bridge (bottom floor, near floor 2, Y~206), then floor 2 (Y~290).
        -- Only the lowest level that still has a live enemy is kept (Law always is). Splits are sliders.
        if tog('GPORaidBottomFirst', true) then
            local gsplit, bsplit = optv('GPORaidGroundSplit', 150), optv('GPORaidFloorSplit', 250)
            local function tier(y) return y <= gsplit and 1 or (y <= bsplit and 2 or 3) end
            local base = #sci > 0 and sci or list
            local low = 4
            for _, m in ipairs(base) do low = math.min(low, tier(m.pos.y)) end
            if low <= 2 then raid.lowSeenAt = os.clock() end
            if low <= 3 then
                local nl, ns = {}, {}
                for _, m in ipairs(list) do if tier(m.pos.y) <= low or m.name:lower():find('law', 1, true) then nl[#nl + 1] = m end end
                for _, m in ipairs(sci) do if tier(m.pos.y) <= low then ns[#ns + 1] = m end end
                list, sci = nl, ns
                if raid.tierLogged ~= low then raid.tierLogged = low C.log('raid: clearing level ' .. ({ 'ground', 'bridge', 'floor 2' })[low]) end
            end
        end
        return list, sci
    end
    -- Order inside a stage (your notes): Scientists first (they make the Core vulnerable and keep spawning), then at alert level 4
    -- Law (he must die before the Core can be damaged), then the Slime Core. Stage = Core max HP / 8000 (8000, 16000, 24000,
    -- 32000 on the video; the dumps do not give the Core's name or HP), and 4 as soon as a target named Law/Trafalgar is live.
    local function isLaw(m) local n = m.name:lower() return n:find('law', 1, true) ~= nil or n:find('trafalgar', 1, true) ~= nil end
    local function isSci(m) return m.name:lower():find('scientist', 1, true) ~= nil end
    function raid.pool(list, sci)
        local law, core = {}, {}
        for _, m in ipairs(list) do
            if isLaw(m) then law[#law + 1] = m elseif not isSci(m) then core[#core + 1] = m end
        end
        -- Law first: Scientists keep spawning in his stage and the core cannot be damaged while he lives
        if #law > 0 then return law, 'law' end
        if #sci > 0 then return sci, 'scientists' end
        if #core > 0 then return core, 'core' end
        return list, 'other'
    end
    -- The raid announces itself (log 3a69d8e3): these server notes are the authoritative stage markers.
    -- Log 9aa7951d: after the core dies the game sets the character attribute TPBypass (the door position) and corrects the
    -- position, but our height stayed at Y 492 ("Too far from YAxis.TPBTooFar2 Mag:415", ac 8). We apply the game's own
    -- teleport target ourselves, only within 8 s of a "destroyed" or "lava" note, so we stand where the server expects us.
    local function watchTeleport(ch)
        if not ch then return end
        C.conns[#C.conns + 1] = ch:GetAttributeChangedSignal('TPBypass'):Connect(function()
            local v = ch:GetAttribute('TPBypass')
            if v == nil or os.clock() - (raid.destroyedAt or -1e9) > 8 then return end
            local x, y, z
            if typeof(v) == 'Vector3' then x, y, z = v.X, v.Y, v.Z -- log 6222557f: the attribute is a Vector3, not a string
            elseif type(v) == 'string' then
                x, y, z = v:match('(%-?[%d%.]+), (%-?[%d%.]+), (%-?[%d%.]+)')
                x, y, z = tonumber(x), tonumber(y), tonumber(z)
            end
            if not (x and y and z) then C.log('raid: TPBypass could not be parsed: ' .. tostring(v)) return end
            -- The game teleports X/Z but our Y was kept by our own hold in the logs; check shortly after the game's own move and
            -- only correct what is still wrong, so the game stays in charge of the teleport.
            task.delay(0.35, function()
                local hrp = C.root()
                if not hrp then return end
                local far = (Vector3.new(hrp.Position.X, hrp.Position.Y, hrp.Position.Z) - Vector3.new(x, y, z)).Magnitude
                if far > 12 then
                    hrp.AssemblyLinearVelocity = Vector3.new(0, 0, 0)
                    hrp.CFrame = CFrame.new(x, y, z)
                    C.log(string.format('raid: still %.0f studs from the server teleport target, placed at (%.1f, %.1f, %.1f)', far, x, y, z))
                else
                    C.log(string.format('raid: the game teleport landed (%.0f studs from its target), not touched', far))
                end
            end)
        end)
    end
    -- Log e4f104cc: right after the door (and while retreating) the character got a "gripped"/"gripweld" BoolValue, sat in FallingDown with
    -- an upward velocity but did not move, and drowned. Who holds you is not known: log the nearest live enemies each time.
    local function watchGrip(ch)
        if not ch then return end
        C.conns[#C.conns + 1] = ch.ChildAdded:Connect(function(c)
            if c.Name ~= 'gripped' and c.Name ~= 'gripweld' then return end
            local hrp = C.root()
            local bits = {}
            if hrp then
                local here = C.toPos(hrp.Position)
                local ok, mobs = pcall(C.liveMobs, nil)
                if ok and type(mobs) == 'table' then
                    table.sort(mobs, function(a, b) return Pure.dist(a.pos, here) < Pure.dist(b.pos, here) end)
                    for i = 1, math.min(4, #mobs) do bits[#bits + 1] = string.format('%s d=%.0f hp=%d', mobs[i].name, Pure.dist(here, mobs[i].pos), mobs[i].hum.Health) end
                end
                C.log(string.format('GRIPPED (%s) at (%.1f, %.1f, %.1f) | nearest: %s', c.Name, here.x, here.y, here.z, #bits > 0 and table.concat(bits, '; ') or 'none loaded'))
            end
        end)
    end
    watchGrip(C.character())
    C.conns[#C.conns + 1] = C.LocalPlayer.CharacterAdded:Connect(function(ch) watchGrip(ch) end)
    watchTeleport(C.character())
    C.conns[#C.conns + 1] = C.LocalPlayer.CharacterAdded:Connect(function(ch) watchTeleport(ch) end)

    function raid.onNote(text)
        local t = text:lower()
        local function stage(n, why)
            raid.stage, raid.wasActive, raid.coreVulnerable, raid.noteOpen, raid.between, raid.scoutIdx, raid.bottomCheckedAt, raid.ignoreLava = n, true, false, true, false, 0, nil, false
            raid.waveSeenAt = nil
            if n == 1 then raid.holdOutside, raid.returnTimes = false, {} end
            raid.lowSeenAt = os.clock() -- a new stage: hold the top floor back for a few seconds while the bottom spawns and streams in
            C.log(string.format('raid stage: %d (%s)', n, why))
            if C.webhook then C.webhook('raid', string.format('Law raid: stage %d (%s)', n, why)) end
        end
        if t:find('factory has opened', 1, true) then stage(1, 'factory opened')
        elseif t:find('refortified', 1, true) then stage(2, 'scientists refortified the core')
        elseif t:find('sped up the lava', 1, true) then stage(3, 'lava sped up, devil fruit scientists')
        elseif t:find('higher up', 1, true) then stage(4, 'Law arrived')
        elseif t:find('has become vulnerable', 1, true) then
            raid.coreVulnerable = true
            C.log('raid: the slime core is now vulnerable (second floor)')
            if C.webhook then C.webhook('raid', 'Law raid: the slime core is vulnerable') end
            task.spawn(function() task.wait(0.5) raid.coreScan('core vulnerable note') end)
        elseif t:find('successfully destroyed', 1, true) then
            local finished = raid.stage == 4
            raid.coreVulnerable, raid.wasActive, raid.noteOpen = false, false, false
            raid.between = not finished -- stages 1-3: the next stage starts by itself; stage 4: the raid is over
            -- Log 3a69d8e3 / 14dea576: the SERVER now teleports you to the door (attribute TPBypass = the door position). Stop all of
            -- our movement so we do not hold our old height or fight the teleport (the log shows door x/z at Y 484, then a kick).
            raid.ignoreLava, raid.destroyedAt = true, os.clock()
            C.acHoldUntil = os.clock() + 4
            GPOMove.velAt = 0
            C.log('raid: stage ' .. tostring(raid.stage) .. ' cleared, the slime core was destroyed' .. (finished and ' (raid complete, back outside the door)' or ''))
            if finished then raid.stage = nil end
            if C.webhookReward then C.webhookReward('Law raid: stage ' .. tostring(raid.stage) .. ' cleared') end
        elseif t:find('filled with lava', 1, true) then
            raid.coreVulnerable, raid.wasActive, raid.noteOpen, raid.between, raid.stage = false, false, false, false, nil
            raid.ignoreLava, raid.destroyedAt = true, os.clock()
            C.acHoldUntil = os.clock() + 4
            C.log('raid: FAILED, the factory filled with lava (stage ' .. tostring(raid.stage) .. ')')
            if C.webhook then C.webhook('raid', 'Law raid: failed, the factory filled with lava') end
        elseif t:find('critical state', 1, true) then
            C.log('raid: critical state reached (lava)')
        end
    end
    -- The Slime Core never showed up as a Humanoid target (log 3a69d8e3: no "big target" line, targets=0 at the core). This lists
    -- what sits near you and near the saved aim point inside the Factory: names, classes, positions and any health values,
    -- so its real name and type can be read off the next log. Runs on the "vulnerable" note, or from the button.
    function raid.coreScan(why)
        local f = factoryModel()
        local hrp = C.root()
        if not f or not hrp then return C.log('core scan (' .. why .. '): no Factory loaded or no character') end
        local origin = raid.coreAim or C.toPos(hrp.Position)
        local n, seen = 0, 0
        C.log(string.format('core scan (%s): around %.0f %.0f %.0f', why, origin.x, origin.y, origin.z))
        for _, d in ipairs(f:GetDescendants()) do
            seen = seen + 1
            if n >= 40 then break end
            local pos
            if d:IsA('BasePart') then pos = d.Position elseif d:IsA('Model') then local ok, cf = pcall(function() return d:GetPivot() end) if ok then pos = cf.Position end end
            if pos and Pure.dist(C.toPos(pos), origin) <= 90 then
                local nm = d.Name:lower()
                local hum = d:IsA('Model') and d:FindFirstChildOfClass('Humanoid')
                local attrs = {}
                for k, v in pairs(d:GetAttributes()) do if type(v) == 'number' or type(v) == 'string' or type(v) == 'boolean' then attrs[#attrs + 1] = k .. '=' .. tostring(v) end end
                local hv = d:IsA('NumberValue') or d:IsA('IntValue')
                if hum or hv or nm:find('core') or nm:find('slime') or nm:find('heart') or #attrs > 0 then
                    n = n + 1
                    C.log(string.format('core scan: %s [%s] at %.0f %.0f %.0f%s%s', d:GetFullName():gsub('^Workspace%.Islands%.Rose Kingdom%.', ''), d.ClassName, pos.x, pos.y, pos.z,
                        hum and string.format(' hum=%d/%d', hum.Health, hum.MaxHealth) or '', #attrs > 0 and (' attrs: ' .. table.concat(attrs, ',', 1, math.min(#attrs, 8))) or ''))
                end
            end
        end
        C.log(string.format('core scan: %d entries listed of %d factory descendants', n, seen))
    end
    -- StreamingEnabled hides Scientists far from you (log 2a34c3f4: the last ground-floor unit was never seen from floor 2).
    -- While a raid runs, ask the engine to stream the Factory's three levels around fixed points every 4 s, from wherever you are.
    -- Anchors: runtime positions of Scientists seen in logs 3a69d8e3, e480f02a, 2a34c3f4 (ground ~66, bridge ~206, floor 2 ~290).
    local STREAM_ANCHORS = { { x = 8800, y = 70, z = 11780 }, { x = 8650, y = 206, z = 11900 }, { x = 8720, y = 290, z = 11850 } }
    function raid.refreshStream()
        if raid.streaming or os.clock() - (raid.streamAt or -1e9) < 4 then return end
        if not (raid.noteOpen or raid.between or raid.lavaRisen()) then return end
        raid.streaming, raid.streamAt = true, os.clock()
        task.spawn(function()
            for _, a in ipairs(STREAM_ANCHORS) do C.streamAround(a, 2) end
            raid.streaming = false
        end)
    end
    function raid.trackStage(list)
        local stage, hp
        for _, m in ipairs(list) do
            if isLaw(m) then stage = 4 break end
            if not isSci(m) and m.hum.MaxHealth >= optv('GPORaidCoreHP', 7500) then hp = math.max(hp or 0, m.hum.MaxHealth) end
        end
        if not stage and hp then stage = math.clamp(math.floor(hp / 8000 + 0.5), 1, 4) end
        if stage and not raid.stage then
            C.log(string.format('raid stage: %s -> %d (core max HP %s)', tostring(raid.stage), stage, tostring(hp)))
            if C.webhook then C.webhook('raid', 'Law raid: stage ' .. stage) end
            raid.stage = stage
        end
        -- Log 620a6b3a: the Devil Fruit Scientists were alive ~15 s before the stage-3 note. Their name says it already.
        if (raid.stage or 0) < 3 then
            -- every loaded Humanoid counts here, not only the tier being fought: a Devil Fruit Scientist on another level still means stage 3
            local okM, dfs = pcall(C.liveMobs, { 'devil fruit' })
            local first = okM and type(dfs) == 'table' and dfs[1]
            if first then
                C.log(string.format('raid stage: %s -> 3 (a "%s" is alive)', tostring(raid.stage), first.name))
                raid.stage = 3
            end
        end
        return raid.stage
    end
    -- one log line describing the raid: where you are against the lava, door, arena and core spot, and the nearest targets
    function raid.describe()
        local hrp = C.root()
        local here = hrp and C.toPos(hrp.Position)
        local parts = {}
        local f = factoryModel()
        local lava = f and f:FindFirstChild('Lava')
        parts[#parts + 1] = string.format('factory=%s lavaY=%s minY=%s', f and 'loaded' or 'NOT loaded (streamed out)',
            (lava and lava:IsA('BasePart')) and string.format('%.1f', lava.Position.Y) or '?', Guard.minY and string.format('%.1f', Guard.minY) or '-')
        local function d(label, pt) parts[#parts + 1] = label .. '=' .. ((pt and here) and string.format('%.0f', Pure.dist(here, pt)) or '?') end
        d('toDoor', raid.doorPoint()) d('toArena', raid.arenaPoint()) d('toFactoryArea', factoryPoint('factoryArea'))
        d('toCoreStand', raid.coreStand) d('toCoreAim', raid.coreAim)
        parts[#parts + 1] = string.format('returning=%s retreating=%s', tostring(raid.returning), tostring(raid.retreating))
        local list, sci = raidTargets()
        -- every live Humanoid near the Factory, grouped by name and level (G ground <150, B bridge <250, T floor 2): what exists, not what is targeted
        do
            local groups, order = {}, {}
            local area = factoryPoint('factoryArea')
            for _, m in ipairs(C.liveMobs(nil)) do
                if not area or math.sqrt((m.pos.x-area.x)^2 + (m.pos.z-area.z)^2) <= 600 then
                    local lv = m.pos.y < 150 and 'G' or (m.pos.y < 250 and 'B' or 'T')
                    local key = m.name .. '@' .. lv
                    if not groups[key] then groups[key] = 0 order[#order + 1] = key end
                    groups[key] = groups[key] + 1
                end
            end
            local bits = {}
            for _, k in ipairs(order) do bits[#bits + 1] = k .. 'x' .. groups[k] end
            parts[#parts + 1] = 'alive=[' .. table.concat(bits, ' ') .. ']'
        end
        local _, phase = raid.pool(list, sci)
        parts[#parts + 1] = string.format('targets=%d scientists=%d stage=%s phase=%s', #list, #sci, tostring(raid.stage), phase)
        if here then
            table.sort(list, function(a, b) return Pure.dist(a.pos, here) < Pure.dist(b.pos, here) end)
            for i = 1, math.min(6, #list) do
                local m = list[i]
                parts[#parts + 1] = string.format('[%s %s %d/%d d=%.0f y=%.0f]', m.name, m.floor or '?', m.hum.Health, m.hum.MaxHealth, Pure.dist(here, m.pos), m.pos.y)
            end
        end
        return table.concat(parts, ' ')
    end

    C.job('GALawRaid', function(alive)
        while alive() do
            local reason = C.pauseReason('boss')
            if reason then
                C.setStatus('paused: ' .. reason)
                task.wait(0.5)
            elseif raid.holdOutside then
                -- Log e4f104cc: 11 returns in a row ended gripped at the door and drowned in the rising lava. Wait outside for the next raid.
                local door, hrp = raid.doorPoint(), C.root()
                if door and hrp and Pure.dist(C.toPos(hrp.Position), door) > 25 then
                    C.setStatus('Law raid: gave up after repeated deaths, going to the door to wait for the next raid')
                    if not C.pathTo({ x = door.x, y = door.y + 3, z = door.z }, alive, 60) then task.wait(3) end
                else
                    C.setStatus('Law raid: gave up after repeated deaths, waiting outside for the next raid')
                    task.wait(1)
                end
            else
                raid.refreshStream()
                local list, sci = raidTargets()
                raid.trackStage(list)
                local pool, phase = raid.pool(list, sci)
                -- once the core is announced vulnerable (and Law is not alive) it is the only thing that matters: the lava is running
                local coreTime = raid.coreVulnerable and phase ~= 'law' and raid.coreStand and raid.coreAim and tog('GPORaidSpot', true)
                local target = (not coreTime) and C.nearestOf(pool) or nil
                do -- when did the current wave first show up (log 620a6b3a: floor 2 was loaded before the ground, so it went up first)
                    local nowT = os.clock()
                    if #pool > 0 then raid.waveSeenAt = raid.waveSeenAt or nowT raid.waveLastAt = nowT
                    elseif nowT - (raid.waveLastAt or -1e9) > 4 then raid.waveSeenAt = nil end
                end
                -- Floor 2 only after the ground and the bridge have been empty for a while: a Scientist that is not streamed in yet,
                -- or has not spawned yet, must not send you up first. Law is never held back.
                if target and phase == 'scientists' and raid.stage ~= 4 and target.pos.y > optv('GPORaidFloorSplit', 250)
                    and (os.clock() - (raid.lowSeenAt or -1e9) < optv('GPORaidTopWait', 10) or os.clock() - (raid.waveSeenAt or os.clock()) < optv('GPORaidTopWait', 10)) then
                    C.setStatus(string.format('Law raid: floor 2 is waiting, making sure the bottom is clear (%.0fs)', optv('GPORaidTopWait', 10) - (os.clock() - (raid.lowSeenAt or 0))))
                    task.wait(0.5)
                    target = nil
                    pool = {}
                end
                if target then
                    if phase ~= raid.phaseLogged then raid.phaseLogged = phase C.log('raid phase: ' .. phase .. ' (' .. #pool .. ' live)') end
                    -- STRICT RULE (log 6222557f, user): never attack a target that is above you. The staircase is the only link
                    -- between the floors: walk to the start of the recorded route (landing first), replay it up, and only fight once
                    -- we are level with or above the target. If that fails twice, the gated noclip inside pathTo is the last resort.
                    local me = C.root()
                    local above = me and target.pos.y > me.Position.Y + 20
                    if above then
                        if raid.route and os.clock() - (raid.floorWalkAt or -1e9) > 6 then
                            raid.floorWalkAt = os.clock()
                            local here = C.toPos(me.Position)
                            local nd = math.huge
                            for _, pt in ipairs(raid.route) do nd = math.min(nd, Pure.dist(here, pt)) end
                            if nd > 60 then
                                local st = raid.route[1]
                                C.setStatus('Law raid: target is above, going to the start of the staircase route')
                                C.pathTo({ x = st.x, y = st.y + 3, z = st.z }, alive, 60)
                            end
                            C.setStatus(string.format('Law raid: taking the route up to the target level (Y %.0f)', target.pos.y))
                            -- leave the climb as soon as a lot lower enemy shows up (it streams in late): the bottom is cleared first
                            local lastChk, tgtY = 0, target.pos.y
                            local function stillUp()
                                if not alive() then return false end
                                local nowT = os.clock()
                                if nowT - lastChk > 1.2 then
                                    lastChk = nowT
                                    for _, m in ipairs((raidTargets())) do
                                        if m.pos.y < tgtY - 60 then C.log('raid: a lower enemy showed up, leaving the climb') return false end
                                    end
                                end
                                return true
                            end
                            raid.walkRoute(stillUp, true, target.pos)
                        end
                        me = C.root()
                        above = me and target.pos.y > me.Position.Y + 20
                        if above then
                            raid.upFails = (raid.upFails or 0) + 1
                            if raid.upFails >= 3 then
                                raid.upFails = 0
                                C.log('raid: still below the target after the route, trying pathTo (noclip only if the anti-cheat count allows)')
                                C.pathTo({ x = target.pos.x, y = target.pos.y + 3, z = target.pos.z }, alive, 60)
                            else
                                C.setStatus(string.format('Law raid: waiting to get above the target (Y %.0f vs %.0f)', me.Position.Y, target.pos.y))
                                task.wait(0.5)
                            end
                        else
                            raid.upFails = 0
                        end
                    end
                    -- The same for going DOWN (log adfa25fc): finishing floor 2 with Scientists left on the ground, it flew straight down through
                    -- the open middle of the Factory, 100+ studs over the floor, standing still or slowly falling: a Flight Strike every ~2 s, 8
                    -- of them in 30 s, kick. Walk the recorded route down instead, like the way up.
                    do
                        local me2 = C.root()
                        -- Log 1f1f2c63: hovering 45 over floor 2 (and 87 during the shower) made a floor-2 Scientist look "63 below"; compare with the
                        -- floor under you, not with your height.
                        local myLevel = me2 and (GPOSafe.floorY(C.toPos(me2.Position)) or me2.Position.Y)
                        if me2 and raid.route and target.pos.y < myLevel - 40 and os.clock() - (raid.floorWalkAt or -1e9) > 6 then
                            raid.floorWalkAt = os.clock()
                            local here = C.toPos(me2.Position)
                            local bestPt, bestD
                            local nd = math.huge
                            for _, pt in ipairs(raid.route) do
                                nd = math.min(nd, Pure.dist(here, pt))
                                if math.abs(pt.y - here.y) <= 30 then
                                    local d = Pure.flatDist(here, pt)
                                    if not bestD or d < bestD then bestPt, bestD = pt, d end
                                end
                            end
                            if nd > 60 and bestPt then
                                C.setStatus('Law raid: target is below, walking to the staircase on this floor')
                                C.pathTo({ x = bestPt.x, y = bestPt.y + 3, z = bestPt.z }, alive, 60)
                            end
                            C.setStatus(string.format('Law raid: taking the route down to the target level (Y %.0f)', target.pos.y))
                            C.log(string.format('raid: target is %.0f below the floor you stand over, walking the route down', myLevel - target.pos.y))
                            raid.walkRoute(alive, false, target.pos)
                        end
                    end
                    if not above and not isLaw(target) and os.clock() - (raid.lureAt or -1e9) > 25 and tog('GPORaidLure', true) then
                    -- Scientists under a roof or bridge: the Missile Shower and the hover are shielded by the ceiling over them. Go to open sky
                    -- close to them, let them come out, and only then fight (the lure point is on the same floor as the target).
                        local tpos = target.pos
                        local floorT = GPOSafe.floorY({ x = tpos.x, y = tpos.y + 2, z = tpos.z }) or tpos.y
                        local covered = C.headroom({ x = tpos.x, y = floorT + 3, z = tpos.z }) < 45
                        if covered then
                            raid.lureAt = os.clock()
                            local spot = Pure.openSpot(tpos, function(x, z)
                                local gy = GPOSafe.floorY({ x = x, y = tpos.y + 2, z = z })
                                if not gy or math.abs(gy - floorT) > 6 then return false end
                                local pt = { x = x, y = gy + 3, z = z }
                                return C.headroom(pt) >= 60 and C.lineClear({ x = tpos.x, y = floorT + 3, z = tpos.z }, pt, 2)
                            end)
                            if spot then
                                local gy = GPOSafe.floorY({ x = spot.x, y = tpos.y + 2, z = spot.z }) or floorT
                                local lurePt = { x = spot.x, y = gy + 3, z = spot.z }
                                C.log(string.format('raid: %s is under cover (headroom %.0f), luring to open sky at (%.0f, %.0f, %.0f), %.0f studs from it', target.name, C.headroom({ x = tpos.x, y = floorT + 3, z = tpos.z }), spot.x, lurePt.y, spot.z, spot.r))
                                C.setStatus('Law raid: luring ' .. target.name .. ' out of cover')
                                if C.glideTo(lurePt, alive, 30) then
                                    local t0, hit = os.clock(), false
                                    while alive() and os.clock() - t0 < 6 do
                                        task.wait(0.25)
                                        local live = target.hum and target.hum.Health > 0 and C.rootOf(target.model)
                                        if not live then hit = true break end
                                        local pp = C.toPos(live.Position)
                                        local gy2 = GPOSafe.floorY({ x = pp.x, y = pp.y + 2, z = pp.z }) or floorT
                                        if C.headroom({ x = pp.x, y = gy2 + 3, z = pp.z }) >= 45 then hit = true break end
                                    end
                                    C.log('raid: lure ' .. (hit and 'worked, the target is in the open (or dead)' or 'timed out after 6 s, fighting it where it stands'))
                                end
                            else
                                C.log('raid: ' .. target.name .. ' is under cover and no open spot was found within 85 studs, fighting it there')
                            end
                        end
                    end
                    if not above then
                    -- Law and everything in stage 3 (the Devil Fruit users) hit harder: hover a little higher, still under the Flight Strike limit
                    local high = isLaw(target) or raid.stage == 3 or target.name:lower():find('devil fruit', 1, true) ~= nil -- stage 3 as a whole: the Devil Fruit Scientists' names are not known
                    if C.fight(target, alive, C.fightOptions('boss', { height = high and math.min(optv('GPORaidHighHover', 30), 34) or nil, label = 'Law raid (' .. tostring(target.floor) .. ' floor): ', nextList = function()
                        local l, sc = raidTargets()
                        return (raid.pool(l, sc))
                    end })) then
                        C.bump('Raid kills')
                    end
                    end -- not above
                elseif coreTime then
                    local hrp = C.root()
                    -- "destroyed" ends the trip at once (the core stand point is no longer a destination)
                    local function coreAlive() return alive() and raid.coreVulnerable == true end
                    if hrp and Pure.dist(C.toPos(hrp.Position), raid.coreStand) > 8 then
                        C.setStatus('Law raid: going to the saved core stand point')
                        if not (raid.route and raid.walkRoute(coreAlive, true, raid.coreStand) and Pure.dist(C.toPos((C.root() or hrp).Position), raid.coreStand) <= 8) then
                            C.glideTo(raid.coreStand, coreAlive, 40)
                        end
                    else
                        C.setStatus('Law raid: shooting the saved core spot')
                        C.castNextSkill(raid.coreAim, function() return raid.coreAim end)
                        task.wait(0.3)
                    end
                else
                    local hrp = C.root()
                    if not raid.between and (raid.noteOpen or raid.lavaRisen()) and #pool == 0 then
                        -- nothing loaded: the streaming requests in refreshStream() pull the Factory's three levels in; wait for them
                        C.setStatus(string.format('Law raid: waiting for the next wave (stage %s)', tostring(raid.stage)))
                        task.wait(1.5)
                    elseif raid.between then
                        -- between stages the server puts you at the door (log 3a69d8e3): wait there for the next stage note
                        local door = raid.doorPoint()
                        if door and hrp and Pure.dist(C.toPos(hrp.Position), door) > 40 and os.clock() - (raid.destroyedAt or 0) > 10 then
                            C.setStatus('Law raid: stage cleared, going to the door to wait for the next stage')
                            if not C.pathTo({ x = door.x, y = door.y + 3, z = door.z }, alive, 60) then task.wait(3) end
                        else
                            C.setStatus('Law raid: stage cleared, waiting at the door for the next stage')
                            task.wait(1)
                        end
                    elseif not raid.noteOpen and not raid.lavaRisen() then
                        -- the raid has not opened (or is over): wait OUTSIDE at the door until "the factory has opened", then go in
                        local door = raid.doorPoint()
                        if door and hrp and Pure.dist(C.toPos(hrp.Position), door) > 25 then
                            C.setStatus('Law raid: going to the door to wait for the factory to open')
                            if not C.pathTo({ x = door.x, y = door.y + 3, z = door.z }, alive, 60) then task.wait(3) end
                        else
                            C.setStatus('Law raid: waiting outside the door for the factory to open')
                            task.wait(1)
                        end
                    else
                        C.setStatus('Law raid: waiting for the next wave')
                        task.wait(1)
                    end
                end
            end
        end
    end, true)

    C.onCleanup(function()
        C.setNoclip(false)
        Guard.minY = nil
    end)
end

-- ================================================================
--  BUILDER webhook: Discord webhook, saved to GPO_webhook.txt so it is typed once.
--  Posts plain text only (game notes and raid events). A Discord webhook URL is a secret: anyone who has it can post to the
--  channel, so it is kept in the executor workspace file and never written to the debug log.
-- ================================================================
local function buildWebhook(C)
    local Options, Toggles, g = C.Options, C.Toggles, C.ui.gHook
    local FILE = 'GPO_webhook.txt'
    local HttpService = game:GetService('HttpService')
    local function validUrl(u)
        return type(u) == 'string' and (u:match('^https://discord%.com/api/webhooks/%d+/[%w_%-]+$') or u:match('^https://discordapp%.com/api/webhooks/%d+/[%w_%-]+$')
            or u:match('^https://canary%.discord%.com/api/webhooks/%d+/[%w_%-]+$') or u:match('^https://ptb%.discord%.com/api/webhooks/%d+/[%w_%-]+$')) ~= nil
    end
    local saved = ''
    if type(readfile) == 'function' and type(isfile) == 'function' then
        local okF, exists = pcall(isfile, FILE)
        if okF and exists then
            local okR, text = pcall(readfile, FILE)
            if okR and type(text) == 'string' then saved = text:match('^%s*(.-)%s*$') or '' end
        end
    end
    -- NOTHING is substituted when GPO_webhook.txt is empty. A URL used to sit
    -- here; it was scraped out of the public repo by a bot on 2026-12-30 and
    -- used to spam the server it pointed at. Paste yours into the box and it
    -- is saved to the executor's own workspace, which is where it belongs.
    g:AddLabel('Discord webhook')
    g:AddInput('GPOWebhookURL', { Text = 'Webhook URL', Default = saved, Finished = true, Placeholder = 'https://discord.com/api/webhooks/...',
        Tooltip = 'Press Enter after pasting. It is saved to GPO_webhook.txt in your executor workspace and loaded next time.',
        Callback = function(v)
            v = type(v) == 'string' and (v:match('^%s*(.-)%s*$') or '') or ''
            if type(writefile) == 'function' then pcall(writefile, FILE, v) end
            if v ~= '' and not validUrl(v) then C.notify('That does not look like a Discord webhook URL.') end
        end })
    g:AddToggle('GPOWebhookOn', { Text = 'Send to the webhook', Default = true })
    g:AddToggle('GPOWebhookRewards', { Text = '  ...kill and drop reports (rewards, colored by rarity)', Default = true })
    g:AddToggle('GPOWebhookNotes', { Text = '  ...milestones (poster taken, fruit stored)', Default = true })
    g:AddToggle('GPOWebhookRaid', { Text = '  ...Law raid and anti-cheat events', Default = true })
    g:AddToggle('GPOWebhookWorld', { Text = '  ...world spawns (boss arrived/defeated, lava, Soul King)', Default = false,
        Tooltip = 'Off by default: arrivals like Brook and other NPC or boss spawns are not sent.' })

    local req = (syn and syn.request) or http_request or request or (http and http.request)
    local queue, working = {}, false
    local function worker()
        if working then return end
        working = true
        task.spawn(function()
            while #queue > 0 do
                local embed = table.remove(queue, 1)
                local url = Options.GPOWebhookURL and Options.GPOWebhookURL.Value
                if type(req) == 'function' and validUrl(url) then
                    local ok, res = pcall(req, {
                        Url = url, Method = 'POST', Headers = { ['Content-Type'] = 'application/json' },
                        Body = HttpService:JSONEncode({ username = 'GPO', embeds = { embed }, allowed_mentions = { parse = {} } }),
                    })
                    local code = ok and type(res) == 'table' and (res.StatusCode or res.status_code) or nil
                    if not ok then C.log('webhook: request failed: ' .. tostring(res))
                    elseif code and code >= 300 then C.log('webhook: Discord answered ' .. tostring(code)) end
                end
                task.wait(1.3) -- stay under Discord's rate limit
            end
            working = false
        end)
    end

    -- Rarity colors. Common, Uncommon, Rare and Legendary are the RarityGradient values in the game's dump (white, 3BFF1D, 1DB0FF, FFAC05);
    -- Mythical is not in what was dumped, so its red is my own choice. Grey = nothing gained.
    local GREY = 0x4F545C
    local RARITY = {
        Common = { color = 0xFFFFFF, rank = 1 }, Uncommon = { color = 0x3BFF1D, rank = 2 }, Rare = { color = 0x1DB0FF, rank = 3 },
        Legendary = { color = 0xFFAC05, rank = 4 }, Mythical = { color = 0xE0245E, rank = 5 },
    }
    local function fmt(n)
        local sgn = n < 0 and '-' or ''
        local t = tostring(math.floor(math.abs(n) + 0.5))
        local out = t:reverse():gsub('(%d%d%d)', '%1,'):reverse()
        return sgn .. (out:gsub('^,', ''))
    end
    -- rarity of a tool: its own Rarity attribute / StringValue when it has one, else Legendary for a Devil Fruit (the game's default for the Fruit kind), else unknown
    local function rarityOf(tool)
        local r = tool:GetAttribute('Rarity')
        if type(r) ~= 'string' then
            local v = tool:FindFirstChild('Rarity')
            r = v and v:IsA('StringValue') and v.Value or nil
        end
        if r and RARITY[r] then return r end
        if tool.Name:lower():find('fruit', 1, true) then return 'Legendary' end
        return nil
    end
    local function numStat(name)
        local v = C.stat(name)
        return v and tonumber(v.Value) or nil
    end
    -- Armor, helmets, chests and the like are not Tools: they go to ReplicatedStorage["Stats"..Name].Inventory.Inventory, a StringValue holding JSON
    -- { "Item name": count } (seen in the dump: InventorySnapshotManager decodes it). The backpack-only report never saw them.
    local function readInv()
        local st = C.statsFolder and C.statsFolder()
        local inv = st and st:FindFirstChild('Inventory')
        local v = inv and inv:FindFirstChild('Inventory')
        if not v or not v:IsA('StringValue') then return nil, nil end
        local okJ, t = pcall(function() return HttpService:JSONDecode(v.Value) end)
        return (okJ and type(t) == 'table') and t or nil, v
    end
    -- Juzo's PossibleDrops attribute ({"Item":{"Rate":10,"MaxRate":100}}), collected by the fight watcher: the game's own odds for a drop
    C.dropOdds = C.dropOdds or {}
    -- Rarity guess for an item with no Rarity of its own: from its odds when known (my rule: under 0.5% Mythical, under 5% Legendary, under 15% Rare,
    -- else Uncommon), else from a word in its name.
    local function guessRarity(name)
        local o = C.dropOdds[name]
        if o and o.max and o.max > 0 and o.rate then
            local f = o.rate / o.max
            if f < 0.005 then return 'Mythical' elseif f < 0.05 then return 'Legendary' elseif f < 0.15 then return 'Rare' else return 'Uncommon' end
        end
        for r in pairs(RARITY) do
            if name:find(r, 1, true) then return r end
        end
        return nil
    end
    local function snap()
        local sn = { char = C.character(), peli = numStat('Peli'), exp = numStat('EXP'), level = numStat('Level'), bounty = numStat('Bounty'), items = {}, rarity = {}, inv = (readInv()) }
        local function scan(folder)
            for _, t in ipairs(folder and folder:GetChildren() or {}) do
                if t:IsA('Tool') then
                    sn.items[t.Name] = (sn.items[t.Name] or 0) + 1
                    sn.rarity[t.Name] = rarityOf(t)
                end
            end
        end
        scan(C.LocalPlayer:FindFirstChildOfClass('Backpack'))
        scan(C.character())
        return sn
    end
    local base, sessionBase
    local function send(embed)
        if #queue >= 15 then table.remove(queue, 1) end
        embed.footer = { text = 'GPO' }
        embed.timestamp = os.date('!%Y-%m-%dT%H:%M:%SZ')
        queue[#queue + 1] = embed
        worker()
    end
    local function enabled(kind)
        if kind == 'test' then return true end
        if kind == 'alert' then return Toggles.GPOWebhookOn and Toggles.GPOWebhookOn.Value or false end -- a kick is always sent when the webhook is on
        if not Toggles.GPOWebhookOn or not Toggles.GPOWebhookOn.Value then return false end
        local gate = ({ notes = 'GPOWebhookNotes', raid = 'GPOWebhookRaid', world = 'GPOWebhookWorld', rewards = 'GPOWebhookRewards' })[kind]
        return not gate or (Toggles[gate] and Toggles[gate].Value) or false
    end
    -- kind: 'notes' | 'raid' | 'world' | 'test'. Plain status lines: a grey embed.
    function C.webhook(kind, text)
        if not enabled(kind) or not validUrl(Options.GPOWebhookURL and Options.GPOWebhookURL.Value) then return end
        send({ title = 'GPO', description = tostring(text):sub(1, 1800), color = kind == 'test' and 0x3BA55D or (kind == 'alert' and 0xED4245 or GREY) })
    end
    -- A report: what was gained since the last report (Peli, EXP, level, bounty, tools that appeared in the backpack). Waits 3 s so the drop has landed.
    -- Nothing gained: grey and "no rewards". Anything gained: the color of the best tool rarity, else Common (white) for currency only.
    local function fmtTime(sec)
        sec = math.max(0, math.floor((sec or 0) + 0.5))
        if sec >= 3600 then return string.format('%dh %02dm', sec // 3600, (sec % 3600) // 60) end
        return string.format('%dm %02ds', sec // 60, sec % 60)
    end
    -- session figures for the report: kills of the fought target, fight times, damage, the best rarity dropped, earnings since the script started
    local session = { t0 = os.clock(), kills = 0, secs = 0, fastest = nil, dmg = 0, hits = 0, best = nil, bestName = nil }
    -- fight (optional): C.lastFight { secs, dmg, hits, big, killed } adds fight time and damage taken, and counts the kill in the session line.
    -- onlyIfGain: send nothing unless an item arrived (used by the inventory watcher, so it never repeats a report that already showed the item)
    function C.webhookReward(title, extra, fight, onlyIfGain)
        if not enabled('rewards') or not validUrl(Options.GPOWebhookURL and Options.GPOWebhookURL.Value) then return end
        base = base or snap()
        local before = base
        task.delay(onlyIfGain and 1 or 5, function()
            local ok, err = pcall(function()
                local now = snap()
                base = now
                local fields, best, any = {}, nil, false
                local shown = {}
                -- changed: "+gain" with the new total under it (gain and total are the same number space as the stat the game shows)
                local function delta(label, key, a, b)
                    if a and b and b ~= a then
                        any = true
                        shown[key] = true
                        fields[#fields + 1] = { name = label, value = '`' .. (b > a and '+' or '') .. fmt(b - a) .. '`\nnow `' .. fmt(b) .. '`', inline = true }
                    end
                end
                delta('Peli', 'peli', before.peli, now.peli)
                delta('EXP', 'exp', before.exp, now.exp)
                delta('Bounty', 'bounty', before.bounty, now.bounty)
                if before.level and now.level and now.level > before.level then
                    any = true
                    shown.level = true
                    fields[#fields + 1] = { name = 'Level', value = '`' .. before.level .. ' -> ' .. now.level .. '`', inline = true }
                end
                local lines = {}
                for name, n in pairs(now.items) do
                    -- a respawn rebuilds the backpack: only compare tools within the same character
                    local gained = (before.char == now.char) and (n - (before.items[name] or 0)) or 0
                    if gained > 0 then
                        any = true
                        local r = now.rarity[name]
                        if r and (not best or RARITY[r].rank > RARITY[best].rank) then best = r end
                        lines[#lines + 1] = string.format('%s x%d%s', name, gained, r and (' [' .. r .. ']') or '')
                    end
                end
                local gotItem = #lines > 0
                -- Inventory items (not Tools): count gained since the last report
                if before.inv and now.inv then
                    for name, n in pairs(now.inv) do
                        local gained = (tonumber(n) or 0) - (tonumber(before.inv[name]) or 0)
                        if gained > 0 then
                            any, gotItem = true, true
                            local r = guessRarity(name)
                            if r and (not best or RARITY[r].rank > RARITY[best].rank) then best = r end
                            local o = C.dropOdds[name]
                            lines[#lines + 1] = string.format('%s x%d%s%s', name, gained, r and (' [' .. r .. ']') or '',
                                o and string.format(' (drop odds %s/%s = %s%%)', tostring(o.rate), tostring(o.max), tostring(math.floor(o.rate / o.max * 10000 + 0.5) / 100)) or '')
                        end
                    end
                end
                if onlyIfGain and not gotItem then return end
                table.sort(lines)
                if #lines > 0 then fields[#fields + 1] = { name = 'Items', value = table.concat(lines, '\n'):sub(1, 900), inline = false } end
                for _, f in ipairs(extra or {}) do fields[#fields + 1] = f end
                -- what the character has now, for the stats that did not change in this report
                local tot = {}
                for _, st in ipairs({ { 'Peli', 'peli' }, { 'Bounty', 'bounty' }, { 'EXP', 'exp' }, { 'Level', 'level' } }) do
                    if now[st[2]] and not shown[st[2]] then tot[#tot + 1] = st[1] .. ' `' .. fmt(now[st[2]]) .. '`' end
                end
                if #tot > 0 then fields[#fields + 1] = { name = 'Totals now', value = table.concat(tot, '  |  '), inline = false } end
                if best and (not session.best or RARITY[best].rank > RARITY[session.best].rank) then session.best = best session.bestName = #lines > 0 and lines[1] or nil end
                if fight then
                    fields[#fields + 1] = { name = 'Fight time', value = '`' .. fmtTime(fight.secs) .. '`', inline = true }
                    fields[#fields + 1] = { name = 'Damage taken', value = string.format('`%s` in %d hits\nbiggest `%s`', fmt(fight.dmg or 0), fight.hits or 0, fmt(fight.big or 0)), inline = true }
                    if fight.killed and fight.secs then
                        session.kills = session.kills + 1
                        session.secs = session.secs + fight.secs
                        session.dmg = session.dmg + (fight.dmg or 0)
                        session.hits = session.hits + (fight.hits or 0)
                        if not session.fastest or fight.secs < session.fastest then session.fastest = fight.secs end
                        local hours = (os.clock() - session.t0) / 3600
                        local sl = { string.format('Kill #%d  |  average %s  |  fastest %s', session.kills, fmtTime(session.secs / session.kills), fmtTime(session.fastest)),
                            string.format('Average damage taken `%s` per kill', fmt(session.dmg / session.kills)) }
                        if hours > 0.02 then sl[#sl + 1] = string.format('%.1f kills per hour  |  running %s', session.kills / hours, fmtTime(hours * 3600)) end
                        local sb = sessionBase
                        if sb and sb.peli and now.peli then sl[#sl + 1] = string.format('Since the script started: Peli `%s`%s', (now.peli - sb.peli >= 0 and '+' or '') .. fmt(now.peli - sb.peli),
                            (sb.bounty and now.bounty) and string.format(', Bounty `%s`', (now.bounty - sb.bounty >= 0 and '+' or '') .. fmt(now.bounty - sb.bounty)) or '') end
                        if session.best then sl[#sl + 1] = 'Best drop this session: ' .. session.best .. (session.bestName and (' (' .. session.bestName .. ')') or '') end
                        fields[#fields + 1] = { name = 'Session', value = table.concat(sl, '\n'):sub(1, 1000), inline = false }
                    end
                end
                local color = GREY
                if any then color = best and RARITY[best].color or RARITY.Common.color end
                send({ title = tostring(title):sub(1, 200), description = any and (best and ('Best drop: ' .. best) or 'Rewards') or 'No rewards', color = color, fields = fields })
            end)
            if not ok then C.log('webhook: report failed: ' .. tostring(err)) end
        end)
    end
    C.onCleanup(function() base, sessionBase = nil, nil end)
    -- Inventory watcher: any change of the Inventory JSON sends a report 5 s later if an item arrived that no report has shown yet
    task.spawn(function()
        local v
        for _ = 1, 40 do
            local _, vv = readInv()
            if vv then v = vv break end
            task.wait(1)
        end
        if not v then C.log('webhook: Inventory.Inventory not found, inventory drops will not be reported') return end
        local pending = false
        C.conns[#C.conns + 1] = v:GetPropertyChangedSignal('Value'):Connect(function()
            if pending then return end
            pending = true
            task.delay(5, function()
                pending = false
                pcall(C.webhookReward, 'Item received', nil, nil, true)
            end)
        end)
        C.log('webhook: watching the inventory for new items')
    end)
    task.delay(6, function() pcall(function() base = base or snap() sessionBase = sessionBase or base end) end)
    g:AddButton({ Text = 'Send a test message', Func = function()
        if type(req) ~= 'function' then return C.notify('This executor has no request function (syn.request / http_request / request).') end
        if not validUrl(Options.GPOWebhookURL.Value) then return C.notify('Paste a valid Discord webhook URL first and press Enter.') end
        C.webhook('test', 'GPO webhook test: it works.')
        C.notify('Test message queued.')
    end })
end

-- ================================================================
--  BUILDER telemetry: what the script is doing and what the game answers, in the log, until the kick.
--  Passive only: it reads and connects to signals, it fires nothing.
-- ================================================================
-- ================================================================
--  PARTY (recording gpo_1796429502, the player's own remotes)
--    invite: ReplicatedStorage.Events.PartySystem:FireServer({ action = "invite", ply = <Player> })   (also "kick" with ply, "leave" without)
--    accept: Players.<me>.PlayerGui.PartyInvite.Crew:FireServer(true)   (false declines)
--  What the invite looks like on the receiving side was NOT recorded (the recording shows only the sender and the accept), so the accept
--  loop looks for a PartyInvite gui that is shown, logs the text it finds once, and only then fires Crew(true).
-- ================================================================
local function buildParty(C)
    local Options, g = C.Options, C.ui.party
    local Players = game:GetService('Players')
    local RS = game:GetService('ReplicatedStorage')
    local function names()
        local out = {}
        for raw in tostring(Options.GAPartyNames.Value or ''):gmatch('[^,]+') do
            local nm = raw:match('^%s*(.-)%s*$')
            if nm ~= '' then out[#out + 1] = nm end
        end
        return out
    end
    local function partyRemote() local ev = RS:FindFirstChild('Events') return ev and ev:FindFirstChild('PartySystem') end
    local function inviteAll()
        local rem = partyRemote()
        if not rem then C.log('party: ReplicatedStorage.Events.PartySystem not found') return 0 end
        local n = 0
        for _, nm in ipairs(names()) do
            local pl = Players:FindFirstChild(nm)
            if pl and pl ~= C.LocalPlayer then
                local ok = C.callRemote('fire', rem, { action = 'invite', ply = pl })
                C.log(string.format('party: invited %s (ok=%s)', nm, tostring(ok)))
                n = n + 1
                task.wait(0.6)
            end
        end
        return n
    end
    local function inviteGui()
        local pg = C.LocalPlayer:FindFirstChildOfClass('PlayerGui')
        local gui = pg and pg:FindFirstChild('PartyInvite')
        if not gui then return nil end
        local shown = true
        if gui:IsA('ScreenGui') then shown = gui.Enabled end
        local texts = {}
        for _, d in ipairs(gui:GetDescendants()) do
            if d:IsA('TextLabel') and d.Visible and d.Text ~= '' then texts[#texts + 1] = d.Text end
        end
        return gui, shown and #texts > 0, table.concat(texts, ' | ')
    end
    g:AddLabel('Party (Anchor invites, the others accept)')
    g:AddInput('GAPartyNames', { Text = 'Account names', Default = '', Placeholder = 'Name1, Name2',
        Tooltip = 'Anchor: who to invite. Others: whose invite to accept (empty accepts any invite).' })
    g:AddButton({ Text = 'Invite these players now', Func = function() task.spawn(function()
        local n = inviteAll()
        C.notify(n > 0 and ('Invited ' .. n .. ' player(s).') or 'Nobody in the name list is in this server.')
    end) end })
    g:AddButton({ Text = 'Leave the party', Func = function()
        local rem = partyRemote()
        if rem then C.callRemote('fire', rem, { action = 'leave' }) C.log('party: left') end
    end })
    g:AddToggle('GAPartyInviteLoop', { Text = 'Keep inviting every 30 s (Anchor)', Default = false,
        Tooltip = 'Fires the same invite as the button for names that are in the server. Use only on the Anchor account.' })
    g:AddToggle('GAPartyAccept', { Text = 'Accept party invites (Lures, Killer)', Default = false,
        Tooltip = 'When a PartyInvite window is shown, fires PartyInvite.Crew(true). The invite window was not recorded, so the first time the text it saw is written to the log: check it matches.' })
    task.spawn(function()
        local lastInvite, lastText = 0, nil
        while not C.unloaded do
            task.wait(1.5)
            local T = C.Toggles
            if T.GAPartyInviteLoop and T.GAPartyInviteLoop.Value and os.clock() - lastInvite > 30 then
                lastInvite = os.clock()
                pcall(inviteAll)
            end
            if T.GAPartyAccept and T.GAPartyAccept.Value then
                local ok, gui, shown, text = pcall(inviteGui)
                if ok and gui and shown then
                    local list, match = names(), false
                    if #list == 0 then match = true
                    else for _, nm in ipairs(list) do if text:lower():find(nm:lower(), 1, true) then match = true end end end
                    if text ~= lastText then C.log('party: invite window shows: ' .. text) lastText = text end
                    local cr = gui:FindFirstChild('Crew')
                    if match and cr then
                        local fired = C.callRemote('fire', cr, true)
                        C.log('party: fired PartyInvite.Crew(true), ok=' .. tostring(fired))
                        task.wait(3)
                    end
                end
            end
        end
    end)
end

local function buildTelemetry(C)
    local Toggles, Options = C.Toggles, C.Options
    local Players, RunService = C.Players, C.RunService
    local LP = C.LocalPlayer
    local function v3(p)
        local ok, text = pcall(function() return string.format('%.1f %.1f %.1f', p.X or p.x, p.Y or p.y, p.Z or p.z) end)
        return ok and text or '?'
    end

    -- ---- kick and disconnect messages: written and flushed at once
    task.spawn(function()
        local ok, GuiService = pcall(game.GetService, game, 'GuiService')
        if ok and GuiService then
            pcall(function()
                C.conns[#C.conns + 1] = GuiService.ErrorMessageChanged:Connect(function(msg)
                    C.log('!!! CLIENT ERROR MESSAGE (kick or disconnect): ' .. tostring(msg) .. ' | code ' .. tostring(pcall(GuiService.GetErrorCode, GuiService) and GuiService:GetErrorCode() or '?'))
                    pcall(function()
                        if C.webhook then C.webhook('alert', 'KICKED / DISCONNECTED: ' .. tostring(msg) .. '\nLast state: ' .. tostring(C.lastState):sub(1, 400)) end
                    end)
                    C.log('!!! last state: ' .. tostring(C.lastState))
                    C.flushLog()
                end)
            end)
        end
        pcall(function()
            local overlay = game:GetService('CoreGui'):WaitForChild('RobloxPromptGui', 5):WaitForChild('promptOverlay', 5)
            C.conns[#C.conns + 1] = overlay.ChildAdded:Connect(function(ch)
                task.wait(0.15)
                local texts = {}
                for _, d in ipairs(ch:GetDescendants()) do
                    if d:IsA('TextLabel') and d.Text ~= '' then texts[#texts + 1] = d.Text end
                end
                C.log('!!! PROMPT ' .. ch.Name .. ': ' .. table.concat(texts, ' | '))
                C.log('!!! last state: ' .. tostring(C.lastState))
                C.flushLog()
            end)
        end)
        pcall(function()
            C.conns[#C.conns + 1] = Players.PlayerRemoving:Connect(function(p)
                if p == LP then C.log('!!! local player is leaving the game') C.log('!!! last state: ' .. tostring(C.lastState)) C.flushLog() end
            end)
        end)
        pcall(function()
            C.conns[#C.conns + 1] = game:GetService('TeleportService').TeleportInitFailed:Connect(function(_, res, msg)
                C.log('!!! teleport failed: ' .. tostring(res) .. ' ' .. tostring(msg)) C.flushLog()
            end)
        end)
    end)

    -- ---- the console: errors and warnings (game and script)
    pcall(function()
        local LogService = game:GetService('LogService')
        local n, windowAt = 0, 0
        C.conns[#C.conns + 1] = LogService.MessageOut:Connect(function(msg, kind)
            if kind ~= Enum.MessageType.MessageError and kind ~= Enum.MessageType.MessageWarning then return end
            local now = os.clock()
            if now - windowAt > 1 then windowAt, n = now, 0 end
            n = n + 1
            if n <= 6 then C.log('console ' .. (kind == Enum.MessageType.MessageError and 'ERROR' or 'WARN') .. ': ' .. tostring(msg):sub(1, 300)) end
        end)
    end)

    -- ---- server events (every RemoteEvent under ReplicatedStorage.Events, except the noisy ones)
    local SKIP = { note = true }
    local NOISE = { 'stream', 'vfx', 'aim', 'camera', 'sound', 'effect', 'replic', 'tween', 'anim', 'particle', 'mouse', 'cursor' }
    local hooked = {}
    local function hookRemote(r)
        if hooked[r] or not r:IsA('RemoteEvent') or SKIP[r.Name] then return end
        local low = r.Name:lower()
        for _, w in ipairs(NOISE) do if low:find(w, 1, true) then return end end
        hooked[r] = true
        local n, windowAt = 0, 0
        pcall(function()
            C.conns[#C.conns + 1] = r.OnClientEvent:Connect(function(...)
                local now = os.clock()
                if now - windowAt > 1 then windowAt, n = now, 0 end
                n = n + 1
                if n > 4 then return end
                local args = table.pack(...)
                local out = {}
                for i = 1, math.min(args.n, 4) do
                    local v = args[i]
                    local t = typeof(v)
                    out[#out + 1] = (t == 'string' or t == 'number' or t == 'boolean' or t == 'Vector3' or t == 'Instance' or t == 'nil') and tostring(v):sub(1, 80) or t
                end
                C.log('server event ' .. r.Name .. '(' .. table.concat(out, ', ') .. ')')
            end)
        end)
    end
    pcall(function()
        local ev = C.RS:FindFirstChild('Events')
        if ev then
            for _, r in ipairs(ev:GetChildren()) do hookRemote(r) end
            C.conns[#C.conns + 1] = ev.ChildAdded:Connect(hookRemote)
        end
    end)

    -- ---- the character: attributes, flags, state, health, death
    local charConns = {}
    local function clearChar() for _, c in ipairs(charConns) do pcall(function() c:Disconnect() end) end charConns = {} end
    C.onCleanup(clearChar)
    local function hookChar(char)
        clearChar()
        if not char then return end
        local hum = char:WaitForChild('Humanoid', 5)
        C.log(string.format('character ready at %s', v3(char:GetPivot().Position)))
        local seen, win = {}, 0
        charConns[#charConns + 1] = char.AttributeChanged:Connect(function(name)
            local now = os.clock()
            if (seen[name] or 0) + 0.25 > now then return end
            seen[name] = now
            C.log('character attribute ' .. name .. ' = ' .. tostring(char:GetAttribute(name)))
        end)
        charConns[#charConns + 1] = char.ChildAdded:Connect(function(ch) C.log('character +' .. ch.ClassName .. ' ' .. ch.Name) end)
        charConns[#charConns + 1] = char.ChildRemoved:Connect(function(ch) C.log('character -' .. ch.ClassName .. ' ' .. ch.Name) end)
        if hum then
            local last = hum.Health
            charConns[#charConns + 1] = hum.StateChanged:Connect(function(old, new) C.log('humanoid state ' .. tostring(old) .. ' -> ' .. tostring(new)) end)
            charConns[#charConns + 1] = hum.HealthChanged:Connect(function(h)
                local drop = last - h
                last = h
                if drop >= hum.MaxHealth * 0.04 then
                    local near, nd = nil, math.huge
                    local hrp = char:FindFirstChild('HumanoidRootPart')
                    if hrp then
                        for _, m in ipairs(C.liveMobs(nil)) do
                            local d = (m.pos.x - hrp.Position.X) ^ 2 + (m.pos.z - hrp.Position.Z) ^ 2
                            if d < nd then near, nd = m, d end
                        end
                    end
                    C.log(string.format('damage taken: -%.0f -> %.0f/%.0f | nearest enemy %s at %.0f studs', drop, h, hum.MaxHealth, near and near.name or 'none', math.sqrt(nd)))
                end
            end)
            charConns[#charConns + 1] = hum.Died:Connect(function()
                C.log('!!! DIED at ' .. v3(char:GetPivot().Position) .. ' | last state: ' .. tostring(C.lastState))
                if C.raid and C.raid.describe then C.log('!!! raid at death: ' .. C.raid.describe()) end
                C.flushLog()
            end)
        end
    end
    task.spawn(function() hookChar(LP.Character) end)
    C.conns[#C.conns + 1] = LP.CharacterAdded:Connect(function(ch) task.spawn(hookChar, ch) end)

    -- ---- the state line, every 2 s: where you are, what you are doing, what you are targeting
    local nextState, nextRaid = 0, 0
    local function telemetryTick()
        local now = os.clock()
        if now >= nextState then
            nextState = now + 2
            local char, hum, hrp = C.character(), C.humanoid(), C.root()
            local jobs = {}
            for _, id in ipairs(C.toggleIds) do
                if Toggles[id] and Toggles[id].Value then jobs[#jobs + 1] = id end
            end
            local parts = { string.format('state: jobs=[%s] status="%s"', table.concat(jobs, ','), tostring(C.status)) }
            if char and hum and hrp then
                local floor = GPOSafe.floorY(C.toPos(hrp.Position))
                local vel = hrp.AssemblyLinearVelocity
                local sv, sm = GPOMove.stamina()
                parts[#parts + 1] = string.format('pos=(%s) aboveFloor=%s vel=(%s) speed=%.0f hum=%s hp=%.0f/%.0f stam=%s/%s', v3(hrp.Position),
                    floor and string.format('%.1f', hrp.Position.Y - floor) or '?', v3(vel), vel.Magnitude, tostring(hum:GetState()), hum.Health, hum.MaxHealth,
                    sv and math.floor(sv) or '?', sm and math.floor(sm) or '?')
                local tool = char:FindFirstChildWhichIsA('Tool')
                parts[#parts + 1] = string.format('tool=%s mover=%s fires=%d flight=%s ac=%s notes=%d scale=%.2f', tool and tool.Name or 'none', GPOMove.mode(), GPOMove.pulses,
                    tostring(GPOMove.flightActive and GPOMove.flightActive() or false), tostring(char:GetAttribute('AntiCheatTriggers')), Guard.alerts, Guard.scale)
                local ft = C.fightTarget
                if ft and now - (C.fightAt or 0) < 1.5 and ft.model.Parent and C.rootOf(ft.model) then
                    local tr = C.rootOf(ft.model)
                    local g = C.fightGoal
                    parts[#parts + 1] = string.format('target=%s hp=%.0f/%.0f at (%s) dist=%.0f goal=(%s)', ft.name, ft.hum.Health, ft.hum.MaxHealth, v3(tr.Position),
                        (tr.Position - hrp.Position).Magnitude, g and v3(g) or '?')
                else
                    parts[#parts + 1] = 'target=none'
                end
                parts[#parts + 1] = string.format('skill: cast=%s busy=%.1fs', tostring(C.castWhy), math.max(0, C.skillBusyUntil - now))
                if ft and now - (C.fightAt or 0) < 1.5 and C.moveSummary and C.moveSummary ~= '' then parts[#parts + 1] = 'boss moves (est): ' .. C.moveSummary end
                if C.navNote and now - (C.navAt or 0) < 2 then parts[#parts + 1] = 'nav: ' .. C.navNote end
                local nearP = 0
                for _, p in ipairs(Players:GetPlayers()) do
                    local c2 = p ~= LP and p.Character
                    local r2 = c2 and c2:FindFirstChild('HumanoidRootPart')
                    if r2 and (r2.Position - hrp.Position).Magnitude <= 120 then nearP = nearP + 1 end
                end
                parts[#parts + 1] = 'players<=120=' .. nearP
                if C.trip then parts[#parts + 1] = string.format('trip=%s leg=%s %d/%d left=%.0f eta=%s', C.trip.label, tostring(C.trip.leg), C.trip.idx, #C.trip.pts, C.trip.left or -1, Pure.etaText(C.trip.eta)) end
            else
                parts[#parts + 1] = 'no character'
            end
            C.lastState = table.concat(parts, ' | ')
            C.log(C.lastState)
        end
        -- every Humanoid near you with its position and health, every 3 s: NPCs from the engine's live list and other players.
        if now >= (C.nextHumLog or 0) and tog('GPOLogHumanoids', true) then
            C.nextHumLog = now + 3
            local hrp = C.root()
            if hrp then
                local here, rows = C.toPos(hrp.Position), {}
                local okM, mobs = pcall(C.liveMobs, nil)
                if okM and type(mobs) == 'table' then
                    for _, m in ipairs(mobs) do
                        local d = Pure.dist(here, m.pos)
                        if d <= 350 then rows[#rows + 1] = { d = d, text = string.format('%s (%.0f,%.0f,%.0f) hp %d/%d d%.0f', m.name, m.pos.x, m.pos.y, m.pos.z, m.hum.Health, m.hum.MaxHealth, d) } end
                    end
                end
                for _, p in ipairs(Players:GetPlayers()) do
                    local c2 = p ~= LP and p.Character
                    local r2 = c2 and c2:FindFirstChild('HumanoidRootPart')
                    local h2 = c2 and c2:FindFirstChildOfClass('Humanoid')
                    if r2 and h2 then
                        local d = (r2.Position - hrp.Position).Magnitude
                        if d <= 350 then rows[#rows + 1] = { d = d, text = string.format('[player %s] (%.0f,%.0f,%.0f) hp %d/%d d%.0f', p.Name, r2.Position.X, r2.Position.Y, r2.Position.Z, h2.Health, h2.MaxHealth, d) } end
                    end
                end
                table.sort(rows, function(a, b) return a.d < b.d end)
                if #rows > 0 then
                    local out = {}
                    for i = 1, math.min(14, #rows) do out[#out + 1] = rows[i].text end
                    C.log(string.format('humanoids (%d within 350, nearest %d): %s', #rows, #out, table.concat(out, ' ; ')))
                end
            end
        end
        if now >= nextRaid and C.raid and C.raid.describe and ((Toggles.GALawRaid and Toggles.GALawRaid.Value) or C.raid.returning) then
            nextRaid = now + 3
            local ok, text = pcall(C.raid.describe)
            C.log('raid: ' .. (ok and text or ('describe failed: ' .. tostring(text))))
        end
    end
    local tickErrAt = 0
    C.onHeartbeat(function()
        local ok, err = pcall(telemetryTick)
        if not ok and os.clock() - tickErrAt > 10 then
            tickErrAt = os.clock()
            C.log('telemetry error: ' .. tostring(err))
        end
    end)
    C.onCleanup(clearChar)
    C.log('telemetry on: state every 2 s, raid every 3 s, server notes and events, kick messages, damage, attributes, console errors')
end

-- ================================================================
--  ENTRY: build everything. Each builder is wrapped so one failing cannot stop the others.
-- ================================================================
local GATES = {
    'Auto Kraken (Shocker mode): no Kraken boss, shock remote or Shocker data in the dump. Needs a remote-spy log while you do it.',
    'Auto Candy / Auto Buy / Buy All: only Inventory.Halloween26Candy exists in the dump. The merchant buy call in the Record looks like TravelingMerchentRemote:InvokeServer(<item>, <number>, <uuid>), but the number and uuid come from the shop UI, which is not in the dump.',
    'Gun Aura prediction: no bullet speed per gun in the dump (only the fire / reload argument layout).',
    'Sea Events: Mega Farm, BuyBaleia, Shark: zero hits in the dump.',
    'Stack Mega ACC Anchor / ACC Kill: needs the sea-event remotes above plus ship control.',
    'No Stun Dash: Dash only checks _G.check.inspect; covered by Anti-Stun, not separately.',
}

return function(State, Tabs, Services, Library)
    if not Tabs.GPO then return end
    local C = {
        State = State, Tabs = Tabs, Services = Services, Library = Library,
        Players = Services.Players, RunService = Services.RunService, RS = Services.ReplicatedStorage,
        UIS = Services.UserInputService, LocalPlayer = Services.LocalPlayer,
        Options = getgenv().Options, Toggles = getgenv().Toggles, ui = {},
    }

    local ok, err = pcall(buildEngine, C)
    if not ok then warn('[GPO] engine failed, nothing else can run: ' .. tostring(err)) return end
    for _, part in ipairs({
        { 'layout', buildLayout }, { 'farms', buildFarms }, { 'tools', buildTools },
        { 'visuals', buildVisuals }, { 'movement', buildMovement }, { 'raid', buildRaid }, { 'webhook', buildWebhook }, { 'party', buildParty }, { 'telemetry', buildTelemetry },
    }) do
        local okPart, errPart = pcall(part[2], C)
        if not okPart then warn('[GPO] ' .. part[1] .. ' failed: ' .. tostring(errPart)) end
    end

    -- a keybind on every farm / tool toggle (press to flip it). The BG_ toggles got theirs in the visuals builder.
    for _, id in ipairs(C.toggleIds) do
        local t = C.Toggles[id]
        if t and id:sub(1, 3) ~= 'BG_' and type(t.AddKeyPicker) == 'function' then
            pcall(function() t:AddKeyPicker(id .. 'Key', { Default = 'None', SyncToggleState = true, Mode = 'Toggle', Text = t.Text or id }) end)
        end
    end

    if C.ui.gates then for _, text in ipairs(GATES) do C.ui.gates:AddLabel(text, true) end end
    C.showCounter(tog('GALoopCounter', true))

    -- Full teardown. It is idempotent and also reachable as getgenv().GPO_UNLOAD, which the UI Settings > Unload button calls first:
    -- Linoria builds differ in how many Library:OnUnload callbacks they keep, so nothing here may depend on that.
    local function fullUnload()
        if C.unloaded then return end
        C.unloaded = true
        pcall(C.log, 'unload: switching every GPO toggle off and releasing everything')
        for id, t in pairs(C.Toggles) do
            if t and t.Value == true and (id:sub(1, 3) == 'GPO' or id:sub(1, 2) == 'GA' or id:sub(1, 2) == 'GR' or id:sub(1, 3) == 'BG_') then
                pcall(function() t:SetValue(false) end)
            end
        end
        C.travelGen = C.travelGen + 1
        for k in pairs(C.jobs) do C.jobs[k] = C.jobs[k] + 1 end
        for _, c in ipairs(C.conns) do pcall(function() c:Disconnect() end) end
        for i = #C.cleanups, 1, -1 do pcall(C.cleanups[i]) end
        pcall(function() if C.setNoclip then C.setNoclip(false, true) end end)
        for _, c in ipairs(GPOInput.focusConns or {}) do pcall(function() c:Disconnect() end) end
        GPOInput.releaseAll()
        pcall(C.log, 'unload: done')
        pcall(C.flushLog)
    end
    pcall(function() (getgenv and getgenv() or _G).GPO_UNLOAD = fullUnload end)
    Library:OnUnload(fullUnload)

    if game.PlaceId ~= CFG.BUILD.placeId then
        C.notify('PlaceId differs from the dumped build (' .. CFG.BUILD.placeId .. '). Paths unverified here.')
    end
end
