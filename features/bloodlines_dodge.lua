-- ================================================================
--  Yazu | features/bloodlines_dodge.lua
--  Per-boss attack dodging: watch the boss's animations, and when one is in
--  the reaction table, move out of the way and come back.
--
--  THE STATE OF THE GROUND TRUTH, so nobody has to re-derive it:
--
--  CONFIRMED on 1695, read out of GameManager.NPC[<boss>].Combat:
--      The Ringed Samurai  AttackRange 22  AggroRange 200  MaxDistanceFromSpawn 450
--        close: Club Spin, Club Swing, Club Swing Vertical, HealingRing,
--               Samurai Kirin, SpawnLavalightRing, Strafe
--      Wooden Golem        AttackRange 45  AggroRange 500  MaxDistanceFromSpawn 1000000
--        close: Dragon, Left/Right Punch, Left/Right Stomp, Roots, Spire
--      Haku Boss           AttackRange 15  AggroRange 150  MaxDistanceFromSpawn 110
--        close: Ice Dragon, Ice Flicker, Ice Floor, Ice Spikes, Tai
--      Manda, Lava Snake   AttackRange 60  MaxDistanceFromSpawn 700
--        close: Full Body Swish, Snake Spit, Tail Swish;  far: Snake Strike
--      Isobu               AttackRange 80  AggroRange 500  MaxDistanceFromSpawn 450
--        close: Bite, Dive, Jump, Pillars, Scream, TBB, Tail Hits, punches
--
--  UNKNOWN: which animation id each of those attacks plays. The universal
--  dump truncates the attack tables at that depth, so no id can be taken from
--  it, and an invented one would dodge the wrong move. Every reaction is
--  therefore gated: the engine runs, the table starts empty, and nothing
--  fires until an id is mapped. "Learn Attack Animations" below fills it from
--  live play, and "Read Attack Tables" writes out what GameManager actually
--  holds for each attack, which is where an Animation field would be if the
--  game keeps one.
--
--  Why the reaction kinds are what they are: the leash column decides it. A
--  boss with MaxDistanceFromSpawn 450 gives up if you go past it, so the
--  minion ring can be answered with distance. The Wooden Golem's leash is
--  effectively infinite, so distance does nothing and the answer has to be a
--  shuffle around its spawn instead.
-- ================================================================

return function(State, Tabs, Services, Library)
    local genv = (type(getgenv) == 'function' and getgenv()) or _G
    local Toggles = genv.Toggles or Toggles
    local Options = genv.Options or Options

    local RunService = Services.RunService
    local Workspace = Services.Workspace or game:GetService('Workspace')
    local ReplicatedStorage = Services.ReplicatedStorage or game:GetService('ReplicatedStorage')
    local HttpService = game:GetService('HttpService')
    local LocalPlayer = Services.LocalPlayer or Services.Players.LocalPlayer

    local Travel = State.BloodlinesTravel

    local Tab = Tabs and (Tabs.blDodge or Tabs.bloodlines or Tabs.Bloodlines)
    if not Tab then
        warn('[Yazu] dodge: no Bloodlines tab, nothing to attach to')
        return
    end

    local TABLE_FILE = 'Yazu/bloodlines_dodge.json'
    local READOUT_FILE = 'Yazu/bloodlines_npc_attacks.txt'

    -- ── pure geometry and decisions ───────────────────────────

    local Pure = {}

    function Pure.isFinite(n)
        return type(n) == 'number' and n == n and n ~= math.huge and n ~= -math.huge
    end

    --- One of four points around a centre, at a radius. Quadrant 1 is +X/+Z
    --- and they run clockwise from there. Used for the Wooden Golem, which
    --- cannot be walked away from.
    function Pure.quadrantPoint(cx, cy, cz, radius, quadrant, height)
        if not (Pure.isFinite(cx) and Pure.isFinite(cy) and Pure.isFinite(cz)) then return nil end
        radius = tonumber(radius) or 0
        height = tonumber(height) or 0
        local index = ((tonumber(quadrant) or 1) - 1) % 4
        local signs = { { 1, 1 }, { 1, -1 }, { -1, -1 }, { -1, 1 } }
        local sx, sz = signs[index + 1][1], signs[index + 1][2]
        local leg = radius / math.sqrt(2)
        return cx + sx * leg, cy + height, cz + sz * leg
    end

    --- The quadrant the boss is NOT in, farthest from it. Takes the boss's
    --- offset from its own spawn and returns the opposite quadrant.
    function Pure.oppositeQuadrant(cx, cz, bx, bz)
        local dx, dz = (bx or cx) - cx, (bz or cz) - cz
        local quadrant
        if dx >= 0 and dz >= 0 then quadrant = 1
        elseif dx >= 0 then quadrant = 2
        elseif dz < 0 then quadrant = 3
        else quadrant = 4 end
        return ((quadrant + 1) % 4) + 1
    end

    --- Straight up from where you are. Used for anything that lands on the
    --- ground: Ice Floor, Roots, the Kirin strike.
    function Pure.liftPoint(x, y, z, studs)
        if not (Pure.isFinite(x) and Pure.isFinite(y) and Pure.isFinite(z)) then return nil end
        return x, y + (tonumber(studs) or 0), z
    end

    --- Past the boss's leash, so it drops aggro and anything it spawned is
    --- left behind. Direction is away from the boss, and the height keeps you
    --- off the ground rather than in it.
    function Pure.leashPoint(bx, by, bz, px, pz, leash, margin, height)
        if not (Pure.isFinite(bx) and Pure.isFinite(by) and Pure.isFinite(bz)) then return nil end
        leash = tonumber(leash) or 0
        margin = tonumber(margin) or 0
        -- An effectively infinite leash cannot be escaped; say so rather than
        -- teleporting a million studs.
        if leash <= 0 or leash > 100000 then return nil end
        local dx, dz = (px or bx) - bx, (pz or bz) - bz
        local len = math.sqrt(dx * dx + dz * dz)
        if len < 1 then dx, dz, len = 1, 0, 1 end
        local reach = leash + margin
        return bx + (dx / len) * reach, by + (tonumber(height) or 0), bz + (dz / len) * reach
    end

    --- A step to the side of the line between you and the boss. For the spits
    --- and the straight strikes.
    function Pure.sidestepPoint(bx, bz, px, py, pz, studs)
        if not (Pure.isFinite(px) and Pure.isFinite(py) and Pure.isFinite(pz)) then return nil end
        local dx, dz = px - bx, pz - bz
        local len = math.sqrt(dx * dx + dz * dz)
        if len < 1 then dx, dz, len = 1, 0, 1 end
        -- perpendicular, in the plane
        local nx, nz = -dz / len, dx / len
        studs = tonumber(studs) or 0
        return px + nx * studs, py, pz + nz * studs
    end

    --- Should this animation be answered at all? Keeps the cooldown and the
    --- enable flags in one checkable place.
    -- @return 'fire' | 'off' | 'unmapped' | 'cooldown'
    function Pure.reactionVerdict(entry, enabled, lastAt, now, cooldown)
        if not enabled then return 'off' end
        if type(entry) ~= 'table' or not entry.kind then return 'unmapped' end
        if entry.off then return 'off' end
        if type(lastAt) == 'number' and (now - lastAt) < (tonumber(cooldown) or 0) then
            return 'cooldown'
        end
        return 'fire'
    end

    --- How long to stay out of the way. Floored so a zero never turns a dodge
    --- into a teleport loop.
    function Pure.holdFor(entry, fallback)
        local value = (type(entry) == 'table' and tonumber(entry.hold)) or tonumber(fallback) or 1.5
        if value < 0.3 then return 0.3 end
        return value
    end

    State.BloodlinesDodgePure = Pure

    -- ── the reaction table ────────────────────────────────────
    --  animationId -> { kind, boss, move, hold, studs, off }
    --  kind: 'lift' | 'leash' | 'quadrant' | 'sidestep'

    -- ── THE GAME'S OWN ATTACK NUMBERS ────────────────────────
    --
    -- rin: "shouldn't the auto farm be smart enough to dodge the moves on
    -- its own instead of me having to manually toggle dodge?"
    --
    -- It could not, because the reaction table started empty and every row
    -- had to be pasted in by hand. These are the 62 named attacks every
    -- Combat NPC in the game can throw, with the damage and Blockable flag
    -- the game itself carries for each, read out of the CloseRangeAttacks
    -- and FarRangeAttacks tables.
    -- [world_1798534348.rbxlx | place 10266164381 | 2026-12-29]
    --
    -- A blockable attack is not worth leaving the ground for, and damage is
    -- what decides how far to go. That is the whole rule, and it is the
    -- game's numbers rather than anyone's feel.
    local ATTACKS = {
        ['Asakujaku'] = { damage = 4, blockable = true, far = false },
        ['Bite'] = { damage = 50, blockable = false, far = false },
        ['Bullet'] = { damage = 60, blockable = false, far = false },
        ['ChakraKnightSlam'] = { damage = 18, blockable = false, far = false },
        ['Club Spin'] = { damage = 4, blockable = true, far = false },
        ['Club Swing'] = { damage = 16, blockable = false, far = false },
        ['Club Swing Vertical'] = { damage = 16, blockable = false, far = false },
        ['Desertoid Sprint'] = { damage = 8, blockable = false, far = true },
        ['Dive'] = { damage = 60, far = false },
        ['Dynamic Entry'] = { damage = 20, blockable = false, far = true },
        ['Earth Roar'] = { damage = 3, blockable = true, far = false },
        ['Explode'] = { damage = 20, blockable = false, far = false },
        ['Flicker Teleport'] = { damage = 5, blockable = false, far = false },
        ['Front Roll'] = { damage = 20, blockable = false, far = true },
        ['Full Body Swish'] = { damage = 25, blockable = false, far = false },
        ['Giant Lava Leap'] = { damage = 21, blockable = false, far = true },
        ['Giant Leap'] = { damage = 25, blockable = false, far = false },
        ['Ground Pound'] = { damage = 18, blockable = false, far = false },
        ['Ground Pound1'] = { damage = 18, blockable = false, far = false },
        ['Ground Pound2'] = { damage = 18, blockable = false, far = false },
        ['Hirudora'] = { damage = 30, blockable = false, far = false },
        ['Ice Dragon'] = { damage = 40, far = false },
        ['Ice Flicker'] = { damage = 20, far = false },
        ['Ice Floor'] = { damage = 40, far = false },
        ['Ice Spikes'] = { damage = 40, far = false },
        ['Jump'] = { damage = 80, blockable = false, far = false },
        ['Kamui Club Slam'] = { damage = 17, blockable = true, far = true },
        ['LaserAttack'] = { damage = 16, blockable = false, far = true },
        ['Lava Ground Pound'] = { damage = 15, blockable = true, far = false },
        ['Lava Roar'] = { damage = 1, blockable = true, far = true },
        ['Lava Stomp'] = { damage = 20, blockable = false, far = false },
        ['LeafWhirlwind'] = { damage = 20, blockable = true, far = false },
        ['Left Punch'] = { damage = 50, blockable = false, far = false },
        ['Palm Rotation'] = { damage = 8, far = false },
        ['Palms'] = { damage = 3, far = false },
        ['Petrifying Roar'] = { damage = 4, blockable = true, far = true },
        ['Pillars'] = { damage = 60, blockable = false, far = false },
        ['Primary Lotus'] = { damage = 9, blockable = true, far = false },
        ['Right Punch'] = { damage = 50, blockable = false, far = false },
        ['Samurai Kirin'] = { damage = 33, blockable = true, far = false },
        ['Scream'] = { damage = 6, blockable = true, far = false },
        ['Shockwave'] = { damage = 75, blockable = false, far = false },
        ['Snake Spit'] = { damage = 5, blockable = true, far = false },
        ['Snake Strike'] = { damage = 25, blockable = false, far = true },
        ['Snowstopper Sprint'] = { damage = 10, blockable = false, far = true },
        ['Spin'] = { damage = 7, blockable = true, far = false },
        ['Stab'] = { damage = 15, blockable = false, far = false },
        ['Stab1'] = { damage = 15, blockable = false, far = false },
        ['Swing'] = { damage = 18, blockable = false, far = false },
        ['TBB'] = { damage = 125, blockable = false, far = false },
        ['Tail Hits'] = { damage = 30, blockable = false, far = false },
        ['Tail Swipe'] = { damage = 50, blockable = false, far = false },
        ['Tail Swish'] = { damage = 20, blockable = false, far = false },
        ['Wind Bullet'] = { damage = 60, blockable = false, far = false },
        ['Wooden Golem Dragon'] = { damage = 40, far = false },
        ['Wooden Golem Left Punch'] = { damage = 30, blockable = false, far = false },
        ['Wooden Golem Left Stomp'] = { damage = 40, blockable = false, far = false },
        ['Wooden Golem Right Punch'] = { damage = 30, blockable = false, far = false },
        ['Wooden Golem Right Stomp'] = { damage = 40, blockable = false, far = false },
        ['Wooden Golem Roots'] = { damage = 10, blockable = false, far = false },
        ['Wooden Golem Spire'] = { damage = 30, far = false },
        ['ZigZagPounce'] = { damage = 70, blockable = false, far = false },
    }

    --- Which reaction an attack's own numbers ask for.
    --- 'lift' clears it, 'leash' walks out past the boss's own tether,
    --- 'sidestep' is enough for something small or blockable.
    local function reactionFor(entry)
        if type(entry) ~= 'table' then return 'sidestep' end
        if entry.blockable == true then return 'sidestep' end
        local damage = tonumber(entry.damage) or 0
        if damage >= 30 then return 'lift' end
        if damage >= 15 then return 'leash' end
        return 'sidestep'
    end

    -- Eleven of the 62 have an animation id this client could resolve by
    -- name out of the game's own animation table, so those eleven are
    -- mapped without anyone playing a round. The other 51 name no
    -- animation anywhere in the client; the learner fills them, and
    -- ATTACKS is what lets it say which attack a new id probably is.
    local SEEDED = {
        ['rbxassetid://9955456879']      = 'Full Body Swish',
        ['rbxassetid://9954909571']      = 'Snake Spit',
        ['rbxassetid://9954915471']      = 'Snake Strike',
        ['rbxassetid://9954860601']      = 'Tail Swish',
        ['rbxassetid://120758909308511'] = 'Wooden Golem Dragon',
        ['rbxassetid://111592213267733'] = 'Wooden Golem Left Punch',
        ['rbxassetid://78308752976063']  = 'Wooden Golem Left Stomp',
        ['rbxassetid://105997354575927'] = 'Wooden Golem Right Punch',
        ['rbxassetid://74690728860338']  = 'Wooden Golem Right Stomp',
        ['rbxassetid://99459589869966']  = 'Wooden Golem Roots',
        ['rbxassetid://116907126244057'] = 'Wooden Golem Spire',
    }

    local reactions = {}
    local learned = {}      -- animationId -> { boss, seen, lastAt }
    local lastFired = {}    -- animationId -> os.clock()
    local statusLabel, learnLabel
    local busy = false

    --- Dodging is on when rin switched it on, or when a farm is running and
    --- he left Dodge While Farming alone. rin: a farm fighting a boss
    --- "should know what to do", not wait to be told each session.
    local function dodgingNow()
        if Toggles.BLD_Enabled and Toggles.BLD_Enabled.Value then return true end
        if not (Toggles.BLD_FollowFarm and Toggles.BLD_FollowFarm.Value) then return false end
        local farming = State.BloodlinesPostureFarming
        if type(farming) == 'function' then
            local ok, answer = pcall(farming)
            if ok then return answer == true end
        end
        return (Toggles.BL_AutoFarm and Toggles.BL_AutoFarm.Value) == true
            or (Toggles.BL_AutoTarget and Toggles.BL_AutoTarget.Value) == true
    end

    local function canWrite()
        return type(writefile) == 'function' and type(readfile) == 'function'
            and type(isfile) == 'function'
    end

    local function tableSave()
        if not canWrite() then return false end
        return pcall(function()
            writefile(TABLE_FILE, HttpService:JSONEncode({
                version = 1,
                reactions = reactions,
                learned = learned,
            }))
        end)
    end

    local function tableLoad()
        if not canWrite() then return end
        local ok, raw = pcall(function()
            if isfile(TABLE_FILE) then return readfile(TABLE_FILE) end
            return nil
        end)
        if not ok or type(raw) ~= 'string' then return end
        local decoded, value = pcall(function() return HttpService:JSONDecode(raw) end)
        if not decoded or type(value) ~= 'table' then return end
        if type(value.reactions) == 'table' then reactions = value.reactions end
        if type(value.learned) == 'table' then learned = value.learned end
    end

    local function countMapped()
        local total = 0
        for _ in pairs(reactions) do total = total + 1 end
        return total
    end

    local function countLearned()
        local total = 0
        for _ in pairs(learned) do total = total + 1 end
        return total
    end

    -- ── GameManager ───────────────────────────────────────────

    local gmCache, gmTried
    local function gmData()
        if gmTried then return gmCache end
        gmTried = true
        local gm = ReplicatedStorage:FindFirstChild('GameManager')
        local ok, data = pcall(function() return gm and require(gm) or nil end)
        if ok and type(data) == 'table' then gmCache = data end
        return gmCache
    end

    local function combatFor(name)
        local data = gmData()
        if not data or type(data.NPC) ~= 'table' then return nil end
        local entry = data.NPC[name]
        if type(entry) ~= 'table' or type(entry.Combat) ~= 'table' then return nil end
        return entry.Combat
    end

    --- Every attack GameManager lists for a boss, with whatever each attack's
    --- own table holds. This is the call that closes the unknown: if the game
    --- keeps an animation beside the damage, it comes out here.
    local function readAttackTables()
        local data = gmData()
        if not data or type(data.NPC) ~= 'table' then
            return nil, 'GameManager.NPC is not readable from this client'
        end
        local lines = {}
        local bosses = 0
        for name, entry in pairs(data.NPC) do
            if type(entry) == 'table' and type(entry.Combat) == 'table' then
                local combat = entry.Combat
                local groups = {
                    CloseRangeAttacks = combat.CloseRangeAttacks,
                    FarRangeAttacks = combat.FarRangeAttacks,
                }
                local any = false
                for groupName, group in pairs(groups) do
                    if type(group) == 'table' then
                        for move, move_table in pairs(group) do
                            any = true
                            local parts = {}
                            if type(move_table) == 'table' then
                                for key, value in pairs(move_table) do
                                    parts[#parts + 1] = tostring(key) .. '=' .. tostring(value)
                                end
                                table.sort(parts)
                            else
                                parts[1] = tostring(move_table)
                            end
                            lines[#lines + 1] = string.format('%s | %s | %s | %s',
                                tostring(name), groupName, tostring(move),
                                #parts > 0 and table.concat(parts, ', ') or '(empty)')
                        end
                    end
                end
                if any then
                    bosses = bosses + 1
                    lines[#lines + 1] = string.format('%s | ranges | AttackRange=%s AggroRange=%s MaxDistanceFromSpawn=%s OriginJump=%s',
                        tostring(name), tostring(combat.AttackRange), tostring(combat.AggroRange),
                        tostring(combat.MaxDistanceFromSpawn), tostring(combat.OriginJump))
                end
            end
        end
        table.sort(lines)
        local body = table.concat(lines, '\n')
        if canWrite() then
            pcall(function() writefile(READOUT_FILE, body) end)
        end
        return bosses, #lines
    end

    -- ── the boss we are fighting ──────────────────────────────

    local function rootOf()
        local char = LocalPlayer.Character
        if not char then return nil end
        local root = char:FindFirstChild('HumanoidRootPart')
        local hum = char:FindFirstChildOfClass('Humanoid')
        if not root or not hum or hum.Health <= 0 then return nil end
        return root
    end

    local function modelPosition(model)
        if not model then return nil end
        local part = model:FindFirstChild('HumanoidRootPart')
            or model:FindFirstChildWhichIsA('BasePart', true)
        return part and part.Position or nil
    end

    --- The nearest model within range that GameManager knows as a combat NPC
    --- with named attacks. No name list is hard-coded: the game decides.
    local function currentBoss()
        local root = rootOf()
        if not root then return nil end
        local range = (Options.BLD_Range and Options.BLD_Range.Value) or 400
        local best, bestDist, bestCombat = nil, range, nil
        for _, model in ipairs(Workspace:GetChildren()) do
            if model:IsA('Model') and model ~= LocalPlayer.Character then
                local combat = combatFor(model.Name)
                if combat and type(combat.CloseRangeAttacks) == 'table' then
                    local position = modelPosition(model)
                    if position then
                        local dist = (position - root.Position).Magnitude
                        if dist < bestDist then
                            best, bestDist, bestCombat = model, dist, combat
                        end
                    end
                end
            end
        end
        return best, bestCombat, bestDist
    end

    -- ── reacting ──────────────────────────────────────────────

    local function spawnOf(model)
        -- OriginPos is what the game itself keeps for a boss's spawn; without
        -- it the model's current position is the best available centre.
        local value = model and model:FindFirstChild('OriginPos')
        if value and typeof(value.Value) == 'Vector3' then return value.Value end
        return modelPosition(model)
    end

    -- ── the game's own substitution ───────────────────────────
    --  The hub used to hand-roll every escape. The game ships a better one.
    --
    --  CONFIRMED, GameManager.Settings in the 2026-12-28 client dump:
    --      SubCost     = 5     (chakra)
    --      SubCooldown = 8     (seconds)
    --  CONFIRMED, the HUD loop that draws SubIndicator.Cooldown: the seconds
    --  left are
    --      GameManager.Settings.SubCooldown
    --        - (workspace:GetServerTimeNow() - Settings.SubCooldown.Value)
    --  and the indicator shows while that is above zero. Settings.SubCooldown
    --  is therefore the server-clock stamp of the last substitution, which is
    --  why it is compared against GetServerTimeNow and not os.clock.
    --  CONFIRMED, Data2.Sub, whole body behind `RunService:IsServer()`: the
    --  server moves the character 15 studs along its own right or left (30 for
    --  a non-player), raycasts that line against every humanoid model so it
    --  does not land inside one, spawns SubstitutionLog at the old spot, then
    --  adds Settings.RecentDamage back onto Health and clears the ailments
    --  whose LastingTime has nearly run out.
    --  CONFIRMED, item table: the Ring Of Substitution line cuts the cooldown.
    --
    --  UNKNOWN: what calls Data2.Sub, and whether its guard is
    --  `chakra >= SubCost`. That call site is server code the client dump does
    --  not carry. So nothing below predicts a substitution or spends chakra on
    --  its behalf; it only reads the cooldown the game publishes.
    local SUB_COOLDOWN = 8
    local SUB_COST = 5
    local SUB_RING_REDUCTION = {
        ['Ring Of Substitution'] = 0.5,
        ['Ring Of Substitution +1'] = 1,
        ['Ring Of Substitution +2'] = 1.5,
        ['Ring Of Substitution +3'] = 2,
    }

    --- CONFIRMED, and this is the game's own lookup copied exactly:
    ---     function Data2.getSettings(Arg1, Object)
    ---         if not Object then return end
    ---         return Object:FindFirstChild("Settings")
    ---             or ReplicatedStorage.Settings:FindFirstChild(Object.Name)
    ---     end
    --- The first live check looked only on the character, found no folder, and
    --- reported the substitution as unreadable on this build. It is readable;
    --- the folder was in the second place, which the game checks and this did
    --- not.
    local function ownSettings()
        local char = LocalPlayer.Character
        if not char then return nil end
        local folder = char:FindFirstChild('Settings')
        if folder and folder:IsA('Folder') then return folder end
        local shared = ReplicatedStorage and ReplicatedStorage:FindFirstChild('Settings')
        folder = shared and shared:FindFirstChild(char.Name)
        if folder and folder:IsA('Folder') then return folder end
        return nil
    end

    local function settingNumber(folder, name)
        local node = folder and folder:FindFirstChild(name)
        if node and node:IsA('ValueBase') and type(node.Value) == 'number' then
            return node.Value
        end
        return nil
    end

    --- Seconds until the game will substitute for us again, or nil when the
    --- value the sum needs is not there. nil is not zero: a missing folder
    --- must never read as "ready", or the dodge would stand still waiting for
    --- a mechanic that is not reporting.
    local function subRemaining()
        local folder = ownSettings()
        local stamp = settingNumber(folder, 'SubCooldown')
        if stamp == nil then return nil end
        local cut = 0
        for _, slot in ipairs({ 'Ring1', 'Ring2' }) do
            local node = folder:FindFirstChild(slot)
            local worn = node and node:IsA('ValueBase') and tostring(node.Value) or nil
            local ring = worn and SUB_RING_REDUCTION[worn] or nil
            if ring and ring > cut then cut = ring end
        end
        local left = (SUB_COOLDOWN - cut) - (Workspace:GetServerTimeNow() - stamp)
        if left < 0 then return 0 end
        return left
    end

    local function subReady()
        local left = subRemaining()
        return left ~= nil and left <= 0
    end

    -- Published so the feature check can read the number from outside. A nil
    -- has to be diagnosable, so the children of the Settings folder go with
    -- it: "not reported" could mean no folder, or a folder without the value.
    State.BloodlinesSubCooldown = function()
        local folder = ownSettings()
        local names = {}
        if folder then
            for _, child in ipairs(folder:GetChildren()) do
                names[#names + 1] = child.Name
            end
            table.sort(names)
        end
        return subRemaining(), {
            folder = folder ~= nil,
            cost = SUB_COST,
            cooldown = SUB_COOLDOWN,
            children = names,
        }
    end

    local function react(animationId, entry, model, combat, track)
        if busy or not Travel then return false end

        -- The game substitutes for us: 15 studs, raycast so it does not land
        -- in a wall, and the damage just taken is added back. A hand-rolled
        -- teleport on top of that is strictly worse, so when the game's own
        -- escape is off cooldown the small attacks are left to it. A heavy
        -- attack still gets a dodge, because one substitution refunds one hit.
        if Toggles.BLD_TrustSub and Toggles.BLD_TrustSub.Value and subReady() then
            -- A row rin mapped by hand carries no damage, so the move's
            -- own name is the way back to the game's number for it.
            local named = entry and entry.move and ATTACKS[entry.move] or nil
            local damage = tonumber(entry and entry.damage)
                or tonumber(named and named.damage)
                or 0
            if damage < (Options.BLD_SubCovers and Options.BLD_SubCovers.Value or 30) then
                if statusLabel then
                    statusLabel:SetText(string.format(
                        'Left %s to the game\'s substitution (%d chakra, ready).',
                        tostring(entry and entry.move or animationId), SUB_COST))
                end
                lastFired[animationId] = os.clock()
                return true
            end
        end
        local root = rootOf()
        if not root then return false end
        local bossPos = modelPosition(model)
        if not bossPos then return false end

        local kind = tostring(entry.kind)
        local here = root.Position
        local returnCF = root.CFrame
        local tx, ty, tz

        if kind == 'lift' then
            tx, ty, tz = Pure.liftPoint(here.X, here.Y, here.Z,
                entry.studs or (Options.BLD_LiftStuds and Options.BLD_LiftStuds.Value) or 120)
        elseif kind == 'leash' then
            tx, ty, tz = Pure.leashPoint(bossPos.X, bossPos.Y, bossPos.Z, here.X, here.Z,
                combat.MaxDistanceFromSpawn,
                (Options.BLD_LeashMargin and Options.BLD_LeashMargin.Value) or 80,
                entry.studs or (Options.BLD_LiftStuds and Options.BLD_LiftStuds.Value) or 120)
            if not tx then
                -- No escapable leash. A lift is the honest fallback rather
                -- than pretending the dodge worked.
                tx, ty, tz = Pure.liftPoint(here.X, here.Y, here.Z,
                    (Options.BLD_LiftStuds and Options.BLD_LiftStuds.Value) or 120)
            end
        elseif kind == 'quadrant' then
            local centre = spawnOf(model)
            if not centre then return false end
            local quadrant = Pure.oppositeQuadrant(centre.X, centre.Z, bossPos.X, bossPos.Z)
            tx, ty, tz = Pure.quadrantPoint(centre.X, centre.Y, centre.Z,
                entry.studs or (tonumber(combat.AttackRange) or 45) * 2,
                quadrant,
                (Options.BLD_QuadrantHeight and Options.BLD_QuadrantHeight.Value) or 12)
        elseif kind == 'sidestep' then
            tx, ty, tz = Pure.sidestepPoint(bossPos.X, bossPos.Z, here.X, here.Y, here.Z,
                entry.studs or (tonumber(combat.AttackRange) or 30) * 0.8)
        else
            return false
        end

        if not (tx and Pure.isFinite(tx) and Pure.isFinite(ty) and Pure.isFinite(tz)) then
            return false
        end

        busy = true
        lastFired[animationId] = os.clock()
        local target = CFrame.new(Vector3.new(tx, ty, tz))
        task.spawn(function()
            local moved = Travel('dodge', target)
            if not moved then
                busy = false
                return
            end
            if statusLabel then
                statusLabel:SetText(string.format('Dodging %s with a %s.',
                    tostring(entry.move or animationId), kind))
            end

            -- Holding is the whole point and it was missing. A lift wrote the
            -- position once and let go; gravity put the character back on the
            -- ground inside the first second, which at 120 studs is well
            -- before the hold was meant to end. The position is re-asserted
            -- every frame for as long as the dodge lasts, which is what makes
            -- a lift a lift and not a hop.
            local hold = Pure.holdFor(entry,
                (Options.BLD_HoldSeconds and Options.BLD_HoldSeconds.Value) or 1.5)
            local until_ = os.clock() + hold
            local keep
            if Toggles.BLD_HoldPosition and Toggles.BLD_HoldPosition.Value then
                keep = RunService.Heartbeat:Connect(function()
                    local root = rootOf()
                    if not root then return end
                    root.CFrame = target
                    root.AssemblyLinearVelocity = Vector3.new(0, 0, 0)
                end)
            end
            while os.clock() < until_ do task.wait() end

            -- Returning to the exact spot the attack was aimed at, 1.5 s after
            -- it started, put the character back inside anything that lingers.
            -- The track the boss is playing is the only honest end signal we
            -- have, so the return waits for it, capped so a looping or stuck
            -- animation cannot hold the dodge open forever.
            if Toggles.BLD_ReturnAfter and Toggles.BLD_ReturnAfter.Value then
                local cap = os.clock() + ((Options.BLD_ReturnCap and Options.BLD_ReturnCap.Value) or 6)
                while os.clock() < cap do
                    local playing = false
                    local ok, value = pcall(function() return track and track.IsPlaying end)
                    if ok and value == true then playing = true end
                    if not playing then break end
                    task.wait(0.1)
                end
            end
            if keep then keep:Disconnect() end
            if Toggles.BLD_ReturnAfter and Toggles.BLD_ReturnAfter.Value then
                Travel('dodge', returnCF)
            end
            busy = false
        end)
        return true
    end

    -- ── animation watching ────────────────────────────────────

    local watched = setmetatable({}, { __mode = 'k' })

    local function onAnimation(model, track)
        local animation = track and track.Animation
        local id = animation and tostring(animation.AnimationId) or nil
        if not id or id == '' then return end

        local combat = combatFor(model.Name)
        if not combat then return end

        -- Always learn, whether or not a reaction exists: that is how the
        -- table gets filled without a second dump.
        if Toggles.BLD_Learn and Toggles.BLD_Learn.Value then
            local row = learned[id]
            if not row then
                row = { boss = model.Name, seen = 0 }
                learned[id] = row
            end
            row.seen = (row.seen or 0) + 1
            row.lastAt = os.time()
            row.length = track.Length
            if learnLabel then
                learnLabel:SetText(string.format('Learned %d animation id(s) across bosses.',
                    countLearned()))
            end
            if row.seen == 1 then tableSave() end
        end

        local entry = reactions[id]
        local verdict = Pure.reactionVerdict(entry,
            dodgingNow(),
            lastFired[id], os.clock(),
            (Options.BLD_Cooldown and Options.BLD_Cooldown.Value) or 1)
        if verdict ~= 'fire' then return end
        react(id, entry, model, combat, track)
    end

    local function watch(model)
        if watched[model] then return end
        local humanoid = model:FindFirstChildOfClass('Humanoid')
        local controller = model:FindFirstChildOfClass('AnimationController')
        local animator = (humanoid and humanoid:FindFirstChildOfClass('Animator'))
            or (controller and controller:FindFirstChildOfClass('Animator'))
        local source = animator or humanoid or controller
        if not source then return end
        watched[model] = true
        local connection = source.AnimationPlayed:Connect(function(track)
            local ok, err = pcall(onAnimation, model, track)
            if not ok then warn('[Yazu] dodge: ' .. tostring(err)) end
        end)
        model.AncestryChanged:Connect(function(_, parent)
            if not parent then
                connection:Disconnect()
                watched[model] = nil
            end
        end)
    end

    -- ── UI ────────────────────────────────────────────────────

    local Grp = Tab:AddRightGroupbox('Boss Dodging')
    -- Sixteen controls, with the animation-to-move mapping bolted onto the
    -- end of the dodge settings. The mapping is its own job, so it gets its
    -- own card.
    local DodgeBox = {
        map = Tab:AddLeftGroupbox('Animation Mapping'),
    }

    Grp:AddToggle('BLD_Enabled', {
        Text = 'Dodge boss attacks',
        Default = true,
        Tooltip = 'Eleven attacks are mapped from the game\'s own numbers; the learner fills the rest',
    })
    Grp:AddToggle('BLD_FollowFarm', {
        Text = 'Dodge While Farming', Default = true,
        Tooltip = 'A farm that is fighting a boss dodges without this being switched on by hand',
    })
    Grp:AddToggle('BLD_Learn', {
        Text = 'Learn attack animations',
        Default = true,
        Tooltip = 'Records every animation id each boss plays, with how often and how long. This is what fills the table.',
    })
    Grp:AddToggle('BLD_ReturnAfter', {
        Text = 'Go back after the dodge',
        Default = true,
        Tooltip = 'Waits for the attack animation to stop first, so the return does not walk back into it',
    })
    Grp:AddToggle('BLD_HoldPosition', {
        Text = 'Hold The Dodge', Default = true,
        Tooltip = 'Re-asserts the spot every frame. Without this a lift is a hop: gravity returns you inside a second.',
    })
    Grp:AddToggle('BLD_TrustSub', {
        Text = 'Let Substitution Handle The Small Ones', Default = true,
        Tooltip = 'The game moves you 15 studs and refunds the damage for 5 chakra. Light attacks are left to it.',
    })
    Grp:AddSlider('BLD_SubCovers', {
        Text = 'Substitution Covers Up To (damage)', Default = 30, Min = 0, Max = 200, Rounding = 0,
        Tooltip = 'One substitution refunds one hit, so anything heavier than this still gets a dodge of its own.',
    })
    Grp:AddSlider('BLD_ReturnCap', {
        Text = 'Animation Wait Cap (s)', Default = 6, Min = 1, Max = 30, Rounding = 0,
        Tooltip = 'A looping or stuck animation cannot hold the dodge open past this',
    })
    Grp:AddSlider('BLD_Range', {
        Text = 'Watch Bosses Within (studs)', Default = 400, Min = 50, Max = 2000, Rounding = 0,
    })
    Grp:AddSlider('BLD_LiftStuds', {
        Text = 'Lift Height (studs)', Default = 120, Min = 10, Max = 800, Rounding = 0,
        Tooltip = 'Uncalibrated. Enough to clear a ground attack, not so much that streaming unloads the boss.',
    })
    Grp:AddSlider('BLD_LeashMargin', {
        Text = 'Past The Leash By (studs)', Default = 80, Min = 10, Max = 600, Rounding = 0,
        Tooltip = 'Added to the boss\'s own MaxDistanceFromSpawn, which is why this works per boss without a guess.',
    })
    Grp:AddSlider('BLD_QuadrantHeight', {
        Text = 'Quadrant Height (studs)', Default = 12, Min = 0, Max = 200, Rounding = 0,
    })
    Grp:AddSlider('BLD_HoldSeconds', {
        Text = 'Stay Out Of The Way (s)', Default = 1.5, Min = 0.3, Max = 15, Rounding = 1,
    })
    Grp:AddSlider('BLD_Cooldown', {
        Text = 'Minimum Between Dodges (s)', Default = 1, Min = 0, Max = 10, Rounding = 1,
    })
    Grp:AddDivider()

    statusLabel = Grp:AddLabel('Idle.', true)
    learnLabel = Grp:AddLabel('Learned 0 animation id(s) across bosses.', true)

    DodgeBox.map:AddButton({ Text = 'Read Attack Tables', Func = function()
        local bosses, rows = readAttackTables()
        if not bosses then
            Library:Notify('Dodge: ' .. tostring(rows), 6)
            return
        end
        Library:Notify(string.format('Dodge: %d bosses, %d attack rows written to %s',
            bosses, rows, READOUT_FILE), 8)
    end })

    DodgeBox.map:AddButton({ Text = 'Print Learned Animations', Func = function()
        local rows = {}
        for id, row in pairs(learned) do
            rows[#rows + 1] = string.format('%s | %s | seen %d | %.2fs',
                tostring(row.boss), tostring(id), tonumber(row.seen) or 0, tonumber(row.length) or 0)
        end
        table.sort(rows)
        if #rows == 0 then
            Library:Notify('Dodge: nothing learned yet. Stand near a boss with learning on.', 6)
            return
        end
        for _, line in ipairs(rows) do print('[Yazu dodge] ' .. line) end
        Library:Notify(string.format('Dodge: printed %d learned animation(s) to the console', #rows), 6)
    end })

    DodgeBox.map:AddInput('BLD_MapId', {
        Text = 'Map: animation id',
        Placeholder = 'rbxassetid://101674984466406',
    })
    DodgeBox.map:AddDropdown('BLD_MapKind', {
        Text = 'Map: reaction',
        Default = 'lift',
        Values = { 'lift', 'leash', 'quadrant', 'sidestep' },
    })
    DodgeBox.map:AddInput('BLD_MapMove', {
        Text = 'Move Name',
        Placeholder = 'Samurai Kirin',
    })

    DodgeBox.map:AddButton({ Text = 'Add Mapping', Func = function()
        local id = Options.BLD_MapId and Options.BLD_MapId.Value or ''
        if type(id) ~= 'string' or id == '' then
            Library:Notify('Dodge: paste an animation id first', 4)
            return
        end
        reactions[id] = {
            kind = Options.BLD_MapKind and Options.BLD_MapKind.Value or 'lift',
            move = Options.BLD_MapMove and Options.BLD_MapMove.Value or nil,
            boss = (learned[id] and learned[id].boss) or nil,
        }
        tableSave()
        statusLabel:SetText(string.format('%d mapping(s), %d learned.', countMapped(), countLearned()))
        Library:Notify('Dodge: mapped ' .. id, 4)
    end })

    DodgeBox.map:AddButton({ Text = 'Clear All Mappings', Func = function()
        reactions = {}
        tableSave()
        statusLabel:SetText(string.format('%d mapping(s), %d learned.', countMapped(), countLearned()))
        Library:Notify('Dodge: mappings cleared', 3)
    end })

    -- ── wiring ────────────────────────────────────────────────

    tableLoad()

    --- Put the eleven known attacks in, without touching a row rin mapped
    --- himself. Called once after the saved table is read, so his file is
    --- always the winner and the seed only fills gaps.
    local function seedReactions()
        local added = 0
        for id, name in pairs(SEEDED) do
            if reactions[id] == nil then
                local entry = ATTACKS[name]
                reactions[id] = {
                    kind = reactionFor(entry),
                    move = name,
                    boss = nil,
                    seeded = true,
                    -- Carried across so a reader does not have to go back to
                    -- ATTACKS to know what this move hits for. Without it the
                    -- substitution check below reads every attack as zero
                    -- damage and defers the whole fight to the game.
                    damage = entry and entry.damage or nil,
                    blockable = entry and entry.blockable or nil,
                }
                added = added + 1
            end
        end
        if added > 0 then tableSave() end
        return added
    end

    seedReactions()
    statusLabel:SetText(string.format('%d mapping(s), %d learned.', countMapped(), countLearned()))
    learnLabel:SetText(string.format('Learned %d animation id(s) across bosses.', countLearned()))

    if not Travel then
        Grp:AddLabel('No mover available: bloodlines.lua did not export '
            .. 'State.BloodlinesTravel, so learning works but dodging cannot move you.', true)
    end

    local lastScan = 0
    RunService.Heartbeat:Connect(function()
        if not dodgingNow()
            and not (Toggles.BLD_Learn and Toggles.BLD_Learn.Value) then
            return
        end
        local now = os.clock()
        if now - lastScan < 1 then return end
        lastScan = now
        local model = currentBoss()
        if model then watch(model) end

        -- The substitution the dodge now leans on is invisible unless it is
        -- shown, and an unreadable Settings folder has to read differently
        -- from a ready one or the reason a dodge fired would be guesswork.
        if not busy then
            local left = subRemaining()
            local sub
            if left == nil then
                sub = 'substitution not reported'
            elseif left <= 0 then
                sub = 'substitution ready'
            else
                sub = string.format('substitution in %.1fs', left)
            end
            statusLabel:SetText(string.format('%d mapping(s), %d learned, %s.',
                countMapped(), countLearned(), sub))
        end
    end)
end
