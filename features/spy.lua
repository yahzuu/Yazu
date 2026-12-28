-- ================================================================
--  Yazu | features/spy.lua   (any game, Spy tab)
--  A spy for watching ANOTHER script (or a game) from the outside: press Start, execute the other script, read what it did.
--  Everything goes to workspace/YazuSpy/<place>_<time>/ :
--    events.jsonl   one JSON object per line (t, n, cat, name, origin, args, ret, caller, trace, extra)
--    chunks/        every loadstring source it ran (layered loaders unwrap themselves), secrets redacted
--    http/          every HTTP request + response body
--    files/         copies of what it wrote with writefile / appendfile (optional)
--    report.md      summary: capabilities, counts, every remote with sample args and shapes, URLs, chunks, hooks,
--                   new event connections, new executor closures with their string constants, GUI texts
--  What it watches (each has a switch):
--    remote      FireServer / InvokeServer from the executor, plus what the server answered       (hook __namecall)
--    bindable    BindableEvent / BindableFunction calls
--    incoming    every RemoteEvent the server fires at you
--    instance    Destroy, Clone, SetAttribute, PivotTo, Teleport, ChangeState, EquipTool, TakeDamage, Kick, ...
--    prop        executor writes to WalkSpeed, CFrame, Health, Anchored, ... (or every property)    (hook __newindex)
--    connect     which events the other script listens to (Connect / Once), with the handler's source and line
--    http        request / http_request / syn.request / game:HttpGet / PostAsync, request and response saved
--    file        writefile, appendfile, readfile, delfile, makefolder, listfiles, loadfile
--    load        loadstring: source saved, URLs in it listed
--    hook        hookfunction, hookmetamethod, replaceclosure, setreadonly, getrawmetatable, setrawmetatable
--    fire        fireclickdetector, fireproximityprompt, firetouchinterest, firesignal, replicatesignal
--    inspect     getgc, getconnections, getinstances, getupvalue(s), getconstants, debug.*, decompile, getsenv, ...
--    misc        setclipboard, queue_on_teleport, Drawing.new, Instance.new, require, mouse / key functions, cloneref
--    gui         new ScreenGuis (CoreGui, gethui, PlayerGui) and every text on them = the other script's feature list
--  Forensics (buttons): Snapshot connections (new event handlers since Start, executor-made ones flagged),
--    Scan closures (new executor closures with string constants, upvalue names, proto count), Snapshot GUIs.
--  Honest limits: it sees what crosses an API boundary, not pure Lua logic; an obfuscated script still shows its remotes,
--  HTTP, loadstring chunks and hooks but not its inner logic; a script that hooks before Start, or caches the original
--  functions before Start, is partly missed (Start, THEN execute); each feature needs the executor to expose the function
--  (the report lists what was missing); hooks cannot be removed safely, so Stop makes them pass-through and they stay loaded.
--  Nothing in this file has been run in a live game.
-- ================================================================

local Pure = {}

-- ---------- json ----------
local JSON_ESC = { ['"'] = '\\"', ['\\'] = '\\\\', ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t' }
function Pure.jsonString(s)
    s = tostring(s)
    s = s:gsub('[%c"\\]', function(c) return JSON_ESC[c] or string.format('\\u%04x', c:byte()) end)
    return '"' .. s .. '"'
end

function Pure.jsonLine(keys, t)
    local parts = {}
    for _, k in ipairs(keys) do
        local v = t[k]
        if v ~= nil then
            local enc
            if type(v) == 'number' then
                enc = (v ~= v or v == math.huge or v == -math.huge) and 'null' or tostring(v)
            elseif type(v) == 'boolean' then
                enc = tostring(v)
            else
                enc = Pure.jsonString(v)
            end
            parts[#parts + 1] = Pure.jsonString(k) .. ':' .. enc
        end
    end
    return '{' .. table.concat(parts, ',') .. '}'
end

-- ---------- secrets ----------
local REDACT = {
    { '(https?://[%w%.%-]*discord[%w%.%-]*/api/webhooks/)[%w_%-/%.]+', '%1<redacted>' },
    { '([Bb]earer%s+)[%w%._%-~%+/=]+', '%1<redacted>' },
    { '([Aa]uthorization["\']?%s*[:=]%s*["\']?)[^"\'\n]+', '%1<redacted>' },
    { '([Tt]oken["\']?%]?%s*[:=]%s*["\']?)[%w%._%-]+', '%1<redacted>' },
    { '([Pp]assword["\']?%]?%s*[:=]%s*["\']?)[^"\'%s,}]+', '%1<redacted>' },
    { '([Aa]pi_?[Kk]ey["\']?%]?%s*[:=]%s*["\']?)[%w%._%-]+', '%1<redacted>' },
    { '([%?&][%w_]*[Kk]ey=)[%w%._%-]+', '%1<redacted>' },
    { '([%?&][%w_]*[Tt]oken=)[%w%._%-]+', '%1<redacted>' },
    { '_|WARNING:%-DO%-NOT%-SHARE%-THIS[^"\'%s]*', '<roblosecurity redacted>' },
}
function Pure.redact(s)
    if type(s) ~= 'string' then return s end
    for _, r in ipairs(REDACT) do s = s:gsub(r[1], r[2]) end
    return s
end

-- ---------- text helpers ----------
local QUOTE_ESC = { ['"'] = '\\"', ['\\'] = '\\\\', ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t' }
function Pure.quote(s)
    local body = s:gsub('[%c"\\]', function(c) return QUOTE_ESC[c] or ('\\' .. c:byte()) end)
    return '"' .. body .. '"'
end

function Pure.csv(s)
    local out = {}
    for raw in tostring(s or ''):gmatch('[^,;\n]+') do
        local item = raw:match('^%s*(.-)%s*$'):lower()
        if item ~= '' then out[#out + 1] = item end
    end
    return out
end

function Pure.anyIn(text, list)
    text = tostring(text):lower()
    for _, x in ipairs(list) do
        if text:find(x, 1, true) then return true end
    end
    return false
end

function Pure.passes(name, include, exclude)
    if #include > 0 and not Pure.anyIn(name, include) then return false end
    if #exclude > 0 and Pure.anyIn(name, exclude) then return false end
    return true
end

-- first `first` occurrences, then every `every`-th
function Pure.shouldWrite(n, first, every)
    if n <= first then return true end
    if every <= 1 then return true end
    return (n - first) % every == 0
end

function Pure.trimTrace(trace, skip, max)
    local lines = {}
    for l in tostring(trace):gmatch('[^\n]+') do
        if not l:match('^%s*stack traceback') then lines[#lines + 1] = l end
    end
    local out = {}
    for i = skip + 1, math.min(#lines, skip + max) do
        out[#out + 1] = (lines[i]:gsub('^%s+', ''))
    end
    return table.concat(out, ' | ')
end

function Pure.hash(s)
    local h = 5381
    for i = 1, #s do h = (h * 33 + s:byte(i)) % 4294967296 end
    return string.format('%08x', h)
end

function Pure.safeFileName(s)
    s = tostring(s or ''):gsub('[^%w%._%-]', '_')
    s = s:sub(1, 60)
    if s == '' or s:match('^%.+$') then return 'unnamed' end
    return s
end

function Pure.urls(s, max)
    local out, seen = {}, {}
    for u in tostring(s):gmatch('https?://[^%s"\'<>\\%)%]]+') do
        if not seen[u] then
            seen[u] = true
            out[#out + 1] = u
            if #out >= max then break end
        end
    end
    return out
end

-- ---------- value serializer (env supplies typeof, describe, describeFunction) ----------
function Pure.serialize(v, env, o, depth, seen)
    o = o or {}
    depth = depth or 0
    local tp = env.typeof(v)
    if tp == 'nil' then return 'nil' end
    if tp == 'boolean' then return tostring(v) end
    if tp == 'number' then
        if v ~= v then return 'nan' end
        if v == math.huge then return 'inf' end
        if v == -math.huge then return '-inf' end
        return tostring(v)
    end
    if tp == 'string' then
        local maxS = o.maxString or 300
        if #v > maxS then return Pure.quote(v:sub(1, maxS)) .. '...(' .. #v .. ' chars)' end
        return Pure.quote(v)
    end
    if tp == 'table' then
        seen = seen or {}
        if seen[v] then return '<cycle>' end
        if depth >= (o.maxDepth or 4) then return '{...}' end
        seen[v] = true
        local parts, maxE = {}, o.maxEntries or 30
        local len = #v
        local shown = 0
        for i = 1, len do
            if shown >= maxE then break end
            parts[#parts + 1] = Pure.serialize(v[i], env, o, depth + 1, seen)
            shown = shown + 1
        end
        local keys = {}
        for k in pairs(v) do
            if not (type(k) == 'number' and k >= 1 and k <= len and k % 1 == 0) then keys[#keys + 1] = k end
        end
        table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
        for _, k in ipairs(keys) do
            if shown >= maxE then break end
            local ks
            if type(k) == 'string' and k:match('^[%a_][%w_]*$') then
                ks = k .. '='
            else
                ks = '[' .. Pure.serialize(k, env, o, depth + 1, seen) .. ']='
            end
            parts[#parts + 1] = ks .. Pure.serialize(v[k], env, o, depth + 1, seen)
            shown = shown + 1
        end
        local total = len + #keys
        if total > shown then parts[#parts + 1] = '...(+' .. (total - shown) .. ' more)' end
        seen[v] = nil
        return '{' .. table.concat(parts, ', ') .. '}'
    end
    if tp == 'function' then
        return env.describeFunction and env.describeFunction(v) or 'function'
    end
    if env.describe then return env.describe(v, tp) end
    return tp .. ':' .. tostring(v)
end

function Pure.shapeOf(args, typeofFn)
    local out = {}
    for i = 1, math.min(args.n or #args, 12) do out[i] = typeofFn(args[i]) end
    if (args.n or #args) > 12 then out[#out + 1] = '...' end
    return table.concat(out, ',')
end

-- ---------- aggregate for the report ----------
local KEY_CAP = 2500
function Pure.newAgg()
    return { counts = {}, keys = {}, nkeys = 0, http = {}, chunks = {}, files = {}, hooks = {}, conns = {}, closures = {},
        strings = {}, nstrings = 0, gui = {}, marks = {}, caps = {}, fires = {} }
end

function Pure.tally(agg, cat, name, origin, shape)
    agg.counts[cat] = (agg.counts[cat] or 0) + 1
    local key = cat .. '|' .. name
    local r = agg.keys[key]
    if not r then
        if agg.nkeys >= KEY_CAP then return nil end
        r = { cat = cat, name = name, n = 0, origins = {}, shapes = {}, nshapes = 0, callers = {}, ncallers = 0 }
        agg.keys[key] = r
        agg.nkeys = agg.nkeys + 1
    end
    r.n = r.n + 1
    r.origins[origin] = (r.origins[origin] or 0) + 1
    if shape and not r.shapes[shape] and r.nshapes < 6 then
        r.shapes[shape] = true
        r.nshapes = r.nshapes + 1
    end
    return r
end

function Pure.sample(agg, cat, name, args, caller)
    local r = agg.keys[cat .. '|' .. name]
    if not r then return end
    if not r.first and args then r.first = args:sub(1, 400) end
    if caller and caller ~= '' and not r.callers[caller] and r.ncallers < 5 then
        r.callers[caller] = true
        r.ncallers = r.ncallers + 1
    end
end

function Pure.addString(agg, s)
    if agg.nstrings >= 600 or agg.strings[s] then return end
    agg.strings[s] = true
    agg.nstrings = agg.nstrings + 1
end

local function sortedKeys(t)
    local ks = {}
    for k in pairs(t) do ks[#ks + 1] = k end
    table.sort(ks, function(a, b) return tostring(a) < tostring(b) end)
    return ks
end

local CAT_ORDER = { 'remote', 'return', 'bindable', 'incoming', 'instance', 'prop', 'connect', 'http', 'file', 'load', 'hook',
    'fire', 'inspect', 'misc' }

function Pure.summarize(agg, meta)
    local L = {}
    local function add(s) L[#L + 1] = s end
    meta = meta or {}
    add('# Yazu Spy report')
    add('')
    add('- place: ' .. tostring(meta.place) .. '   session: ' .. tostring(meta.dir) .. '   length: ' .. tostring(meta.seconds) .. ' s')
    add('- executor: ' .. tostring(meta.executor))
    add('- events written: ' .. tostring(meta.written) .. ' (counted in total below: ' .. tostring(meta.total) .. ')')
    add('')
    add('## What the executor exposed')
    local have, missing = {}, {}
    for _, k in ipairs(sortedKeys(agg.caps)) do
        if agg.caps[k] then have[#have + 1] = k else missing[#missing + 1] = k end
    end
    add('- present: ' .. (#have > 0 and table.concat(have, ', ') or 'none'))
    add('- missing (those features are blind): ' .. (#missing > 0 and table.concat(missing, ', ') or 'none'))
    add('')
    add('## Counts by category (true totals, before throttling)')
    for _, c in ipairs(CAT_ORDER) do
        if agg.counts[c] then add('- ' .. c .. ': ' .. agg.counts[c]) end
    end
    local function section(cat, title)
        local rows = {}
        for _, r in pairs(agg.keys) do
            if r.cat == cat then rows[#rows + 1] = r end
        end
        if #rows == 0 then return end
        table.sort(rows, function(a, b)
            if a.n ~= b.n then return a.n > b.n end
            return a.name < b.name
        end)
        add('')
        add('## ' .. title)
        for i, r in ipairs(rows) do
            if i > 60 then add('- ...(' .. (#rows - 60) .. ' more)') break end
            local o = {}
            for _, k in ipairs(sortedKeys(r.origins)) do o[#o + 1] = k .. ' ' .. r.origins[k] end
            local sh = {}
            for _, k in ipairs(sortedKeys(r.shapes)) do sh[#sh + 1] = '(' .. k .. ')' end
            add('- `' .. r.name .. '` x' .. r.n .. '  [' .. table.concat(o, ', ') .. ']  shapes: ' .. table.concat(sh, ' ')
                .. (r.first and ('  first: `' .. r.first:gsub('`', "'") .. '`') or '')
                .. (r.ncallers > 0 and ('  callers: ' .. table.concat(sortedKeys(r.callers), '; ')) or ''))
        end
    end
    section('remote', 'Remotes fired by the executor (and the game when included)')
    section('return', 'Server answers to InvokeServer')
    section('bindable', 'Bindables')
    section('incoming', 'Server to client events')
    section('instance', 'Instance calls')
    section('prop', 'Property writes')
    section('connect', 'Event connections made')
    section('http', 'HTTP calls')
    section('file', 'File access')
    section('load', 'loadstring calls')
    section('hook', 'Hooks and metatable tampering')
    section('fire', 'fire* helpers')
    section('inspect', 'Inspection functions')
    section('misc', 'Other executor functions')
    local function list(title, items, cap)
        if #items == 0 then return end
        add('')
        add('## ' .. title)
        for i, s in ipairs(items) do
            if i > cap then add('- ...(' .. (#items - cap) .. ' more)') break end
            add('- ' .. s)
        end
    end
    list('HTTP saved', agg.http, 200)
    list('loadstring chunks saved', agg.chunks, 200)
    list('Files written by the other script', agg.files, 200)
    list('Hooks installed by the other script', agg.hooks, 200)
    list('New event connections since Start', agg.conns, 200)
    list('New executor closures since Start', agg.closures, 200)
    list('New GUI roots (text on them is the feature list)', agg.gui, 100)
    list('Marks', agg.marks, 100)
    if agg.nstrings > 0 then
        local ss = {}
        for s in pairs(agg.strings) do ss[#ss + 1] = s end
        table.sort(ss)
        local q = {}
        for _, s in ipairs(ss) do q[#q + 1] = Pure.quote(s) end
        add('')
        add('## String constants found in new closures')
        add(table.concat(q, ', '))
    end
    return table.concat(L, '\n')
end

return function(State, Tabs, Services, Library)
    local G = getgenv()
    local Options, Toggles = G.Options, G.Toggles
    local VERSION = 1
    local typeof = typeof or type
    local clock = os.clock
    local rawWrite, rawAppend, rawMakeFolder, rawIsFolder = writefile, appendfile, makefolder, isfolder
    local checkcaller = checkcaller or function() return false end

    local function svc(n)
        local ok, s = pcall(game.GetService, game, n)
        return ok and s or nil
    end
    local Players, RunService, UserInputService, CoreGui = svc('Players'), svc('RunService'), svc('UserInputService'), svc('CoreGui')
    local ReplicatedStorage = svc('ReplicatedStorage')

    -- one shared state so a reloaded UI reuses the hooks that already sit in the game
    local S = G.__YazuSpy
    if type(S) ~= 'table' or S.version ~= VERSION then
        S = { version = VERSION, active = false, busy = 0, flag = { include = {}, exclude = {}, ignore = {}, first = 60, every = 5,
            traceLines = 5, depth = 4, maxString = 300 }, thr = {}, seq = 0, buf = {}, agg = Pure.newAgg(), apiDone = {}, hooked = {},
            written = 0, total = 0, chunkByHash = {}, savedBytes = 0, fileSeq = 0, part = 1, partBytes = 0, incoming = {}, inConns = {},
            baseConn = setmetatable({}, { __mode = 'k' }), baseClosure = setmetatable({}, { __mode = 'k' }),
            seenClosure = setmetatable({}, { __mode = 'k' }), seenConn = setmetatable({}, { __mode = 'k' }), guiBase = {}, t0 = clock() }
        G.__YazuSpy = S
    end

    local function notify(msg, seconds) pcall(function() Library:Notify('[Spy] ' .. msg, seconds or 5) end) end

    -- ---------- the freeze guard ----------
    -- A __namecall hook runs inside every call the game makes. In a game with
    -- heavy effects, PivotTo, SetAttribute, Clone and LoadAnimation alone are
    -- thousands of calls a second, and each one here walks the instance's
    -- ancestry to name it. That is what froze the client.
    --
    -- So: count calls per frame, and once the budget is spent, fall straight
    -- through to the original for the rest of that frame. The count of what
    -- was skipped is kept and shown, so the log never silently lies about
    -- being complete. If the budget is blown frame after frame, the spy
    -- switches itself off rather than taking the client down with it.
    local budget = { frame = 0, used = 0, dropped = 0, blown = 0, lastBlown = 0 }
    S.budget = budget

    local function overBudget()
        local now = clock()
        if now - budget.frame >= 1 / 60 then
            if budget.used > (S.flag.budget or 150) then
                budget.blown = budget.blown + 1
                budget.lastBlown = now
            elseif now - budget.lastBlown > 3 then
                budget.blown = 0
            end
            budget.frame = now
            budget.used = 0
        end
        budget.used = budget.used + 1
        if budget.used > (S.flag.budget or 150) then
            budget.dropped = budget.dropped + 1
            -- Sixty straight frames over budget is a client that is already
            -- stuttering. Stop before it stops.
            if budget.blown >= 60 then
                budget.blown = 0
                S.active = false
                notify('switched off: the game was making more calls than it can be watched at. '
                    .. tostring(budget.dropped) .. ' skipped. Narrow the categories and start again.')
            end
            return true
        end
        return false
    end
    local function enter() S.busy = S.busy + 1 end
    local function leave() S.busy = math.max(0, S.busy - 1) end
    local function internal(f, ...)
        enter()
        local ok, a, b = pcall(f, ...)
        leave()
        return ok, a, b
    end

    -- ---------- describing values ----------
    local function fullName(i)
        local ok, n = pcall(function() return i:GetFullName() end)
        return ok and n or tostring(i)
    end

    local function fnLabel(f, deep)
        local src, line, name, exec = '?', '?', '?', false
        pcall(function() src, line, name = debug.info(f, 'sln') end)
        pcall(function()
            if isexecutorclosure then exec = isexecutorclosure(f) elseif checkclosure then exec = checkclosure(f) end
        end)
        local s = 'function ' .. ((name and name ~= '') and tostring(name) or '?') .. '@' .. tostring(src) .. ':' .. tostring(line)
            .. (exec and ' [exec]' or '')
        if deep then
            local np
            pcall(function() np = debug.info(f, 'a') end)
            if np then s = s .. ' params=' .. tostring(np) end
        end
        return s, exec
    end

    local PENV = { typeof = typeof }
    function PENV.describeFunction(f) return (fnLabel(f)) end
    function PENV.describe(v, tp)
        if tp == 'Instance' then
            local cls = '?'
            pcall(function() cls = v.ClassName end)
            return 'Instance<' .. cls .. '> ' .. fullName(v)
        end
        if tp == 'buffer' then
            local n = '?'
            pcall(function() n = buffer.len(v) end)
            return 'buffer(' .. tostring(n) .. ')'
        end
        local ok, s = pcall(tostring, v)
        return tp .. '(' .. (ok and s or '?') .. ')'
    end

    local function serializeArgs(args)
        local o = { maxDepth = S.flag.depth, maxString = S.flag.maxString, maxEntries = 30 }
        local parts = {}
        local n = args.n or #args
        for i = 1, math.min(n, 20) do parts[i] = Pure.serialize(args[i], PENV, o) end
        if n > 20 then parts[#parts + 1] = '...(+' .. (n - 20) .. ' args)' end
        local s = table.concat(parts, ', ')
        if #s > 6000 then s = s:sub(1, 6000) .. '...(cut)' end
        return s
    end

    local function callingScript()
        local ok, s = pcall(function() return getcallingscript and getcallingscript() end)
        if ok and s then return fullName(s) end
        return nil
    end

    -- ---------- files ----------
    local BASE = 'YazuSpy'

    -- The folder name has to be readable at a glance in the executor's file
    -- browser, because the whole point of a capture is handing it over. A bare
    -- PlaceId told nobody anything.
    local PLACE_NAMES = {
        [10266164381] = 'bloodlines',
        [5571328985] = 'lobby',
    }

    local function sessionFolderName()
        local label = PLACE_NAMES[game.PlaceId] or ('place' .. tostring(game.PlaceId))
        return label .. '_' .. os.date('%Y-%m-%d_%H-%M')
    end
    local EVENT_KEYS = { 't', 'n', 'cat', 'name', 'origin', 'args', 'ret', 'caller', 'trace', 'extra', 'shape' }

    local function ensureFolder(p)
        if rawMakeFolder then
            local ok, exists = pcall(function() return rawIsFolder and rawIsFolder(p) end)
            if not (ok and exists) then pcall(rawMakeFolder, p) end
        end
    end

    local function eventPath()
        return S.dir .. '/events' .. (S.part > 1 and ('_' .. S.part) or '') .. '.jsonl'
    end

    local function flush()
        if #S.buf == 0 or not S.dir then return end
        local text = table.concat(S.buf, '\n') .. '\n'
        S.buf = {}
        enter()
        if S.partBytes + #text > 3 * 1024 * 1024 then
            S.part = S.part + 1
            S.partBytes = 0
        end
        S.partBytes = S.partBytes + #text
        if rawAppend then
            pcall(rawAppend, eventPath(), text)
        elseif rawWrite then
            S.mem = (S.mem or '') .. text
            if #S.mem > 3 * 1024 * 1024 then S.mem = S.mem:sub(-2 * 1024 * 1024) end
            pcall(rawWrite, S.dir .. '/events.jsonl', S.mem)
        end
        leave()
    end

    local function saveText(sub, name, text, cap)
        if not S.dir or not rawWrite then return nil end
        if S.savedBytes > 30 * 1024 * 1024 then return nil end
        if #text > cap then text = text:sub(1, cap) .. '\n-- truncated, original ' .. #text .. ' bytes' end
        if S.flag.redact then text = Pure.redact(text) end
        local rel = sub .. '/' .. name
        enter()
        local ok = pcall(rawWrite, S.dir .. '/' .. rel, text)
        leave()
        if ok then S.savedBytes = S.savedBytes + #text return rel end
        return nil
    end

    local function nextSeq() S.fileSeq = S.fileSeq + 1 return string.format('%03d', S.fileSeq) end

    -- ---------- events ----------
    local function emit(f)
        S.seq = S.seq + 1
        f.t = math.floor((clock() - S.t0) * 1000) / 1000
        f.n = S.seq
        if S.flag.redact then
            for _, k in ipairs({ 'name', 'args', 'ret', 'extra', 'trace' }) do
                if f[k] then f[k] = Pure.redact(f[k]) end
            end
        end
        S.written = S.written + 1
        S.buf[#S.buf + 1] = Pure.jsonLine(EVENT_KEYS, f)
        if #S.buf >= 40 then flush() end
    end

    -- returns the written row, or nil when filtered/throttled
    local function row(cat, name, ex, args, extra)
        if S.flag.pause then return nil end
        if not Pure.passes(name, S.flag.include, S.flag.exclude) then return nil end
        local trace
        local hasIgnore = #S.flag.ignore > 0
        if hasIgnore or S.flag.trace then
            local ok, tb = pcall(debug.traceback)
            if ok then trace = tb end
        end
        if hasIgnore and trace and Pure.anyIn(trace, S.flag.ignore) then return nil end
        local shape = Pure.shapeOf(args, typeof)
        local origin = ex and 'exec' or 'game'
        S.total = S.total + 1
        Pure.tally(S.agg, cat, name, origin, shape)
        local key = cat .. '|' .. name
        local n = (S.thr[key] or 0) + 1
        S.thr[key] = n
        if not Pure.shouldWrite(n, S.flag.first, S.flag.every) then return nil end
        local f = { cat = cat, name = name, origin = origin, args = serializeArgs(args), shape = shape, extra = extra }
        if trace and S.flag.trace then f.trace = Pure.trimTrace(trace, 4, S.flag.traceLines) end
        if not ex then f.caller = callingScript() end
        Pure.sample(S.agg, cat, name, f.args, f.caller)
        emit(f)
        return f
    end

    local function simpleRow(cat, name, text, extra)
        if S.flag.pause then return end
        S.total = S.total + 1
        Pure.tally(S.agg, cat, name, 'exec', nil)
        emit({ cat = cat, name = name, origin = 'exec', args = text, extra = extra })
    end

    -- ---------- forensics: functions, connections, closures, GUIs ----------
    local function constantsOf(f)
        local out = {}
        local list
        pcall(function() list = (debug.getconstants or getconstants)(f) end)
        if type(list) == 'table' then
            for _, c in pairs(list) do
                if type(c) == 'string' and #c >= 3 and #c <= 200 then
                    out[#out + 1] = c
                    if #out >= 40 then break end
                end
            end
        end
        return out
    end

    local function upvalueNames(f)
        local out = {}
        pcall(function()
            local ups = (debug.getupvalues or getupvalues)(f)
            for k, v in pairs(ups) do
                out[#out + 1] = tostring(k) .. ':' .. typeof(v)
                if #out >= 25 then break end
            end
        end)
        return out
    end

    local function protoCount(f)
        local n
        pcall(function() n = #(debug.getprotos or getprotos)(f) end)
        return n
    end

    local function deepInfo(f)
        local label, exec = fnLabel(f, true)
        local consts = constantsOf(f)
        local ups = upvalueNames(f)
        local pc = protoCount(f)
        local s = label
        if pc then s = s .. ' protos=' .. pc end
        if #ups > 0 then s = s .. ' upvalues=[' .. table.concat(ups, ',') .. ']' end
        if #consts > 0 then
            local q = {}
            for i, c in ipairs(consts) do q[i] = Pure.quote(c) end
            s = s .. ' constants=[' .. table.concat(q, ', ') .. ']'
        end
        return s, exec, consts
    end

    local function isExecClosure(f)
        local ok, r = pcall(function()
            if isexecutorclosure then return isexecutorclosure(f) end
            if checkclosure then return checkclosure(f) end
            return false
        end)
        return ok and r or false
    end

    local function signalList()
        local list = {}
        local function add(name, getter)
            local ok, sig = pcall(getter)
            if ok and sig then list[#list + 1] = { name = name, sig = sig } end
        end
        add('RunService.Heartbeat', function() return RunService.Heartbeat end)
        add('RunService.RenderStepped', function() return RunService.RenderStepped end)
        add('RunService.Stepped', function() return RunService.Stepped end)
        add('UserInputService.InputBegan', function() return UserInputService.InputBegan end)
        add('UserInputService.InputEnded', function() return UserInputService.InputEnded end)
        add('UserInputService.InputChanged', function() return UserInputService.InputChanged end)
        add('LocalPlayer.CharacterAdded', function() return Players.LocalPlayer.CharacterAdded end)
        add('LocalPlayer.Chatted', function() return Players.LocalPlayer.Chatted end)
        add('LocalPlayer.Idled', function() return Players.LocalPlayer.Idled end)
        add('Players.PlayerAdded', function() return Players.PlayerAdded end)
        add('Players.PlayerRemoving', function() return Players.PlayerRemoving end)
        add('workspace.ChildAdded', function() return workspace.ChildAdded end)
        add('workspace.DescendantAdded', function() return workspace.DescendantAdded end)
        add('ReplicatedStorage.DescendantAdded', function() return ReplicatedStorage.DescendantAdded end)
        add('game.Close', function() return game.Close end)
        return list
    end

    local function connectionFunctions(sig)
        local out = {}
        if not getconnections then return out end
        local ok, conns = pcall(getconnections, sig)
        if ok and type(conns) == 'table' then
            for _, c in ipairs(conns) do
                local fok, fn = pcall(function() return c.Function end)
                if fok and type(fn) == 'function' then out[#out + 1] = fn end
            end
        end
        return out
    end

    local function baselineConnections()
        for _, s in ipairs(signalList()) do
            for _, fn in ipairs(connectionFunctions(s.sig)) do S.baseConn[fn] = true end
        end
    end

    local function diffConnections(quiet)
        local found = 0
        for _, s in ipairs(signalList()) do
            for _, fn in ipairs(connectionFunctions(s.sig)) do
                if not S.baseConn[fn] and not S.seenConn[fn] then
                    S.seenConn[fn] = true
                    found = found + 1
                    local info, exec = deepInfo(fn)
                    local line = s.name .. ' -> ' .. info
                    if #S.agg.conns < 400 then S.agg.conns[#S.agg.conns + 1] = line end
                    for _, c in ipairs(constantsOf(fn)) do Pure.addString(S.agg, c) end
                    simpleRow('connect', 'new connection ' .. s.name, info, exec and 'executor closure' or 'game closure')
                end
            end
        end
        if not quiet then notify('connections: ' .. found .. ' new since Start') end
        return found
    end

    local function baselineClosures()
        if not getgc then return end
        local ok, list = pcall(getgc)
        if not ok or type(list) ~= 'table' then return end
        for _, f in ipairs(list) do
            if type(f) == 'function' and isExecClosure(f) then S.baseClosure[f] = true end
        end
    end

    local function scanClosures()
        if not getgc then notify('getgc is not available in this executor.') return end
        local ok, list = pcall(getgc)
        if not ok or type(list) ~= 'table' then notify('getgc failed.') return end
        local found = 0
        for _, f in ipairs(list) do
            if type(f) == 'function' and not S.baseClosure[f] and not S.seenClosure[f] and isExecClosure(f) then
                S.seenClosure[f] = true
                found = found + 1
                if found <= 250 then
                    local info, _, consts = deepInfo(f)
                    if #S.agg.closures < 400 then S.agg.closures[#S.agg.closures + 1] = info end
                    for _, c in ipairs(consts) do Pure.addString(S.agg, c) end
                    simpleRow('inspect', 'new executor closure', info)
                end
            end
        end
        notify('closures: ' .. found .. ' new executor closures since Start' .. (found > 250 and ' (first 250 listed)' or ''))
    end

    local function guiRoots()
        local roots = {}
        local function add(container, label)
            if not container then return end
            local ok, kids = pcall(function() return container:GetChildren() end)
            if ok then
                for _, k in ipairs(kids) do roots[#roots + 1] = { inst = k, key = label .. '/' .. k.Name .. '/' .. k.ClassName } end
            end
        end
        add(CoreGui, 'CoreGui')
        pcall(function() if gethui then add(gethui(), 'gethui') end end)
        pcall(function() add(Players.LocalPlayer:FindFirstChildOfClass('PlayerGui'), 'PlayerGui') end)
        return roots
    end

    local function guiTexts(root)
        local texts = {}
        local ok, desc = pcall(function() return root:GetDescendants() end)
        if not ok then return texts end
        for i, d in ipairs(desc) do
            if i > 800 or #texts >= 250 then break end
            pcall(function()
                if d:IsA('TextLabel') or d:IsA('TextButton') or d:IsA('TextBox') then
                    local tx = d.Text
                    if type(tx) == 'string' and tx ~= '' then texts[#texts + 1] = d.ClassName .. ':' .. d.Name .. '="' .. tx:sub(1, 80) .. '"' end
                elseif d:IsA('ImageButton') then
                    texts[#texts + 1] = 'ImageButton:' .. d.Name
                end
            end)
        end
        return texts
    end

    local function dumpGuiRoot(r, why)
        local texts = guiTexts(r.inst)
        local line = r.key .. ' (' .. #texts .. ' texts)'
        if #S.agg.gui < 150 then S.agg.gui[#S.agg.gui + 1] = line .. ': ' .. table.concat(texts, ' ; '):sub(1, 1500) end
        simpleRow('misc', 'gui ' .. r.key, table.concat(texts, ' ; '):sub(1, 6000), why)
    end

    local function baselineGuis()
        S.guiBase = {}
        for _, r in ipairs(guiRoots()) do S.guiBase[r.key] = true end
    end

    local function snapshotGuis()
        local n = 0
        for _, r in ipairs(guiRoots()) do
            if not S.guiBase[r.key] then
                n = n + 1
                dumpGuiRoot(r, 'snapshot')
            end
        end
        notify('GUIs: ' .. n .. ' new roots since Start')
    end

    local function watchGuis()
        if S.guiConns then return end
        S.guiConns = {}
        local function watch(container)
            if not container then return end
            enter()
            local ok, c = pcall(function()
                return container.ChildAdded:Connect(function(child)
                    if not (S.active and S.flag.gui) then return end
                    task.delay(2, function()
                        if not S.active then return end
                        local key = 'new/' .. child.Name .. '/' .. child.ClassName
                        enter()
                        pcall(dumpGuiRoot, { inst = child, key = key }, 'ChildAdded')
                        leave()
                    end)
                end)
            end)
            leave()
            if ok then S.guiConns[#S.guiConns + 1] = c end
        end
        watch(CoreGui)
        pcall(function() if gethui then watch(gethui()) end end)
        pcall(function() watch(Players.LocalPlayer:FindFirstChildOfClass('PlayerGui')) end)
    end

    -- ---------- incoming remotes ----------
    local function hookIncoming(r)
        if S.incoming[r] then return end
        local okc, isEvent = pcall(function() return r:IsA('RemoteEvent') end)
        if not (okc and isEvent) then return end
        S.incoming[r] = true
        enter()
        local ok, c = pcall(function()
            return r.OnClientEvent:Connect(function(...)
                if not (S.active and S.flag.incoming) then return end
                local args = table.pack(...)
                enter()
                pcall(function() row('incoming', fullName(r), false, args) end)
                leave()
            end)
        end)
        leave()
        if ok then S.inConns[#S.inConns + 1] = c end
    end

    local function attachIncoming()
        local count = 0
        local ok, list = pcall(function() return game:GetDescendants() end)
        if ok then
            for _, d in ipairs(list) do
                if count >= 800 then break end
                hookIncoming(d)
                count = count + 1
            end
        end
        if not S.incomingAdded then
            enter()
            local ok2, c = pcall(function()
                return game.DescendantAdded:Connect(function(d)
                    if S.active and S.flag.incoming then hookIncoming(d) end
                end)
            end)
            leave()
            if ok2 then S.incomingAdded = c end
        end
    end

    local function detachIncoming()
        for _, c in ipairs(S.inConns) do pcall(function() c:Disconnect() end) end
        S.inConns = {}
        S.incoming = {}
        if S.incomingAdded then pcall(function() S.incomingAdded:Disconnect() end) S.incomingAdded = nil end
    end

    -- ---------- hooks: __namecall ----------
    local NC = {
        FireServer = 'remote', InvokeServer = 'remote', Fire = 'bindable', Invoke = 'bindable',
        Destroy = 'instance', Remove = 'instance', Clone = 'instance', SetAttribute = 'instance', PivotTo = 'instance',
        MoveTo = 'instance', SetPrimaryPartCFrame = 'instance', ChangeState = 'instance', EquipTool = 'instance',
        UnequipTools = 'instance', TakeDamage = 'instance', Kick = 'instance', Teleport = 'instance',
        TeleportToPlaceInstance = 'instance', TeleportAsync = 'instance', ApplyImpulse = 'instance', SetNetworkOwner = 'instance',
        BreakJoints = 'instance', LoadAnimation = 'instance', SetCore = 'instance', SetCoreGuiEnabled = 'instance',
        SendKeyEvent = 'misc', SendMouseButtonEvent = 'misc', SendMouseMoveEvent = 'misc', SendMouseWheelEvent = 'misc',
        HttpGet = 'http', HttpGetAsync = 'http', HttpPost = 'http', HttpPostAsync = 'http', GetAsync = 'http', PostAsync = 'http',
        RequestAsync = 'http',
        Connect = 'connect', connect = 'connect', Once = 'connect', ConnectParallel = 'connect',
    }

    local function ncName(cat, m, self)
        if cat == 'connect' then
            local ok, s = pcall(tostring, self)
            return (ok and s or 'signal') .. ':' .. m
        end
        if cat == 'http' then return 'game:' .. m end
        return fullName(self) .. ':' .. m
    end

    local function describeHandler(args)
        local f = args[1]
        if type(f) == 'function' then return (fnLabel(f)) end
        return nil
    end

    local function onNamecall(self, m, args, ex)
        local cat = NC[m]
        if not S.flag[cat] then return nil end
        if S.flag.execOnly and not ex then return nil end
        local name = ncName(cat, m, self)
        local extra
        if cat == 'connect' then extra = describeHandler(args) end
        local f = row(cat, name, ex, args, extra)
        if m == 'InvokeServer' and S.flag['return'] then
            return { after = function(r)
                if not S.flag.pause and Pure.passes(name, S.flag.include, S.flag.exclude) then
                    local key = 'return|' .. name
                    local n = (S.thr[key] or 0) + 1
                    S.thr[key] = n
                    S.total = S.total + 1
                    Pure.tally(S.agg, 'return', name, ex and 'exec' or 'game', Pure.shapeOf(r, typeof))
                    if Pure.shouldWrite(n, S.flag.first, S.flag.every) then
                        local ret = serializeArgs(r)
                        Pure.sample(S.agg, 'return', name, ret, nil)
                        emit({ cat = 'return', name = name, origin = ex and 'exec' or 'game', ret = ret })
                    end
                end
            end }
        end
        if cat == 'http' and (m == 'HttpGet' or m == 'HttpGetAsync' or m == 'GetAsync' or m == 'PostAsync' or m == 'HttpPost' or m == 'HttpPostAsync') then
            local url = args[1]
            return { after = function(r)
                local body = r[1]
                if S.flag.saveHttp and type(body) == 'string' then
                    local rel = saveText('http', nextSeq() .. '_' .. m .. '.txt',
                        'URL: ' .. tostring(url) .. '\nMETHOD: ' .. m .. '\n\n' .. body, 400 * 1024)
                    if rel and #S.agg.http < 400 then S.agg.http[#S.agg.http + 1] = m .. ' ' .. tostring(url) .. ' -> ' .. rel .. ' (' .. #body .. ' bytes)' end
                end
                local urls = type(body) == 'string' and Pure.urls(body, 8) or {}
                simpleRow('http', 'game:' .. m .. ' response', 'bytes=' .. (type(body) == 'string' and #body or -1), #urls > 0 and ('urls in body: ' .. table.concat(urls, ' ')) or nil)
            end }
        end
        return f and {} or nil
    end

    local function installNamecall()
        if S.hooked.namecall or not hookmetamethod or not getnamecallmethod then return false end
        local old
        local fn = function(self, ...)
            if not S.active or S.busy > 0 then return old(self, ...) end
            local m = getnamecallmethod()
            if not NC[m] then return old(self, ...) end
            if overBudget() then
                if setnamecallmethod then setnamecallmethod(m) end
                return old(self, ...)
            end
            local ex = checkcaller()
            local args = table.pack(...)
            enter()
            local ok, ctx = pcall(onNamecall, self, m, args, ex)
            leave()
            if setnamecallmethod then setnamecallmethod(m) end
            if ok and ctx and ctx.after then
                local r = table.pack(old(self, ...))
                enter()
                pcall(ctx.after, r)
                leave()
                return table.unpack(r, 1, r.n)
            end
            return old(self, ...)
        end
        local ok, res = pcall(hookmetamethod, game, '__namecall', newcclosure and newcclosure(fn) or fn)
        if ok and res then
            old = res
            S.hooked.namecall = true
            return true
        end
        return false
    end

    -- RBXScriptSignal has its own metatable, so Connect needs a second hook
    local function installSignalHook()
        if S.hooked.signal or not hookmetamethod or not getnamecallmethod then return false end
        local old
        local fn = function(self, ...)
            if not S.active or S.busy > 0 or not S.flag.connect then return old(self, ...) end
            local m = getnamecallmethod()
            if NC[m] ~= 'connect' then return old(self, ...) end
            local ex = checkcaller()
            if S.flag.execOnly and not ex then return old(self, ...) end
            local args = table.pack(...)
            enter()
            pcall(onNamecall, self, m, args, ex)
            leave()
            if setnamecallmethod then setnamecallmethod(m) end
            return old(self, ...)
        end
        local ok, res = pcall(function()
            return hookmetamethod(workspace.ChildAdded, '__namecall', newcclosure and newcclosure(fn) or fn)
        end)
        if ok and res then
            old = res
            S.hooked.signal = true
            return true
        end
        return false
    end

    -- ---------- hooks: __newindex ----------
    local WATCH = { WalkSpeed = 1, JumpPower = 1, JumpHeight = 1, HipHeight = 1, CFrame = 1, Position = 1, Velocity = 1,
        AssemblyLinearVelocity = 1, AssemblyAngularVelocity = 1, Anchored = 1, CanCollide = 1, Health = 1, MaxHealth = 1,
        Transparency = 1, Size = 1, Gravity = 1, PlatformStand = 1, Sit = 1, AutoRotate = 1, CameraType = 1, CameraSubject = 1,
        FieldOfView = 1, MouseBehavior = 1, MouseIconEnabled = 1, Parent = 1, RootPart = 1, Value = 1, Text = 1, Disabled = 1 }
    local QUIET_PROPS = { Text = 1, Value = 1, Parent = 1, Transparency = 1, Size = 1, Disabled = 1 }

    local function installNewindex()
        if S.hooked.newindex or not hookmetamethod then return false end
        local old
        local fn = function(self, k, v)
            if not S.active or S.busy > 0 or not S.flag.prop then return old(self, k, v) end
            if not (S.flag.propAll or (WATCH[k] and not QUIET_PROPS[k])) then return old(self, k, v) end
            if not checkcaller() then return old(self, k, v) end
            enter()
            pcall(function()
                row('prop', fullName(self) .. '.' .. tostring(k), true, table.pack(v))
            end)
            leave()
            return old(self, k, v)
        end
        local ok, res = pcall(hookmetamethod, game, '__newindex', newcclosure and newcclosure(fn) or fn)
        if ok and res then
            old = res
            S.hooked.newindex = true
            return true
        end
        return false
    end

    -- ---------- hooks: executor functions ----------
    local API = {
        { 'request', 'http' }, { 'http_request', 'http' }, { 'syn.request', 'http' }, { 'http.request', 'http' }, { 'fluxus.request', 'http' },
        { 'writefile', 'file' }, { 'appendfile', 'file' }, { 'readfile', 'file' }, { 'delfile', 'file' }, { 'makefolder', 'file' },
        { 'delfolder', 'file' }, { 'listfiles', 'file' }, { 'loadfile', 'file' }, { 'dofile', 'file' },
        { 'loadstring', 'load' },
        { 'setreadonly', 'hook' }, { 'make_writeable', 'hook' }, { 'setrawmetatable', 'hook' }, { 'getrawmetatable', 'hook' },
        { 'replaceclosure', 'hook' },
        { 'fireclickdetector', 'fire' }, { 'fireproximityprompt', 'fire' }, { 'firetouchinterest', 'fire' }, { 'firesignal', 'fire' },
        { 'replicatesignal', 'fire' },
        { 'getgc', 'inspect' }, { 'getconnections', 'inspect' }, { 'getinstances', 'inspect' }, { 'getnilinstances', 'inspect' },
        { 'getloadedmodules', 'inspect' }, { 'getscripts', 'inspect' }, { 'getsenv', 'inspect' }, { 'getupvalue', 'inspect' },
        { 'getupvalues', 'inspect' }, { 'setupvalue', 'inspect' }, { 'getconstants', 'inspect' }, { 'getconstant', 'inspect' },
        { 'setconstant', 'inspect' }, { 'getprotos', 'inspect' }, { 'getstack', 'inspect' }, { 'decompile', 'inspect' },
        { 'getscriptbytecode', 'inspect' }, { 'getscriptclosure', 'inspect' }, { 'getscripthash', 'inspect' }, { 'saveinstance', 'inspect' },
        { 'debug.getupvalue', 'inspect' }, { 'debug.getupvalues', 'inspect' }, { 'debug.setupvalue', 'inspect' },
        { 'debug.getconstants', 'inspect' }, { 'debug.getconstant', 'inspect' }, { 'debug.setconstant', 'inspect' },
        { 'debug.getproto', 'inspect' }, { 'debug.getprotos', 'inspect' }, { 'debug.getstack', 'inspect' }, { 'debug.setstack', 'inspect' },
        { 'setclipboard', 'misc' }, { 'toclipboard', 'misc' }, { 'queue_on_teleport', 'misc' }, { 'queueonteleport', 'misc' },
        { 'setfpscap', 'misc' }, { 'messagebox', 'misc' }, { 'getcustomasset', 'misc' }, { 'setthreadidentity', 'misc' },
        { 'set_thread_identity', 'misc' }, { 'mouse1click', 'misc' }, { 'mouse1press', 'misc' }, { 'mouse1release', 'misc' },
        { 'mouse2click', 'misc' }, { 'mousemoverel', 'misc' }, { 'mousemoveabs', 'misc' }, { 'mousescroll', 'misc' },
        { 'keypress', 'misc' }, { 'keyrelease', 'misc' }, { 'keyclick', 'misc' }, { 'cloneref', 'misc' }, { 'compareinstances', 'misc' },
        { 'Drawing.new', 'misc' }, { 'Instance.new', 'misc' }, { 'require', 'misc' }, { 'identifyexecutor', 'misc' },
        { 'hookfunction', 'hook' }, { 'hookmetamethod', 'hook' },
    }

    local function resolve(path)
        local node = G
        local parts = {}
        for p in path:gmatch('[^%.]+') do parts[#parts + 1] = p end
        for i = 1, #parts - 1 do
            node = node and node[parts[i]]
            if type(node) ~= 'table' then
                if i == 1 and parts[1] == 'debug' and type(debug) == 'table' then node = debug
                elseif i == 1 and (parts[1] == 'Drawing' or parts[1] == 'Instance') then node = _G and _G[parts[1]] or node
                else return nil end
            end
        end
        if type(node) ~= 'table' and type(node) ~= 'userdata' then return nil end
        return node, parts[#parts]
    end

    local FILE_WRITERS = { writefile = true, appendfile = true }
    local REQUESTS = { request = true, http_request = true, ['syn.request'] = true, ['http.request'] = true, ['fluxus.request'] = true }

    local function onApi(path, cat, args, ex)
        local extra
        local ctx
        if path == 'loadstring' then
            local src = args[1]
            if type(src) == 'string' then
                local h = Pure.hash(src)
                local rel = S.chunkByHash[h]
                if not rel and S.flag.saveChunks then
                    rel = saveText('chunks', nextSeq() .. '_' .. h .. '.lua', '-- chunkname: ' .. tostring(args[2]) .. '\n' .. src, 4 * 1024 * 1024)
                    if rel then
                        S.chunkByHash[h] = rel
                        if #S.agg.chunks < 400 then S.agg.chunks[#S.agg.chunks + 1] = rel .. ' (' .. #src .. ' bytes, chunkname ' .. tostring(args[2]) .. ')' end
                    end
                end
                local urls = Pure.urls(src, 10)
                extra = 'bytes=' .. #src .. ' hash=' .. h .. (rel and (' saved=' .. rel) or '') .. (#urls > 0 and (' urls=' .. table.concat(urls, ' ')) or '')
                for _, u in ipairs(urls) do Pure.addString(S.agg, u) end
            end
        elseif REQUESTS[path] then
            local opts = args[1]
            local url, method = 'unknown', 'GET'
            if type(opts) == 'table' then url = tostring(opts.Url or opts.url or url) method = tostring(opts.Method or opts.method or method) end
            extra = 'method=' .. method
            ctx = { after = function(r)
                local res = r[1]
                local body, status = nil, nil
                if type(res) == 'table' then body, status = res.Body or res.body, res.StatusCode or res.status_code or res.Status end
                local rel
                if S.flag.saveHttp then
                    local text = 'URL: ' .. url .. '\nMETHOD: ' .. method .. '\n'
                    if type(opts) == 'table' then
                        text = text .. 'REQUEST: ' .. serializeArgs({ n = 1, opts }) .. '\n'
                    end
                    text = text .. 'STATUS: ' .. tostring(status) .. '\n\n' .. (type(body) == 'string' and body or tostring(body))
                    rel = saveText('http', nextSeq() .. '_' .. Pure.safeFileName(method) .. '.txt', text, 400 * 1024)
                    if rel and #S.agg.http < 400 then S.agg.http[#S.agg.http + 1] = method .. ' ' .. Pure.redact(url) .. ' -> ' .. rel end
                end
                local urls = type(body) == 'string' and Pure.urls(body, 8) or {}
                simpleRow('http', path .. ' response', 'status=' .. tostring(status) .. ' bytes=' .. (type(body) == 'string' and #body or -1),
                    (rel and ('saved=' .. rel) or '') .. (#urls > 0 and (' urls=' .. table.concat(urls, ' ')) or ''))
            end }
        elseif FILE_WRITERS[path] then
            local fname, data = args[1], args[2]
            if type(data) == 'string' then
                extra = 'bytes=' .. #data
                if S.flag.saveFiles then
                    local rel = saveText('files', nextSeq() .. '_' .. Pure.safeFileName(fname), data, 200 * 1024)
                    if rel then extra = extra .. ' copy=' .. rel end
                end
                if #S.agg.files < 400 then S.agg.files[#S.agg.files + 1] = path .. ' ' .. tostring(fname) .. ' (' .. #data .. ' bytes)' end
            end
        elseif cat == 'hook' then
            local lines = {}
            for i = 1, math.min(args.n or #args, 4) do
                if type(args[i]) == 'function' then lines[#lines + 1] = 'arg' .. i .. ' ' .. (deepInfo(args[i])) end
            end
            if #lines > 0 then extra = table.concat(lines, ' || ') end
            if #S.agg.hooks < 400 then S.agg.hooks[#S.agg.hooks + 1] = path .. '(' .. serializeArgs({ n = math.min(args.n or #args, 3), args[1], args[2], args[3] }) .. ')' end
        elseif path == 'queue_on_teleport' or path == 'queueonteleport' then
            if type(args[1]) == 'string' then
                local rel = saveText('chunks', nextSeq() .. '_queued_' .. Pure.hash(args[1]) .. '.lua', args[1], 1024 * 1024)
                extra = rel and ('saved=' .. rel) or nil
            end
        end
        local f = row(cat, path, ex, args, extra)
        if ctx then return ctx end
        return f and {} or nil
    end

    local function installApi(path, cat)
        if S.apiDone[path] then return true end
        local root, key = resolve(path)
        if not root then return false end
        local okr, orig = pcall(function() return root[key] end)
        if not okr or type(orig) ~= 'function' then return false end
        local holder = {}
        local function body(...)
            if not S.active or S.busy > 0 or not S.flag[cat] then return holder.old(...) end
            local ex = checkcaller()
            if S.flag.execOnly and not ex then return holder.old(...) end
            local args = table.pack(...)
            enter()
            local ok, ctx = pcall(onApi, path, cat, args, ex)
            leave()
            if ok and ctx and ctx.after then
                local r = table.pack(holder.old(...))
                enter()
                pcall(ctx.after, r)
                leave()
                return table.unpack(r, 1, r.n)
            end
            return holder.old(...)
        end
        local wrapper = newcclosure and newcclosure(body) or body
        local okh, old
        if hookfunction then okh, old = pcall(hookfunction, orig, wrapper) end
        if okh and type(old) == 'function' then
            holder.old = old
        else
            local okset = pcall(function() root[key] = wrapper end)
            if not okset then return false end
            holder.old = orig
        end
        S.apiDone[path] = true
        return true
    end

    local CAP_NAMES = { 'hookmetamethod', 'hookfunction', 'getnamecallmethod', 'setnamecallmethod', 'checkcaller', 'newcclosure',
        'getcallingscript', 'getconnections', 'getgc', 'isexecutorclosure', 'checkclosure', 'writefile', 'appendfile', 'makefolder',
        'isfolder', 'request', 'http_request', 'getrawmetatable', 'gethui', 'debug.getconstants', 'debug.getupvalues', 'debug.getprotos',
        'debug.info', 'decompile', 'getscriptclosure', 'cloneref' }

    local function detectCaps()
        for _, n in ipairs(CAP_NAMES) do
            local root, key = resolve(n)
            local ok, v = pcall(function() return root and root[key] end)
            S.agg.caps[n] = ok and type(v) == 'function' or false
        end
        if not S.agg.caps.request and not S.agg.caps.http_request then
            local syn = G.syn
            S.agg.caps['syn.request'] = type(syn) == 'table' and type(syn.request) == 'function'
        end
        S.agg.caps['Drawing'] = type(G.Drawing) == 'table' or type(Drawing) == 'table'
    end

    -- ---------- control ----------
    local function refreshFlags()
        local f = S.flag
        local function t(id, default)
            local o = Toggles and Toggles[id]
            if o then return o.Value end
            return default
        end
        local function o(id, default)
            local x = Options and Options[id]
            if x and x.Value ~= nil then return x.Value end
            return default
        end
        f.remote, f['return'], f.bindable, f.incoming = t('SpyRemote', true), t('SpyReturn', true), t('SpyBindable', true), t('SpyIncoming', true)
        f.instance, f.prop, f.propAll, f.connect = t('SpyInstance', true), t('SpyProp', true), t('SpyPropAll', false), t('SpyConnect', true)
        f.http, f.file, f.load, f.hook = t('SpyHttp', true), t('SpyFile', true), t('SpyLoad', true), t('SpyHook', true)
        f.fire, f.inspect, f.misc, f.gui = t('SpyFire', true), t('SpyInspect', true), t('SpyMisc', true), t('SpyGui', true)
        f.execOnly, f.redact, f.trace = t('SpyExecOnly', true), t('SpyRedact', true), t('SpyTrace', true)
        f.saveChunks, f.saveHttp, f.saveFiles, f.pause = t('SpySaveChunks', true), t('SpySaveHttp', true), t('SpySaveFiles', false), t('SpyPause', false)
        f.include, f.exclude, f.ignore = Pure.csv(o('SpyInclude', '')), Pure.csv(o('SpyExclude', '')), Pure.csv(o('SpyIgnore', ''))
        f.first, f.every = math.floor(tonumber(o('SpyFirst', 60)) or 60), math.floor(tonumber(o('SpyEvery', 5)) or 5)
        f.traceLines, f.depth, f.maxString = math.floor(tonumber(o('SpyTraceLines', 5)) or 5), math.floor(tonumber(o('SpyDepth', 4)) or 4),
            math.floor(tonumber(o('SpyString', 300)) or 300)
        f.budget = math.floor(tonumber(o('SpyBudget', 150)) or 150)
    end

    local function executorName()
        local ok, a, b = pcall(function() return identifyexecutor and identifyexecutor() end)
        if ok and a then return tostring(a) .. (b and (' ' .. tostring(b)) or '') end
        return 'unknown'
    end

    local function writeReport()
        flush()
        if not S.dir or not rawWrite then notify('No session folder yet - press Start first.') return end
        local text = Pure.summarize(S.agg, { place = game.PlaceId, dir = S.dir, seconds = math.floor(clock() - S.t0), executor = executorName(),
            written = S.written, total = S.total })
        if S.flag.redact then text = Pure.redact(text) end
        enter()
        local ok = pcall(rawWrite, S.dir .. '/report.md', text)
        leave()
        notify(ok and ('report written: ' .. S.dir .. '/report.md') or 'report write failed')
    end

    local function resetSession()
        S.dir = BASE .. '/' .. sessionFolderName()
        S.agg, S.thr, S.buf, S.seq, S.written, S.total = Pure.newAgg(), {}, {}, 0, 0, 0
        S.chunkByHash, S.savedBytes, S.fileSeq, S.part, S.partBytes, S.mem = {}, 0, 0, 1, 0, nil
        S.seenClosure, S.seenConn = setmetatable({}, { __mode = 'k' }), setmetatable({}, { __mode = 'k' })
        S.t0 = clock()
        enter()
        ensureFolder(BASE)
        ensureFolder(S.dir)
        for _, sub in ipairs({ 'chunks', 'http', 'files' }) do ensureFolder(S.dir .. '/' .. sub) end
        leave()
    end

    local function start()
        if S.active then notify('Already running.') return end
        refreshFlags()
        resetSession()
        detectCaps()
        local installed, failed = {}, {}
        local function track(name, ok) if ok then installed[#installed + 1] = name else failed[#failed + 1] = name end end
        track('__namecall', installNamecall())
        if S.flag.connect then track('signal __namecall', installSignalHook()) end
        if S.flag.prop then track('__newindex', installNewindex()) end
        for _, a in ipairs(API) do
            if a[1] ~= 'hookfunction' and a[1] ~= 'hookmetamethod' then track(a[1], installApi(a[1], a[2])) end
        end
        track('hookfunction', installApi('hookfunction', 'hook'))
        track('hookmetamethod', installApi('hookmetamethod', 'hook'))
        S.active = true
        baselineConnections()
        baselineGuis()
        task.spawn(baselineClosures)
        if S.flag.incoming then attachIncoming() end
        watchGuis()
        S.agg.hooks[#S.agg.hooks + 1] = '(spy) installed: ' .. table.concat(installed, ', ')
        S.agg.marks[#S.agg.marks + 1] = 'Start. Not installable here (function missing or hook refused): ' .. (#failed > 0 and table.concat(failed, ', ') or 'none')
        simpleRow('misc', 'spy start', 'installed ' .. #installed .. ', unavailable ' .. #failed, table.concat(failed, ','))
        notify('Spy on. Now execute the other script.')
        task.delay(1.5, function()
            notify('Writing to  workspace/' .. S.dir .. '  -- send me that whole folder when you stop.', 10)
        end)
    end

    local function stop()
        if not S.active then notify('Not running.') return end
        diffConnections(true)
        S.active = false
        detachIncoming()
        writeReport()
        notify('Stopped. Hooks stay loaded as pass-through (removing them is not safe).')
    end

    -- background: flush every second, optional connection diff every 5 s
    if not S.loop then
        S.loop = true
        task.spawn(function()
            local tick = 0
            while G.__YazuSpy == S and S.loopAlive ~= false do
                task.wait(1)
                tick = tick + 1
                if S.active then
                    pcall(flush)
                    if tick % 5 == 0 and Toggles and Toggles.SpyAuto and Toggles.SpyAuto.Value and not S.flag.pause then
                        enter()
                        pcall(diffConnections, true)
                        leave()
                    end
                end
            end
        end)
    end

    -- ---------- UI ----------
    local tab = Tabs.Spy or Tabs.Misc
    if not tab then return end
    local C = tab:AddLeftGroupbox('Spy: control')
    local W = tab:AddRightGroupbox('Spy: what to track')
    local F = tab:AddLeftGroupbox('Spy: filters and noise')

    C:AddLabel('1) Start   2) execute the other script   3) play / use it   4) Stop (writes report.md)', true)
    C:AddButton({ Text = 'Start spy', Func = function() local ok, e = pcall(start) if not ok then notify('start failed: ' .. tostring(e)) end end })
    C:AddButton({ Text = 'Stop + write report', Func = function() local ok, e = pcall(stop) if not ok then notify('stop failed: ' .. tostring(e)) end end })
    C:AddInput('SpyNote', { Text = 'Mark text', Default = '', Placeholder = 'what you just did' })
    C:AddButton({ Text = 'Mark this moment', Func = function()
        if not S.active then notify('Start first.') return end
        local text = Options.SpyNote and Options.SpyNote.Value or ''
        S.agg.marks[#S.agg.marks + 1] = 't=' .. string.format('%.1f', clock() - S.t0) .. ' ' .. text
        enter()
        emit({ cat = 'mark', name = 'mark', origin = 'user', args = text })
        leave()
        notify('marked')
    end })
    C:AddButton({ Text = 'Snapshot connections (new since Start)', Func = function() if S.active then pcall(diffConnections, false) else notify('Start first.') end end })
    C:AddButton({ Text = 'Scan closures (new executor code)', Func = function() if S.active then pcall(scanClosures) else notify('Start first.') end end })
    C:AddButton({ Text = 'Snapshot GUIs (new since Start)', Func = function() if S.active then pcall(snapshotGuis) else notify('Start first.') end end })
    C:AddButton({ Text = 'Write report now', Func = function() pcall(writeReport) end })
    C:AddButton({ Text = 'Reattach incoming remotes', Func = function() if S.active then pcall(attachIncoming) else notify('Start first.') end end })
    C:AddToggle('SpyPause', { Text = 'Pause (ignore everything)', Default = false })
    C:AddSlider('SpyBudget', { Text = 'Calls Watched Per Frame', Default = 150, Min = 20, Max = 2000, Rounding = 0,
        Tooltip = 'The hook runs inside every call the game makes. Past this many in one frame it stops looking until the next frame, and counts what it skipped. Lower if the game stutters.' })
    C:AddButton({ Text = 'STOP SPY NOW', Func = function()
        S.active = false
        pcall(function() Toggles.SpyOn:SetValue(false) end)
        notify('stopped. ' .. tostring(S.budget and S.budget.dropped or 0) .. ' calls were skipped over budget.')
    end })
    local status = C:AddLabel('spy off', true)

    local TOGGLES = {
        { 'SpyRemote', 'Remotes fired (FireServer / InvokeServer)', true },
        { 'SpyReturn', 'Server answers to InvokeServer', true },
        { 'SpyBindable', 'BindableEvent / BindableFunction', true },
        { 'SpyIncoming', 'Server events to you (OnClientEvent)', true },
        { 'SpyInstance', 'Instance calls (Destroy, Clone, SetAttribute, Teleport...) - NOISY', false },
        { 'SpyProp', 'Property writes (WalkSpeed, CFrame, Health...) - NOISY', false },
        { 'SpyPropAll', 'Every property write (very noisy)', false },
        { 'SpyConnect', 'Event connections (who listens to what) - NOISY', false },
        { 'SpyHttp', 'HTTP requests and responses', true },
        { 'SpyFile', 'File access (writefile, readfile...)', true },
        { 'SpyLoad', 'loadstring (saves every chunk)', true },
        { 'SpyHook', 'hookfunction / hookmetamethod / metatables', true },
        { 'SpyFire', 'fireclickdetector / prompt / touch / signal', true },
        { 'SpyInspect', 'getgc / getconnections / debug.* / decompile', true },
        { 'SpyMisc', 'clipboard, queue_on_teleport, Drawing, require, input', true },
        { 'SpyGui', 'New GUIs and the text on them', true },
        { 'SpyAuto', 'Auto-diff connections every 5 s', false },
    }
    for _, t in ipairs(TOGGLES) do W:AddToggle(t[1], { Text = t[2], Default = t[3] }) end
    W:AddToggle('SpyExecOnly', { Text = 'Executor-made calls only (off = include the game\'s own)', Default = true })
    W:AddToggle('SpyRedact', { Text = 'Redact secrets (webhooks, tokens, cookies)', Default = true })
    W:AddToggle('SpyTrace', { Text = 'Record a call stack with every event', Default = true })
    W:AddToggle('SpySaveChunks', { Text = 'Save loadstring sources', Default = true })
    W:AddToggle('SpySaveHttp', { Text = 'Save HTTP bodies', Default = true })
    W:AddToggle('SpySaveFiles', { Text = 'Save copies of files it writes', Default = false })

    F:AddInput('SpyInclude', { Text = 'Only names containing', Default = '', Placeholder = 'comma list, empty = all' })
    F:AddInput('SpyExclude', { Text = 'Hide names containing', Default = '', Placeholder = 'comma list' })
    F:AddInput('SpyIgnore', { Text = 'Ignore calls whose stack contains', Default = '', Placeholder = 'e.g. Yazu, comma list' })
    F:AddSlider('SpyFirst', { Text = 'Write first N of each', Default = 60, Min = 1, Max = 500, Rounding = 0 })
    F:AddSlider('SpyEvery', { Text = 'then every K-th (1 = all)', Default = 5, Min = 1, Max = 100, Rounding = 0 })
    F:AddSlider('SpyTraceLines', { Text = 'Stack lines kept', Default = 5, Min = 1, Max = 12, Rounding = 0 })
    F:AddSlider('SpyDepth', { Text = 'Table depth', Default = 4, Min = 1, Max = 8, Rounding = 0 })
    F:AddSlider('SpyString', { Text = 'Longest string kept', Default = 300, Min = 50, Max = 2000, Rounding = 0 })

    for _, id in ipairs({ 'SpyPause', 'SpyExecOnly', 'SpyRedact', 'SpyTrace', 'SpySaveChunks', 'SpySaveHttp', 'SpySaveFiles' }) do
        pcall(function() Toggles[id]:OnChanged(refreshFlags) end)
    end
    for _, t in ipairs(TOGGLES) do pcall(function() Toggles[t[1]]:OnChanged(refreshFlags) end) end
    for _, id in ipairs({ 'SpyInclude', 'SpyExclude', 'SpyIgnore', 'SpyFirst', 'SpyEvery', 'SpyTraceLines', 'SpyDepth', 'SpyString' }) do
        pcall(function() Options[id]:OnChanged(refreshFlags) end)
    end
    refreshFlags()

    task.spawn(function()
        while G.__YazuSpy == S do
            task.wait(1)
            pcall(function()
                if S.active then
                    local parts = {}
                    for _, c in ipairs(CAT_ORDER) do
                        if S.agg.counts[c] then parts[#parts + 1] = c .. ' ' .. S.agg.counts[c] end
                    end
                    status:SetText('RECORDING  ' .. S.total .. ' events, ' .. S.written .. ' written\n'
                        .. table.concat(parts, '  ')
                        .. '\nFolder:  workspace/' .. tostring(S.dir))
                else
                    status:SetText('Spy is off.'
                        .. (S.dir and ('\nLast capture:  workspace/' .. S.dir .. '\nSend me that folder.') or ''))
                end
            end)
        end
    end)
end
