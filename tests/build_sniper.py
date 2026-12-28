parts=[open('/tmp/blh/stub.luau').read(), open('/tmp/blh/stub_ui.luau').read(), open('/tmp/blh/stub_game.luau').read()]
blsrc=open('/mnt/project-files/Yazu_BL/features/bloodlines.lua').read()
f="return function(State, Tabs, Services, Library)"
h,b=blsrc.split(f,1)
runner='''
print('== bloodlines load ==')
local factory = (function()
'''+h+f+b+'''
end)()
local ok, err = xpcall(factory, function(e) return tostring(e) .. "\\n" .. debug.traceback() end, State, Tabs, Services, Library)
print('  load ok      : ' .. tostring(ok) .. (ok and '' or ('  err: ' .. tostring(err))))
assert(ok, 'bloodlines.lua threw while loading')
SPAWNED = {}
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
checks=open('/tmp/blh/sniper_checks.luau').read()
checks=checks.replace('--[[SRC]]', open('/mnt/project-files/Yazu_BL/features/bloodlines_sniper.lua').read())
open('/tmp/blh/run_sniper.luau','w').write('\n'.join(parts)+runner+checks)
