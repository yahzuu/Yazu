parts=[open('/tmp/blh/stub.luau').read(), open('/tmp/blh/stub_ui.luau').read(), open('/tmp/blh/stub_game.luau').read()]
src=open('/mnt/project-files/Yazu_BL/features/bloodlines.lua').read()
factory = "return function(State, Tabs, Services, Library)"
head, body = src.split(factory, 1)
runner = '''
print('== load ==')
local factory = (function()
''' + head + factory + body + '''
end)()
local ok, err = xpcall(factory, function(e) return tostring(e) .. "\\n" .. debug.traceback() end, State, Tabs, Services, Library)
print('  load ok      : ' .. tostring(ok) .. (ok and '' or ('  err: ' .. tostring(err))))
assert(ok, 'the feature file threw while loading')
print('  toggles      : ' .. #BUILT.toggles .. '  sliders: ' .. #BUILT.sliders .. '  dropdowns: ' .. #BUILT.dropdowns)
for _, n in ipairs(NOTIFIES) do print('    notify: ' .. n) end
for _, w in ipairs(WARNS) do print('    warn  : ' .. w) end
for _, id in ipairs({ 'BL_SilentAim', 'BL_MultiJump', 'BL_NoCooldowns', 'BL_IgnoreAttackGate', 'BL_Speed', 'BL_NoFall' }) do
    assert(Toggles[id], 'missing toggle ' .. id)
end
for _, id in ipairs({ 'BL_AimFov', 'BL_AimRange', 'BL_AimLead', 'BL_HeavyEvery', 'BL_AimPart', 'BL_AimTargets' }) do
    assert(Options[id], 'missing option ' .. id)
end
print('  new controls : all present')
function RUN(n)
    for _ = 1, (n or 1) do
        FAKE_T = FAKE_T + 1/60
        for _, fn in ipairs(STUB.conns.Heartbeat) do
            local ok2, e2 = pcall(fn, 1/60)
            if not ok2 then error('heartbeat: ' .. tostring(e2), 0) end
        end
    end
end
'''
open('/tmp/blh/run.luau','w').write('\n'.join(parts)+runner+open('/tmp/blh/checks.luau').read())
