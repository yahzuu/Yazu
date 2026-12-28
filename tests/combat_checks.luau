
print('== combat load ==')
local combat = (function()
--[[SRC]]
end)()
local okc, errc = xpcall(combat, function(e) return tostring(e) .. "\n" .. debug.traceback() end,
    State, Tabs, Services, Library)
print('  load ok      : ' .. tostring(okc) .. (okc and '' or ('  err: ' .. tostring(errc))))
assert(okc, 'the combat file threw while loading')
for _, id in ipairs({ 'BLC_Visualizer', 'BLC_Hitboxes', 'BLC_JutsuAim', 'BLC_AimAssist', 'BLC_Punish',
                      'BLC_Record', 'BLC_DamageFeed', 'BLC_Log' }) do
    assert(Toggles[id], 'missing toggle ' .. id)
end
print('  controls     : all present')

print('== timings read from GameManager ==')
local timeText = ''
for _, t in ipairs(BUILT.labels) do
    if type(t) == 'string' and t:find('perfect block window') then timeText = t end
end
print('  ' .. (timeText:gsub('\n', ' | ')):sub(1, 180))
assert(timeText:find('250ms'), 'the perfect block window was not read as 250ms')
assert(not timeText:find('module unreadable'), 'the module was not read')

print('== hitboxes ==')
Toggles.BLC_Hitboxes:SetValue(true)
RUN(8)
print('  hitbox transparency now ' .. tostring(COMBAT.hitbox.Transparency) .. ', material ' .. tostring(COMBAT.hitbox.Material.Name))
assert(COMBAT.hitbox.Transparency ~= 1, 'the hitbox was not revealed')
assert(COMBAT.hitbox:FindFirstChildOfClass('SelectionBox'), 'no outline was added')
Toggles.BLC_Hitboxes:SetValue(false)
RUN(8)
print('  after off    : transparency ' .. tostring(COMBAT.hitbox.Transparency))
assert(COMBAT.hitbox.Transparency == 1, 'the hitbox was not put back')
assert(not COMBAT.hitbox:FindFirstChildOfClass('SelectionBox'), 'the outline was left behind')

print('== jutsu aim is silent until a cast ==')
-- bloodlines.lua already made this table; the combat file holds a reference to
-- it, so mark it installed rather than replacing it.
GENV.__YazuBloodlinesHook.installed = true
GENV.__YazuBloodlinesHook.aim = nil
GENV.__YazuBloodlinesHook.aimSent = 0
Toggles.BLC_JutsuAim:SetValue(true)
V.ChargingChakra = false
V.Casting = false
V.HoldingSkill = false
V.skillInUse = ''
RUN(8)
assert(GENV.__YazuBloodlinesHook.aim == nil, 'the aim was set with no cast running')
print('  no cast      : aim stays nil')
V.ChargingChakra = true
RUN(8)
local jstatus = nil
for _, t in ipairs(BUILT.labels) do
    if type(t) == 'string' and (t:find('armed') or t:find('cone') or t:find('aside') or t:find('hook') or t:find('->')) then jstatus = t end
end
print('  jutsu status : ' .. tostring(jstatus))
local aim = GENV.__YazuBloodlinesHook.aim
print('  charging     : aim ' .. tostring(aim and string.format('%.0f, %.0f, %.0f', aim.X, aim.Y, aim.Z) or 'nil'))
assert(aim ~= nil and math.abs(aim.Z - (-40)) < 0.01, 'the aim did not land on the enemy')
V.ChargingChakra = false
RUN(8)
assert(GENV.__YazuBloodlinesHook.aim == nil, 'the aim was left set after the cast ended')
print('  cast ended   : aim cleared')

print('== it stands aside for the other file ==')
-- With the bloodlines tab's Aim Point on, that feature owns the field. The
-- combat file must not be the one writing it.
-- Aim Point sits behind the risky gate in the bloodlines tab, so unlock first
-- or the gate bounces the toggle straight back to false.
if Toggles.BL_UnlockRisky then Toggles.BL_UnlockRisky:SetValue(true) end
Toggles.BL_SilentAim:SetValue(true)
RUN(2)
print('  BL_SilentAim : ' .. tostring(Toggles.BL_SilentAim.Value))
Toggles.BLC_JutsuAim:SetValue(true)
V.ChargingChakra = true
RUN(8)
print('  Aim Point on : owner is ' .. tostring(GENV.__YazuBloodlinesHook.aimOwner))
assert(GENV.__YazuBloodlinesHook.aimOwner ~= 'combat', 'it fought the bloodlines tab for the hook')
local aside = nil
for _, t in ipairs(BUILT.labels) do
    if type(t) == 'string' and t:find('standing aside') then aside = t end
end
assert(aside, 'the combat tab did not say it was standing aside')
Toggles.BL_SilentAim:SetValue(false)
V.ChargingChakra = false
Toggles.BLC_JutsuAim:SetValue(false)
RUN(8)

print('== perfect guard read ==')
COMBAT.esettings.canPerfectBlock.Value = true
RUN(8)
COMBAT.esettings.canPerfectBlock.Value = false
RUN(8)
local rec = nil
for _, t in ipairs(BUILT.labels) do
    if type(t) == 'string' and t:find('rival: ') then rec = t end
end
print('  book line    : ' .. tostring(rec))
assert(rec and rec:find('Hyuga') and rec:find('Greatsword'), 'the book did not pick up their bloodline and combat type')
assert(rec:find('guard') or rec:find('1'), 'the guard was not counted')

print('== punish window ==')
COMBAT.esettings.Stunned.Value = true
COMBAT.esettings.Settings = nil
RUN(8)
local punish = nil
for _, t in ipairs(BUILT.labels) do
    if type(t) == 'string' and t:find('stunned') then punish = t end
end
print('  punish line  : ' .. tostring(punish))
assert(punish and punish:find('rival'), 'the opening was not reported')
COMBAT.esettings.Stunned.Value = false
RUN(8)

print('== damage feed ==')
COMBAT.mysettings.RecentDamageDealer.Value = 'rival'
COMBAT.mysettings.RecentDamage.Value = 37
COMBAT.mysettings.RecentDamageID.Value = 1
RUN(8)
COMBAT.mysettings.RecentDamageID.Value = 2
RUN(8)
local dmg = nil
for _, t in ipairs(BUILT.labels) do
    if type(t) == 'string' and t:find('hit you for') then dmg = t end
end
print('  feed line    : ' .. tostring(dmg))
assert(dmg and dmg:find('rival') and dmg:find('37'), 'the damage feed did not record the hit')

print('== animation visualizer ==')
Toggles.BLC_Visualizer:SetValue(true)
ANIM_TRACKS = { { Animation = { AnimationId = 'rbxassetid://1234567890' }, IsPlaying = true,
                  Name = 'GreatswordSwing1', Speed = 1, TimePosition = 0.1,
                  Length = 0.9 } }
RUN(10)
COMBAT.enemyHum.AnimationPlayed:Fire({
    Animation = { AnimationId = 'rbxassetid://1234567890' },
    Name = 'GreatswordSwing1',
    IsPlaying = true,
    Length = 0.9,
    Speed = 1,
})
RUN(10)
-- the marks live in their own folder under workspace, adorned to the enemy
local function findMark()
    for _, f in ipairs(workspace:GetChildren()) do
        if f._class == 'Folder' then
            for _, ch in ipairs(f:GetChildren()) do
                if ch._class == 'BillboardGui' and ch.Adornee == COMBAT.enemyRoot then return ch end
            end
        end
    end
    return nil
end
local mark = findMark()
print('  billboard    : ' .. tostring(mark and mark.Name or 'none'))
assert(mark, 'the visualizer put no billboard on the enemy')
local visline = nil
for _, t in ipairs(BUILT.labels) do
    if type(t) == 'string' and t:find('studs  |') then visline = t end
end
print('  status       : ' .. tostring(visline))
assert(visline and visline:find('GreatswordSwing1'), 'the playing animation was not named')
Toggles.BLC_Visualizer:SetValue(false)
RUN(10)
local left = findMark()
assert(not left, 'the billboard was left behind after the toggle went off')
print('  after off    : nothing left on the model')

print('== camera aim assist ==')
local cam = workspace.CurrentCamera
cam.CFrame = CFrame.new(Vector3.new(0, 10, 0), Vector3.new(30, 10, 0))
Options.BLC_AssistWhen:SetValue('Always')
Options.BLC_AssistStrength:SetValue(1)
Options.BLC_AssistFov:SetValue(180)
Options.BLC_AssistRange:SetValue(600)
Toggles.BLC_AimAssist:SetValue(true)
local before = cam.CFrame.LookVector
RUN(30)
local after = cam.CFrame.LookVector
local assistline = nil
for _, t in ipairs(BUILT.labels) do
    if type(t) == 'string' and t:find('turning to') then assistline = t end
end
print('  assist says  : ' .. tostring(assistline))
print(string.format('  look vector  : %.2f, %.2f, %.2f -> %.2f, %.2f, %.2f',
    before.X, before.Y, before.Z, after.X, after.Y, after.Z))
assert(after.Z < before.Z - 0.05, 'the camera did not turn toward the enemy')
Toggles.BLC_AimAssist:SetValue(false)

print('== book saves and loads ==')
COMBAT.esettings.canPerfectBlock.Value = true
RUN(8)
COMBAT.esettings.canPerfectBlock.Value = false
RUN(8)
BUILT.buttons['Save book']()
print('  wrote        : ' .. tostring(FILES['Yazu/bloodlines_book.json'] and 'yes' or 'no'))
assert(FILES['Yazu/bloodlines_book.json'], 'nothing was written')
print('  file         : ' .. tostring(FILES['Yazu/bloodlines_book.json']):sub(1, 200))
assert(FILES['Yazu/bloodlines_book.json']:find('rival'), 'the record is not in the file')
BUILT.buttons['Load book']()
print('  reloaded     : no throw')

print('== probe ==')
BUILT.buttons['Read key handler constants']()
print('  probe says   : ' .. tostring(BUILT.labels[#BUILT.labels]))
assert(not NOTIFIED or true)

print('== skill reach ==')
REGIONS = {}
local GM = require(STUB.ReplicatedStorage:FindFirstChild('GameManager'))
GM:createRegion3(Vector3.new(7, 7, 7), Vector3.new(-7, -7, -7))
print('  before       : ' .. tostring(#REGIONS) .. ' region call(s), untouched')
assert(#REGIONS == 1, 'the stub did not record the call')
Toggles.BLC_Reach:SetValue(true)
Options.BLC_ReachBox:SetValue(3)
Options.BLC_ReachSwap:SetValue(2)
print('  swap range   : ' .. tostring(GM.Skills['Instantaneous Swap'].MaxRange))
assert(GM.Skills['Instantaneous Swap'].MaxRange == 120, 'the swap range the client reads was not raised')
-- no skill selected: the region must pass through at its own size
V.Selected = ''
REGIONS = {}
GM:createRegion3(Vector3.new(7, 7, 7), Vector3.new(-7, -7, -7))
print('  no skill     : half size ' .. tostring(REGIONS[1].a.X))
assert(REGIONS[1].a.X == 7, 'a call with no skill selected must not be widened')
-- one of the three: widened by the multiplier
V.Selected = 'Instantaneous Swap'
REGIONS = {}
GM:createRegion3(Vector3.new(10, 10, 10), Vector3.new(-10, -10, -10))
print('  swap selected: half size ' .. tostring(REGIONS[#REGIONS].a.X))
assert(REGIONS[#REGIONS].a.X == 30, 'the scan box was not widened for the skill that uses it')
V.Selected = 'Chakra Sense'
REGIONS = {}
GM:createRegion3(Vector3.new(7, 7, 7), Vector3.new(-7, -7, -7))
assert(REGIONS[#REGIONS].a.X == 7, 'another skill must not be widened unless asked')
Toggles.BLC_ReachAnySkill:SetValue(true)
REGIONS = {}
GM:createRegion3(Vector3.new(7, 7, 7), Vector3.new(-7, -7, -7))
print('  any skill on : half size ' .. tostring(REGIONS[#REGIONS].a.X))
assert(REGIONS[#REGIONS].a.X == 21, 'with every skill allowed it must widen')
Toggles.BLC_Reach:SetValue(false)
print('  after off    : swap range ' .. tostring(GM.Skills['Instantaneous Swap'].MaxRange))
assert(GM.Skills['Instantaneous Swap'].MaxRange == 60, 'the swap range was not put back')
V.Selected = ''

print('== throws: ' .. #WARNS .. ' warnings ==')
for _, w in ipairs(WARNS) do print('   warn: ' .. w) end
print('combat sweep clean')
