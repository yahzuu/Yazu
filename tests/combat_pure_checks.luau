-- ================================================================
--  features/bloodlines_combat.lua
--  Combat reading for Bloodlines (PlaceId 10266164381).
--  Built against Universal_10266164381_1798425942.txt
--  (generated 2026-12-28T02:45:42Z, PlaceVersion 1695, executor Wave 1.6.6_RC6_2).
--
--  Nothing in this file sends anything to the server. Every feature reads
--  state the game already replicates to you, and the sources are named.
--
--  CONFIRMED in that dump:
--    * ReplicatedStorage.GameManager is a plain ModuleScript the client
--      requires at ClientGui.LocalScript L140. It carries Settings (the
--      combat timings), Animations (name -> asset id), Combat (per combat
--      type: Combo, Damage, Block, BlockCount, ComboLength, CooldownTime)
--      and Skills. All of it is readable from the client.
--    * Every character model carries a Settings folder of 49 values,
--      replicated, readable for anyone: Blocking, canPerfectBlock,
--      Stunned, ParryStun, StunPriority, StunID, HyperArmour, Invincible,
--      ArmorBroken, CanClash, WeaponClashing, MeleeCooldown, HeavyCooldown,
--      KnockedTime, RecentDamage, RecentDamageDealer, OutOfCombat,
--      CurrentSkill, CombatType, CurrentWeapon, Awakened, Bloodline,
--      Ring1, Ring2, SubCooldown, AwakeningCooldown, JumpCounters,
--      CombatCount, Gripping, BeingGripped, Burrowing, InGround, Jailed,
--      Landed, OriginSpeed, OriginJump, OriginPos. The folder also carries
--      the attributes Allured, otsuAnimations and stunEndTime.
--    * Every character's Torso carries a BillboardGui named PerfectGuardGui
--      with an ImageLabel named PG (and PerfectSandGuardGui for Gaara), plus
--      ParticleEmitters BlockBreak, Blood and FatBlood.
--    * GameManager.hitBoxCreate (L24235) builds a real Part named "Hitbox",
--      Transparency 1, CollisionGroup "Hitbox", parented to workspace.Debris.
--      So the game's own hitboxes exist in the world and can be shown as
--      they are, with no guessing about shape or size.
--
--  UNVERIFIED: whether every hitbox in play goes through hitBoxCreate, and
--  whether canPerfectBlock is set early enough on a remote character for the
--  rising edge to be useful as a read rather than a record. Both are
--  measured at run time and reported instead of assumed.
-- ================================================================

local Pure = {}

function Pure.isFinite(n)
    return type(n) == 'number' and n == n and n ~= math.huge and n ~= -math.huge
end

-- '1.25s' / '820ms' / '-' . Keeps a status line narrow.
function Pure.fmtSeconds(n)
    if not Pure.isFinite(n) then return '-' end
    if n < 0 then return '-' end
    if n < 1 then return string.format('%dms', math.floor(n * 1000 + 0.5)) end
    return string.format('%.2fs', n)
end

-- Where a press at `offset` seconds relative to the hit lands, given the
-- game's perfect window. Negative offset = pressed early. The window opens
-- when the block goes up and lasts `window` seconds, so a hit lands inside it
-- when it arrives between the press and press + window.
-- Returns 'perfect', 'early' (window closed before the hit) or 'late'.
function Pure.windowVerdict(offset, window)
    if not (Pure.isFinite(offset) and Pure.isFinite(window)) then return 'unknown' end
    if offset > 0 then return 'late' end
    if -offset <= window then return 'perfect' end
    return 'early'
end

-- How long before the hit to press, to sit in the middle of the window.
-- Clamped to zero: a non-positive window means press on the hit.
function Pure.pressLead(window)
    if not Pure.isFinite(window) or window <= 0 then return 0 end
    return window / 2
end

-- Rolling mean that keeps no history. n is the count before this sample.
function Pure.rollMean(mean, n, sample)
    if not Pure.isFinite(sample) then return mean, n end
    if not Pure.isFinite(mean) or n <= 0 then return sample, 1 end
    return mean + (sample - mean) / (n + 1), n + 1
end

-- '7 / 19 (37%)'. total of 0 reads as 'none seen'.
function Pure.rate(hits, total)
    hits, total = hits or 0, total or 0
    if total <= 0 then return 'none seen' end
    return string.format('%d / %d (%d%%)', hits, total, math.floor(hits / total * 100 + 0.5))
end

-- One line about an opponent, from their stored record. Fields are optional:
-- a record with nothing in it reads as 'nothing recorded yet'.
function Pure.summarise(entry)
    if type(entry) ~= 'table' then return 'nothing recorded yet' end
    local parts = {}
    if type(entry.bloodline) == 'string' and entry.bloodline ~= '' then parts[#parts + 1] = entry.bloodline end
    if type(entry.combatType) == 'string' and entry.combatType ~= '' then parts[#parts + 1] = entry.combatType end
    if type(entry.weapon) == 'string' and entry.weapon ~= '' then parts[#parts + 1] = entry.weapon end
    if (entry.swingsSeen or 0) > 0 then
        parts[#parts + 1] = 'guards ' .. Pure.rate(entry.guards, entry.swingsSeen)
    elseif (entry.guards or 0) > 0 then
        parts[#parts + 1] = tostring(entry.guards) .. ' guards'
    end
    if Pure.isFinite(entry.guardLead) and (entry.guardSamples or 0) > 0 then
        parts[#parts + 1] = 'lead ' .. Pure.fmtSeconds(entry.guardLead)
    end
    if (entry.blockBreaks or 0) > 0 then parts[#parts + 1] = tostring(entry.blockBreaks) .. ' broken' end
    if #parts == 0 then return 'nothing recorded yet' end
    return table.concat(parts, ' | ')
end

-- What to do about an opponent, from the same record. Advice only follows
-- from counts large enough to mean something; under that it says so.
function Pure.advise(entry, minSamples)
    minSamples = minSamples or 6
    if type(entry) ~= 'table' then return 'no record' end
    local seen = entry.swingsSeen or 0
    if seen < minSamples then
        return string.format('only %d swings recorded, need %d', seen, minSamples)
    end
    local guardRate = (entry.guards or 0) / seen
    if guardRate >= 0.5 then
        return 'guards half your swings or more: open with a block breaker, not a normal'
    end
    if guardRate >= 0.2 then
        return 'guards sometimes: vary the first hit, keep a breaker for the third'
    end
    return 'rarely guards: normal strings land'
end

-- A readable line for one animation track.
function Pure.trackLine(name, priority, length, position, speed)
    local left = (Pure.isFinite(length) and Pure.isFinite(position)) and (length - position) or nil
    local bits = { tostring(name or '?') }
    if priority and priority ~= '' then bits[#bits + 1] = tostring(priority) end
    if Pure.isFinite(length) and length > 0 then
        bits[#bits + 1] = Pure.fmtSeconds(length)
        if left and left >= 0 then bits[#bits + 1] = Pure.fmtSeconds(left) .. ' left' end
    end
    if Pure.isFinite(speed) and math.abs(speed - 1) > 0.01 then
        bits[#bits + 1] = string.format('x%.2f', speed)
    end
    return table.concat(bits, '  ')
end

-- Is a point inside an axis-aligned box of `size` centred on `centre`, with
-- `pad` studs of slack? All arguments are plain numbers.
function Pure.pointInBox(px, py, pz, cx, cy, cz, sx, sy, sz, pad)
    pad = pad or 0
    if not (Pure.isFinite(px) and Pure.isFinite(cx) and Pure.isFinite(sx)) then return false end
    return math.abs(px - cx) <= sx / 2 + pad
       and math.abs(py - cy) <= sy / 2 + pad
       and math.abs(pz - cz) <= sz / 2 + pad
end

-- Angle in degrees between a look direction and the direction to a point.
-- A degenerate vector answers 180, so it is never inside a cone.
function Pure.angleBetween(lx, ly, lz, dx, dy, dz)
    local ll = math.sqrt(lx * lx + ly * ly + lz * lz)
    local dl = math.sqrt(dx * dx + dy * dy + dz * dz)
    if not (Pure.isFinite(ll) and Pure.isFinite(dl)) or ll < 1e-6 or dl < 1e-6 then return 180 end
    local cos = (lx * dx + ly * dy + lz * dz) / (ll * dl)
    if cos > 1 then cos = 1 elseif cos < -1 then cos = -1 end
    return math.deg(math.acos(cos))
end

-- Picks a target by a blend of how centred it is and how close it is, which
-- is what a human picks: `bias` of 1 is angle only, 0 is distance only.
-- candidates carry x, y, z. Returns entry, angle, distance.
function Pure.pickTarget(candidates, ex, ey, ez, lx, ly, lz, fovDeg, range, bias)
    bias = bias == nil and 0.7 or bias
    local best, bestScore, bestAngle, bestDist
    for _, c in ipairs(candidates) do
        if Pure.isFinite(c.x) and Pure.isFinite(c.y) and Pure.isFinite(c.z) then
            local dx, dy, dz = c.x - ex, c.y - ey, c.z - ez
            local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
            if dist <= range and dist > 0 then
                local angle = Pure.angleBetween(lx, ly, lz, dx, dy, dz)
                if angle <= fovDeg then
                    local score = bias * (angle / fovDeg) + (1 - bias) * (dist / range)
                    if not bestScore or score < bestScore then
                        best, bestScore, bestAngle, bestDist = c, score, angle, dist
                    end
                end
            end
        end
    end
    return best, bestAngle, bestDist
end

-- How far to turn this frame, as a fraction, for a given strength and frame
-- time. strength 0 does nothing, 1 snaps. Framerate independent.
function Pure.turnAlpha(strength, dt)
    if not (Pure.isFinite(strength) and Pure.isFinite(dt)) then return 0 end
    if strength <= 0 then return 0 end
    if strength >= 1 then return 1 end
    local alpha = 1 - math.exp(-strength * 12 * dt)
    if alpha < 0 then return 0 end
    if alpha > 1 then return 1 end
    return alpha
end

-- Keeps the newest `limit` entries of a log in place.
function Pure.pushLog(log, line, limit)
    log[#log + 1] = line
    while #log > (limit or 50) do table.remove(log, 1) end
    return log
end


-- formatting
assert(Pure.fmtSeconds(0.25) == "250ms", "sub-second reads in ms")
assert(Pure.fmtSeconds(1.2) == "1.20s", "over a second reads in s")
assert(Pure.fmtSeconds(nil) == "-" and Pure.fmtSeconds(0/0) == "-", "nothing to show reads as a dash")

-- the perfect window
assert(Pure.windowVerdict(-0.1, 0.25) == "perfect", "pressed inside the window")
assert(Pure.windowVerdict(-0.4, 0.25) == "early", "window closed before the hit")
assert(Pure.windowVerdict(0.05, 0.25) == "late", "pressed after the hit")
assert(Pure.windowVerdict(-0.25, 0.25) == "perfect", "the edge still counts")
assert(math.abs(Pure.pressLead(0.25) - 0.125) < 1e-9, "press half a window early")
assert(Pure.pressLead(0) == 0 and Pure.pressLead(nil) == 0, "no window means press on the hit")

-- rolling mean
local m, n = 0, 0
m, n = Pure.rollMean(m, n, 0.2); assert(m == 0.2 and n == 1, "first sample is the mean")
m, n = Pure.rollMean(m, n, 0.4); assert(math.abs(m - 0.3) < 1e-9 and n == 2, "second sample averages")
m, n = Pure.rollMean(m, n, 0/0); assert(math.abs(m - 0.3) < 1e-9 and n == 2, "a non-number is ignored")

-- rates and summaries
assert(Pure.rate(7, 19) == "7 / 19 (37%)", "rate")
assert(Pure.rate(0, 0) == "none seen", "nothing seen")
assert(Pure.summarise(nil) == "nothing recorded yet", "no record")
assert(Pure.summarise({}) == "nothing recorded yet", "empty record")
local e = { bloodline = "Hyuga", combatType = "Fist", guards = 6, swingsSeen = 10, guardLead = 0.18, guardSamples = 6 }
local line = Pure.summarise(e)
assert(line:find("Hyuga") and line:find("6 / 10") and line:find("180ms"), "summary carries what matters: " .. line)
assert(Pure.advise({ swingsSeen = 2 }, 6):find("need 6"), "too few samples says so")
assert(Pure.advise({ swingsSeen = 10, guards = 6 }, 6):find("block breaker"), "heavy guarder advice")
assert(Pure.advise({ swingsSeen = 10, guards = 0 }, 6):find("rarely"), "light guarder advice")

-- track line
local tl = Pure.trackLine("GreatswordSwing1", "Action2", 1.2, 0.3, 1)
assert(tl:find("GreatswordSwing1") and tl:find("Action2") and tl:find("900ms left"), "track line: " .. tl)
assert(Pure.trackLine(nil, nil, nil, nil, nil) == "?", "an unknown track is a question mark")

-- hitbox overlap
assert(Pure.pointInBox(0,0,0, 0,0,0, 4,4,4, 0) == true, "centre is inside")
assert(Pure.pointInBox(3,0,0, 0,0,0, 4,4,4, 0) == false, "outside is outside")
assert(Pure.pointInBox(3,0,0, 0,0,0, 4,4,4, 2) == true, "slack counts")

-- aim geometry
assert(math.abs(Pure.angleBetween(0,0,-1, 0,0,-5)) < 1e-9, "dead ahead is 0")
assert(Pure.angleBetween(0,0,0, 0,0,-1) == 180, "a degenerate look never aims")
local cands = {
    { name = "centred far", x = 0, y = 0, z = -180 },
    { name = "wide close",  x = 30, y = 0, z = -30 },
}
local pick = Pure.pickTarget(cands, 0,0,0, 0,0,-1, 60, 300, 1)
assert(pick.name == "centred far", "bias 1 picks the centred one")
pick = Pure.pickTarget(cands, 0,0,0, 0,0,-1, 60, 300, 0)
assert(pick.name == "wide close", "bias 0 picks the close one")
assert(Pure.pickTarget(cands, 0,0,0, 0,0,1, 60, 300, 1) == nil, "looking the other way picks nothing")
assert(Pure.pickTarget(cands, 0,0,0, 0,0,-1, 60, 20, 1) == nil, "out of range picks nothing")
assert(Pure.pickTarget({}, 0,0,0, 0,0,-1, 60, 300, 1) == nil, "no candidates, no pick")

-- turn rate
assert(Pure.turnAlpha(0, 1/60) == 0, "no strength, no turn")
assert(Pure.turnAlpha(1, 1/60) == 1, "full strength snaps")
local a60 = Pure.turnAlpha(0.25, 1/60)
local a30 = Pure.turnAlpha(0.25, 1/30)
assert(a30 > a60 and a30 < 2.05 * a60, "a longer frame turns more, not twice as much")

-- log
local log = {}
for i = 1, 5 do Pure.pushLog(log, "line " .. i, 3) end
assert(#log == 3 and log[1] == "line 3", "the log keeps the newest")
print("bloodlines combat pure checks passed")
