parts=[open('/tmp/blh/stub.luau').read(), open('/tmp/blh/stub_ui.luau').read(), open('/tmp/blh/stub_game.luau').read()]
blsrc=open('/mnt/project-files/Yazu_BL/features/bloodlines.lua').read()
f="return function(State, Tabs, Services, Library)"
h,b=blsrc.split(f,1)
runner='''
Tabs.combat = Tabs.bloodlines
print('== bloodlines load ==')
local factory = (function()
'''+h+f+b+'''
end)()
local ok, err = xpcall(factory, function(e) return tostring(e) .. "\\n" .. debug.traceback() end, State, Tabs, Services, Library)
print('  load ok      : ' .. tostring(ok) .. (ok and '' or ('  err: ' .. tostring(err))))
assert(ok, 'bloodlines.lua threw while loading')
function RUN(n)
    for _ = 1, (n or 1) do
        FAKE_T = FAKE_T + 1/60
        for _, fn in ipairs(STUB.conns.Heartbeat) do
            local ok2, e2 = pcall(fn, 1/60)
            if not ok2 then error('heartbeat: ' .. tostring(e2), 0) end
        end
        for _, fn in ipairs(STUB.conns.RenderStepped) do
            local ok3, e3 = pcall(fn, 1/60)
            if not ok3 then error('renderstepped: ' .. tostring(e3), 0) end
        end
    end
end
'''
checks=open('/tmp/blh/combat_checks.luau').read()
csrc=open('/mnt/project-files/Yazu_BL/features/bloodlines_combat.lua').read()
checks=checks.replace('--[[SRC]]', csrc)
open('/tmp/blh/run_combat.luau','w').write('\n'.join(parts)+runner+checks)
