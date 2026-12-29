-- ================================================================
--  Yazu | features/bloodlines_dump.lua   (Bloodlines, bloodlines tab > Safety > Reports > "Full Dump")
--  One button that writes everything static about the game that a Lua client can read into a folder
--  YazuDumper/BL_Full_<time>/ :
--    index.txt        what was written, what failed, sizes
--    meta.txt         place, job, version, executor, which executor functions exist
--    remotes.txt      every RemoteEvent / RemoteFunction / UnreliableRemoteEvent / Bindable, full path
--    handlers.txt     for each remote: the client functions connected to it (script, line, parameter count)   [getconnections]
--    scripts/         decompiled source of every LocalScript / ModuleScript / client Script found              [decompile]
--    modules/         every loaded ModuleScript's returned table, walked: GameManager (NPC dialogue, Quests, Skills ...)
--    world.txt        NPCs (kind, position, spawn), chakra points, locations, characters with Humanoids
--    animations.txt   every Animation instance: path and AnimationId
--    gui.txt          PlayerGui tree with the text on labels and buttons
--    values.txt       my Player / Backpack / Character values and attributes, ReplicatedStorage values
--  Steps that need an executor function it does not have are skipped and listed in index.txt. Nothing here
--  changes the game: reads only. Nothing in this file has been run in the game.
-- ================================================================

-- >>> PURE  (no Roblox globals; tests/bl_dump_test.py)
local Pure = {}

-- 'Players.kewq.PlayerGui.ClientGui.LocalScript' -> a name that is safe as a file name on every OS.
function Pure.safeFileName(path)
    local name = string.gsub(tostring(path), '[^%w%._%-]+', '_')
    name = string.gsub(name, '_+', '_')
    name = string.gsub(name, '^[_%.]+', '')
    if #name > 110 then name = string.sub(name, 1, 110) end
    if name == '' then name = 'unnamed' end
    return name
end

function Pure.shortString(s, max)
    s = tostring(s)
    s = string.gsub(s, '[%c]', ' ')
    if #s > max then return string.sub(s, 1, max) .. '...(' .. #s .. ' chars)' end
    return s
end

-- Keys of a table in a stable order: numbers first (ascending), then everything else by its text.
function Pure.sortedKeys(t)
    local keys = {}
    for k in next, t do keys[#keys + 1] = k end
    table.sort(keys, function(a, b)
        local ta, tb = type(a), type(b)
        if ta == 'number' and tb == 'number' then return a < b end
        if ta == 'number' then return true end
        if tb == 'number' then return false end
        return tostring(a) < tostring(b)
    end)
    return keys
end

-- Walks a value and appends one line per node to `out`.
-- opts: maxDepth, maxEntries (per table), maxNodes (whole walk), maxString, describe(value, luaType) -> text for functions/userdata
-- st: { nodes = 0, seen = {}, truncated = false }
function Pure.dumpValue(value, path, opts, out, st, depth)
    local t = type(value)
    if t == 'string' then
        out[#out + 1] = path .. ' = "' .. Pure.shortString(value, opts.maxString) .. '"'
    elseif t == 'number' or t == 'boolean' or t == 'nil' then
        out[#out + 1] = path .. ' = ' .. tostring(value)
    elseif t == 'table' then
        if st.seen[value] then
            out[#out + 1] = path .. ' (table, same as ' .. st.seen[value] .. ')'
            return
        end
        st.seen[value] = path
        local keys = Pure.sortedKeys(value)
        if depth >= opts.maxDepth then
            out[#out + 1] = path .. ' (table, ' .. #keys .. ' entries, depth limit)'
            return
        end
        out[#out + 1] = path .. ' (table, ' .. #keys .. ' entries)'
        for i, k in ipairs(keys) do
            if i > opts.maxEntries then
                out[#out + 1] = path .. '  ... ' .. (#keys - opts.maxEntries) .. ' more entries not listed'
                break
            end
            st.nodes = st.nodes + 1
            if st.nodes > opts.maxNodes then
                st.truncated = true
                return
            end
            Pure.dumpValue(value[k], path .. '.' .. tostring(k), opts, out, st, depth + 1)
        end
    else
        out[#out + 1] = path .. ' = ' .. Pure.shortString(opts.describe(value, t), opts.maxString)
    end
end

-- Returns lines, truncated.
function Pure.dumpToLines(root, name, opts)
    local out, st = {}, { nodes = 0, seen = {}, truncated = false }
    Pure.dumpValue(root, name, opts, out, st, 0)
    return out, st.truncated
end

-- Adds `add` bytes to a running total unless that would pass `cap`. Returns newTotal, accepted.
function Pure.takeBytes(used, add, cap)
    if used + add > cap then return used, false end
    return used + add, true
end

-- Picks a unique file name: name.ext, name_2.ext ...  `taken` is a set that is updated.
function Pure.uniqueName(taken, base, ext)
    local candidate = base .. ext
    local n = 1
    while taken[string.lower(candidate)] do
        n = n + 1
        candidate = base .. '_' .. n .. ext
    end
    taken[string.lower(candidate)] = true
    return candidate
end
-- <<< PURE

return function(State, Tabs, Services, Library)
    if game.PlaceId ~= 10266164381 then return end
    local Players = Services.Players
    local LocalPlayer = Services.LocalPlayer
    local Options, Toggles = getgenv().Options, getgenv().Toggles

    local ui = State.BloodlinesUI
    local G = ui and ui.Reports
    if not G then
        local Tab = Tabs.blReports or Tabs.blSafety or Tabs.bloodlines
        if not Tab then return end
        G = Tab:AddRightGroupbox('Full Dump')
    end

    local function notify(msg) pcall(function() Library:Notify('[BL dump] ' .. msg, 6) end) end
    local function has(name)
        local ok, v = pcall(function() return getgenv()[name] end)
        if ok and type(v) == 'function' then return true end
        return false
    end
    local function call(name, ...)
        local ok, fn = pcall(function() return getgenv()[name] end)
        if ok and type(fn) == 'function' then return pcall(fn, ...) end
        return false, name .. ' missing'
    end
    local function service(name)
        local ok, s = pcall(function() return game:GetService(name) end)
        return ok and s or nil
    end

    local ROOT_SERVICES = { 'Workspace', 'ReplicatedStorage', 'ReplicatedFirst', 'StarterGui', 'StarterPlayer', 'StarterPack', 'Lighting', 'Players' }

    G:AddToggle('BLDScripts', { Text = 'Dump: decompiled scripts', Default = true,
        Tooltip = 'Needs decompile(). Every LocalScript / ModuleScript the client can see, one file each.' })
    G:AddToggle('BLDModules', { Text = 'Dump: module tables (GameManager ...)', Default = true,
        Tooltip = 'Needs getloadedmodules(). Calls require on each loaded module and walks its table.' })
    G:AddToggle('BLDWorld', { Text = 'Dump: world, animations, GUI, values', Default = true })
    G:AddToggle('BLDHandlers', { Text = 'Dump: who handles each remote', Default = true,
        Tooltip = 'Needs getconnections(). Shows which client function runs when the server fires each RemoteEvent.' })
    G:AddSlider('BLDMaxMB', { Text = 'Total size limit (MB)', Default = 40, Min = 5, Max = 200, Rounding = 0 })
    local progress = G:AddLabel('Full Dump: not run', true)
    local function status(text)
        pcall(function() progress:SetText(text) end)
    end

    local running = false

    local function describe(value, luaType)
        if luaType == 'function' then
            local ok, info = pcall(function()
                local d = (type(debug) == 'table' and debug.getinfo) or getgenv().getinfo
                return d(value)
            end)
            if ok and type(info) == 'table' then
                return string.format('(function %s, %s params, line %s, %s)', tostring(info.name or '?'), tostring(info.numparams or '?'),
                    tostring(info.linedefined or '?'), tostring(info.short_src or info.source or '?'))
            end
            return '(function)'
        end
        local okType, tName = pcall(typeof, value)
        if okType and tName == 'Instance' then
            local ok, full = pcall(function() return value:GetFullName() end)
            return '<' .. tostring(value.ClassName) .. ' ' .. (ok and full or tostring(value.Name)) .. '>'
        end
        return tostring(value) .. ' (' .. tostring(okType and tName or luaType) .. ')'
    end

    local function fullName(inst)
        local ok, name = pcall(function() return inst:GetFullName() end)
        return ok and name or tostring(inst)
    end

    local function runDump()
        if running then notify('already running') return end
        if type(writefile) ~= 'function' or type(makefolder) ~= 'function' then notify('writefile / makefolder missing: cannot dump') return end
        running = true
        local stamp = tostring(os.time())
        local root = 'YazuDumper/BL_Full_' .. stamp
        pcall(function() if type(isfolder) ~= 'function' or not isfolder('YazuDumper') then makefolder('YazuDumper') end end)
        pcall(makefolder, root)
        pcall(makefolder, root .. '/scripts')
        pcall(makefolder, root .. '/modules')

        local cap = Options.BLDMaxMB.Value * 1048576
        local used = 0
        local index, failures = {}, {}
        local work = 0
        local function breathe()
            work = work + 1
            if work % 150 == 0 then task.wait() end
        end
        local function save(rel, text)
            local newUsed, ok = Pure.takeBytes(used, #text, cap)
            if not ok then
                index[#index + 1] = 'SKIPPED (size limit) ' .. rel .. ' (' .. #text .. ' bytes)'
                return false
            end
            local okWrite, err = pcall(writefile, root .. '/' .. rel, text)
            if not okWrite then
                failures[#failures + 1] = 'write ' .. rel .. ': ' .. tostring(err)
                return false
            end
            used = newUsed
            index[#index + 1] = string.format('%s  %d bytes', rel, #text)
            return true
        end
        local function step(name, fn)
            status('Full Dump: ' .. name .. ' ...')
            local ok, err = pcall(fn)
            if not ok then
                failures[#failures + 1] = name .. ': ' .. tostring(err)
                index[#index + 1] = 'FAILED ' .. name .. ': ' .. tostring(err)
            end
            task.wait()
        end

        -- every descendant of the readable services, once
        local instances
        local function allInstances()
            if instances then return instances end
            instances = {}
            for _, serviceName in ipairs(ROOT_SERVICES) do
                local s = service(serviceName)
                if s then
                    local ok, list = pcall(function() return s:GetDescendants() end)
                    if ok then
                        for _, inst in ipairs(list) do
                            instances[#instances + 1] = inst
                            breathe()
                        end
                    end
                end
            end
            return instances
        end

        step('meta', function()
            local lines = {
                'time ' .. stamp, 'placeId ' .. tostring(game.PlaceId), 'gameId ' .. tostring(game.GameId),
                'jobId ' .. tostring(game.JobId), 'placeVersion ' .. tostring(game.PlaceVersion),
                'player ' .. tostring(LocalPlayer.Name) .. ' (' .. tostring(LocalPlayer.UserId) .. ')',
            }
            local okEx, ex, ver = pcall(function() return identifyexecutor() end)
            lines[#lines + 1] = 'executor ' .. (okEx and (tostring(ex) .. ' ' .. tostring(ver)) or 'unknown')
            for _, fnName in ipairs({ 'decompile', 'getloadedmodules', 'getscripts', 'getconnections', 'getcallbackvalue', 'hookmetamethod',
                'getnamecallmethod', 'checkcaller', 'getgc', 'getinstances', 'getnilinstances', 'debug.getinfo', 'getinfo', 'writefile',
                'appendfile', 'readfile', 'isfile' }) do
                local present = has(fnName)
                if fnName == 'debug.getinfo' then present = type(debug) == 'table' and type(debug.getinfo) == 'function' end
                lines[#lines + 1] = 'has ' .. fnName .. ' = ' .. tostring(present)
            end
            save('meta.txt', table.concat(lines, '\n'))
        end)

        step('remotes', function()
            local lines = {}
            local classes = { RemoteEvent = true, RemoteFunction = true, UnreliableRemoteEvent = true, BindableEvent = true, BindableFunction = true }
            for _, inst in ipairs(allInstances()) do
                if classes[inst.ClassName] then lines[#lines + 1] = inst.ClassName .. '  ' .. fullName(inst) end
                breathe()
            end
            table.sort(lines)
            save('remotes.txt', #lines .. ' remotes\n' .. table.concat(lines, '\n'))
        end)

        if Toggles.BLDHandlers.Value then
            step('handlers', function()
                if not has('getconnections') then index[#index + 1] = 'SKIPPED handlers: getconnections missing' return end
                local lines = {}
                for _, inst in ipairs(allInstances()) do
                    local signalName = (inst.ClassName == 'RemoteEvent' or inst.ClassName == 'UnreliableRemoteEvent') and 'OnClientEvent' or nil
                    if signalName then
                        local okC, conns = call('getconnections', inst[signalName])
                        if okC and type(conns) == 'table' then
                            for _, conn in ipairs(conns) do
                                local fn = conn.Function
                                local where = '?'
                                if type(fn) == 'function' then
                                    where = describe(fn, 'function')
                                    local okS, scr = pcall(function() return getfenv(fn).script end)
                                    if okS and typeof(scr) == 'Instance' then where = where .. ' in ' .. fullName(scr) end
                                end
                                lines[#lines + 1] = fullName(inst) .. '.' .. signalName .. ' -> ' .. where
                            end
                        end
                    elseif inst.ClassName == 'RemoteFunction' and has('getcallbackvalue') then
                        local okV, fn = call('getcallbackvalue', inst, 'OnClientInvoke')
                        if okV and type(fn) == 'function' then lines[#lines + 1] = fullName(inst) .. '.OnClientInvoke -> ' .. describe(fn, 'function') end
                    end
                    breathe()
                end
                save('handlers.txt', #lines .. ' handlers\n' .. table.concat(lines, '\n'))
            end)
        end

        if Toggles.BLDScripts.Value then
            step('scripts', function()
                if not has('decompile') then index[#index + 1] = 'SKIPPED scripts: decompile missing' return end
                local list, seen = {}, {}
                local function add(inst)
                    if typeof(inst) == 'Instance' and not seen[inst] and (inst:IsA('LuaSourceContainer')) then
                        seen[inst] = true
                        list[#list + 1] = inst
                    end
                end
                for _, inst in ipairs(allInstances()) do add(inst) breathe() end
                local okS, scripts = call('getscripts')
                if okS and type(scripts) == 'table' then for _, inst in ipairs(scripts) do add(inst) end end
                local okM, mods = call('getloadedmodules')
                if okM and type(mods) == 'table' then for _, inst in ipairs(mods) do add(inst) end end
                table.sort(list, function(a, b) return fullName(a) < fullName(b) end)
                local taken, written, failed = {}, 0, 0
                local names = {}
                for i, inst in ipairs(list) do
                    if i % 10 == 1 then status(string.format('Full Dump: scripts %d / %d', i, #list)) end
                    local okD, source = call('decompile', inst)
                    if okD and type(source) == 'string' and source ~= '' then
                        if #source > 3 * 1048576 then source = string.sub(source, 1, 3 * 1048576) .. '\n-- (cut at 3 MB)' end
                        local file = Pure.uniqueName(taken, Pure.safeFileName(fullName(inst)), '.lua')
                        local header = '-- ' .. inst.ClassName .. ' ' .. fullName(inst) .. '\n'
                        if save('scripts/' .. file, header .. source) then written = written + 1 end
                    else
                        failed = failed + 1
                        names[#names + 1] = fullName(inst) .. ': ' .. tostring(source)
                    end
                    task.wait()
                end
                index[#index + 1] = string.format('scripts: %d written, %d could not be decompiled', written, failed)
                if #names > 0 then save('scripts_failed.txt', table.concat(names, '\n')) end
            end)
        end

        if Toggles.BLDModules.Value then
            step('modules', function()
                if not has('getloadedmodules') then index[#index + 1] = 'SKIPPED modules: getloadedmodules missing' return end
                local okM, mods = call('getloadedmodules')
                if not okM or type(mods) ~= 'table' then error('getloadedmodules failed: ' .. tostring(mods)) end
                local opts = { maxDepth = 9, maxEntries = 600, maxNodes = 60000, maxString = 400, describe = describe }
                local taken, written = {}, 0
                for i, module in ipairs(mods) do
                    status(string.format('Full Dump: modules %d / %d', i, #mods))
                    local okR, data = pcall(require, module)
                    if okR then
                        local lines, truncated = Pure.dumpToLines(data, module.Name, opts)
                        if truncated then lines[#lines + 1] = '-- walk stopped at ' .. opts.maxNodes .. ' nodes' end
                        local file = Pure.uniqueName(taken, Pure.safeFileName(fullName(module)), '.txt')
                        if save('modules/' .. file, '-- ' .. fullName(module) .. '\n' .. table.concat(lines, '\n')) then written = written + 1 end
                    else
                        index[#index + 1] = 'require failed ' .. fullName(module) .. ': ' .. tostring(data)
                    end
                    task.wait()
                end
                index[#index + 1] = 'modules: ' .. written .. ' written'
            end)
        end

        if Toggles.BLDWorld.Value then
            step('world', function()
                local lines = {}
                local ws = service('Workspace')
                local kinds = {}
                for _, child in ipairs(ws:GetChildren()) do
                    if child:IsA('Model') then
                        local npcValue = child:FindFirstChild('NPC')
                        local hum = child:FindFirstChildOfClass('Humanoid')
                        local part = child:FindFirstChild('HumanoidRootPart') or child.PrimaryPart
                        if (npcValue and npcValue:IsA('StringValue')) or hum then
                            local pos = part and part.Position
                            local attrs = {}
                            for k, v in pairs(child:GetAttributes()) do attrs[#attrs + 1] = k .. '=' .. Pure.shortString(describe(v, type(v)), 60) end
                            table.sort(attrs)
                            lines[#lines + 1] = string.format('%s | kind=%s | hp=%s | pos=%s | attrs: %s', child.Name,
                                npcValue and tostring(npcValue.Value) or '-', hum and (math.floor(hum.Health) .. '/' .. math.floor(hum.MaxHealth)) or '-',
                                pos and string.format('%d,%d,%d', pos.X, pos.Y, pos.Z) or '?', table.concat(attrs, ', '))
                        end
                    end
                    kinds[child.ClassName] = (kinds[child.ClassName] or 0) + 1
                    breathe()
                end
                table.sort(lines)
                local head = { 'Workspace top-level classes:' }
                for k, v in pairs(kinds) do head[#head + 1] = '  ' .. k .. ' x' .. v end
                table.sort(head)
                head[#head + 1] = ''
                head[#head + 1] = 'Characters and NPCs (' .. #lines .. '):'
                for _, name in ipairs({ 'Locations', 'ChakraPoints', 'Chakra Points' }) do
                    local folder = ws:FindFirstChild(name)
                    if folder then
                        lines[#lines + 1] = ''
                        lines[#lines + 1] = name .. ' (' .. #folder:GetChildren() .. ' children):'
                        for _, c in ipairs(folder:GetChildren()) do
                            local part = c:IsA('BasePart') and c or c:FindFirstChildWhichIsA('BasePart', true)
                            local p = part and part.Position
                            lines[#lines + 1] = '  ' .. c.ClassName .. ' ' .. c.Name .. (p and string.format(' @ %d,%d,%d', p.X, p.Y, p.Z) or '')
                        end
                    end
                end
                save('world.txt', table.concat(head, '\n') .. '\n' .. table.concat(lines, '\n'))
            end)

            step('animations', function()
                local lines = {}
                for _, inst in ipairs(allInstances()) do
                    if inst.ClassName == 'Animation' and #lines < 8000 then lines[#lines + 1] = fullName(inst) .. ' = ' .. tostring(inst.AnimationId) end
                    breathe()
                end
                table.sort(lines)
                save('animations.txt', #lines .. ' animations\n' .. table.concat(lines, '\n'))
            end)

            step('gui', function()
                local gui = LocalPlayer:FindFirstChildOfClass('PlayerGui')
                local lines = {}
                if gui then
                    for _, inst in ipairs(gui:GetDescendants()) do
                        if #lines < 6000 then
                            local text = ''
                            if inst:IsA('TextLabel') or inst:IsA('TextButton') or inst:IsA('TextBox') then text = ' text="' .. Pure.shortString(inst.Text, 200) .. '"' end
                            lines[#lines + 1] = inst.ClassName .. ' ' .. fullName(inst) .. text
                        end
                        breathe()
                    end
                end
                save('gui.txt', #lines .. ' GUI objects\n' .. table.concat(lines, '\n'))
            end)

            step('values', function()
                local lines = {}
                local function dumpOwner(label, owner)
                    if not owner then return end
                    for k, v in pairs(owner:GetAttributes()) do lines[#lines + 1] = label .. ' attribute ' .. k .. ' = ' .. Pure.shortString(describe(v, type(v)), 120) end
                    for _, inst in ipairs(owner:GetDescendants()) do
                        if inst:IsA('ValueBase') and #lines < 8000 then
                            lines[#lines + 1] = label .. ' ' .. inst.ClassName .. ' ' .. fullName(inst) .. ' = ' .. Pure.shortString(describe(inst.Value, type(inst.Value)), 120)
                        end
                        breathe()
                    end
                end
                dumpOwner('Player', LocalPlayer)
                dumpOwner('Character', LocalPlayer.Character)
                dumpOwner('ReplicatedStorage', service('ReplicatedStorage'))
                save('values.txt', #lines .. ' values and attributes\n' .. table.concat(lines, '\n'))
            end)
        end

        index[#index + 1] = ''
        index[#index + 1] = string.format('total %.2f MB of %d MB allowed', used / 1048576, Options.BLDMaxMB.Value)
        if #failures > 0 then
            index[#index + 1] = 'problems:'
            for _, f in ipairs(failures) do index[#index + 1] = '  ' .. f end
        end
        save('index.txt', table.concat(index, '\n'))
        status(string.format('Full Dump: done, %s (%.1f MB)', root, used / 1048576))
        notify('saved ' .. root .. (#failures > 0 and (' with ' .. #failures .. ' problem(s), see index.txt') or ''))
        running = false
    end

    G:AddButton({ Text = 'Full Dump (everything)', Tooltip = 'Writes a folder under YazuDumper/. Takes a minute or two on a big game; the screen can stutter.',
        Func = function() task.spawn(function()
            local ok, err = pcall(runDump)
            if not ok then
                running = false
                notify('dump failed: ' .. tostring(err))
                status('Full Dump: failed, ' .. tostring(err))
            end
        end) end })

-- ================================================================
--  GAME ICONS
--  rin has asked twice for the game's own icons. The first answer was that
--  they are not in the world save, and that was true: the save carries 494
--  named images and every one of them is UI furniture -- SlotBorder,
--  ButtonHover -- with no zone, boss or NPC picture among them, and no table
--  anywhere mapping a name to one. The item icons came out a different way,
--  off GameManager.Items[Key].ID.
--
--  What the save cannot show is what the running client builds. The GUIs are
--  assembled at runtime, so a zone or boss picture exists as an ImageLabel's
--  Image property in a live session and nowhere on disk. That is readable now
--  that this hub can be reloaded from outside without touching the executor,
--  which it could not be when the first answer was given.
--
--  So this walks the live GUI tree and writes down every image it finds with
--  the path it sits at. Nothing is inferred: the path is what identifies a
--  picture, and a picture whose path says nothing useful is still written
--  down rather than guessed at.
do
    local HttpService = game:GetService('HttpService')
    local CoreGui = game:GetService('CoreGui')
    local ICON_TRIGGER = 'Yazu/run_icon_dump.txt'
    local ICON_TEXT = 'Yazu/game_icons.txt'
    local ICON_JSON = 'Yazu/game_icons.json'

    local function assetDigits(value)
        return string.match(tostring(value or ''), '%d+')
    end

    --- Every image in one root, with where it lives. Bounded: a GUI tree with
    --- a cycle or a hundred thousand descendants must not hang the session.
    local function sweepRoot(root, label, rows, seen, cap)
        local ok, descendants = pcall(function() return root:GetDescendants() end)
        if not ok or type(descendants) ~= 'table' then return 0 end
        local added = 0
        for _, inst in ipairs(descendants) do
            if #rows >= cap then return added end
            local class = inst.ClassName
            if class == 'ImageLabel' or class == 'ImageButton' or class == 'Decal'
                or class == 'Texture' or class == 'MeshPart' then
                local image
                if class == 'MeshPart' then
                    image = pcall(function() return inst.TextureID end) and inst.TextureID or nil
                else
                    image = pcall(function() return inst.Image end) and inst.Image or nil
                    if image == nil then
                        image = pcall(function() return inst.Texture end) and inst.Texture or nil
                    end
                end
                local id = assetDigits(image)
                if id and id ~= '' and id ~= '0' then
                    local path = inst:GetFullName()
                    local key = path .. '|' .. id
                    if not seen[key] then
                        seen[key] = true
                        rows[#rows + 1] = {
                            id = id,
                            name = inst.Name,
                            class = class,
                            root = label,
                            path = path,
                            parent = inst.Parent and inst.Parent.Name or nil,
                            grandparent = (inst.Parent and inst.Parent.Parent)
                                and inst.Parent.Parent.Name or nil,
                            visible = (class == 'ImageLabel' or class == 'ImageButton')
                                and inst.Visible or nil,
                        }
                        added = added + 1
                    end
                end
            end
        end
        return added
    end

    local function runIconDump()
        local rows, seen = {}, {}
        local cap = 20000
        local roots = {}
        local gui = LocalPlayer:FindFirstChildOfClass('PlayerGui')
        if gui then
            for _, child in ipairs(gui:GetChildren()) do
                roots[#roots + 1] = { child, 'PlayerGui.' .. child.Name }
            end
        end
        roots[#roots + 1] = { game:GetService('ReplicatedStorage'), 'ReplicatedStorage' }
        roots[#roots + 1] = { game:GetService('StarterGui'), 'StarterGui' }
        -- CoreGui holds this hub's own window. Its icons are not the game's, so
        -- the YazuHub subtree is skipped rather than padding the list with our
        -- own furniture.
        for _, child in ipairs(CoreGui:GetChildren()) do
            if child.Name ~= 'YazuHub' then
                roots[#roots + 1] = { child, 'CoreGui.' .. child.Name }
            end
        end

        local perRoot = {}
        for _, entry in ipairs(roots) do
            local added = sweepRoot(entry[1], entry[2], rows, seen, cap)
            if added > 0 then perRoot[#perRoot + 1] = entry[2] .. ': ' .. added end
        end

        -- Grouped by id, because one picture is reused in many places and the
        -- set of places it appears is what names it.
        local byId = {}
        for _, row in ipairs(rows) do
            local bucket = byId[row.id]
            if not bucket then
                bucket = { id = row.id, places = {}, names = {} }
                byId[row.id] = bucket
            end
            bucket.places[#bucket.places + 1] = row.path
            bucket.names[row.name] = true
        end
        local ids = {}
        for id in pairs(byId) do ids[#ids + 1] = id end
        table.sort(ids)

        local lines = {}
        lines[#lines + 1] = '[yazu] game icons, place ' .. tostring(game.PlaceId)
        lines[#lines + 1] = 'written ' .. tostring(os.time())
        lines[#lines + 1] = 'images found: ' .. #rows .. ' at ' .. #ids .. ' distinct asset ids'
        if #rows >= cap then
            lines[#lines + 1] = 'STOPPED AT THE CAP of ' .. cap .. ': this list is partial'
        end
        lines[#lines + 1] = 'roots that had any: ' .. table.concat(perRoot, ', ')
        lines[#lines + 1] = ''
        for _, id in ipairs(ids) do
            local bucket = byId[id]
            local names = {}
            for name in pairs(bucket.names) do names[#names + 1] = name end
            table.sort(names)
            lines[#lines + 1] = 'rbxassetid://' .. id .. '  (' .. #bucket.places .. ' place(s))'
            lines[#lines + 1] = '  named: ' .. table.concat(names, ', ')
            for index, place in ipairs(bucket.places) do
                if index > 6 then
                    lines[#lines + 1] = '  ... and ' .. (#bucket.places - 6) .. ' more'
                    break
                end
                lines[#lines + 1] = '  at ' .. place
            end
            lines[#lines + 1] = ''
        end

        pcall(function()
            if type(isfolder) == 'function' and not isfolder('Yazu') then makefolder('Yazu') end
        end)
        pcall(writefile, ICON_TEXT, table.concat(lines, '\n'))
        local okJson, json = pcall(function() return HttpService:JSONEncode(rows) end)
        if okJson then pcall(writefile, ICON_JSON, json) end
        return #rows, #ids
    end

    State.BloodlinesIconDump = runIconDump

    G:AddButton({ Text = 'Dump Game Icons', Tooltip = 'Walks the live GUI tree and writes every image it finds with the path it sits at',
        Func = function()
            task.spawn(function()
                local found, distinct = runIconDump()
                notify('icons: ' .. tostring(found) .. ' images, '
                    .. tostring(distinct) .. ' distinct ids -> Yazu/game_icons.txt')
            end)
        end })

    -- A file is the only way in from outside, the same as every other trigger
    -- here: nothing beyond this machine can press a button on a Roblox canvas.
    task.spawn(function()
        while true do
            task.wait(5)
            if type(readfile) == 'function' then
                local there = pcall(readfile, ICON_TRIGGER)
                if there then
                    pcall(delfile, ICON_TRIGGER)
                    local ok, found, distinct = pcall(runIconDump)
                    if ok then
                        notify('icons: ' .. tostring(found) .. ' images, '
                            .. tostring(distinct) .. ' distinct ids')
                    else
                        warn('[Yazu] icon dump failed: ' .. tostring(found))
                    end
                end
            end
        end
    end)
end
end
