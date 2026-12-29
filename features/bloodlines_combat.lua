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

return function(State, Tabs, Services, Library)

State.BloodlinesCombatPure = Pure

local Players           = Services.Players
local RunService        = Services.RunService
local ReplicatedStorage = Services.ReplicatedStorage
local LocalPlayer       = Services.LocalPlayer
local HttpService       = game:GetService('HttpService')

local PLACE_ID = 10266164381
if game.PlaceId ~= PLACE_ID then return end

local Tab = Tabs.combat or Tabs.bloodlines
if not Tab then
    pcall(function() warn('[Yazu] bloodlines_combat: no tab to attach to') end)
    return
end

-- ---------------------------------------------------------------
--  cleanup registry, one path for a failed start and for Unload
-- ---------------------------------------------------------------
local cleanups = {}
local function onCleanup(fn) cleanups[#cleanups + 1] = fn end
local function runCleanups()
    for i = #cleanups, 1, -1 do pcall(cleanups[i]) end
    cleanups = {}
end
if type(Library.OnUnload) == 'function' then Library:OnUnload(runCleanups) end

local function connect(signal, fn)
    if not signal or type(signal.Connect) ~= 'function' then return nil end
    local conn = signal:Connect(fn)
    onCleanup(function() pcall(function() conn:Disconnect() end) end)
    return conn
end

-- Every per-frame body runs inside this, so one throw cannot take the rest
-- of the module down with it. The last error is shown in the Status group.
local status = { err = nil, hitboxes = 0, tracked = 0, book = 0, probe = 'not run' }
local function guarded(name, fn)
    return function(...)
        local ok, err = pcall(fn, ...)
        if not ok then status.err = name .. ': ' .. tostring(err) end
    end
end

-- ---------------------------------------------------------------
--  GameManager: the game's own combat data
--  Required, not copied. The dump values below are only what this build
--  held on 2026-12-28, used when the module cannot be read at all.
-- ---------------------------------------------------------------
local GameManager
do
    local node = ReplicatedStorage:FindFirstChild('GameManager')
    if node then
        local ok, mod = pcall(require, node)
        if ok and type(mod) == 'table' then GameManager = mod end
    end
end

-- Dump values, for display when the module is unreadable. Each one is in
-- GameManager.Settings on PlaceVersion 1695.
local FALLBACK_SETTINGS = {
    PerfectBlockWindow = 0.25, PerfectBlockCooldown = 0.6, PerfectBlockStunTime = 2,
    BlockCooldown = 0.5, BlockBreakStunTime = 2, MeleeStunTime = 0.6,
    DashCooldown = 2.6, DashTime = 0.4, ClashTime = 0.2, ChipDamage = 0.2,
    StunSpeed = 10, StunJump = 0, MaxKnockTime = 12, RegenRate = 0.375,
    SubCooldown = 8, SubCost = 5, ChakraDashCost = 3, CarryCooldown = 1,
    HoldTimeToPunish = 0.6, HoldPunish = 0.4, BaseSpeed = 16, BaseJump = 50,
    AwakeningTime = 40, AwakeningCooldown = 60,
    ArmorBreakRangeMin = 15, ArmorBreakRangeMax = 25, BlockBreakerNote = true,
}

-- One timing, live from the module when it is there.
local function timing(key)
    local live = GameManager and GameManager.Settings and GameManager.Settings[key]
    if type(live) == 'number' then return live, true end
    local fb = FALLBACK_SETTINGS[key]
    if type(fb) == 'number' then return fb, false end
    return nil, false
end

-- asset id -> animation name, built from GameManager.Animations. An entry is
-- either a bare id or { ID = , Speed = }.
local animName = {}
do
    local src = GameManager and GameManager.Animations
    if type(src) == 'table' then
        for name, value in pairs(src) do
            local id = value
            if type(value) == 'table' then id = value.ID end
            if id ~= nil then animName[tostring(id)] = name end
        end
    end
end
local animNameCount = 0
for _ in pairs(animName) do animNameCount = animNameCount + 1 end

-- Resolves a playing track to the game's own name for it. A track loaded by
-- GameManager:getAnimation already carries the name, so that is preferred;
-- the id map covers tracks named by something else.
local function trackName(track)
    local ok, name = pcall(function() return track.Name end)
    if ok and type(name) == 'string' and name ~= '' and name ~= 'Animation' then return name end
    local ok2, id = pcall(function() return track.Animation and track.Animation.AnimationId end)
    if ok2 and type(id) == 'string' then
        local num = string.match(id, '(%d+)')
        if num and animName[num] then return animName[num] end
        if num then return 'id ' .. num end
    end
    return '?'
end

-- Per combat type, the game's own numbers.
local function combatInfo(combatType)
    local tbl = GameManager and GameManager.Combat and GameManager.Combat[combatType]
    if type(tbl) ~= 'table' then return nil end
    local out = { comboLength = tbl.ComboLength, cooldown = tbl.CooldownTime, blockCount = tbl.BlockCount }
    if type(tbl.Damage) == 'table' then
        out.normal, out.heavy = tbl.Damage.NormalAttack, tbl.Damage.HeavyAttack
    end
    if type(tbl.Combo) == 'table' then
        local names = {}
        for _, v in pairs(tbl.Combo) do
            if type(v) == 'string' then names[#names + 1] = v end
        end
        out.combo = names
    end
    return out
end

-- ---------------------------------------------------------------
--  character state, read from the replicated Settings folder
-- ---------------------------------------------------------------
local FLAGS = { 'Blocking', 'canPerfectBlock', 'Stunned', 'ParryStun', 'HyperArmour', 'Invincible',
    'ArmorBroken', 'CanClash', 'WeaponClashing', 'MeleeCooldown', 'HeavyCooldown', 'Knocked',
    'BeingGripped', 'Burrowing', 'InGround', 'Jailed', 'Landed' }
local STRINGS = { 'CurrentSkill', 'CombatType', 'CurrentWeapon', 'Awakened', 'Bloodline',
    'Gripping', 'Ring1', 'Ring2', 'RecentDamageDealer' }
local NUMBERS = { 'StunPriority', 'StunID', 'KnockedTime', 'RecentDamage', 'OutOfCombat',
    'SubCooldown', 'AwakeningCooldown', 'JumpCounters', 'CombatCount' }

-- The game's own lookup has two places, and this had one:
--     Object:FindFirstChild("Settings")
--       or ReplicatedStorage.Settings:FindFirstChild(Object.Name)
-- A character whose folder lives in ReplicatedStorage read as having no
-- settings at all, which is every value on this page quietly missing rather
-- than wrong. The local player's own folder turned out to be exactly that
-- case, found when the substitution readout came back unreadable.
local function settingsOf(model)
    if not model then return nil end
    local folder = model:FindFirstChild('Settings')
    if folder and folder:IsA('Folder') then return folder end
    local shared = game:GetService('ReplicatedStorage'):FindFirstChild('Settings')
    folder = shared and shared:FindFirstChild(model.Name)
    if folder and folder:IsA('Folder') then return folder end
    return nil
end

local function valueOf(folder, name)
    local node = folder and folder:FindFirstChild(name)
    if node and node:IsA('ValueBase') then return node.Value end
    return nil
end

-- Seconds of stun left, from the folder's own stunEndTime attribute. The
-- attribute is a workspace clock stamp, so it is compared with the same clock.
local function stunLeft(folder)
    if not folder then return nil end
    local ok, endTime = pcall(function() return folder:GetAttribute('stunEndTime') end)
    if not ok or type(endTime) ~= 'number' or endTime <= 0 then return nil end
    local now = workspace:GetServerTimeNow()
    local left = endTime - now
    if left < 0 then return 0 end
    if left > 60 then return nil end   -- not the clock we think it is; say nothing
    return left
end

local function getCharacter()
    local char = LocalPlayer.Character
    if not char then return nil end
    local hum = char:FindFirstChildOfClass('Humanoid')
    local root = char:FindFirstChild('HumanoidRootPart')
    if hum and root and hum.Health > 0 then return char, hum, root end
    return nil
end

-- Living other players, with their model and root.
local function others()
    local list = {}
    for _, player in ipairs(Players:GetPlayers()) do
        if player ~= LocalPlayer then
            local char = player.Character
            local hum = char and char:FindFirstChildOfClass('Humanoid')
            local root = char and char:FindFirstChild('HumanoidRootPart')
            if hum and root and hum.Health > 0 then
                list[#list + 1] = { name = player.Name, player = player, model = char, hum = hum, root = root }
            end
        end
    end
    return list
end

-- Combat NPCs, by the StringValue the game puts on each one.
local function combatNpcs()
    local list = {}
    for _, child in ipairs(workspace:GetChildren()) do
        if child:IsA('Model') then
            local kind = child:FindFirstChild('NPC')
            if kind and kind:IsA('StringValue') and kind.Value == 'Combat' then
                local hum = child:FindFirstChildOfClass('Humanoid')
                local root = child:FindFirstChild('HumanoidRootPart')
                if hum and root and hum.Health > 0 then
                    list[#list + 1] = { name = child.Name, model = child, hum = hum, root = root }
                end
            end
        end
    end
    return list
end

-- ---------------------------------------------------------------
--  UI
-- ---------------------------------------------------------------
-- Flat, and split by what each part is for. Reading an opponent and aiming
-- at one are both Combat; drawing the visualizer is an overlay; the move log
-- and the punish table are how the parry gets taught, so they belong with
-- the Builder.
local VisGrp    = (Tabs.blOverlays or Tab):AddLeftGroupbox('Visualizer')
local StateGrp  = (Tabs.blOverlays or Tab):AddLeftGroupbox('State')
local LogGrp    = (Tabs.blBuilder or Tab):AddLeftGroupbox('Move Log')
local PunishGrp = (Tabs.blBuilder or Tab):AddLeftGroupbox('Punish')
local BookGrp   = (Tabs.blCombat or Tab):AddLeftGroupbox('Opponent Book')
local BookCfg   = (Tabs.blCombat or Tab):AddLeftGroupbox('Book Recording')
local JutsuGrp  = (Tabs.blCombat or Tab):AddRightGroupbox('Jutsu')
local AssistGrp = (Tabs.blCombat or Tab):AddRightGroupbox('Aim Assist')
local BoxGrp    = (Tabs.blCombat or Tab):AddRightGroupbox('Hitboxes')
local TimeGrp   = (Tabs.blBuilder or Tab):AddRightGroupbox('Timings')
local ProbeGrp  = (Tabs.blReports or Tabs.blSafety or Tab):AddRightGroupbox('Probe')
local StatusGrp = (Tabs.blHome or Tab):AddRightGroupbox('Status')

VisGrp:AddToggle('BLC_Visualizer', { Text = 'Visualizer', Default = true,
    Tooltip = 'Shows, over each enemy, the animation they are playing, resolved to the name the game uses for it.' })
VisGrp:AddToggle('BLC_VisPlayers', { Text = 'Players', Default = true })
VisGrp:AddToggle('BLC_VisNpcs', { Text = 'Combat NPCs', Default = false })
VisGrp:AddToggle('BLC_VisState', { Text = 'Add their state flags', Default = true,
    Tooltip = 'Blocking, perfect-guard window, stun with the time left, hyper armour, invincible, armour broken, clash.' })
VisGrp:AddToggle('BLC_VisCombo', { Text = 'Add combo step and damage', Default = true,
    -- Matches the playing animation against GameManager.Combat for their combat
    -- type, so the step number and its damage come from the game, not from a
    -- guess.
    Tooltip = 'Name the combat step they are on' })
VisGrp:AddSlider('BLC_VisDistance', { Text = 'Distance (studs)', Default = 300, Min = 30, Max = 600, Rounding = 0,
    Tooltip = 'GameManager.Settings.RenderDistance is 600 on this build.' })
local VisStatus = VisGrp:AddLabel('No enemy read yet.', true)

local StateTitle = StateGrp:AddLabel('Nearest enemy state', true)
local StateBody  = StateGrp:AddLabel('nothing in range', true)
StateGrp:AddToggle('BLC_StateSelf', { Text = 'My Own State', Default = false })

LogGrp:AddToggle('BLC_Log', { Text = 'Move Log', Default = true,
    Tooltip = 'Every animation an enemy starts, with the time between it and the one before.' })
LogGrp:AddSlider('BLC_LogLength', { Text = 'Lines kept', Default = 24, Min = 6, Max = 80, Rounding = 0 })
local LogBody = LogGrp:AddLabel('empty', true)

PunishGrp:AddLabel('An opening is a state the game itself is in, not a guess: Stunned with its stunEndTime, ArmorBroken, Knocked with KnockedTime, ParryStun. The window left is counted off the same clock the server stamped it with.', true)
PunishGrp:AddToggle('BLC_Punish', { Text = 'Punish', Default = true })
PunishGrp:AddToggle('BLC_PunishMark', { Text = 'Colour Their Billboard', Default = true })
local PunishBody = PunishGrp:AddLabel('nothing open', true)
PunishGrp:AddToggle('BLC_DamageFeed', { Text = 'Damage feed', Default = true,
    Tooltip = 'Reads your own RecentDamage and RecentDamageDealer values, which the server writes into your Settings folder.' })
local DamageBody = PunishGrp:AddLabel('no damage seen yet', true)

BoxGrp:AddToggle('BLC_Hitboxes', { Text = 'Hitboxes', Default = false,
    -- The game builds every hitbox as a Part named Hitbox in workspace.Debris at
    -- Transparency 1 (GameManager.hitBoxCreate). This makes those parts visible
    -- as they are: the real size, the real position, no guessing.
    Tooltip = 'Draw the game\'s own hitboxes' })
BoxGrp:AddSlider('BLC_BoxTransparency', { Text = 'Fill transparency', Default = 0.75, Min = 0, Max = 1, Rounding = 2 })
BoxGrp:AddToggle('BLC_BoxOutline', { Text = 'Outline them', Default = true })
BoxGrp:AddToggle('BLC_BoxWarn', { Text = 'Colour The One On Me', Default = true })
local BoxStatus = BoxGrp:AddLabel('none seen yet', true)

local TimeBody = TimeGrp:AddLabel('reading GameManager...', true)
TimeGrp:AddToggle('BLC_TimeLive', { Text = 'Re-read Live', Default = false,
    Tooltip = 'Off: read once at load. On: pick up a change the developers push without a rejoin.' })

ProbeGrp:AddLabel('The block-start call is not in the dump because the decompiler refused the key-down handler ("irreducible bytecode cannot be decompiled safely" at ClientGui.LocalScript L12452). The call itself is still in the bytecode. This reads the string constants out of that function so the name can be recovered.', true)
local ProbeStatus = ProbeGrp:AddLabel('not run', true)

-- ---------------------------------------------------------------
--  AIM
--  Two different things, kept apart on purpose.
--
--  Jutsu aim is silent. The client already reports where it points, every
--  Heartbeat the point moves, with
--    UnreliableRemoteEvent:FireServer("UpdateMousePosition", Mouse.Hit.p)
--  (ClientGui.LocalScript L16743), and the server keeps the last one. This
--  replaces the argument of that call, and only while you are actually
--  charging, holding or casting, read from the client's own state table
--  (v.ChargingChakra, v.HoldingSkill, v.Casting, v.skillInUse and
--  Settings.CurrentSkill). Outside a cast your real point goes up unchanged,
--  so the stored point is only ever wrong when a jutsu is about to read it.
--
--  Aim assist is not silent: it turns the camera. That is what makes it feel
--  like assistance rather than a snap, and what makes it visible to anyone
--  watching your screen.
--
--  The namecall hook belongs to features/bloodlines.lua, which keeps it in
--  getgenv().__YazuBloodlinesHook. This drives that hook rather than
--  installing a second one, and stands aside while that file's own Aim Point
--  toggle is on, so the two never fight over the same field.
-- ---------------------------------------------------------------
local hook = (type(getgenv) == 'function' and getgenv() or _G).__YazuBloodlinesHook

JutsuGrp:AddToggle('BLC_JutsuAim', { Text = 'Jutsu', Default = false,
    Tooltip = 'Points the stored aim at your target only while you are charging, holding or casting. Your camera does not move.' })
JutsuGrp:AddToggle('BLC_JutsuPlayers', { Text = 'Players', Default = true })
JutsuGrp:AddToggle('BLC_JutsuNpcs', { Text = 'Combat NPCs', Default = false })
JutsuGrp:AddDropdown('BLC_JutsuPart', { Text = 'Aim part', Default = 'HumanoidRootPart',
    Values = { 'HumanoidRootPart', 'Head', 'Torso' } })
JutsuGrp:AddSlider('BLC_JutsuFov', { Text = 'Field of view (degrees)', Default = 60, Min = 5, Max = 180, Rounding = 0 })
JutsuGrp:AddSlider('BLC_JutsuRange', { Text = 'Range (studs)', Default = 200, Min = 20, Max = 600, Rounding = 0 })
JutsuGrp:AddSlider('BLC_JutsuBias', { Text = 'Centred Vs Close', Default = 0.7, Min = 0, Max = 1, Rounding = 2 })
JutsuGrp:AddSlider('BLC_JutsuLead', { Text = 'Lead the target (ms)', Default = 0, Min = 0, Max = 400, Rounding = 0,
    -- Aims where the target is heading. Uncalibrated: nothing in the dump gives
    -- projectile speeds, so the right value is per jutsu and has to be felt out.
    Tooltip = 'Lead the target with jutsu. Uncalibrated' })
JutsuGrp:AddToggle('BLC_JutsuSkipGuard', { Text = 'Skip anyone in their perfect window', Default = false,
    Tooltip = 'Reads their own canPerfectBlock value. A jutsu thrown into an open guard window is a wasted jutsu.' })
local JutsuStatus = JutsuGrp:AddLabel('off', true)

AssistGrp:AddToggle('BLC_AimAssist', { Text = 'Aim Assist', Default = false,
    Tooltip = 'Turns the camera toward the target. Visible on your screen and in a recording.' })
AssistGrp:AddSlider('BLC_AssistStrength', { Text = 'Strength', Default = 0.25, Min = 0.02, Max = 1, Rounding = 2 })
AssistGrp:AddSlider('BLC_AssistFov', { Text = 'Only inside this many degrees', Default = 35, Min = 5, Max = 180, Rounding = 0 })
AssistGrp:AddSlider('BLC_AssistRange', { Text = 'Range (studs)', Default = 120, Min = 20, Max = 600, Rounding = 0 })
AssistGrp:AddDropdown('BLC_AssistWhen', { Text = 'Active', Default = 'While casting',
    Values = { 'While casting', 'While holding a mouse button', 'Always' } })
local AssistStatus = AssistGrp:AddLabel('off', true)

local StatusBody = StatusGrp:AddLabel('idle', true)

local function setLabel(label, text)
    pcall(function() label:SetText(text) end)
end

-- ---------------------------------------------------------------
--  TIMINGS
-- ---------------------------------------------------------------
local TIMING_KEYS = {
    { 'PerfectBlockWindow', 'perfect block window' },
    { 'PerfectBlockCooldown', 'perfect block cooldown' },
    { 'PerfectBlockStunTime', 'stun you get for landing one' },
    { 'BlockCooldown', 'block cooldown' },
    { 'BlockBreakStunTime', 'stun from a broken block' },
    { 'MeleeStunTime', 'melee stun' },
    { 'ClashTime', 'clash' },
    { 'DashTime', 'dash' },
    { 'DashCooldown', 'dash cooldown' },
    { 'SubCooldown', 'substitution cooldown' },
    { 'HoldTimeToPunish', 'hold before a punish' },
    { 'MaxKnockTime', 'max knocked time' },
    { 'ChipDamage', 'chip damage through a block' },
}

local function refreshTimings()
    local lines, anyLive = {}, false
    for _, pair in ipairs(TIMING_KEYS) do
        local value, live = timing(pair[1])
        if value ~= nil then
            anyLive = anyLive or live
            lines[#lines + 1] = string.format('%s: %s%s', pair[2],
                (pair[1] == 'ChipDamage') and tostring(value) or Pure.fmtSeconds(value),
                live and '' or '  (dump value, module unreadable)')
        end
    end
    local lead = Pure.pressLead(select(1, timing('PerfectBlockWindow')) or 0)
    lines[#lines + 1] = 'press this long before the hit to sit mid-window: ' .. Pure.fmtSeconds(lead)
    lines[#lines + 1] = animNameCount > 0
        and (tostring(animNameCount) .. ' animation names read from the module')
        or 'animation names unavailable: GameManager.Animations could not be read'
    setLabel(TimeBody, table.concat(lines, '\n'))
    return anyLive
end
refreshTimings()

do
    local running = true
    onCleanup(function() running = false end)
    task.spawn(function()
        while running do
            if Toggles.BLC_TimeLive and Toggles.BLC_TimeLive.Value then pcall(refreshTimings) end
            task.wait(5)
        end
    end)
end

-- ---------------------------------------------------------------
--  OPPONENT BOOK
--  One record per player name. A guard is recorded from the rising edge of
--  their own canPerfectBlock value; a swing of mine is recorded when my own
--  CombatCount goes up, which is the counter the game itself increments.
--  The lead is the gap between my swing and their guard, so it answers "how
--  early do they put the block up", which is the thing worth knowing.
-- ---------------------------------------------------------------
local BOOK_FILE = 'Yazu/bloodlines_book.json'
local book = {}

local function bookEntry(name)
    local e = book[name]
    if not e then
        e = { guards = 0, swingsSeen = 0, blocks = 0, blockBreaks = 0, stuns = 0,
              guardLead = 0, guardSamples = 0, bloodline = '', combatType = '', weapon = '',
              lastSeen = 0 }
        book[name] = e
    end
    return e
end

local function bookCount()
    local n = 0
    for _ in pairs(book) do n = n + 1 end
    return n
end

local function saveBook()
    if type(writefile) ~= 'function' then return false, 'writefile unavailable' end
    local ok, encoded = pcall(function() return HttpService:JSONEncode(book) end)
    if not ok then return false, 'encode failed: ' .. tostring(encoded) end
    if type(makefolder) == 'function' and type(isfolder) == 'function' and not isfolder('Yazu') then
        pcall(makefolder, 'Yazu')
    end
    local ok2, err = pcall(writefile, BOOK_FILE, encoded)
    if not ok2 then return false, tostring(err) end
    return true, BOOK_FILE
end

local function loadBook()
    if type(readfile) ~= 'function' or type(isfile) ~= 'function' then return false, 'readfile unavailable' end
    if not isfile(BOOK_FILE) then return false, 'no saved book yet' end
    local ok, text = pcall(readfile, BOOK_FILE)
    if not ok then return false, tostring(text) end
    local ok2, decoded = pcall(function() return HttpService:JSONDecode(text) end)
    if not ok2 or type(decoded) ~= 'table' then return false, 'the saved book could not be read' end
    book = decoded
    return true, bookCount() .. ' records'
end

local BookBody = BookGrp:AddLabel('empty', true)
BookGrp:AddToggle('BLC_BookShow', { Text = 'Opponent Book', Default = true })
BookGrp:AddSlider('BLC_BookMin', { Text = 'Swings before advice', Default = 6, Min = 2, Max = 40, Rounding = 0 })
BookGrp:AddButton({ Text = 'Save book', Func = function()
    local ok, info = saveBook()
    Library:Notify(ok and ('Book saved: ' .. tostring(info)) or ('Book not saved: ' .. tostring(info)), 6)
end })
BookGrp:AddButton({ Text = 'Load book', Func = function()
    local ok, info = loadBook()
    Library:Notify(ok and ('Book loaded: ' .. tostring(info)) or ('Book not loaded: ' .. tostring(info)), 6)
end })
BookGrp:AddButton({ Text = 'Clear book', Func = function()
    book = {}
    Library:Notify('Book cleared (the saved file is untouched until you save again)', 6)
end })

BookCfg:AddToggle('BLC_Record', { Text = 'Book Recording', Default = true,
    Tooltip = 'Watches each enemy\'s own canPerfectBlock, Blocking and ArmorBroken values and keeps a count per player.' })
BookCfg:AddToggle('BLC_AutoSave', { Text = 'Save when a record changes', Default = false,
    Tooltip = 'Writes the file at most once every 20 seconds.' })
BookCfg:AddToggle('BLC_RecordNpcs', { Text = 'Record Combat NPCs too', Default = false })
local RecordBody = BookCfg:AddLabel('not recording yet', true)

pcall(loadBook)

-- ---------------------------------------------------------------
--  watchers
--  One table per tracked character: its flags as last seen, its animation
--  log, and the time of its last guard. Entries are dropped when the model
--  goes away, so nothing accumulates across deaths.
-- ---------------------------------------------------------------
local tracked = setmetatable({}, { __mode = 'k' })
local moveLog = {}
local mySwings = { count = nil, at = 0 }
local lastSaveAt = 0

local function trackFor(model, name)
    local t = tracked[model]
    if not t then
        t = { name = name, flags = {}, lastAnim = nil, lastAnimAt = 0, guardAt = 0, conns = {} }
        tracked[model] = t
        local hum = model:FindFirstChildOfClass('Humanoid')
        if hum then
            local conn = hum.AnimationPlayed:Connect(function(track)
                local okName, resolved = pcall(trackName, track)
                if not okName then return end
                local now = os.clock()
                local gap = t.lastAnimAt > 0 and (now - t.lastAnimAt) or nil
                t.lastAnim, t.lastAnimAt = resolved, now
                t.track = track
                if Toggles.BLC_Log.Value then
                    Pure.pushLog(moveLog, string.format('%s  %s%s', name, resolved,
                        gap and string.format('  (+%s)', Pure.fmtSeconds(gap)) or ''),
                        Options.BLC_LogLength.Value)
                end
            end)
            t.conns[#t.conns + 1] = conn
            onCleanup(function() pcall(function() conn:Disconnect() end) end)
        end
    end
    t.name = name
    return t
end

-- The animation tracks a character is playing right now.
local function playingTracks(model)
    local hum = model:FindFirstChildOfClass('Humanoid')
    if not hum then return {} end
    local ok, list = pcall(function() return hum:GetPlayingAnimationTracks() end)
    if not ok or type(list) ~= 'table' then return {} end
    return list
end

-- The lines that go over one enemy, and the state text for the panel.
local function describe(entry)
    local folder = settingsOf(entry.model)
    local bits = {}
    local best, bestPriority = nil, -1
    for _, track in ipairs(playingTracks(entry.model)) do
        local ok, priority = pcall(function() return track.Priority and track.Priority.Value or 0 end)
        local rank = (ok and type(priority) == 'number') and priority or 0
        if rank > bestPriority then best, bestPriority = track, rank end
    end
    local moveText = '-'
    if best then
        local ok, line = pcall(function()
            local priority = best.Priority and best.Priority.Name or ''
            return Pure.trackLine(trackName(best), priority, best.Length, best.TimePosition, best.Speed)
        end)
        if ok then moveText = line end
    elseif tracked[entry.model] and tracked[entry.model].lastAnim then
        moveText = tracked[entry.model].lastAnim .. '  (ended)'
    end
    bits[#bits + 1] = moveText

    if Toggles.BLC_VisCombo.Value and folder then
        local combatType = valueOf(folder, 'CombatType')
        local info = combatType and combatInfo(combatType)
        if info then
            local step
            if info.combo and best then
                local playing = trackName(best)
                for i, nameInCombo in ipairs(info.combo) do
                    if nameInCombo == playing then step = i break end
                end
            end
            local line = tostring(combatType)
            if step then line = line .. ' step ' .. step .. '/' .. tostring(info.comboLength or #info.combo) end
            if info.normal then line = line .. '  m1 ' .. tostring(info.normal) end
            if info.heavy then line = line .. '  m2 ' .. tostring(info.heavy) end
            bits[#bits + 1] = line
        end
    end

    if Toggles.BLC_VisState.Value and folder then
        local flags = {}
        if valueOf(folder, 'canPerfectBlock') == true then flags[#flags + 1] = 'PERFECT WINDOW' end
        if valueOf(folder, 'Blocking') == true then flags[#flags + 1] = 'blocking' end
        if valueOf(folder, 'ArmorBroken') == true then flags[#flags + 1] = 'armour broken' end
        if valueOf(folder, 'HyperArmour') == true then flags[#flags + 1] = 'hyper armour' end
        if valueOf(folder, 'Invincible') == true then flags[#flags + 1] = 'invincible' end
        if valueOf(folder, 'ParryStun') == true then flags[#flags + 1] = 'parry stun' end
        if valueOf(folder, 'CanClash') == true then flags[#flags + 1] = 'can clash' end
        if valueOf(folder, 'Knocked') == true then flags[#flags + 1] = 'knocked' end
        local stunned = valueOf(folder, 'Stunned') == true
        local left = stunLeft(folder)
        if stunned then flags[#flags + 1] = 'stunned' .. (left and (' ' .. Pure.fmtSeconds(left)) or '') end
        local skill = valueOf(folder, 'CurrentSkill')
        if type(skill) == 'string' and skill ~= '' then flags[#flags + 1] = 'casting ' .. skill end
        if #flags > 0 then bits[#bits + 1] = table.concat(flags, ', ') end
    end
    return table.concat(bits, '\n')
end

-- The full state of one character, for the State tab.
local function fullState(model, label)
    local folder = settingsOf(model)
    if not folder then return label .. ': no Settings folder' end
    local on = {}
    for _, name in ipairs(FLAGS) do
        if valueOf(folder, name) == true then on[#on + 1] = name end
    end
    local text = { label }
    text[#text + 1] = 'on: ' .. (#on > 0 and table.concat(on, ', ') or 'nothing')
    local strings = {}
    for _, name in ipairs(STRINGS) do
        local value = valueOf(folder, name)
        if type(value) == 'string' and value ~= '' and value ~= 'None' then
            strings[#strings + 1] = name .. '=' .. value
        end
    end
    if #strings > 0 then text[#text + 1] = table.concat(strings, '  ') end
    local numbers = {}
    for _, name in ipairs(NUMBERS) do
        local value = valueOf(folder, name)
        if type(value) == 'number' and value ~= 0 then
            numbers[#numbers + 1] = name .. '=' .. string.format('%.0f', value)
        end
    end
    if #numbers > 0 then text[#text + 1] = table.concat(numbers, '  ') end
    local left = stunLeft(folder)
    if left then text[#text + 1] = 'stun ends in ' .. Pure.fmtSeconds(left) end
    local hum = model:FindFirstChildOfClass('Humanoid')
    if hum then text[#text + 1] = string.format('hp %d / %d', math.floor(hum.Health), math.floor(hum.MaxHealth)) end
    return table.concat(text, '\n')
end

-- ---------------------------------------------------------------
--  openings
--  Returns a list of lines, newest state first, and the single best opening.
-- ---------------------------------------------------------------
local function openingOf(model)
    local folder = settingsOf(model)
    if not folder then return nil end
    local kinds = {}
    if valueOf(folder, 'Stunned') == true then
        local left = stunLeft(folder)
        kinds[#kinds + 1] = { kind = 'stunned', left = left,
            text = 'stunned' .. (left and (' ' .. Pure.fmtSeconds(left) .. ' left') or '') }
    end
    if valueOf(folder, 'ArmorBroken') == true then
        local stun = select(1, timing('BlockBreakStunTime'))
        kinds[#kinds + 1] = { kind = 'armour broken', left = nil,
            text = 'armour broken' .. (stun and (', the break stun is ' .. Pure.fmtSeconds(stun)) or '') }
    end
    if valueOf(folder, 'ParryStun') == true then
        local stun = select(1, timing('PerfectBlockStunTime'))
        kinds[#kinds + 1] = { kind = 'parry stun', left = nil,
            text = 'parry stunned' .. (stun and (', ' .. Pure.fmtSeconds(stun) .. ' of it') or '') }
    end
    if valueOf(folder, 'Knocked') == true then
        local knocked = valueOf(folder, 'KnockedTime')
        local maxKnock = select(1, timing('MaxKnockTime'))
        local left
        if type(knocked) == 'number' and type(maxKnock) == 'number' and knocked > 0 then
            left = maxKnock - knocked
            if left < 0 then left = 0 end
        end
        kinds[#kinds + 1] = { kind = 'knocked', left = left,
            text = 'knocked' .. (left and (' ' .. Pure.fmtSeconds(left) .. ' left') or '') }
    end
    if valueOf(folder, 'HyperArmour') == true then
        kinds[#kinds + 1] = { kind = 'hyper armour', left = nil, text = 'HYPER ARMOUR: your hit will not stop them' }
    end
    if valueOf(folder, 'Invincible') == true then
        kinds[#kinds + 1] = { kind = 'invincible', left = nil, text = 'INVINCIBLE: your hit does nothing' }
    end
    if #kinds == 0 then return nil end
    return kinds
end

-- True when the state is one you can act on, rather than one that warns you off.
local function isOpening(kinds)
    for _, k in ipairs(kinds or {}) do
        if k.kind == 'stunned' or k.kind == 'armour broken' or k.kind == 'parry stun' or k.kind == 'knocked' then
            return true, k
        end
    end
    return false, nil
end

-- ---------------------------------------------------------------
--  damage feed
-- ---------------------------------------------------------------
local damageLog = {}
local lastDamageId = nil
local function damagePass()
    if not Toggles.BLC_DamageFeed.Value then return end
    local folder = settingsOf(LocalPlayer.Character)
    if not folder then return end
    local id = valueOf(folder, 'RecentDamageID')
    if type(id) ~= 'number' then return end
    if lastDamageId == nil then lastDamageId = id return end
    if id == lastDamageId then return end
    lastDamageId = id
    local amount = valueOf(folder, 'RecentDamage')
    local dealer = valueOf(folder, 'RecentDamageDealer')
    Pure.pushLog(damageLog, string.format('%s hit you for %s',
        (type(dealer) == 'string' and dealer ~= '' ) and dealer or 'something',
        type(amount) == 'number' and string.format('%.0f', amount) or '?'), 12)
    setLabel(DamageBody, table.concat(damageLog, '\n'))
end

-- ---------------------------------------------------------------
--  recording
-- ---------------------------------------------------------------
local function recordPass(list)
    if not Toggles.BLC_Record.Value then return end
    local myFolder = settingsOf(LocalPlayer.Character)
    local myCount = myFolder and valueOf(myFolder, 'CombatCount')
    if type(myCount) == 'number' then
        if mySwings.count ~= nil and myCount > mySwings.count then
            mySwings.at = os.clock()
            for _, entry in ipairs(list) do
                local e = bookEntry(entry.name)
                e.swingsSeen = (e.swingsSeen or 0) + 1
            end
        end
        mySwings.count = myCount
    end

    local changed = false
    for _, entry in ipairs(list) do
        local folder = settingsOf(entry.model)
        if folder then
            local t = trackFor(entry.model, entry.name)
            local e = bookEntry(entry.name)
            e.lastSeen = os.time()
            local bloodline = valueOf(folder, 'Bloodline')
            if type(bloodline) == 'string' and bloodline ~= '' and e.bloodline ~= bloodline then
                e.bloodline, changed = bloodline, true
            end
            local combatType = valueOf(folder, 'CombatType')
            if type(combatType) == 'string' and combatType ~= '' and e.combatType ~= combatType then
                e.combatType, changed = combatType, true
            end
            local weapon = valueOf(folder, 'CurrentWeapon')
            if type(weapon) == 'string' and weapon ~= '' and e.weapon ~= weapon then
                e.weapon, changed = weapon, true
            end

            local guard = valueOf(folder, 'canPerfectBlock') == true
            if guard and not t.flags.canPerfectBlock then
                e.guards = (e.guards or 0) + 1
                t.guardAt = os.clock()
                if mySwings.at > 0 then
                    local lead = t.guardAt - mySwings.at
                    if lead >= -2 and lead <= 2 then
                        e.guardLead, e.guardSamples = Pure.rollMean(e.guardLead, e.guardSamples or 0, lead)
                    end
                end
                changed = true
            end
            t.flags.canPerfectBlock = guard

            local blocking = valueOf(folder, 'Blocking') == true
            if blocking and not t.flags.Blocking then e.blocks = (e.blocks or 0) + 1; changed = true end
            t.flags.Blocking = blocking

            local broken = valueOf(folder, 'ArmorBroken') == true
            if broken and not t.flags.ArmorBroken then e.blockBreaks = (e.blockBreaks or 0) + 1; changed = true end
            t.flags.ArmorBroken = broken

            local stunned = valueOf(folder, 'Stunned') == true
            if stunned and not t.flags.Stunned then e.stuns = (e.stuns or 0) + 1; changed = true end
            t.flags.Stunned = stunned
        end
    end

    if changed and Toggles.BLC_AutoSave.Value and os.clock() - lastSaveAt > 20 then
        lastSaveAt = os.clock()
        pcall(saveBook)
    end
end

-- ---------------------------------------------------------------
--  hitboxes
--  The game's own parts, revealed. Their original look is remembered so
--  switching the toggle off puts every one of them back.
-- ---------------------------------------------------------------
local shown = setmetatable({}, { __mode = 'k' })

local function restoreBox(part)
    local saved = shown[part]
    if not saved then return end
    if part.Parent then
        pcall(function()
            part.Transparency = saved.transparency
            part.Color = saved.color
            part.Material = saved.material
        end)
        if saved.box and saved.box.Parent then saved.box:Destroy() end
    end
    shown[part] = nil
end

local function restoreAllBoxes()
    for part in pairs(shown) do restoreBox(part) end
end
onCleanup(restoreAllBoxes)

local function revealBox(part, covered)
    local saved = shown[part]
    if not saved then
        saved = { transparency = part.Transparency, color = part.Color, material = part.Material }
        shown[part] = saved
        if Toggles.BLC_BoxOutline.Value then
            local box = Instance.new('SelectionBox')
            box.Adornee = part
            box.LineThickness = 0.03
            box.Transparency = 0.2
            box.Parent = part
            saved.box = box
        end
    end
    part.Transparency = Options.BLC_BoxTransparency.Value
    part.Material = Enum.Material.Neon
    local colour = covered and Color3.fromRGB(255, 70, 70) or Color3.fromRGB(90, 190, 255)
    part.Color = colour
    if saved.box then saved.box.Color3 = colour end
end

local function hitboxPass()
    local debris = workspace:FindFirstChild('Debris')
    if not debris then
        setLabel(BoxStatus, 'workspace.Debris is not there; the game builds hitboxes inside it')
        status.hitboxes = 0
        return
    end
    local _, _, myRoot = getCharacter()
    local count, covering = 0, 0
    for _, child in ipairs(debris:GetChildren()) do
        if child.Name == 'Hitbox' and child:IsA('BasePart') then
            count = count + 1
            local covered = false
            if myRoot and Toggles.BLC_BoxWarn.Value then
                local p, c, s = myRoot.Position, child.Position, child.Size
                covered = Pure.pointInBox(p.X, p.Y, p.Z, c.X, c.Y, c.Z, s.X, s.Y, s.Z, 2)
                if covered then covering = covering + 1 end
            end
            revealBox(child, covered)
        end
    end
    for part in pairs(shown) do
        if not part.Parent or part.Name ~= 'Hitbox' then restoreBox(part) end
    end
    status.hitboxes = count
    setLabel(BoxStatus, count == 0 and 'none in play right now'
        or string.format('%d in play%s', count, covering > 0 and ('  -  ' .. covering .. ' covering me') or ''))
end

-- ---------------------------------------------------------------
--  the visualizer's own billboards
-- ---------------------------------------------------------------
local folderName = 'YazuBloodlinesCombat'
local visFolder = workspace:FindFirstChild(folderName)
if visFolder then visFolder:Destroy() end
visFolder = Instance.new('Folder')
visFolder.Name = folderName
visFolder.Parent = workspace
onCleanup(function() if visFolder then visFolder:Destroy() end end)

local marks = {}
local function removeMark(key)
    local m = marks[key]
    if not m then return end
    if m.billboard then m.billboard:Destroy() end
    marks[key] = nil
end
onCleanup(function()
    for key in pairs(marks) do removeMark(key) end
end)

local function markFor(key, adornee)
    local m = marks[key]
    if m and m.adornee ~= adornee then removeMark(key) m = nil end
    if not m then
        local billboard = Instance.new('BillboardGui')
        billboard.Adornee = adornee
        billboard.AlwaysOnTop = true
        billboard.Size = UDim2.new(0, 300, 0, 72)
        billboard.StudsOffset = Vector3.new(0, 4.5, 0)
        billboard.Parent = visFolder
        local label = Instance.new('TextLabel')
        label.BackgroundTransparency = 1
        label.Size = UDim2.new(1, 0, 1, 0)
        label.TextSize = 14
        label.LineHeight = 1.15
        label.TextWrapped = false
        label.TextStrokeTransparency = 0.4
        label.TextColor3 = Color3.fromRGB(235, 235, 235)
        label.Parent = billboard
        m = { billboard = billboard, label = label, adornee = adornee }
        marks[key] = m
    end
    return m
end

-- ---------------------------------------------------------------
--  aim
-- ---------------------------------------------------------------
local clientEnv = (type(getgenv) == 'function' and getgenv()) or _G
local function clientState()
    local t = rawget(clientEnv, 'v')
    if type(t) == 'table' then return t end
    t = rawget(_G, 'v')
    if type(t) == 'table' then return t end
    return nil
end

-- Is this client in the middle of a jutsu? Every field is the game's own.
-- Returns true, reason.
local function castingNow()
    local v = clientState()
    if v then
        if v.Casting == true then return true, 'casting' end
        if v.ChargingChakra == true then return true, 'charging' end
        if v.HoldingSkill == true then return true, 'holding' end
        if type(v.skillInUse) == 'string' and v.skillInUse ~= '' then return true, v.skillInUse end
    end
    local folder = settingsOf(LocalPlayer.Character)
    local skill = folder and valueOf(folder, 'CurrentSkill')
    if type(skill) == 'string' and skill ~= '' then return true, skill end
    return false, nil
end

local function holdingMouse()
    local v = clientState()
    if not v then return false end
    return v.HoldingMouseButton1 ~= nil or v.HoldingMouseButton2 ~= nil
       or v.OriginalHoldingMouseButton1 == true
end

-- The point on a target to aim at.
local function aimPointOf(entry, wantedPart, leadMs, skipGuard)
    if skipGuard then
        local folder = settingsOf(entry.model)
        if folder and valueOf(folder, 'canPerfectBlock') == true then return nil end
    end
    local part = entry.root
    if wantedPart and wantedPart ~= 'HumanoidRootPart' then
        local other = entry.model and entry.model:FindFirstChild(wantedPart)
        if other and other:IsA('BasePart') then part = other end
    end
    local point = part.Position
    local lead = (leadMs or 0) / 1000
    if lead > 0 then
        local ok, velocity = pcall(function() return part.AssemblyLinearVelocity end)
        if ok and typeof(velocity) == 'Vector3' then point = point + velocity * lead end
    end
    return point, part.Name
end

-- Candidates for the aim features, built from the same two lists the rest of
-- the module uses so the toggles mean the same thing everywhere.
local function aimCandidates(wantPlayers, wantNpcs)
    local list = {}
    if wantPlayers then
        for _, entry in ipairs(others()) do
            local p = entry.root.Position
            entry.x, entry.y, entry.z = p.X, p.Y, p.Z
            list[#list + 1] = entry
        end
    end
    if wantNpcs then
        for _, entry in ipairs(combatNpcs()) do
            local p = entry.root.Position
            entry.x, entry.y, entry.z = p.X, p.Y, p.Z
            list[#list + 1] = entry
        end
    end
    return list
end

-- Jutsu aim. Writes the hook's aim field while a cast is up, clears it after.
-- The hook's aim field is shared with features/bloodlines.lua. Each feature
-- marks what it put there and clears only its own, so neither undoes the other.
local function releaseAim()
    if hook and hook.aimOwner == 'combat' then hook.aim, hook.aimOwner = nil, nil end
end
local function jutsuPass()
    if not Toggles.BLC_JutsuAim.Value then
        releaseAim()
        setLabel(JutsuStatus, 'off')
        return
    end
    if not hook then
        setLabel(JutsuStatus, 'needs features/bloodlines.lua loaded: it owns the namecall hook')
        return
    end
    if not hook.installed then
        setLabel(JutsuStatus, 'the hook is not installed - switch Aim Point on once in the bloodlines tab, or turn on a safety toggle, so it installs')
        return
    end
    if Toggles.BL_SilentAim and Toggles.BL_SilentAim.Value then
        releaseAim()
        setLabel(JutsuStatus, 'standing aside: Aim Point in the bloodlines tab is driving the hook')
        return
    end
    local casting, why = castingNow()
    if not casting then
        releaseAim()
        setLabel(JutsuStatus, 'armed, waiting for a cast')
        return
    end
    local camera = workspace.CurrentCamera
    if not camera then return end
    local eye, look = camera.CFrame.Position, camera.CFrame.LookVector
    local list = aimCandidates(Toggles.BLC_JutsuPlayers.Value, Toggles.BLC_JutsuNpcs.Value)
    local entry, angle, dist = Pure.pickTarget(list, eye.X, eye.Y, eye.Z, look.X, look.Y, look.Z,
        Options.BLC_JutsuFov.Value, Options.BLC_JutsuRange.Value, Options.BLC_JutsuBias.Value)
    if not entry then
        releaseAim()
        setLabel(JutsuStatus, string.format('%s: no target in the cone', tostring(why)))
        return
    end
    local point, partName = aimPointOf(entry, Options.BLC_JutsuPart.Value, Options.BLC_JutsuLead.Value,
        Toggles.BLC_JutsuSkipGuard.Value)
    if not point then
        releaseAim()
        setLabel(JutsuStatus, string.format('%s: %s is in their perfect window, held', tostring(why), entry.name))
        return
    end
    hook.aim, hook.aimOwner = point, 'combat'
    setLabel(JutsuStatus, string.format('%s -> %s %s  %.0f studs, %.0f deg, %d sent',
        tostring(why), entry.name, tostring(partName), dist or 0, angle or 0, hook.aimSent or 0))
end
onCleanup(releaseAim)

-- Camera assist, on RenderStepped so the turn is smooth.
connect(RunService.RenderStepped, guarded('assist', function(dt)
    if not Toggles.BLC_AimAssist.Value then return end
    local camera = workspace.CurrentCamera
    if not camera then return end
    local when = Options.BLC_AssistWhen.Value
    if when == 'While casting' and not castingNow() then
        setLabel(AssistStatus, 'armed, waiting for a cast')
        return
    end
    if when == 'While holding a mouse button' and not holdingMouse() then
        setLabel(AssistStatus, 'armed, waiting for a hold')
        return
    end
    local eye, look = camera.CFrame.Position, camera.CFrame.LookVector
    local list = aimCandidates(Toggles.BLC_JutsuPlayers.Value, Toggles.BLC_JutsuNpcs.Value)
    local entry, angle, dist = Pure.pickTarget(list, eye.X, eye.Y, eye.Z, look.X, look.Y, look.Z,
        Options.BLC_AssistFov.Value, Options.BLC_AssistRange.Value, Options.BLC_JutsuBias.Value)
    if not entry then
        setLabel(AssistStatus, 'no target in the cone')
        return
    end
    local point = aimPointOf(entry, Options.BLC_JutsuPart.Value, Options.BLC_JutsuLead.Value, false)
    if not point then return end
    local alpha = Pure.turnAlpha(Options.BLC_AssistStrength.Value, dt)
    if alpha <= 0 then return end
    local goal = CFrame.lookAt(eye, point)
    camera.CFrame = camera.CFrame:Lerp(goal, alpha)
    setLabel(AssistStatus, string.format('turning to %s  %.0f studs, %.0f deg', entry.name, dist or 0, angle or 0))
end))

-- ---------------------------------------------------------------
--  the one reconcile pass, at 10 Hz
-- ---------------------------------------------------------------
local accumulator = 0
connect(RunService.Heartbeat, guarded('combat', function(dt)
    accumulator = accumulator + dt
    if accumulator < 0.1 then return end
    accumulator = 0

    if Toggles.BLC_Hitboxes.Value then hitboxPass() else restoreAllBoxes() end
    jutsuPass()
    damagePass()

    local list = {}
    if Toggles.BLC_VisPlayers.Value or Toggles.BLC_Record.Value then
        for _, entry in ipairs(others()) do list[#list + 1] = entry end
    end
    if Toggles.BLC_VisNpcs.Value or (Toggles.BLC_Record.Value and Toggles.BLC_RecordNpcs.Value) then
        for _, entry in ipairs(combatNpcs()) do list[#list + 1] = entry end
    end
    status.tracked = #list

    recordPass(list)

    local _, _, myRoot = getCharacter()
    local seen = {}
    local nearest, nearestDist = nil, math.huge
    if Toggles.BLC_Visualizer.Value and myRoot then
        local maxDistance = Options.BLC_VisDistance.Value
        for _, entry in ipairs(list) do
            local isPlayer = entry.player ~= nil
            local wanted = isPlayer and Toggles.BLC_VisPlayers.Value or (not isPlayer and Toggles.BLC_VisNpcs.Value)
            local distance = (entry.root.Position - myRoot.Position).Magnitude
            if wanted and distance <= maxDistance then
                trackFor(entry.model, entry.name)
                local key = entry.name
                seen[key] = true
                local m = markFor(key, entry.root)
                local text = entry.name .. '\n' .. describe(entry)
                if m.label.Text ~= text then m.label.Text = text end
                local folder = settingsOf(entry.model)
                local guard = folder and valueOf(folder, 'canPerfectBlock') == true
                local open = false
                if Toggles.BLC_PunishMark.Value then open = select(1, isOpening(openingOf(entry.model))) end
                if guard then
                    m.label.TextColor3 = Color3.fromRGB(255, 215, 80)
                elseif open then
                    m.label.TextColor3 = Color3.fromRGB(120, 255, 140)
                else
                    m.label.TextColor3 = Color3.fromRGB(235, 235, 235)
                end
            end
            if distance < nearestDist then nearest, nearestDist = entry, distance end
        end
    elseif myRoot then
        for _, entry in ipairs(list) do
            local distance = (entry.root.Position - myRoot.Position).Magnitude
            if distance < nearestDist then nearest, nearestDist = entry, distance end
        end
    end
    for key in pairs(marks) do
        if not seen[key] then removeMark(key) end
    end

    if nearest then
        setLabel(VisStatus, string.format('%s at %d studs  |  %s', nearest.name, math.floor(nearestDist),
            (tracked[nearest.model] and tracked[nearest.model].lastAnim) or 'no animation seen yet'))
    else
        setLabel(VisStatus, 'nothing in range')
    end

    if Toggles.BLC_StateSelf.Value then
        setLabel(StateTitle, 'My state')
        setLabel(StateBody, fullState(LocalPlayer.Character, LocalPlayer.Name))
    elseif nearest then
        setLabel(StateTitle, 'Nearest enemy state')
        setLabel(StateBody, fullState(nearest.model, string.format('%s, %d studs', nearest.name, math.floor(nearestDist))))
    else
        setLabel(StateTitle, 'Nearest enemy state')
        setLabel(StateBody, 'nothing in range')
    end

    if Toggles.BLC_Log.Value then
        setLabel(LogBody, #moveLog > 0 and table.concat(moveLog, '\n') or 'empty')
    end

    if Toggles.BLC_Punish.Value then
        local lines = {}
        for _, entry in ipairs(list) do
            local kinds = openingOf(entry.model)
            if kinds then
                local texts = {}
                for _, k in ipairs(kinds) do texts[#texts + 1] = k.text end
                lines[#lines + 1] = entry.name .. ': ' .. table.concat(texts, ', ')
            end
        end
        setLabel(PunishBody, #lines > 0 and table.concat(lines, '\n') or 'nothing open')
    end

    if Toggles.BLC_BookShow.Value then
        local lines = {}
        local names = {}
        for name in pairs(book) do names[#names + 1] = name end
        table.sort(names)
        for _, name in ipairs(names) do
            local e = book[name]
            lines[#lines + 1] = name .. ': ' .. Pure.summarise(e)
            local advice = Pure.advise(e, Options.BLC_BookMin.Value)
            if advice ~= 'no record' then lines[#lines + 1] = '    ' .. advice end
        end
        status.book = #names
        setLabel(BookBody, #lines > 0 and table.concat(lines, '\n') or 'empty')
    end
    setLabel(RecordBody, Toggles.BLC_Record.Value
        and string.format('recording: %d characters in reach, %d records, my swings counted %s',
            #list, bookCount(), tostring(mySwings.count ~= nil))
        or 'not recording')

    setLabel(StatusBody, string.format('tracked %d  |  hitboxes %d  |  book %d  |  probe %s\n%s',
        status.tracked, status.hitboxes, status.book, status.probe,
        status.err and ('last error: ' .. status.err) or 'no errors'))
end))

-- ---------------------------------------------------------------
--  PROBE: the string constants of the key-down handler
--  The dump's decompiler gave up on OnKeyDown, which is where the block
--  starts. The bytecode is still there, and Wave exposes getscriptbytecode,
--  getprotos, getconstants and getinfo (dump manifest, executor section).
--  This walks the ClientGui LocalScript's functions, keeps the string
--  constants of each, and writes them out so the block-start action name can
--  be read off. It only reads; nothing is sent.
-- ---------------------------------------------------------------
local PROBE_FILE = 'Yazu/bloodlines_keydown_constants.txt'

local function probeKeyHandler()
    local gui = LocalPlayer:FindFirstChild('PlayerGui')
    local clientGui = gui and gui:FindFirstChild('ClientGui')
    local script_ = clientGui and clientGui:FindFirstChild('LocalScript')
    if not script_ then return false, 'Players.' .. LocalPlayer.Name .. '.PlayerGui.ClientGui.LocalScript not found' end
    if type(getprotos) ~= 'function' or type(getconstants) ~= 'function' then
        return false, 'this executor exposes no getprotos / getconstants'
    end
    local okScan, result = pcall(function()
        local out = {}
        local function scan(fn, path, depth)
            if depth > 6 then return end
            local okc, constants = pcall(getconstants, fn)
            if okc and type(constants) == 'table' then
                local strings = {}
                for _, c in ipairs(constants) do
                    if type(c) == 'string' and #c > 1 and #c < 48 then strings[#strings + 1] = c end
                end
                if #strings > 0 then
                    local info = ''
                    if type(getinfo) == 'function' then
                        local oki, i = pcall(getinfo, fn)
                        if oki and type(i) == 'table' then
                            info = string.format(' (line %s, %s upvalues)', tostring(i.currentline or i.linedefined), tostring(i.nups))
                        end
                    end
                    out[#out + 1] = path .. info .. '\n  ' .. table.concat(strings, ', ')
                end
            end
            local okp, protos = pcall(getprotos, fn)
            if okp and type(protos) == 'table' then
                for i, child in ipairs(protos) do scan(child, path .. '.' .. i, depth + 1) end
            end
        end
        local okTop, top = pcall(function() return getscriptclosure and getscriptclosure(script_) end)
        if okTop and type(top) == 'function' then
            scan(top, 'main', 0)
        else
            return nil, 'getscriptclosure did not return the script function'
        end
        return out
    end)
    if not okScan then return false, tostring(result) end
    if type(result) ~= 'table' or #result == 0 then return false, 'no string constants came back' end
    local text = ('-- Bloodlines key handler constants, PlaceVersion ' .. tostring(game.PlaceVersion) ..
        '\n-- Look for the action name fired next to the block keybind (F).\n\n') .. table.concat(result, '\n\n')
    if type(writefile) == 'function' then
        if type(makefolder) == 'function' and type(isfolder) == 'function' and not isfolder('Yazu') then
            pcall(makefolder, 'Yazu')
        end
        local okw, err = pcall(writefile, PROBE_FILE, text)
        if not okw then return false, 'write failed: ' .. tostring(err) end
        return true, string.format('%d functions with strings -> %s', #result, PROBE_FILE)
    end
    if type(setclipboard) == 'function' then
        pcall(setclipboard, text)
        return true, string.format('%d functions with strings copied to the clipboard', #result)
    end
    return false, 'nowhere to put the result: no writefile and no setclipboard'
end

ProbeGrp:AddButton({ Text = 'Read key handler constants', Func = function()
    local ok, info = probeKeyHandler()
    status.probe = ok and 'done' or 'failed'
    setLabel(ProbeStatus, (ok and 'done: ' or 'failed: ') .. tostring(info))
    Library:Notify((ok and 'Probe: ' or 'Probe failed: ') .. tostring(info), 8)
end })

-- ================================================================
--  SKILL REACH
--  What the client actually decides, and therefore the only reach there is.
--
--  CONFIRMED, ClientGui.LocalScript L3997 (dump line 3997, 1695): a local
--  function CustomRequirement picks the target MODEL itself for three skills
--  and the game then works with what it picked:
--
--    Lightning Teleport / Flicker Teleport
--        GameManager:createRegion3(p + (7,7,7), p + (-7,-7,-7))
--        workspace:FindPartsInRegion3(region, nil, math.huge)
--        accepts a player character inside 500 studs (150 below 25% health)
--
--    Instantaneous Swap
--        the same with (10,10,10), and the distance limit comes from
--        GameManager.Skills["Instantaneous Swap"].MaxRange, times 0.7 below
--        25% health, plus ValidPartSwaps / ValidParentSwaps for scenery
--
--  Both the region and that MaxRange are read on the client at call time, out
--  of the shared GameManager module, so both can be widened from here. The two
--  teleports' 500 is a literal inside that local function and is NOT reachable
--  without writing upvalues, which this executor does not expose - and 500
--  studs is already more than the map needs.
--
--  UNVERIFIED, and it cannot be verified from a dump: whether the server takes
--  the target the client hands it. The ledger records what happened so one run
--  in game settles it.
--
--  What this cannot do: melee. The client sends
--  DataEvent:FireServer("CheckMeleeHit", stance, type, running, 4) - L4718,
--  L11876, L12195 - and nothing else. No position, no size, no target. The
--  server builds the box with GameManager.hitBoxCreate and decides alone.
--  Growing the Hitbox parts in workspace.Debris changes only what you see.
-- ================================================================

local ReachGrp = (Tabs.blCombat or Tabs.combat or Tabs.bloodlines):AddRightGroupbox('Skill reach')

ReachGrp:AddLabel('Only the three skills the client targets itself', true)
ReachGrp:AddToggle('BLC_Reach', { Text = 'Skill Reach', Default = false,
    -- Grows the region the client scans for Lightning Teleport, Flicker Teleport
    -- and Instantaneous Swap, and raises the swap range the client reads. The
    -- server may still refuse the target.
    Tooltip = 'Widen the reach of the teleport skills' })
ReachGrp:AddSlider('BLC_ReachBox', { Text = 'Scan box multiplier', Default = 3, Min = 1, Max = 12, Rounding = 1,
    Tooltip = 'The game scans 7 studs each way for the teleports and 10 for the swap. 3 makes those 21 and 30.' })
ReachGrp:AddSlider('BLC_ReachSwap', { Text = 'Instantaneous Swap range multiplier', Default = 2, Min = 1, Max = 8, Rounding = 1 })
ReachGrp:AddToggle('BLC_ReachAnySkill', { Text = 'Widen Every Skill', Default = false,
    -- Off: the region is only grown while one of the three named skills is
    -- selected, so nothing else in the game sees a different region. On: every
    -- createRegion3 call is grown, which touches other client systems too.
    Tooltip = 'Widen reach for every skill, not only three' })
local ReachStatus = ReachGrp:AddLabel('off', true)

local REACH_SKILLS = {
    ['Lightning Teleport'] = true,
    ['Flicker Teleport'] = true,
    ['Instantaneous Swap'] = true,
}

local reach = {
    installed = false,
    original = nil,         -- GameManager.createRegion3 as the game shipped it
    swapOriginal = nil,     -- Skills["Instantaneous Swap"].MaxRange as the game shipped it
    grown = 0,              -- how many calls were widened
    seen = 0,               -- how many calls went through at all
    lastSkill = '',
}

local ledgerShare = State.BloodlinesLedger
local function reachRecord(method, ok, why)
    if ledgerShare and ledgerShare.record then
        pcall(ledgerShare.record, 'skill reach', method, ok, why)
    end
end

-- The skill the client is about to request, read off the client's own state.
local function selectedSkill()
    local v = clientState()
    if type(v) ~= 'table' then return '' end
    local selected = rawget(v, 'Selected')
    if type(selected) == 'string' and selected ~= '' then return selected end
    local settings = mySettingsFolder()
    local current = settings and settings:FindFirstChild('CurrentSkill')
    if current and current:IsA('StringValue') and current.Value ~= '' then return current.Value end
    return ''
end

local function installReach()
    if reach.installed then return true end
    if not GameManager then
        reachRecord('createRegion3 override', false, 'GameManager not readable')
        return false
    end
    local original = rawget(GameManager, 'createRegion3')
    if type(original) ~= 'function' then
        reachRecord('createRegion3 override', false, 'createRegion3 is not a function on this build')
        return false
    end
    reach.original = original
    -- Decides whether this call should be widened, and by how much. Kept apart
    -- from the call itself so the wrapper can stay a plain vararg passthrough.
    local function growth(a, b)
        if not Toggles.BLC_Reach.Value then return nil end
        local skill = selectedSkill()
        reach.lastSkill = skill
        if not Toggles.BLC_ReachAnySkill.Value and not REACH_SKILLS[skill] then return nil end
        local mult = Options.BLC_ReachBox.Value
        if not (mult and mult > 1) then return nil end
        if typeof(a) ~= 'Vector3' or typeof(b) ~= 'Vector3' then return nil end
        -- The game passes centre+offset and centre-offset, so the centre is
        -- their midpoint and the half-size is half their difference.
        local centre = (a + b) / 2
        local half = (a - b) / 2
        return centre + half * mult, centre - half * mult
    end
    GameManager.createRegion3 = function(self, a, b, ...)
        reach.seen = reach.seen + 1
        local okGrow, bigA, bigB = pcall(growth, a, b)
        if okGrow and bigA ~= nil and bigB ~= nil then
            local okCall, region = pcall(original, self, bigA, bigB, ...)
            if okCall then
                reach.grown = reach.grown + 1
                return region
            end
        end
        return original(self, a, b, ...)
    end
    reach.installed = true
    reachRecord('createRegion3 override', true, 'installed')
    return true
end

local function applySwapRange(on)
    if not GameManager then return end
    local skills = rawget(GameManager, 'Skills')
    local swap = type(skills) == 'table' and skills['Instantaneous Swap'] or nil
    if type(swap) ~= 'table' then
        reachRecord('swap MaxRange', false, 'Skills["Instantaneous Swap"] not readable')
        return
    end
    if on then
        if reach.swapOriginal == nil then reach.swapOriginal = tonumber(swap.MaxRange) end
        if reach.swapOriginal then
            swap.MaxRange = reach.swapOriginal * Options.BLC_ReachSwap.Value
            reachRecord('swap MaxRange', true, string.format('%g -> %g', reach.swapOriginal, swap.MaxRange))
        end
    elseif reach.swapOriginal ~= nil then
        swap.MaxRange = reach.swapOriginal
        reach.swapOriginal = nil
    end
end

local function reachStatus()
    if not Toggles.BLC_Reach.Value then
        setLabel(ReachStatus, 'off')
        return
    end
    if not reach.installed then
        setLabel(ReachStatus, 'could not take over createRegion3 on this build')
        return
    end
    local skills = GameManager and rawget(GameManager, 'Skills')
    local swap = type(skills) == 'table' and skills['Instantaneous Swap'] or nil
    setLabel(ReachStatus, string.format(
        'on: %d of %d region calls widened  |  selected: %s  |  swap range %s',
        reach.grown, reach.seen,
        reach.lastSkill ~= '' and reach.lastSkill or 'nothing',
        swap and tostring(swap.MaxRange) or 'unreadable'))
end

Toggles.BLC_Reach:OnChanged(function()
    if Toggles.BLC_Reach.Value then
        if not installReach() then
            Library:Notify('Skill reach: GameManager.createRegion3 could not be taken over on this build')
        end
        applySwapRange(true)
    else
        applySwapRange(false)
    end
    reachStatus()
end)

Options.BLC_ReachSwap:OnChanged(function()
    if Toggles.BLC_Reach.Value then applySwapRange(true) end
end)

onCleanup(function()
    applySwapRange(false)
    if reach.installed and reach.original and GameManager then
        pcall(function() GameManager.createRegion3 = reach.original end)
    end
    reach.installed = false
end)

Library:Notify('Bloodlines combat loaded. Perfect block window on this build: '
    .. Pure.fmtSeconds(select(1, timing('PerfectBlockWindow'))), 6)

end
