REGIONS = {}
-- Bloodlines stand-in: the pieces of placeVersion 1695 this file reads.
local new = STUB.newInstance
local RS = STUB.ReplicatedStorage

local Events = new('Folder', 'Events', RS)
local DataEvent = new('RemoteEvent', 'DataEvent', Events)
local DataFunction = new('RemoteFunction', 'DataFunction', Events)
local Unreliable = new('UnreliableRemoteEvent', 'UnreliableRemoteEvent', Events)
local function fakeSignal()
    local sig = { handlers = {} }
    function sig:Connect(fn)
        local n = #self.handlers + 1
        self.handlers[n] = fn
        return { Disconnect = function() self.handlers[n] = nil end }
    end
    function sig:Once(fn) return self:Connect(fn) end
    function sig:Wait() return nil end
    function sig:Fire(...)
        for _, fn in pairs(self.handlers) do
            local ok, err = pcall(fn, ...)
            if not ok then error('signal handler: ' .. tostring(err), 0) end
        end
    end
    return sig
end
DataEvent._props.OnClientEvent = fakeSignal()
Unreliable._props.OnClientEvent = fakeSignal()

-- ReplicatedStorage.Settings.<PlayerName>, as _G.v.Settings pointed at in the dump
local SettingsRoot = new('Folder', 'Settings', RS)
local MySettings = new('Folder', 'yazu', SettingsRoot)
local function boolv(name, value, parent)
    local b = new('BoolValue', name, parent); b._props.Value = value; return b
end
local function strv(name, value, parent)
    local b = new('StringValue', name, parent); b._props.Value = value; return b
end
boolv('MeleeCooldown', false, MySettings)
boolv('HeavyCooldown', false, MySettings)
boolv('Stunned', false, MySettings)
boolv('Blocking', false, MySettings)
boolv('Knocked', false, MySettings)
boolv('BeingGripped', false, MySettings)
strv('CurrentSkill', '', MySettings)
strv('Gripping', 'None', MySettings)
strv('CombatType', 'Fist', MySettings)
strv('Awakened', '', MySettings)

-- my character
local char = new('Model', 'yazu', workspace)
local root = new('Part', 'HumanoidRootPart', char)
root._props.Position = Vector3.new(0, 0, 0)
root._props.CFrame = CFrame.new(Vector3.new(0, 0, 0))
root._props.AssemblyLinearVelocity = Vector3.new(0, 0, 0)
local hum = new('Humanoid', 'Humanoid', char)
hum._props.Health = 100
hum._props.MaxHealth = 100
hum._props.WalkSpeed = 16
hum._props.JumpPower = 50
hum.Died = { Connect = function() return { Disconnect = function() end } end }
hum.StateChanged = { Connect = function() return { Disconnect = function() end } end }
function hum:GetState() return Enum.HumanoidStateType.Running end
STUB.LocalPlayer._props.Character = char
STUB.LocalPlayer.CharacterAdded = fakeSignal()
STUB.LocalPlayer.Idled = fakeSignal()
STUB.LocalPlayer.CharacterRemoving = fakeSignal()

-- a Combat NPC in front of the camera
local npc = new('Model', 'Barbarit The Rose', workspace)
strv('NPC', 'Combat', npc)
local nroot = new('Part', 'HumanoidRootPart', npc)
nroot._props.Position = Vector3.new(0, 10, -30)
nroot._props.CFrame = CFrame.new(Vector3.new(0, 10, -30))
nroot._props.AssemblyLinearVelocity = Vector3.new(0, 0, 0)
local nhum = new('Humanoid', 'Humanoid', npc)
nhum._props.Health = 500
nhum._props.MaxHealth = 500
local nset = new('Folder', 'Settings', npc)
boolv('Knocked', false, nset)
boolv('Stunned', false, nset)
boolv('MeleeCooldown', false, nset)
strv('CurrentSkill', '', nset)
npc:SetAttribute('SpawnCF', CFrame.new(Vector3.new(0, 10, -30)))

-- a harvest item laid out the way the 1695 tree shows it
local item = new('MeshPart', 'Training Bells', workspace)
item._props.Position = Vector3.new(5, 0, -10)
new('ClickDetector', 'ItemDetector', item)
local spawnAt = new('NumberValue', 'SpawnTime', item); spawnAt._props.Value = 1798425997
new('Script', 'PickUp', item)
local itemId = new('IntValue', 'ID', item); itemId._props.Value = 7

-- Workspace.ChakraPoints and the mission boards
local cps = new('Model', 'ChakraPoints', workspace)
local cp = new('Model', 'Point1', cps)
strv('PointName', 'Village Gate', cp)
local boards = new('Folder', 'Mission Boards', workspace)
local board = new('Model', 'Mission Board', boards)
local mission = new('Part', 'Mission', board)
new('ClickDetector', 'ClickDetector', mission)

-- the two globals the client publishes (GENV stands in for getgenv())
GENV.v = {
    Settings = MySettings,
    Running = false, Occupied = false, Knocked = false, Dashing = false, Consuming = false, Broken = false,
    skillInUse = '', MeleeCooldown = 0, CurrentWeapon = 'Silver Zabunagi', CurrentQuest = 'Combat Training',
    OriginSpeed = 16, OriginJump = 50,
    canDoubleJump = false, hasDoubleJumped = true, canTripleJump = false, hasTripleJumped = true,
    Fall_Damage_Begin = 40, Fall_Damage_Scale = 1,
    pickUpCooldown = true, DropCooldown = true, GripCooldown = true, DashCooldown = true, KeyCooldown = true,
    RingCooldown = true, AccessoryCooldown = true, ShortCooldown = true, AilmentCooldown = true,
    CarryCooldown = true, ExtractionCooldown = true, DebrisCooldown = true, ChakraFeetCooldown = true,
    commandCooldown = true,
    myFruits = { item }, myTrinkets = {},
    CombatTable = { BlockCount = 3, Block = {}, Combo = {}, ComboLength = 5, CooldownTime = 0.4 },
}
GENV.Data = {
    Name = 'Yazu', Bloodline = 'Ayrui', Village = 'Sorythia', Clan = '', Title = 'Genin', Age = 20,
    Ryo = 125000, Chakra = 100, LifeForce = 500, Reputation = 10, WarPoints = 0,
    BloodlineShards = 0, BloodlineTokens = 0, Acumen = 1000, CurrentWeapon = 'Silver Zabunagi',
    AwakeningLevel = 1, CurrentArea = 'Sorythia', InstantCast = 'Off',
    FireXP = 1200, WaterXP = 0, EarthXP = 300, MasteredJutsus = { 'Fireball' }, UnlockedSkills = { 'Fireball', 'Dash' },
}
GAME = { DataEvent = DataEvent, DataFunction = DataFunction, Unreliable = Unreliable,
         char = char, hum = hum, root = root, npc = npc, nhum = nhum, item = item, settings = MySettings }

V = GENV.v
DATA = GENV.Data

-- GameManager, as the client requires it (ClientGui.LocalScript L140)
local GM = new('ModuleScript', 'GameManager', RS)
MODULES[GM] = {
    Settings = {
        PerfectBlockWindow = 0.25, PerfectBlockCooldown = 0.6, PerfectBlockStunTime = 2,
        BlockCooldown = 0.5, BlockBreakStunTime = 2, MeleeStunTime = 0.6, ClashTime = 0.2,
        DashTime = 0.4, DashCooldown = 2.6, SubCooldown = 8, HoldTimeToPunish = 0.6,
        MaxKnockTime = 12, ChipDamage = 0.2, RenderDistance = 600, BaseSpeed = 16, BaseJump = 50,
    },
    Animations = {
        KunaiSlash1 = { ID = '131124422870172', Speed = 1 },
        KunaiSlash5 = '9632957414',
        GreatswordSwing1 = 1234567890, GreatswordSwing2 = 1234567891,
        PunchRight = { ID = 2234567890, Speed = 1.2 },
    },
    NPC = {
        Shukaku  = { TailedBeast = true, MaxHealth = 3500, GripImmunity = true, AcumenReward = 200,
                     Combat = { CanBeGripped = true, AttackRange = 40, AggroRange = 120, MaxDistanceFromSpawn = 400,
                                CloseRangeAttacks = { Slam = { Damage = 60, Blockable = false } } } },
        Shukaku2 = { TailedBeast = true, MaxHealth = 3500, GripImmunity = true,
                     Combat = { CanBeGripped = true, AttackRange = 40 } },
        Matatabi = { TailedBeast = true, MaxHealth = 3500, GripImmunity = true,
                     Combat = { CanBeGripped = true, AttackRange = 40 } },
        Isobu    = { TailedBeast = true, MaxHealth = 4000, GripImmunity = true,
                     Combat = { CanBeGripped = true, AttackRange = 40 } },
        ['Lava Snake'] = { MaxHealth = 1700, NPCType = 'Dialog', AcumenReward = 45, BigChar = true,
                           DropItem = 'Snakeskin', DropChance = 10,
                           Combat = { CanBeGripped = true, AttackRange = 60, AggroRange = 300,
                                      MaxDistanceFromSpawn = 700, OriginSpeed = 24,
                                      CloseRangeAttacks = { ['Tail Swish'] = { Damage = 20, Blockable = false },
                                                            ['Snake Spit'] = { Damage = 5, Blockable = true } } } },
        Bandit   = { MaxHealth = 100, NPCType = 'Combat', AcumenReward = 3, DropItem = 'Candy', DropChance = 100,
                     Combat = { CanBeGripped = true, AttackRange = 12, AggroRange = 150 } },
        Chef     = { MaxHealth = 100 },
    },
    Items = {
        ['Kamui Essence'] = { ID = '10924852383', Type = 'Misc', Description = 'A remnant of portal teleportation.' },
        ['Life Up Fruit'] = { ID = '9632957400', Type = 'Food' },
        Snakeskin = { ID = '5', Type = 'Trinkets' },
    },
    Skills = {
        ['Instantaneous Swap'] = { MaxRange = 60, ValidPartSwaps = {}, ValidParentSwaps = {} },
        ['Lightning Teleport'] = { MaxRange = 500 },
    },
    createRegion3 = function(self, a, b)
        REGIONS[#REGIONS + 1] = { a = a, b = b }
        return { a = a, b = b }
    end,
    Combat = {
        Fist = { Combo = { 'PunchRight', 'UpPunchLeft' }, ComboLength = 5, CooldownTime = 0.4,
                 BlockCount = 3, Damage = { NormalAttack = 10, HeavyAttack = 18 } },
        -- the shape the game really uses: a numbered combo whose steps carry
        -- the animation name and the ActionTime (gm L43704)
        Kunai = {
            ComboLength = 5,
            Combo = {
                ['1'] = { Animation = 'KunaiSlash1', ActionTime = 0.12 },
                ['5'] = { Animation = 'KunaiSlash5', ActionTime = 0.23 },
            },
            HeavyAttack = { Ground = { Animation = 'KunaiHeavyAttack', ActionTime = 0.34, Cooldown = 1.1 } },
        },
        Greatsword = { Combo = { 'GreatswordSwing1', 'GreatswordSwing2' }, ComboLength = 3,
                 CooldownTime = 0.5, BlockCount = 3, Damage = { NormalAttack = 15, HeavyAttack = 25 } },
    },
}

-- the per-character Settings folders live on the models too, as the 1695 tree shows
local function charSettings(model, extra)
    local f = new('Folder', 'Settings', model)
    boolv('Blocking', false, f); boolv('canPerfectBlock', false, f); boolv('Stunned', false, f)
    boolv('ParryStun', false, f); boolv('HyperArmour', false, f); boolv('Invincible', false, f)
    boolv('ArmorBroken', false, f); boolv('CanClash', false, f); boolv('WeaponClashing', false, f)
    boolv('MeleeCooldown', false, f); boolv('HeavyCooldown', false, f); boolv('Knocked', false, f)
    boolv('BeingGripped', false, f); boolv('Burrowing', false, f); boolv('InGround', false, f)
    boolv('Jailed', false, f); boolv('Landed', false, f)
    strv('CurrentSkill', '', f); strv('CombatType', extra and extra.combat or 'Fist', f)
    strv('CurrentWeapon', extra and extra.weapon or '', f); strv('Awakened', '', f)
    strv('Bloodline', extra and extra.bloodline or '', f); strv('Gripping', 'None', f)
    strv('Ring1', '', f); strv('Ring2', '', f); strv('RecentDamageDealer', '', f)
    local function numv(n, v) local x = new('NumberValue', n, f); x._props.Value = v; return x end
    numv('StunPriority', 1); numv('StunID', 0); numv('KnockedTime', 0); numv('RecentDamage', 0)
    numv('RecentDamageID', 0); numv('OutOfCombat', 0); numv('SubCooldown', 0)
    numv('AwakeningCooldown', 0); numv('JumpCounters', 5); numv('CombatCount', 0)
    f:SetAttribute('stunEndTime', 0)
    return f
end

-- an enemy player standing in front of the camera
local enemyPlayer = new('Player', 'rival', STUB.Players)
enemyPlayer._props.UserId = 2
local echar = new('Model', 'rival', workspace)
local eroot = new('Part', 'HumanoidRootPart', echar)
eroot._props.Position = Vector3.new(0, 10, -40)
eroot._props.CFrame = CFrame.new(Vector3.new(0, 10, -40))
eroot._props.AssemblyLinearVelocity = Vector3.new(0, 0, 0)
local etorso = new('Part', 'Torso', echar)
etorso._props.Position = Vector3.new(0, 10, -40)
local pgg = new('BillboardGui', 'PerfectGuardGui', etorso)
new('ImageLabel', 'PG', pgg)
local ehum = new('Humanoid', 'Humanoid', echar)
ehum._props.Health = 100
ehum._props.MaxHealth = 100
ehum.AnimationPlayed = fakeSignal()
function ehum:GetPlayingAnimationTracks() return ANIM_TRACKS end
enemyPlayer._props.Character = echar
local esettings = charSettings(echar, { combat = 'Greatsword', weapon = 'Silver Zabunagi', bloodline = 'Hyuga' })

-- my own settings folder on my model too
local mysettings2 = charSettings(char, { combat = 'Fist' })

-- workspace.Debris with one of the game's own hitboxes in it
local debris = new('Folder', 'Debris', workspace)
local hb = new('Part', 'Hitbox', debris)
hb._props.Position = Vector3.new(0, 0, 0)
hb._props.Size = Vector3.new(6, 6, 6)
hb._props.Transparency = 1
hb._props.Color = Color3.fromRGB(163, 162, 165)
hb._props.Material = Enum.Material.Plastic

ANIM_TRACKS = {}
COMBAT = { enemy = echar, enemyRoot = eroot, enemyHum = ehum, esettings = esettings,
           mysettings = mysettings2, hitbox = hb, debris = debris, gm = MODULES[GM] }


-- a harvest item shaped like the 1695 tree: model, ItemDetector at 12 studs,
-- a Script named PickUp, a SpawnTime NumberValue
local seaweed = new('Model', 'Seaweed', workspace)
local seaweedPart = new('Part', 'Handle', seaweed)
seaweedPart._props.Position = Vector3.new(0, 5, -12)
seaweedPart._props.CFrame = CFrame.new(Vector3.new(0, 5, -12))
seaweedPart._props.Transparency = 0
local seaweedDet = new('ClickDetector', 'ItemDetector', seaweed)
seaweedDet._props.MaxActivationDistance = 12
seaweedDet._props.MouseClick = fakeSignal()
new('Script', 'PickUp', seaweed)
local spawnTime = new('NumberValue', 'SpawnTime', seaweed)
spawnTime._props.Value = 0
HARVEST = { model = seaweed, part = seaweedPart, detector = seaweedDet }


-- the permanent arena scenery the 1695 world dump shows
local shukakuArena = new('Part', 'Shukaku Arena', workspace)
shukakuArena._props.Position = Vector3.new(400, -60, 400)
local matatabiArena = new('Part', 'Matatabi Arena', workspace)
matatabiArena._props.Position = Vector3.new(-400, -60, -400)

-- a beast, parked and not spawned: the test parents it when it wants one
local beast = new('Model', 'Isobu', nil)
local beastRoot = new('Part', 'HumanoidRootPart', beast)
beastRoot._props.Position = Vector3.new(390, -55, 395)
local beastHum = new('Humanoid', 'Humanoid', beast)
beastHum._props.Health = 4000
beastHum._props.MaxHealth = 4000
local beastSettings = new('Folder', 'Settings', beast)
strv('NPCName', 'Isobu', beastSettings)
new('StringValue', 'NPC', beast)
BEAST = { model = beast, root = beastRoot, settings = beastSettings }
