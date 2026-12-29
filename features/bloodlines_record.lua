-- ================================================================
--  Yazu | features/bloodlines_record.lua   (Bloodlines, bloodlines tab > Safety > Recorder)
--  A "Record" switch: play normally and it writes everything that could help wire or fix a feature into one
--  JSONL file (one JSON object per line), under workspace/Yazu/bloodlines_records/:
--    meta    place, job, executor, which hooks exist, what the recorder cannot see
--    tree    remote inventory with full paths, ReplicatedStorage / Workspace / PlayerGui / Player layout
--    out     remotes YOUR client fires (hooks __namecall): path, method, args, the game script that called it
--            (getcallingscript), and for InvokeServer the VALUES THE SERVER RETURNED
--    in      every RemoteEvent the server sends to your client (this includes other players' effects)
--    anim    animations played by you, other players and nearby NPCs (id, length, priority, looped)
--    world   things appearing or disappearing in workspace, ReplicatedStorage, PlayerGui, your character and backpack
--    value   every change to your own Settings / status values and to attributes on you and your character
--    snap    periodic state: you (position, health, tools, values, attributes), other players (position, health,
--            tool, every value and attribute under them: where clan and life force live), nearby NPCs with their
--            Settings flags, quest and board state
--    gui     text that shows up on screen (dialogue, quest and notification labels) and chat lines
--    prompt  ProximityPrompts you trigger;  click  what you click in the world (path, class, ClickDetector?)
--    kf      animation keyframe names as they are reached (attack hit frames show up here)
--    hp      every change of health: yours (no who field) and every other player's and nearby NPC's (who names them)
--    track   your position, velocity and state four times a second
--    duel    ten times a second while a living hostile is within 150 studs: which one, both positions, both
--            velocities, horizontal distance, how far ABOVE it you are, and whether it is turned toward you.
--            This is what lets an attack that misses teach as much as one that lands, which is the whole point
--            when the farm hovers out of reach and never takes a hit.
--    field   four times a second: the nearest 8 players and 6 NPCs within 300 studs, with position, health and
--            their geometry relative to you. Snapshots carried this only every 5 seconds.
--    alert   written the moment the game's own script sends BanMe: what this script had on and where you were
--    key     keys you press (never while a text box has focus);  mark  notes from "Mark moment"
--  Limits: other players' own remote calls never reach your client, so "out" is only you; their skills show up as
--  "in" events and "anim" lines. RemoteFunction.OnClientInvoke is not observable from here. Nothing in this file
--  has been run in the game.
-- ================================================================

-- >>> PURE  (no Roblox globals; tests/bl_test.py)
local Pure = {}

local function asciiSafe(s)
    if utf8 and utf8.len(s) then return s end
    return (s:gsub('[\128-\255]', '?'))
end

-- lim = { maxDepth, maxKeys, maxStr }; convert(v) turns Roblox userdata into plain values
function Pure.sanitize(v, convert, lim, depth)
    lim = lim or { maxDepth = 4, maxKeys = 24, maxStr = 200 }
    depth = depth or 0
    local t = type(v)
    if t == 'nil' or t == 'boolean' then return v end
    if t == 'number' then
        if v ~= v then return 'NaN' end
        if v == math.huge then return 'inf' end
        if v == -math.huge then return '-inf' end
        return v
    end
    if t == 'string' then
        if #v > lim.maxStr then return asciiSafe(v:sub(1, lim.maxStr)) .. '...(+' .. (#v - lim.maxStr) .. ')' end
        return asciiSafe(v)
    end
    if t == 'table' then
        if depth >= lim.maxDepth then return '<depth>' end
        local out, n = {}, 0

        -- An argument list carries its own length in .n, the way table.pack
        -- writes it. Honour that over # and ipairs, both of which stop dead at
        -- the first nil: a remote called with (part, nil, 12, "x") recorded as
        -- one argument and silently dropped the rest. playHitEffect reported
        -- seven arguments and this captured two.
        -- __argc is set only by this file's own argument lists, never by a game
        -- table, so honouring it cannot misread replicated data that happens to
        -- carry a field called n.
        local count = rawget(v, '__argc')
        if type(count) == 'number' and count >= 0 then
            count = math.min(count, lim.maxKeys)
            for i = 1, count do
                local x = v[i]
                if x == nil then
                    out[i] = '<nil>'
                else
                    out[i] = Pure.sanitize(x, convert, lim, depth + 1)
                end
            end
            return out
        end

        if #v > 0 then
            for i, x in ipairs(v) do
                n = n + 1
                if n > lim.maxKeys then out[#out + 1] = '<+more>' break end
                out[i] = Pure.sanitize(x, convert, lim, depth + 1)
            end
            return out
        end
        for k, x in pairs(v) do
            n = n + 1
            if n > lim.maxKeys then out['<more>'] = true break end
            out[asciiSafe(tostring(k))] = Pure.sanitize(x, convert, lim, depth + 1)
        end
        return out
    end
    if convert then
        local ok, r = pcall(convert, v)
        if ok and r ~= nil then return r end
    end
    return asciiSafe(tostring(v))
end

-- Dedupe key. Bloodlines puts the action name first on its two game remotes (DataEvent:FireServer("CheckMeleeHit", ...)),
-- so name plus a short first string argument tells actions apart.
-- The geometry of one moment of a fight, from plain numbers so it can be checked
-- without a game. Positions are { x, y, z }; look is the attacker's unit look
-- vector, flattened. Returns nil when a position is missing or not finite.
--   flat   horizontal distance between the two, which is the one a melee reach
--          is measured in
--   dy     how far above the attacker I am; this is the number that says the
--          auto farm is hovering out of reach rather than standing and tanking
--   d      true 3D distance
--   facing -1 to 1, the cosine between where the attacker is looking and the
--          direction of me. 1 is turned straight at me, 0 is side on.
function Pure.engagement(me, them, look)
    if type(me) ~= 'table' or type(them) ~= 'table' then return nil end
    local function fin(n) return type(n) == 'number' and n == n and n ~= math.huge and n ~= -math.huge end
    if not (fin(me.x) and fin(me.y) and fin(me.z)) then return nil end
    if not (fin(them.x) and fin(them.y) and fin(them.z)) then return nil end
    local dx, dy, dz = me.x - them.x, me.y - them.y, me.z - them.z
    local flat = math.sqrt(dx * dx + dz * dz)
    local d = math.sqrt(dx * dx + dy * dy + dz * dz)
    local facing
    if type(look) == 'table' and fin(look.x) and fin(look.z) and flat > 0.001 then
        local lm = math.sqrt(look.x * look.x + look.z * look.z)
        if lm > 0.001 then
            facing = (look.x / lm) * (dx / flat) + (look.z / lm) * (dz / flat)
            facing = math.floor(math.max(-1, math.min(1, facing)) * 1000) / 1000
        end
    end
    local function r1(n) return math.floor(n * 10 + 0.5) / 10 end
    return { flat = r1(flat), dy = r1(dy), d = r1(d), facing = facing }
end

function Pure.signature(name, args)
    local first = args and args[1]
    if type(first) == 'string' and #first <= 28 then return name .. '|' .. first end
    if type(first) == 'table' and type(first[1]) == 'string' and #first[1] <= 28 then
        return name .. '|{' .. first[1] .. '}'
    end
    return name
end

-- counts[sig] is incremented here. Log the first firstN, then every everyK-th.
function Pure.shouldLog(counts, sig, firstN, everyK)
    local n = (counts[sig] or 0) + 1
    counts[sig] = n
    return n <= firstN or n % everyK == 0, n
end

-- top entries of a counts table, descending, ties broken by name
function Pure.topCounts(counts, limit)
    local arr = {}
    for k, v in pairs(counts) do arr[#arr + 1] = { k = k, n = v } end
    table.sort(arr, function(a, b)
        if a.n ~= b.n then return a.n > b.n end
        return a.k < b.k
    end)
    local out = {}
    for i = 1, math.min(limit, #arr) do out[i] = arr[i] end
    return out
end

-- global events-per-second limiter; state = { sec = <int>, n = <int> }
function Pure.rateOk(state, now, maxPerSec)
    local sec = math.floor(now)
    if state.sec ~= sec then state.sec, state.n = sec, 0 end
    if state.n >= maxPerSec then return false end
    state.n = state.n + 1
    return true
end

-- part 1 keeps the plain name; later parts (the 64 MB file filled up and recording continued) get _p2, _p3 ...
function Pure.fileName(unixTime, part)
    if part and part > 1 then return string.format('bl_%d_p%d.jsonl', math.floor(unixTime), part) end
    return string.format('bl_%d.jsonl', math.floor(unixTime))
end

function Pure.megabytes(bytes) return math.floor(bytes / 1048576 * 100 + 0.5) / 100 end

-- Path of `full` relative to `rootFull` ("A.B.C", "A.B" -> "C"); the full path when it is not below the root.
function Pure.relativePath(rootFull, full)
    local prefix = rootFull .. '.'
    if full:sub(1, #prefix) == prefix then return full:sub(#prefix + 1) end
    return full
end

-- Keeps the `limit` smallest entries by `.distance` (nil distance sorts last); input is not modified.
function Pure.nearest(list, limit)
    local copy = {}
    for i, e in ipairs(list) do copy[i] = e end
    table.sort(copy, function(a, b) return (a.distance or math.huge) < (b.distance or math.huge) end)
    local out = {}
    for i = 1, math.min(limit, #copy) do out[i] = copy[i] end
    return out
end
-- <<< PURE

return function(State, Tabs, Services, Library)
    if game.PlaceId ~= 10266164381 then return end
    local Players = Services.Players
    local RunService = Services.RunService
    local ReplicatedStorage = Services.ReplicatedStorage
    local UserInputService = Services.UserInputService
    local HttpService = Services.HttpService
    local LocalPlayer = Services.LocalPlayer
    local Options, Toggles = getgenv().Options, getgenv().Toggles

    local ui = State.BloodlinesUI
    local G = ui and ui.Recorder
    if not G then
        local Tab = Tabs.blRecorder or Tabs.bloodlines
        if not Tab then return end
        G = Tab:AddRightGroupbox('Recorder')
    end

    -- Nineteen controls, of which thirteen are "record this as well"
    -- switches. Those are a list, so they go on a card of their own and
    -- the master switch and the tools stay where the eye lands first.
    local RecTab = Tabs.blRecorder or Tabs.bloodlines
    local RecBox = { what = G }
    if RecTab and type(RecTab.AddLeftGroupbox) == 'function' then
        RecBox.what = RecTab:AddLeftGroupbox('What To Record')
    end

    -- ============================================================
    --  CONFIG (runtime paths and limits I chose; this game exposes no addresses to a Lua client)
    -- ============================================================
    local CFG = {
        BUILD = { placeId = 10266164381, placeVersion = 1696 },    -- placeVersion: seen live 2026-12-28, was 1669
        FOLDER = 'Yazu/bloodlines_records',
        MAX_BYTES = 64 * 1048576,
        MAX_PARTS = 16,                 -- 16 x 64 MB; after that recording stops instead of filling the disk
        MAX_PER_SEC = 300,
        FLUSH_EVERY = 2,
        FIRST_N = 25, EVERY_K = 100,
        -- Per-kind throttle. The 2026-12-28 capture came back with Stun, InDanger
        -- and shakeCam all pinned at exactly 25 rows: the flat 25-then-every-100th
        -- rule had thrown away the rest, and the n field says there were hundreds.
        -- Server effects and animations are the data; world, gui and keyframes are
        -- the noise, and they keep the tight rule.
        THROTTLE = {
            ['in']  = { first = 400, every = 5 },
            out     = { first = 200, every = 10 },
            anim    = { first = 400, every = 5 },
            value   = { first = 60,  every = 50 },
            attr    = { first = 60,  every = 50 },
        },
        -- Outgoing actions that carry nothing: the client sends UpdateMousePosition
        -- several times a second whatever is happening (1165 rows in 31 minutes).
        QUIET_OUT = { UpdateMousePosition = true },
        MAX_ANIM_WATCH = 80,
        MAX_HEALTH_WATCH = 80,     -- HealthChanged connections on other players and nearby NPCs
        NPC_RADIUS = 300,          -- studs: NPCs inside this distance get animation watchers and snapshot lines
        SNAP_NPCS = 10, SNAP_PLAYERS = 12,
        VALUE_CAP = 120,           -- values listed per root in a snapshot
        WATCH_VALUE_CAP = 300,     -- ValueBase.Changed connections for my own status values
        TREE_CAP = 400,
        TRACK_EVERY = 0.25,        -- seconds between motion rows
        -- An auto farm that hovers out of reach never gets hit, so a capture of
        -- one holds attack animations with no damage behind them and there is
        -- nothing to measure a dodge against. These rows carry the geometry
        -- instead: where the boss is, where I am, how far above it I am, and
        -- whether it is turned toward me, ten times a second while a fight is
        -- within reach. The lead time then comes from an animation and the world
        -- position its effect lands at, with no hit needed.
        DUEL_EVERY = 0.1,          -- seconds between engagement rows
        DUEL_RADIUS = 150,         -- studs: a hostile this close counts as the fight
        -- Everyone else on the field. Snapshots carried other players and the
        -- other NPCs only every 5 seconds, which is far too coarse to see
        -- someone circling you or to time anything against a second boss in the
        -- room. These rows carry the positions alone, four times a second.
        FIELD_EVERY = 0.25,
        FIELD_PLAYERS = 8,
        FIELD_NPCS = 6,
        FIELD_RADIUS = 300,
        QUIET = {},                -- remote names that carry nothing useful; filled from the log's top counts, not guessed
    }
    local SLOT_KEY = '__YazuBLRecSlot'

    local function notify(msg) pcall(function() Library:Notify('[BL rec] ' .. msg, 4) end) end
    local genv = (type(getgenv) == 'function' and getgenv()) or _G

    -- ============================================================
    --  value conversion (Roblox types -> plain JSON values)
    -- ============================================================
    local function convert(v)
        local t = typeof(v)
        if t == 'Instance' then
            local ok, name = pcall(function() return v:GetFullName() end)
            return '<' .. v.ClassName .. ' ' .. (ok and name or v.Name) .. '>'
        elseif t == 'Vector3' then return { x = v.X, y = v.Y, z = v.Z }
        elseif t == 'Vector2' then return { x = v.X, y = v.Y }
        elseif t == 'CFrame' then
            return { p = { x = v.Position.X, y = v.Position.Y, z = v.Position.Z },
                l = { x = v.LookVector.X, y = v.LookVector.Y, z = v.LookVector.Z } }
        elseif t == 'Color3' then return { r = v.R, g = v.G, b = v.B }
        elseif t == 'EnumItem' then return tostring(v)
        end
        return tostring(v)
    end
    local LIM = { maxDepth = 4, maxKeys = 24, maxStr = 200 }
    -- Remote payloads get a wider limit than snapshots do. UpdateData is the
    -- player's entire save and UpdateItems is the whole inventory; the 2026-12-28
    -- 19:24 capture cut 120 of the first and 115 of the second off at 24 keys,
    -- which loses exactly the schema those rows are worth recording for. A
    -- snapshot, by contrast, is written every few seconds and has to stay small.
    local LIM_WIDE = { maxDepth = 6, maxKeys = 250, maxStr = 400 }
    local function clean(v) return Pure.sanitize(v, convert, LIM) end
    local function cleanWide(v) return Pure.sanitize(v, convert, LIM_WIDE) end

    -- ============================================================
    --  recorder core
    -- ============================================================
    local rec = { on = false, limit = false, file = nil, bytes = 0, lines = 0, dropped = 0, seq = 0, started = 0 }
    local queue, counts, rate = {}, {}, { sec = 0, n = 0 }
    local live = {}
    local function keep(c) live[#live + 1] = c return c end

    local function write(kind, data)
        if not rec.on then return end
        if not Pure.rateOk(rate, os.clock(), CFG.MAX_PER_SEC) then rec.dropped = rec.dropped + 1 return end
        rec.seq = rec.seq + 1
        local ok, line = pcall(function()
            return HttpService:JSONEncode({ i = rec.seq, t = math.floor((os.clock() - rec.started) * 1000) / 1000, k = kind, d = data })
        end)
        if ok then queue[#queue + 1] = line else rec.dropped = rec.dropped + 1 end
    end

    -- bulk lines (tree, snapshots) skip the per-second cap: they are few and large
    local function writeBulk(kind, data)
        if not rec.on then return end
        rec.seq = rec.seq + 1
        local ok, line = pcall(function()
            return HttpService:JSONEncode({ i = rec.seq, t = math.floor((os.clock() - rec.started) * 1000) / 1000, k = kind, d = data })
        end)
        if ok then queue[#queue + 1] = line else rec.dropped = rec.dropped + 1 end
    end

    local function throttled(kind, sig, build)
        local rule = CFG.THROTTLE[kind]
        local first = (rule and rule.first) or CFG.FIRST_N
        local every = (rule and rule.every) or CFG.EVERY_K
        local log, n = Pure.shouldLog(counts, kind .. ':' .. sig, first, every)
        if log then
            local d = build()
            d.n = n
            write(kind, d)
        end
    end

    local function flush()
        if #queue == 0 or not rec.file then return end
        local chunk = table.concat(queue, '\n') .. '\n'
        queue = {}
        if rec.bytes + #chunk > CFG.MAX_BYTES then
            if (rec.part or 1) >= CFG.MAX_PARTS then
                rec.on, rec.limit = false, true
                pcall(appendfile, rec.file, '{"k":"limit","d":"MAX_PARTS reached, recording stopped"}\n')
                notify('disk limit reached (' .. CFG.MAX_PARTS .. ' files), recording stopped.')
                if Toggles.BLRecord then Toggles.BLRecord:SetValue(false) end
                return
            end
            -- continue in a new file; the old one ends with a pointer to it
            rec.part = (rec.part or 1) + 1
            local nextFile = CFG.FOLDER .. '/' .. Pure.fileName(rec.baseTime, rec.part)
            pcall(appendfile, rec.file, '{"k":"next","d":"' .. nextFile .. '"}\n')
            local okNew = pcall(writefile, nextFile, HttpService:JSONEncode({ k = 'meta', d = { continuation = true, part = rec.part, previous = rec.file } }) .. '\n')
            if not okNew then
                rec.on = false
                notify('could not open the next recording file; stopped.')
                if Toggles.BLRecord then Toggles.BLRecord:SetValue(false) end
                return
            end
            rec.file, rec.bytes = nextFile, 0
        end
        local ok = pcall(appendfile, rec.file, chunk)
        if ok then rec.bytes = rec.bytes + #chunk rec.lines = rec.lines + 1 else rec.dropped = rec.dropped + 1 end
    end

    -- ============================================================
    --  helpers
    -- ============================================================
    local function path(inst)
        local ok, p = pcall(function() return inst:GetFullName() end)
        return ok and p or tostring(inst)
    end
    local function rootOf(model)
        return model and (model:FindFirstChild('HumanoidRootPart') or model.PrimaryPart)
    end
    local function pos(inst)
        local r = rootOf(inst)
        return r and { x = math.floor(r.Position.X), y = math.floor(r.Position.Y), z = math.floor(r.Position.Z) } or nil
    end
    local function myRootPosition()
        local r = rootOf(LocalPlayer.Character)
        return r and r.Position or nil
    end
    local function distanceTo(model)
        local mine, r = myRootPosition(), rootOf(model)
        if not (mine and r) then return nil end
        return (r.Position - mine).Magnitude
    end
    local function toolNames(container)
        local out = {}
        for _, t in ipairs(container and container:GetChildren() or {}) do
            if t:IsA('Tool') then out[#out + 1] = t.Name end
        end
        return out
    end
    local function attrsOf(inst)
        local ok, a = pcall(function() return inst:GetAttributes() end)
        return ok and clean(a) or {}
    end
    -- every ValueBase below root: relative path -> value (capped)
    local function valuesUnder(root, cap)
        local out, n = {}, 0
        if not root then return out end
        local rootFull = path(root)
        for _, d in ipairs(root:GetDescendants()) do
            if d:IsA('ValueBase') then
                n = n + 1
                if n > cap then out['<more>'] = true break end
                local ok, v = pcall(function() return d.Value end)
                out[Pure.relativePath(rootFull, path(d))] = ok and clean(v) or '?'
            end
        end
        return out
    end
    -- ReplicatedStorage children named after a player (this game may keep per-player state there; checked, not assumed)
    local function folderNamesFor(player)
        local out = {}
        for _, child in ipairs(ReplicatedStorage:GetChildren()) do
            if string.find(child.Name, player.Name, 1, true) then out[#out + 1] = child.Name .. ' (' .. child.ClassName .. ')' end
        end
        return out
    end
    local function npcKind(model)
        local v = model:FindFirstChild('NPC')
        if v and v:IsA('StringValue') then return v.Value end
        return nil
    end
    local function eachNpcModel(fn)
        for _, m in ipairs(workspace:GetChildren()) do
            if m:IsA('Model') and m:FindFirstChildOfClass('Humanoid') and npcKind(m) then fn(m) end
        end
    end

    -- ============================================================
    --  1. outgoing remotes: one namecall hook for the whole session, shared across script re-runs
    -- ============================================================
    local slot = genv[SLOT_KEY]
    if not slot then slot = { installed = false, active = nil } genv[SLOT_KEY] = slot end

    local function describeCall(self, method, args, ours)
        local list = {}
        local take = math.min(args.n, 8)
        for i = 1, take do list[i] = args[i] end
        list.__argc = take
        local src
        if type(getcallingscript) == 'function' then
            local ok, s = pcall(getcallingscript)
            if ok and typeof(s) == 'Instance' then src = path(s) end
        end
        local trace
        if ours == true and Toggles.BLRSpy and Toggles.BLRSpy.Value and type(debug) == 'table' and type(debug.traceback) == 'function' then
            local okTrace, text = pcall(debug.traceback, '', 2)
            if okTrace and type(text) == 'string' then trace = string.sub(text, 1, 600) end
        end
        return { self = self, method = method, list = list, argc = args.n, src = src, ours = ours == true, trace = trace }
    end

    -- Spy mode: everything an executor script does, unthrottled and in order. Remote calls arrive through the namecall hook
    -- (marked ours because checkcaller() is true for any executor thread); the executor's fire* helpers are wrapped while the
    -- mode is on, so a script that clicks, touches or triggers prompts is visible too.
    local spySeq = 0
    local spyWrapped = {}
    local SPY_FUNCTIONS = { 'fireclickdetector', 'fireproximityprompt', 'firetouchinterest', 'firesignal', 'replicatesignal' }
    local function spyRow(data)
        spySeq = spySeq + 1
        data.n = spySeq
        writeBulk('spy', data)
    end
    local function installSpyFunctions()
        for _, name in ipairs(SPY_FUNCTIONS) do
            local original = genv[name]
            if type(original) == 'function' and not spyWrapped[name] then
                spyWrapped[name] = original
                genv[name] = function(...)
                    local args = table.pack(...)
                    local list = {}
                    local take = math.min(args.n, 6)
                    for i = 1, take do list[i] = args[i] end
                    list.__argc = take
                    pcall(spyRow, { kind = 'fn', fn = name, args = cleanWide(list), argc = args.n })
                    return original(...)
                end
            end
        end
    end
    local function removeSpyFunctions()
        for name, original in pairs(spyWrapped) do genv[name] = original end
        spyWrapped = {}
    end

    local function scriptTogglesOn()
        local on = {}
        for id, t in pairs(Toggles) do
            if type(t) == 'table' and t.Value == true and string.sub(id, 1, 3) ~= 'BLR' then on[#on + 1] = id end
        end
        table.sort(on)
        return on
    end

    local lastTrack = nil
    local function recordOut(call, returned)
        local self = call.self
        if call.ours and Toggles.BLRSpy and Toggles.BLRSpy.Value then
            local r
            if returned then
                r = {}
                local rtake = math.min(returned.n, 8)
                for i = 1, rtake do r[i] = returned[i] end
                r.__argc = rtake
            end
            spyRow({ kind = 'remote', remote = path(self), class = self.ClassName, method = call.method, args = cleanWide(call.list), argc = call.argc,
                src = call.src, trace = call.trace, ret = r and cleanWide(r) or nil, retc = returned and returned.n or nil })
            return
        end
        if call.ours and not Toggles.BLROurs.Value then return end
        if call.list[1] == 'BanMe' and not counts.__banAlert then
            -- the first anti-cheat report of the session: keep what this script was doing and where the character was
            counts.__banAlert = true
            writeBulk('alert', { kind = 'BanMe', reason = clean(call.list[2]), src = call.src, scriptToggles = scriptTogglesOn(), lastTrack = clean(lastTrack) })
        end
        if CFG.QUIET[self.Name] then
            local sig = Pure.signature(self.Name, call.list)
            counts['out:' .. sig] = (counts['out:' .. sig] or 0) + 1
            return
        end
        local sig = Pure.signature(self.Name, call.list)
        if type(call.list[1]) == 'string' and CFG.QUIET_OUT[call.list[1]] then
            counts['out:' .. sig] = (counts['out:' .. sig] or 0) + 1
            return
        end
        throttled('out', sig, function()
            local d = { remote = path(self), class = self.ClassName, method = call.method, args = cleanWide(call.list), argc = call.argc, src = call.src }
            if returned then
                local r = {}
                for i = 1, math.min(returned.n, 8) do r[i] = returned[i] end
                d.ret = cleanWide(r)
                d.retc = returned.n
            end
            return d
        end)
    end

    local function installOutHook()
        if slot.installed then return true end
        if type(hookmetamethod) ~= 'function' or type(getnamecallmethod) ~= 'function' then return false end
        local wrap = newcclosure or function(f) return f end
        local old
        old = hookmetamethod(game, '__namecall', wrap(function(self, ...)
            local method = getnamecallmethod()
            local active = slot.active
            if active and (method == 'FireServer' or method == 'InvokeServer') then
                local ours = type(checkcaller) == 'function' and checkcaller() == true
                if typeof(self) == 'Instance' then
                    local args = table.pack(...)
                    local okCall, call = pcall(describeCall, self, method, args, ours)
                    if okCall and method == 'InvokeServer' then
                        -- keep the server's answer: this is where quest, fruit and other return shapes become known
                        if setnamecallmethod then pcall(setnamecallmethod, method) end
                        local ret = table.pack(old(self, ...))
                        pcall(active, call, ret)
                        return table.unpack(ret, 1, ret.n)
                    elseif okCall then
                        pcall(active, call, nil)
                    end
                    if setnamecallmethod then pcall(setnamecallmethod, method) end
                end
            end
            return old(self, ...)
        end))
        slot.installed = true
        return true
    end

    -- ============================================================
    --  2. incoming remotes
    -- ============================================================
    local inConns = {}
    local function watchRemote(r)
        if inConns[r] then return end
        if not (r:IsA('RemoteEvent') or r:IsA('UnreliableRemoteEvent')) then return end
        local name = r.Name
        inConns[r] = keep(r.OnClientEvent:Connect(function(...)
            if not rec.on or not Toggles.BLRIn.Value then return end
            local args = table.pack(...)
            local list = {}
            local take = math.min(args.n, 8)
            for i = 1, take do list[i] = args[i] end
            list.__argc = take
            local sig = Pure.signature(name, list)
            if CFG.QUIET[name] then counts['in:' .. sig] = (counts['in:' .. sig] or 0) + 1 return end
            throttled('in', sig, function()
                return { remote = path(r), args = cleanWide(list), argc = args.n }
            end)
        end))
    end
    local function watchAllRemotes()
        for _, root in ipairs({ ReplicatedStorage, LocalPlayer }) do
            for _, d in ipairs(root:GetDescendants()) do watchRemote(d) end
            keep(root.DescendantAdded:Connect(watchRemote))
        end
    end

    -- ============================================================
    --  3. animations: me, every other player, NPCs near me
    -- ============================================================
    local animWatched, animCount = {}, 0
    local valueRoots = {}
    local watchValuesUnder
    local function watchAnimator(model, who)
        if animWatched[model] or animCount >= CFG.MAX_ANIM_WATCH then return end
        local hum = model:FindFirstChildOfClass('Humanoid')
        local animator = hum and (hum:FindFirstChildOfClass('Animator'))
        if not animator then return end
        animWatched[model] = true
        animCount = animCount + 1
        keep(animator.AnimationPlayed:Connect(function(track)
            if not rec.on or not Toggles.BLRAnim.Value then return end
            local ok, id = pcall(function() return track.Animation and track.Animation.AnimationId or '' end)
            local digits = ok and string.match(tostring(id), '%d+') or track.Name
            -- keyed by animation id, not track name: NPC tracks are all called "Animation"
            throttled('anim', who .. '|' .. digits, function()
                return { who = who, anim = track.Name, id = ok and id or '', len = track.Length,
                    prio = tostring(track.Priority), loop = track.Looped, kind = npcKind(model), speed = track.Speed }
            end)
            if not track.Looped and Toggles.BLRAnim.Value then
                local startedAt = os.clock()
                track.KeyframeReached:Connect(function(name)
                    if not rec.on then return end
                    throttled('kf', who .. '|' .. digits .. '|' .. tostring(name), function()
                        return { who = who, id = digits, keyframe = tostring(name), at = math.floor((os.clock() - startedAt) * 1000) / 1000 }
                    end)
                end)
            end
        end))
        keep(model.AncestryChanged:Connect(function(_, parent)
            if not parent then animWatched[model] = nil animCount = math.max(0, animCount - 1) end
        end))
    end
    -- Snapshots sampled everyone else's health every 5 seconds, so a 90 damage
    -- hit on another player and three 30s looked the same. My own health was
    -- already exact; this makes theirs exact too. An hp row with a who field is
    -- somebody else's; one without is mine.
    local healthWatched, healthCount = {}, 0
    local function watchOtherHealth(model, who)
        if not model or healthWatched[model] then return end
        if healthCount >= CFG.MAX_HEALTH_WATCH then return end
        local hum = model:FindFirstChildOfClass('Humanoid')
        if not hum then return end
        healthWatched[model] = true
        healthCount = healthCount + 1
        local last = hum.Health
        keep(hum.HealthChanged:Connect(function(h)
            if rec.on and Toggles.BLRWorld.Value then
                local delta = math.floor((h - last) * 10) / 10
                if delta ~= 0 then
                    write('hp', { who = who, hp = math.floor(h * 10) / 10,
                        max = math.floor(hum.MaxHealth), delta = delta })
                end
            end
            last = h
        end))
        keep(model.AncestryChanged:Connect(function(_, parent)
            if not parent then
                healthWatched[model] = nil
                healthCount = math.max(0, healthCount - 1)
            end
        end))
    end

    local function refreshAnimWatch()
        if LocalPlayer.Character then watchAnimator(LocalPlayer.Character, LocalPlayer.Name) end
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LocalPlayer and p.Character then
                watchAnimator(p.Character, p.Name)
                watchOtherHealth(p.Character, p.Name)
            end
        end
        eachNpcModel(function(m)
            local d = distanceTo(m)
            if d and d <= CFG.NPC_RADIUS then
                watchAnimator(m, m.Name)
                watchOtherHealth(m, m.Name)
                local settings = m:FindFirstChild('Settings')
                if settings and not valueRoots[settings] then
                    valueRoots[settings] = true
                    watchValuesUnder(settings)
                end
            end
        end)
    end

    -- ============================================================
    --  2b. engagement: the geometry of a fight, ten times a second
    -- ============================================================
    -- Picked fresh every sample rather than latched, because the farm walks from
    -- one boss to the next and a latched target would keep logging a corpse.
    local function closestHostile()
        local best, bestD = nil, math.huge
        eachNpcModel(function(m)
            local hum = m:FindFirstChildOfClass('Humanoid')
            if not hum or hum.Health <= 0 then return end
            local d = distanceTo(m)
            if d and d < bestD and d <= CFG.DUEL_RADIUS then best, bestD = m, d end
        end)
        return best, bestD
    end

    local function duelSample()
        local me = myRootPosition()
        if not me then return end
        local npc, _ = closestHostile()
        if not npc then return end
        local r = rootOf(npc)
        if not r then return end
        local hum = npc:FindFirstChildOfClass('Humanoid')
        local look = r.CFrame and r.CFrame.LookVector or nil
        local geo = Pure.engagement(
            { x = me.X, y = me.Y, z = me.Z },
            { x = r.Position.X, y = r.Position.Y, z = r.Position.Z },
            look and { x = look.X, y = look.Y, z = look.Z } or nil)
        if not geo then return end
        local myHum = LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass('Humanoid')
        local myRoot = rootOf(LocalPlayer.Character)
        local mv = myRoot and myRoot.AssemblyLinearVelocity or nil
        local nv = r.AssemblyLinearVelocity
        local function v1(v)
            if not v then return nil end
            return { x = math.floor(v.X * 10) / 10, y = math.floor(v.Y * 10) / 10, z = math.floor(v.Z * 10) / 10 }
        end
        write('duel', {
            npc = npc.Name,
            flat = geo.flat, dy = geo.dy, d = geo.d, facing = geo.facing,
            me = { x = math.floor(me.X * 10) / 10, y = math.floor(me.Y * 10) / 10, z = math.floor(me.Z * 10) / 10 },
            them = { x = math.floor(r.Position.X * 10) / 10, y = math.floor(r.Position.Y * 10) / 10, z = math.floor(r.Position.Z * 10) / 10 },
            mv = v1(mv), nv = v1(nv),
            myHp = myHum and math.floor(myHum.Health) or nil,
            npcHp = hum and math.floor(hum.Health) or nil,
            npcMax = hum and math.floor(hum.MaxHealth) or nil,
            myState = myHum and tostring(myHum:GetState()) or nil,
        })
    end

    -- Positions only, no values or attributes: those are what make a snapshot
    -- expensive, and they do not change four times a second.
    local function fieldSample()
        local me = myRootPosition()
        if not me then return end
        local mine = { x = me.X, y = me.Y, z = me.Z }

        local plist = {}
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LocalPlayer then
                local d = distanceTo(p.Character)
                if d and d <= CFG.FIELD_RADIUS then plist[#plist + 1] = { player = p, distance = d } end
            end
        end
        local players = {}
        for _, item in ipairs(Pure.nearest(plist, CFG.FIELD_PLAYERS)) do
            local pc = item.player.Character
            local r = rootOf(pc)
            local ph = pc and pc:FindFirstChildOfClass('Humanoid')
            if r then
                local look = r.CFrame and r.CFrame.LookVector or nil
                local geo = Pure.engagement(mine,
                    { x = r.Position.X, y = r.Position.Y, z = r.Position.Z },
                    look and { x = look.X, y = look.Y, z = look.Z } or nil)
                players[#players + 1] = {
                    name = item.player.Name,
                    p = { x = math.floor(r.Position.X * 10) / 10, y = math.floor(r.Position.Y * 10) / 10, z = math.floor(r.Position.Z * 10) / 10 },
                    hp = ph and math.floor(ph.Health) or nil,
                    flat = geo and geo.flat, dy = geo and geo.dy, facing = geo and geo.facing,
                }
            end
        end

        local nlist = {}
        eachNpcModel(function(m)
            local d = distanceTo(m)
            if d and d <= CFG.FIELD_RADIUS then nlist[#nlist + 1] = { model = m, distance = d } end
        end)
        local npcs = {}
        for _, item in ipairs(Pure.nearest(nlist, CFG.FIELD_NPCS)) do
            local m = item.model
            local r = rootOf(m)
            local nh = m:FindFirstChildOfClass('Humanoid')
            if r then
                local look = r.CFrame and r.CFrame.LookVector or nil
                local geo = Pure.engagement(mine,
                    { x = r.Position.X, y = r.Position.Y, z = r.Position.Z },
                    look and { x = look.X, y = look.Y, z = look.Z } or nil)
                npcs[#npcs + 1] = {
                    name = m.Name,
                    p = { x = math.floor(r.Position.X * 10) / 10, y = math.floor(r.Position.Y * 10) / 10, z = math.floor(r.Position.Z * 10) / 10 },
                    hp = nh and math.floor(nh.Health) or nil,
                    flat = geo and geo.flat, dy = geo and geo.dy, facing = geo and geo.facing,
                }
            end
        end

        if #players == 0 and #npcs == 0 then return end
        write('field', { players = players, npcs = npcs })
    end

    -- ============================================================
    --  4. world changes, my own values and attributes
    -- ============================================================
    local function describe(inst)
        return { class = inst.ClassName, name = inst.Name, parent = inst.Parent and path(inst.Parent) or '<nil>', attrs = attrsOf(inst) }
    end
    local function watchFolder(folder, label)
        keep(folder.ChildAdded:Connect(function(c)
            if not rec.on or not Toggles.BLRWorld.Value then return end
            throttled('world', label .. '+|' .. c.ClassName .. '|' .. c.Name, function()
                local d = describe(c) d.op = 'added' return d
            end)
        end))
        keep(folder.ChildRemoved:Connect(function(c)
            if not rec.on or not Toggles.BLRWorld.Value then return end
            throttled('world', label .. '-|' .. c.ClassName .. '|' .. c.Name, function()
                return { op = 'removed', class = c.ClassName, name = c.Name, parent = label }
            end)
        end))
    end

    local valueWatched, valueCount = {}, 0
    local function watchValue(v)
        if valueWatched[v] or valueCount >= CFG.WATCH_VALUE_CAP then return end
        valueWatched[v] = true
        valueCount = valueCount + 1
        keep(v.Changed:Connect(function(val)
            if not rec.on or not Toggles.BLRWorld.Value then return end
            throttled('value', v.Name, function() return { path = path(v), value = clean(val) } end)
        end))
    end
    function watchValuesUnder(root)
        if not root then return end
        for _, d in ipairs(root:GetDescendants()) do
            if d:IsA('ValueBase') then watchValue(d) end
        end
        keep(root.DescendantAdded:Connect(function(d)
            if d:IsA('ValueBase') then watchValue(d) end
        end))
    end
    local function watchAttributes(inst, label)
        keep(inst.AttributeChanged:Connect(function(name)
            if not rec.on or not Toggles.BLRWorld.Value then return end
            local ok, v = pcall(function() return inst:GetAttribute(name) end)
            throttled('attr', label .. '|' .. name, function() return { owner = label, name = name, value = clean(ok and v or nil) } end)
        end))
    end
    local function watchMine()
        local char = LocalPlayer.Character
        watchValuesUnder(LocalPlayer)
        watchAttributes(LocalPlayer, 'player')
        if char then
            watchValuesUnder(char)
            watchAttributes(char, 'character')
            watchFolder(char, 'character')
        end
        local bp = LocalPlayer:FindFirstChildOfClass('Backpack')
        if bp then watchFolder(bp, 'backpack') end
        local function watchHealth(c)
            local hum = c and c:FindFirstChildOfClass('Humanoid')
            if not hum then return end
            local last = hum.Health
            keep(hum.HealthChanged:Connect(function(h)
                if rec.on and Toggles.BLRWorld.Value then
                    write('hp', { hp = math.floor(h * 10) / 10, max = hum.MaxHealth, delta = math.floor((h - last) * 10) / 10 })
                end
                last = h
            end))
        end
        watchHealth(char)
        keep(LocalPlayer.CharacterAdded:Connect(function(newChar)
            if not rec.on then return end
            write('world', { op = 'respawn' })
            task.wait(1)
            if not rec.on then return end
            watchValuesUnder(newChar)
            watchAttributes(newChar, 'character')
            watchFolder(newChar, 'character')
            watchHealth(newChar)
        end))
        for _, folder in ipairs(ReplicatedStorage:GetChildren()) do
            if string.find(folder.Name, LocalPlayer.Name, 1, true) then watchValuesUnder(folder) end
        end
    end

    local function watchWorld()
        watchFolder(workspace, 'workspace')
        watchFolder(ReplicatedStorage, 'ReplicatedStorage')
        local pg = LocalPlayer:FindFirstChild('PlayerGui')
        if pg then watchFolder(pg, 'PlayerGui') end
        watchMine()
    end

    -- ============================================================
    --  5. on-screen text, chat, prompts, clicks, keys
    -- ============================================================
    local function watchGui()
        local pg = LocalPlayer:FindFirstChild('PlayerGui')
        if pg then
            keep(pg.DescendantAdded:Connect(function(d)
                if not rec.on or not Toggles.BLRGui.Value then return end
                if d:IsA('TextLabel') or d:IsA('TextButton') then
                    task.defer(function()
                        local ok, text = pcall(function() return d.Text end)
                        if ok and type(text) == 'string' and text ~= '' then
                            throttled('gui', d.Name .. '|' .. text:sub(1, 40), function()
                                return { name = d.Name, text = clean(text), path = path(d) }
                            end)
                        end
                    end)
                end
            end))
        end
        local function chat(player)
            keep(player.Chatted:Connect(function(message)
                if rec.on and Toggles.BLRGui.Value then write('gui', { chat = player.Name, text = clean(message) }) end
            end))
        end
        for _, p in ipairs(Players:GetPlayers()) do chat(p) end
        keep(Players.PlayerAdded:Connect(chat))
        pcall(function()
            local tcs = game:GetService('TextChatService')
            keep(tcs.MessageReceived:Connect(function(m)
                if rec.on and Toggles.BLRGui.Value then
                    write('gui', { chat = m.TextSource and m.TextSource.Name or '?', text = clean(m.Text) })
                end
            end))
        end)
    end
    local function watchPrompts()
        pcall(function()
            local pps = game:GetService('ProximityPromptService')
            keep(pps.PromptTriggered:Connect(function(prompt, player)
                if rec.on and player == LocalPlayer then
                    write('prompt', { path = path(prompt), action = prompt.ActionText, object = prompt.ObjectText, parent = prompt.Parent and path(prompt.Parent) or nil })
                end
            end))
        end)
    end
    local function watchInput()
        keep(UserInputService.InputBegan:Connect(function(input, gameProcessed)
            if not rec.on then return end
            if input.UserInputType == Enum.UserInputType.Keyboard then
                if Toggles.BLRKeys.Value and not gameProcessed then write('key', { key = tostring(input.KeyCode) }) end
            elseif input.UserInputType == Enum.UserInputType.MouseButton1 then
                if not Toggles.BLRKeys.Value then return end
                local okT, target = pcall(function() return LocalPlayer:GetMouse().Target end)
                if okT and target then
                    local detector = target:FindFirstChildOfClass('ClickDetector') or (target.Parent and target.Parent:FindFirstChildOfClass('ClickDetector'))
                    throttled('click', target.Name, function()
                        return { target = path(target), class = target.ClassName, clickDetector = detector and path(detector) or nil,
                            handledByGui = gameProcessed }
                    end)
                end
            end
        end))
    end

    -- ============================================================
    --  6. tree (paths) and snapshots
    -- ============================================================
    local function dumpTree()
        local remotes = {}
        for _, root in ipairs({ ReplicatedStorage, LocalPlayer }) do
            for _, d in ipairs(root:GetDescendants()) do
                if d:IsA('RemoteEvent') or d:IsA('RemoteFunction') or d:IsA('UnreliableRemoteEvent') or d:IsA('BindableEvent') or d:IsA('BindableFunction') then
                    if #remotes < CFG.TREE_CAP then remotes[#remotes + 1] = { path(d), d.ClassName } end
                end
            end
        end
        local function layer(inst, cap)
            local out = {}
            for i, c in ipairs(inst:GetChildren()) do
                if i > cap then out[#out + 1] = '<+more>' break end
                out[#out + 1] = { c.Name, c.ClassName, #c:GetChildren() }
            end
            return out
        end
        local rsLayers = {}
        for i, c in ipairs(ReplicatedStorage:GetChildren()) do
            if i > 80 then break end
            rsLayers[c.Name] = layer(c, 40)
        end
        local byClass = {}
        for _, c in ipairs(workspace:GetChildren()) do byClass[c.ClassName] = (byClass[c.ClassName] or 0) + 1 end
        local pg = LocalPlayer:FindFirstChild('PlayerGui')
        local guis = {}
        for _, g in ipairs(pg and pg:GetChildren() or {}) do guis[#guis + 1] = { g.Name, g.ClassName, g:IsA('ScreenGui') and g.Enabled or nil } end
        writeBulk('tree', clean({
            remotes = remotes,
            replicatedStorage = rsLayers,
            workspaceTop = layer(workspace, 120),
            workspaceByClass = byClass,
            player = layer(LocalPlayer, 60),
            character = LocalPlayer.Character and layer(LocalPlayer.Character, 60) or nil,
            playerGui = guis,
            streaming = workspace.StreamingEnabled,
        }))
    end

    local function snapshot(full)
        local snap = { me = {}, players = {}, npcs = {}, world = {} }
        local char = LocalPlayer.Character
        local hum = char and char:FindFirstChildOfClass('Humanoid')
        snap.me.pos = pos(char)
        snap.me.hp = hum and { math.floor(hum.Health), math.floor(hum.MaxHealth) } or nil
        snap.me.state = hum and tostring(hum:GetState()) or nil
        snap.me.backpack = toolNames(LocalPlayer:FindFirstChildOfClass('Backpack'))
        local eq = char and char:FindFirstChildWhichIsA('Tool')
        snap.me.equipped = eq and eq.Name
        snap.me.playerAttrs = attrsOf(LocalPlayer)
        snap.me.charAttrs = char and attrsOf(char) or nil
        snap.me.playerValues = valuesUnder(LocalPlayer, CFG.VALUE_CAP)
        snap.me.charValues = char and valuesUnder(char, CFG.VALUE_CAP) or nil
        snap.me.folders = folderNamesFor(LocalPlayer)
        -- which of this script's own toggles are on: a ban or kick can then be tied to what was running
        snap.me.scriptToggles = scriptTogglesOn()
        if full then
            for _, folder in ipairs(ReplicatedStorage:GetChildren()) do
                if string.find(folder.Name, LocalPlayer.Name, 1, true) then
                    snap.me.folderValues = snap.me.folderValues or {}
                    snap.me.folderValues[folder.Name] = valuesUnder(folder, CFG.VALUE_CAP)
                end
            end
        end

        local plist = {}
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LocalPlayer then plist[#plist + 1] = { player = p, distance = distanceTo(p.Character) } end
        end
        for _, item in ipairs(Pure.nearest(plist, CFG.SNAP_PLAYERS)) do
            local p = item.player
            local pc = p.Character
            local ph = pc and pc:FindFirstChildOfClass('Humanoid')
            local e = pc and pc:FindFirstChildWhichIsA('Tool')
            snap.players[#snap.players + 1] = {
                name = p.Name, userId = p.UserId, distance = item.distance and math.floor(item.distance) or nil,
                pos = pos(pc), hp = ph and { math.floor(ph.Health), math.floor(ph.MaxHealth) } or nil, equipped = e and e.Name,
                backpack = toolNames(p:FindFirstChildOfClass('Backpack')),
                attrs = attrsOf(p), charAttrs = pc and attrsOf(pc) or nil,
                values = valuesUnder(p, 60), charValues = pc and valuesUnder(pc, 60) or nil,
                folders = folderNamesFor(p),
            }
        end

        local nlist = {}
        eachNpcModel(function(m) nlist[#nlist + 1] = { model = m, distance = distanceTo(m) } end)
        for _, item in ipairs(Pure.nearest(nlist, CFG.SNAP_NPCS)) do
            local m = item.model
            if item.distance and item.distance <= CFG.NPC_RADIUS then
                local nh = m:FindFirstChildOfClass('Humanoid')
                local settings = m:FindFirstChild('Settings')
                snap.npcs[#snap.npcs + 1] = {
                    name = m.Name, kind = npcKind(m), distance = math.floor(item.distance), pos = pos(m),
                    hp = nh and { math.floor(nh.Health), math.floor(nh.MaxHealth) } or nil,
                    settings = settings and valuesUnder(settings, 40) or nil,
                    attrs = attrsOf(m),
                }
            end
        end
        snap.world.npcCount = #nlist
        snap.world.players = #Players:GetPlayers()
        pcall(function() snap.world.clock = game:GetService('Lighting').ClockTime end)
        if full then
            local boards = workspace:FindFirstChild('Mission Boards')
            snap.world.missionBoards = boards and #boards:GetChildren() or nil
            snap.world.placeVersion = game.PlaceVersion
        end
        writeBulk('snap', clean(snap))
    end

    -- ============================================================
    --  start / stop
    -- ============================================================
    local snapAccum, snapTick, trackAccum, duelAccum, fieldAccum = 0, 0, 0, 0, 0
    local function start()
        if type(writefile) ~= 'function' or type(appendfile) ~= 'function' then
            notify('writefile / appendfile missing in this executor: cannot record.')
            return false
        end
        pcall(function() if not isfolder('Yazu') then makefolder('Yazu') end end)
        pcall(function() if not isfolder(CFG.FOLDER) then makefolder(CFG.FOLDER) end end)
        rec.baseTime, rec.part = os.time(), 1
        rec.file = CFG.FOLDER .. '/' .. Pure.fileName(rec.baseTime)
        local meta = {
            placeId = game.PlaceId, gameId = game.GameId, jobId = game.JobId, placeVersion = game.PlaceVersion,
            expectedPlaceVersion = CFG.BUILD.placeVersion, player = LocalPlayer.Name,
            executor = (identifyexecutor and select(1, identifyexecutor())) or 'unknown',
            hooks = { namecall = type(hookmetamethod) == 'function', callingScript = type(getcallingscript) == 'function',
                checkcaller = type(checkcaller) == 'function' },
            cannotSee = { 'other players\' own remote calls', 'RemoteFunction.OnClientInvoke', 'server-side state' },
        }
        local ok = pcall(writefile, rec.file, HttpService:JSONEncode({ k = 'meta', d = meta }) .. '\n')
        if not ok then notify('could not create ' .. rec.file) return false end
        rec.on, rec.bytes, rec.lines, rec.dropped, rec.seq = true, 0, 0, 0, 0
        rec.started = os.clock()
        queue, counts = {}, {}
        animWatched, animCount, inConns, valueWatched, valueCount, valueRoots = {}, 0, {}, {}, 0, {}
        snapAccum, snapTick, trackAccum, duelAccum, fieldAccum = 0, 0, 0, 0, 0
        lastTrack = nil
        -- Every step is isolated: one failing watcher must not leave the recording half-started, and the failure is written
        -- into the file so the next run says which part is broken.
        local function step(name, fn)
            local okStep, err = pcall(fn)
            if not okStep then
                write('error', { step = name, err = tostring(err) })
                notify(name .. ' failed: ' .. tostring(err))
            end
        end
        step('outHook', function()
            if Toggles.BLROut.Value then
                if installOutHook() then slot.active = function(call, returned) if rec.on and Toggles.BLROut.Value then recordOut(call, returned) end end
                else notify('hookmetamethod missing: outgoing remotes not recorded.') end
            end
        end)
        step('remotes', watchAllRemotes)
        step('world', watchWorld)
        step('gui', watchGui)
        step('prompts', watchPrompts)
        step('input', watchInput)
        step('animations', refreshAnimWatch)
        step('tree', dumpTree)
        step('snapshot', function() snapshot(true) end)
        notify('recording to workspace/' .. rec.file)
        return true
    end

    local function stop()
        slot.active = nil
        if not rec.on and not rec.limit then return end
        if rec.on then
            local summary = {}
            for i, e in ipairs(Pure.topCounts(counts, 60)) do summary[i] = { sig = e.k, n = e.n } end
            write('stop', { lines = rec.seq, dropped = rec.dropped, top = summary })
            flush()
        end
        rec.on, rec.limit = false, false
        for _, c in ipairs(live) do pcall(function() c:Disconnect() end) end
        live = {}
        notify(string.format('saved %s (%.2f MB, %d events, %d dropped)', rec.file or '?', Pure.megabytes(rec.bytes), rec.seq, rec.dropped))
    end

    -- ============================================================
    --  UI
    -- ============================================================
    G:AddToggle('BLRecord', { Text = 'Recorder', Default = true, Callback = function(v)
        if v then
            if rec.on then return end
            if not start() then Toggles.BLRecord:SetValue(false) end
        else
            stop()
        end
    end })
    pcall(function() Toggles.BLRecord:AddKeyPicker('BLRecordKey', { Default = 'None', SyncToggleState = true, Mode = 'Toggle', Text = 'Record' }) end)
    RecBox.what:AddToggle('BLROut', { Text = 'My remotes + server answers', Default = true })
    RecBox.what:AddToggle('BLRIn', { Text = 'Server events (everyone\'s effects)', Default = true })
    RecBox.what:AddToggle('BLRAnim', { Text = 'Animations', Default = true })
    RecBox.what:AddToggle('BLRWorld', { Text = 'World, status values, attributes', Default = true })
    RecBox.what:AddToggle('BLRSnap', { Text = 'Snapshots', Default = true })
    RecBox.what:AddToggle('BLRGui', { Text = 'On-screen text and chat', Default = true })
    RecBox.what:AddToggle('BLRKeys', { Text = 'My keys and clicks', Default = true })
    RecBox.what:AddToggle('BLRTrack', { Text = 'My motion (4 per second)', Default = true })
    RecBox.what:AddToggle('BLRField', { Text = 'Everyone\'s positions (4 per second)', Default = true,
        -- Nearest 8 players and 6 NPCs within 300 studs: position, health, and their
        -- geometry relative to you. Snapshots carried this only every 5 seconds.
        Tooltip = 'Record everyone nearby four times a second' })
    RecBox.what:AddToggle('BLRDuel', { Text = 'Fight Geometry', Default = true,
        -- While a living hostile is within 150 studs: where it is, where you are,
        -- how far above it you are, and whether it is turned toward you. This is
        -- what lets a dodge be measured from an auto farm that never gets hit.
        Tooltip = 'Record fight geometry ten times a second' })
    RecBox.what:AddToggle('BLROurs', { Text = 'Also this script\'s own remote calls', Default = false,
        Tooltip = 'Off: only the game\'s own calls. On: calls made by this script are written too, marked ours = true.' })
    RecBox.what:AddToggle('BLRSpy', { Text = 'Spy: log everything another script does', Default = false,
        -- Turn this on, switch every automation of this script OFF, then run the
        -- other script. Every remote it fires or invokes (with the server's answer),
        -- and every fireclickdetector / fireproximityprompt / firetouchinterest /
        -- firesignal call, is written in order as "spy" rows. Nothing is throttled.
        -- Not saved in configs.
        Tooltip = 'Log another script\'s remote calls' })
    Toggles.BLRSpy:OnChanged(function()
        if Toggles.BLRSpy.Value then
            installSpyFunctions()
            if not rec.on then notify('Spy is on, but the recorder is not running: start it so the rows are written.') end
            if not slot.installed then notify('Spy: the remote hook is not installed, only fire* helpers will be seen.') end
            notify('Spy on. Switch this script\'s automations off, then run the other script.')
        else
            removeSpyFunctions()
        end
    end)
    G:AddSlider('BLRSnapEvery', { Text = 'Snapshot every (s)', Default = 5, Min = 2, Max = 30, Rounding = 0 })
    G:AddInput('BLRNote', { Text = 'Note', Default = '', Placeholder = 'what you are about to do' })
    G:AddButton({ Text = 'Mark moment', Func = function()
        if not rec.on then return notify('Start recording first.') end
        write('mark', { note = clean(Options.BLRNote.Value or ''), pos = pos(LocalPlayer.Character) })
        notify('marked')
    end })
    G:AddButton({ Text = 'Snapshot now', Func = function() if rec.on then snapshot(true) else notify('Start recording first.') end end })
    G:AddButton({ Text = 'Dump paths now', Func = function() if rec.on then dumpTree() else notify('Start recording first.') end end })
    G:AddButton({ Text = 'Copy file path', Func = function()
        if rec.file and type(setclipboard) == 'function' then setclipboard(rec.file) notify('copied ' .. rec.file) end
    end })
    local info = G:AddLabel('not recording', true)
    -- Always recording: the toggle defaults to on, and Linoria does not call the callback for a default, so start here.
    -- A saved config can switch the toggle off again after this script loaded (autoload runs last, and a config written before
    -- BLR* ids were ignored holds BLRecord = false). For the first minute a stopped recorder is restarted; after that the toggle
    -- is yours.
    local function ensureRecording()
        if Toggles.BLRecord.Value and not rec.on and not rec.limit then
            if not start() then
                rec.startFailed = (rec.startFailed or 0) + 1
                Toggles.BLRecord:SetValue(false)
            end
        end
    end
    task.defer(ensureRecording)
    task.spawn(function()
        local untilT = os.clock() + 60
        while os.clock() < untilT and (rec.startFailed or 0) < 3 do
            task.wait(2)
            if not rec.on and not rec.limit then
                if not Toggles.BLRecord.Value then Toggles.BLRecord:SetValue(true) end   -- callback starts it
                ensureRecording()
            end
        end
    end)

    local shown, acc = '', 0
    local conn = RunService.Heartbeat:Connect(function(dt)
        if not rec.on then
            if shown ~= 'not recording' then shown = 'not recording' info:SetText(shown) end
            return
        end
        acc = acc + dt
        snapAccum = snapAccum + dt
        if acc >= CFG.FLUSH_EVERY then
            acc = 0
            flush()
            refreshAnimWatch()
            local text = string.format('REC %s | %d events | %d dropped | %.2f MB', rec.file or '?', rec.seq, rec.dropped, Pure.megabytes(rec.bytes))
            if text ~= shown then shown = text info:SetText(text) end
        end
        trackAccum = trackAccum + dt
        if trackAccum >= CFG.TRACK_EVERY and Toggles.BLRTrack.Value then
            trackAccum = 0
            local char = LocalPlayer.Character
            local r = rootOf(char)
            local hum = char and char:FindFirstChildOfClass('Humanoid')
            if r then
                local v = r.AssemblyLinearVelocity
                lastTrack = { p = { x = math.floor(r.Position.X * 10) / 10, y = math.floor(r.Position.Y * 10) / 10, z = math.floor(r.Position.Z * 10) / 10 },
                    v = v and { x = math.floor(v.X * 10) / 10, y = math.floor(v.Y * 10) / 10, z = math.floor(v.Z * 10) / 10 } or nil,
                    state = hum and tostring(hum:GetState()) or nil, hp = hum and math.floor(hum.Health) or nil }
                write('track', lastTrack)
            end
        end
        duelAccum = duelAccum + dt
        if duelAccum >= CFG.DUEL_EVERY and Toggles.BLRDuel.Value then
            duelAccum = 0
            pcall(duelSample)
        end
        fieldAccum = fieldAccum + dt
        if fieldAccum >= CFG.FIELD_EVERY and Toggles.BLRField.Value then
            fieldAccum = 0
            pcall(fieldSample)
        end
        if Toggles.BLRSnap.Value and snapAccum >= Options.BLRSnapEvery.Value then
            snapAccum = 0
            snapTick = snapTick + 1
            snapshot(snapTick % 4 == 0)
        end
    end)

    Library:OnUnload(function()
        removeSpyFunctions()
        stop()
        pcall(function() conn:Disconnect() end)
    end)

    if game.PlaceVersion ~= CFG.BUILD.placeVersion then
        notify('PlaceVersion ' .. tostring(game.PlaceVersion) .. ' differs from the dumped build ' .. CFG.BUILD.placeVersion .. '.')
    end
end
