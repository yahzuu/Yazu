#!/usr/bin/env python3
"""Concatenate stub.luau + ui_stub.luau + every ui/ module + ui_checks.luau
into one runnable luau file. The ui/ modules are wrapped as thunks in a table
and handed to init.lua through UI_LOAD, which stands in for the hub loader."""
import sys, pathlib

tests = pathlib.Path(__file__).resolve().parent
root = tests.parent
ui = root / 'ui'

ORDER = [
    'ui/Theme.lua', 'ui/Util.lua', 'ui/Glyph.lua', 'ui/Icons.lua', 'ui/Primitives.lua', 'ui/Notify.lua',
    'ui/widgets/Button.lua', 'ui/widgets/Toggle.lua', 'ui/widgets/Slider.lua',
    'ui/widgets/Input.lua', 'ui/widgets/Dropdown.lua',
    'ui/widgets/KeyPicker.lua', 'ui/widgets/ColorPicker.lua',
    'ui/Card.lua', 'ui/Page.lua', 'ui/StatusStrip.lua', 'ui/Window.lua', 'ui/Config.lua', 'ui/Tabbox.lua',
    'ui/Compat.lua', 'ui/init.lua',
]

out = []
out.append((tests / 'stub.luau').read_text())
out.append((tests / 'ui_stub.luau').read_text())
out.append('UI_SOURCES = {}\n')
for rel in ORDER:
    body = (root / rel).read_text()
    out.append("UI_SOURCES['%s'] = function()\n%s\nend\n" % (rel, body))
out.append("""
local UI_CACHE = {}
function UI_LOAD(path)
    if UI_CACHE[path] == nil then
        local thunk = UI_SOURCES[path]
        if not thunk then error('no such ui module: ' .. tostring(path), 0) end
        UI_CACHE[path] = thunk()
    end
    return UI_CACHE[path]
end
""")
checks = sys.argv[2] if len(sys.argv) > 2 else 'ui_checks.luau'
out.append((tests / checks).read_text())

dest = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/blh/run_ui.luau')
dest.parent.mkdir(parents=True, exist_ok=True)
dest.write_text('\n'.join(out))
print('wrote %s (%d bytes)' % (dest, dest.stat().st_size))
