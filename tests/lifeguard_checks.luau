-- tests/lifeguard_checks.luau
--
-- NOT WIRED INTO A RUNNER YET, deliberately, and this says why rather than
-- sitting in a suite as a silent skip.
--
-- run.luau's harness loads main.lua and the features it pulls in, and
-- features/bloodlines_guard.lua is not among them, so State.BloodlinesLifeForce
-- does not exist there and the first assertion fails on the harness rather
-- than on the hub. The guard work itself is deferred at rin's word on
-- 2026-12-29: "Save the life force card later, dude."
--
-- When it comes back round, the job is a tests/build_lifeguard.py in the
-- shape of tests/build_watch.py that loads the guard file over the stub, and
-- then this file asserts against it unchanged.

-- ================================================================
--  THE LIFE FORCE GUARD HAS TO BITE
-- ================================================================
--  On 2026-12-29 rin's slot wiped. The guard was on, his floor was 25, and
--  the number went under 20 while the boss farm kept running. Two faults
--  stacked: the driver turned his low-health Retreat off for the whole run
--  so travel could move him, and the guard's hold stopped the farm from
--  swinging without putting the retreat back, dropping the farm toggles or
--  moving him anywhere. He stood in front of a boss and died until it was
--  gone.
--
--  So this is the test that would have caught it. It drives the guard's own
--  Heartbeat with the life force under the floor and asserts the three
--  things that have to happen, by their effect, not by a flag.
do
    assert(type(State.BloodlinesLifeForce) == 'function',
        'the life force reader is not exported')

    local value, info = State.BloodlinesLifeForce()
    assert(type(info) == 'table', 'the reader answers with its working out')
    assert(Toggles.BL_LifeGuard ~= nil, 'the guard has no toggle')
    assert(Options.BL_LifeFloor ~= nil, 'the floor has no slider')
    assert(Options.BL_LifeFloor.Value == 25,
        "rin's floor is 25, got " .. tostring(Options.BL_LifeFloor.Value))

    -- Put the world under the floor. The reader takes the HUD's own Value,
    -- which is what the client writes at bl_source.txt:440946.
    local hud = STUB.lifeForceValue
    assert(hud ~= nil, 'the stub has no HUD life force to move')

    Toggles.BL_LifeGuard:SetValue(true)
    Toggles.BL_AutoFarm:SetValue(true)
    Toggles.BL_AutoAttack:SetValue(true)
    Toggles.BL_AutoSafety:SetValue(false)   -- what the driver used to leave behind
    State.BL_LifeHold = nil

    hud.Value = 18
    -- The guard samples every five seconds, so move its clock past that.
    for _ = 1, 3 do
        for _, fn in ipairs(STUB.conns.Heartbeat) do pcall(fn, 1 / 60) end
        STUBCLOCK = (STUBCLOCK or os.clock()) + 6
    end
    STUBCLOCK = nil

    assert(State.BL_LifeHold ~= nil,
        'the guard raised no hold with life force 18 against a floor of 25')
    assert(Toggles.BL_AutoFarm.Value == false,
        'the boss farm was left running under the floor')
    assert(Toggles.BL_AutoAttack.Value == false,
        'auto attack was left running under the floor')
    assert(Toggles.BL_AutoSafety.Value == true,
        'the retreat was left down under the floor, which is what cost the slot')

    -- And it lets go again once the number is back, or the farm could never
    -- be restarted without a reload.
    hud.Value = 60
    for _ = 1, 3 do
        for _, fn in ipairs(STUB.conns.Heartbeat) do pcall(fn, 1 / 60) end
        STUBCLOCK = (STUBCLOCK or os.clock()) + 6
    end
    STUBCLOCK = nil
    assert(State.BL_LifeHold == nil,
        'the hold never let go once life force was back above the floor')
    print('  the life force guard bit at 18 and let go at 60')
end
