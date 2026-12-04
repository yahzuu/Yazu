-- ================================================================
--  Yazu | features/gpo_record.lua   (Grand Piece Online, GPO tab)
--  A "Record" switch: play normally, and it writes everything that could help wire
--  new features into one JSONL file (one JSON object per line):
--    out    remotes YOUR client fires (hooks __namecall; the game's own calls only)
--    in     every RemoteEvent the SERVER sends to your client (this includes the effects
--           of other players' skills, NPC / boss events, announcements)
--    anim   every animation played by any player character and by live bosses
--    world  things appearing / disappearing in workspace, NPCs, Effects, Replication, PlayerGui
--    snap   periodic state: my stats / quest / tools, bosses (hp, pos), bounty characters,
--           CompassGuider positions, every player's equipped tool and Backpack names
--    msg    the game's own on-screen messages (_G.displayMessage)
--    key    keys you press (KeyCodes only, never while a text box has focus)
--    mark   notes you add with "Mark moment"
--  Limits: other players' own remote calls never reach your client, so "out" is only you.
--  Their skills show up as "in" events and "anim" lines instead.
--  Nothing here has been run in the game.
-- ================================================================

-- >>> PURE  (no Roblox globals; tests/gpo_record_test.py)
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

-- dedupe key: remote name plus the first argument when it is a short string
-- (GPO remotes usually put the action name first, e.g. Events.Skill|Laser Pulsar)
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

function Pure.fileName(unixTime) return string.format('gpo_%d.jsonl', math.floor(unixTime)) end

function Pure.megabytes(bytes) return math.floor(bytes / 1048576 * 100 + 0.5) / 100 end
-- <<< PURE

return function(State, Tabs, Services, Library)
    local Players = Services.Players
    local RunService = Services.RunService
    local ReplicatedStorage = Services.ReplicatedStorage
    local UserInputService = Services.UserInputService
    local HttpService = Services.HttpService
    local LocalPlayer = Services.LocalPlayer
    local Options, Toggles = getgenv().Options, getgenv().Toggles

    if not Tabs.GPO then return end

    -- ============================================================
    --  CONFIG (every value is a runtime path or a limit I chose; no addresses)
    -- ============================================================
    local CFG = {
        BUILD = { placeId = 7465136166, gameId = 648454481, placeVersion = 1662 },
        FOLDER = 'Yazu/gpo_records', -- inside the executor workspace folder
        MAX_BYTES = 64 * 1048576,    -- stop writing at 64 MB (a marker line is written)
        MAX_PER_SEC = 300,           -- global cap so recording cannot lag the game
        FLUSH_EVERY = 2,
        FIRST_N = 25, EVERY_K = 100, -- throttle per signature
        -- Remotes that fire constantly and carry nothing useful. Matched on the remote's Name.
        -- They are still counted (see the stop line), just not written.
        QUIET = { GetPing = true, Echo = true, pingClient = true, Heartbeat = true, footstep = true,
            updateDeviceInput = true, camshake = true, CameraShake = true, cam = true, SyncTime = true },
        WATCH_FOLDERS = { 'NPCs', 'Effects', 'Ships', 'BountyCharacters', 'Projectiles' }, -- under workspace
        MAX_ANIM_WATCH = 80,
    }

    local function notify(msg) pcall(function() Library:Notify('[GPO rec] ' .. msg, 4) end) end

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
        elseif t == 'UDim2' then return tostring(v)
        end
        return tostring(v)
    end
    local LIM = { maxDepth = 4, maxKeys = 24, maxStr = 200 }
    local function clean(v) return Pure.sanitize(v, convert, LIM) end

    -- ============================================================
    --  recorder core
    -- ============================================================
    local rec = { on = false, limit = false, file = nil, bytes = 0, lines = 0, dropped = 0, seq = 0, started = 0, stopped = false }
    local queue = {}
    local counts = {}       -- per-signature totals for every category
    local rate = { sec = 0, n = 0 }
    local live = {}         -- connections made while recording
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

    -- count always, write only when the throttle says so
    local function throttled(kind, sig, build)
        local log, n = Pure.shouldLog(counts, kind .. ':' .. sig, CFG.FIRST_N, CFG.EVERY_K)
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
            rec.on, rec.limit = false, true
            pcall(appendfile, rec.file, '{"k":"limit","d":"MAX_BYTES reached, recording stopped"}\n')
            notify('64 MB limit reached, recording stopped.')
            Toggles.GRRecord:SetValue(false)
            return
        end
        local ok = pcall(appendfile, rec.file, chunk)
        if ok then rec.bytes = rec.bytes + #chunk rec.lines = rec.lines + 1 else rec.dropped = rec.dropped + 1 end
    end

    -- ============================================================
    --  collectors
    -- ============================================================
    local function path(inst)
        local ok, p = pcall(function() return inst:GetFullName() end)
        return ok and p or tostring(inst)
    end

    -- 1. outgoing remotes (own client, calls made by the game's scripts)
    local hooked, inHook = false, false
    local function installOutHook()
        if hooked then return true end
        if type(hookmetamethod) ~= 'function' or type(getnamecallmethod) ~= 'function' then return false end
        local wrap = newcclosure or function(f) return f end
        local old
        old = hookmetamethod(game, '__namecall', wrap(function(self, ...)
            if rec.on and not inHook and Toggles.GROut.Value then
                local m = getnamecallmethod()
                if m == 'FireServer' or m == 'InvokeServer' then
                    inHook = true
                    local args = table.pack(...)
                    pcall(function()
                        if typeof(self) == 'Instance' and not (checkcaller and checkcaller()) and not CFG.QUIET[self.Name] then
                            local list = {}
                            for i = 1, math.min(args.n, 8) do list[i] = args[i] end
                            local sig = Pure.signature(self.Name, list)
                            throttled('out', sig, function()
                                return { remote = path(self), method = m, args = clean(list), argc = args.n }
                            end)
                        end
                    end)
                    inHook = false
                    -- re-assert the method for executors that clear it after our own calls
                    if setnamecallmethod then pcall(setnamecallmethod, m) end
                end
            end
            return old(self, ...)
        end))
        hooked = true
        return true
    end

    -- 2. incoming remotes (server -> your client; includes everyone's effects)
    local inConns = {}
    local function watchRemote(r)
        if inConns[r] then return end
        if not (r:IsA('RemoteEvent') or r:IsA('UnreliableRemoteEvent')) then return end
        local name = r.Name
        inConns[r] = keep(r.OnClientEvent:Connect(function(...)
            if not rec.on or not Toggles.GRIn.Value then return end
            local args = table.pack(...)
            local list = {}
            for i = 1, math.min(args.n, 8) do list[i] = args[i] end
            local sig = Pure.signature(name, list)
            if CFG.QUIET[name] then counts['in:' .. sig] = (counts['in:' .. sig] or 0) + 1 return end
            throttled('in', sig, function()
                return { remote = path(r), args = clean(list), argc = args.n }
            end)
        end))
    end
    local function watchAllRemotes()
        for _, d in ipairs(ReplicatedStorage:GetDescendants()) do watchRemote(d) end
        keep(ReplicatedStorage.DescendantAdded:Connect(watchRemote))
    end

    -- 3. animations (every player character + live bosses)
    local animWatched, animCount = {}, 0
    local function watchAnimator(model)
        if animWatched[model] or animCount >= CFG.MAX_ANIM_WATCH then return end
        local hum = model:FindFirstChildOfClass('Humanoid')
        local animator = hum and hum:FindFirstChildOfClass('Animator')
        if not animator then return end
        animWatched[model] = true
        animCount = animCount + 1
        keep(animator.AnimationPlayed:Connect(function(track)
            if not rec.on or not Toggles.GRAnim.Value then return end
            local ok, id = pcall(function() return track.Animation and track.Animation.AnimationId or '' end)
            local who = model.Name
            throttled('anim', who .. '|' .. track.Name, function()
                return { who = who, anim = track.Name, id = ok and id or '', len = track.Length,
                    prio = tostring(track.Priority), loop = track.Looped }
            end)
        end))
        keep(model.AncestryChanged:Connect(function(_, parent)
            if not parent then animWatched[model] = nil animCount = math.max(0, animCount - 1) end
        end))
    end
    local function refreshAnimWatch()
        local chars = workspace:FindFirstChild('PlayerCharacters')
        for _, m in ipairs(chars and chars:GetChildren() or {}) do watchAnimator(m) end
        local bosses = ReplicatedStorage:FindFirstChild('Replication')
        bosses = bosses and bosses:FindFirstChild('Bosses')
        for _, ov in ipairs(bosses and bosses:GetChildren() or {}) do
            local hum = ov:IsA('ObjectValue') and ov.Value
            if hum and hum.Parent then watchAnimator(hum.Parent) end
        end
    end

    -- 4. world changes
    local function describe(inst)
        local attrs = {}
        pcall(function() attrs = inst:GetAttributes() end)
        return { class = inst.ClassName, name = inst.Name, parent = inst.Parent and path(inst.Parent) or '<nil>', attrs = clean(attrs) }
    end
    local function watchFolder(folder, label)
        keep(folder.ChildAdded:Connect(function(c)
            if not rec.on or not Toggles.GRWorld.Value then return end
            throttled('world', label .. '+|' .. c.ClassName .. '|' .. c.Name, function()
                local d = describe(c) d.op = 'added' return d
            end)
        end))
        keep(folder.ChildRemoved:Connect(function(c)
            if not rec.on or not Toggles.GRWorld.Value then return end
            throttled('world', label .. '-|' .. c.ClassName .. '|' .. c.Name, function()
                return { op = 'removed', class = c.ClassName, name = c.Name, parent = label }
            end)
        end))
    end
    local function watchWorld()
        watchFolder(workspace, 'workspace')
        for _, n in ipairs(CFG.WATCH_FOLDERS) do
            local f = workspace:FindFirstChild(n)
            if f then watchFolder(f, 'workspace.' .. n) end
        end
        watchFolder(ReplicatedStorage, 'ReplicatedStorage')
        local rep = ReplicatedStorage:FindFirstChild('Replication')
        if rep then watchFolder(rep, 'ReplicatedStorage.Replication') end
        local pg = LocalPlayer:FindFirstChild('PlayerGui')
        if pg then watchFolder(pg, 'PlayerGui') end
    end

    -- 5. snapshots
    local function toolNames(container)
        local out = {}
        for _, t in ipairs(container and container:GetChildren() or {}) do
            if t:IsA('Tool') then out[#out + 1] = t.Name end
        end
        return out
    end
    local function pos(inst)
        local r = inst and (inst:FindFirstChild('HumanoidRootPart') or inst.PrimaryPart)
        return r and { x = math.floor(r.Position.X), y = math.floor(r.Position.Y), z = math.floor(r.Position.Z) } or nil
    end
    local function snapshot(full)
        local snap = { me = {}, players = {}, bosses = {}, bounty = {}, compass = {} }
        local sf = ReplicatedStorage:FindFirstChild('Stats' .. LocalPlayer.Name)
        local stats = sf and sf:FindFirstChild('Stats')
        local lvl = stats and stats:FindFirstChild('Level')
        local quest = sf and sf:FindFirstChild('Quest')
        local cur = quest and quest:FindFirstChild('CurrentQuest')
        snap.me.level = lvl and lvl.Value
        snap.me.quest = cur and cur.Value
        snap.me.pos = pos(LocalPlayer.Character)
        snap.me.tools = toolNames(LocalPlayer:FindFirstChildOfClass('Backpack'))
        local eq = LocalPlayer.Character and LocalPlayer.Character:FindFirstChildWhichIsA('Tool')
        snap.me.equipped = eq and eq.Name
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LocalPlayer then
                local e = p.Character and p.Character:FindFirstChildWhichIsA('Tool')
                snap.players[#snap.players + 1] = { name = p.Name, equipped = e and e.Name,
                    backpack = toolNames(p:FindFirstChildOfClass('Backpack')), pos = pos(p.Character) }
            end
        end
        local folder = ReplicatedStorage:FindFirstChild('Replication')
        folder = folder and folder:FindFirstChild('Bosses')
        for _, ov in ipairs(folder and folder:GetChildren() or {}) do
            local hum = ov:IsA('ObjectValue') and ov.Value
            if hum and hum.Parent then
                snap.bosses[#snap.bosses + 1] = { name = hum.Parent.Name, hp = math.floor(hum.Health), max = math.floor(hum.MaxHealth),
                    pos = pos(hum.Parent), inNpcs = hum.Parent.Parent == workspace:FindFirstChild('NPCs') }
            end
        end
        local bc = workspace:FindFirstChild('BountyCharacters')
        for _, m in ipairs(bc and bc:GetChildren() or {}) do
            snap.bounty[#snap.bounty + 1] = { name = m.Name, pos = pos(m), attrs = clean(m:GetAttributes()) }
        end
        local cg = ReplicatedStorage:FindFirstChild('CompassGuider')
        for _, v in ipairs(cg and cg:GetChildren() or {}) do
            if v:IsA('Vector3Value') and v:GetAttribute('isEnabled') ~= false then
                snap.compass[v.Name] = { x = math.floor(v.Value.X), y = math.floor(v.Value.Y), z = math.floor(v.Value.Z) }
            end
        end
        if full then
            local seen, names = {}, {}
            local npcs = workspace:FindFirstChild('NPCs')
            for _, d in ipairs(npcs and npcs:GetDescendants() or {}) do
                if d:IsA('Humanoid') then seen[d.Parent.Name] = (seen[d.Parent.Name] or 0) + 1 end
            end
            for n, c in pairs(seen) do names[#names + 1] = { n, c } end
            table.sort(names, function(a, b) return a[1] < b[1] end)
            snap.npcNames = names
        end
        write('snap', clean(snap))
    end

    -- 6. on-screen messages, quest changes, keys
    local origDisplay
    local function hookMessages()
        if type(_G.displayMessage) ~= 'function' or origDisplay then return end
        origDisplay = _G.displayMessage
        _G.displayMessage = function(text, ...)
            if rec.on and Toggles.GRMsg.Value then
                pcall(function() write('msg', { text = clean(tostring(text)) }) end)
            end
            return origDisplay(text, ...)
        end
    end
    local function unhookMessages()
        if origDisplay and type(_G.displayMessage) == 'function' then _G.displayMessage = origDisplay end
        origDisplay = nil
    end
    local function watchQuest()
        local sf = ReplicatedStorage:FindFirstChild('Stats' .. LocalPlayer.Name)
        local quest = sf and sf:FindFirstChild('Quest')
        for _, v in ipairs(quest and quest:GetChildren() or {}) do
            if v:IsA('ValueBase') then
                keep(v.Changed:Connect(function(val)
                    if rec.on and Toggles.GRWorld.Value then write('world', { op = 'quest', name = v.Name, value = clean(val) }) end
                end))
            end
        end
    end
    local function watchKeys()
        keep(UserInputService.InputBegan:Connect(function(input, gameProcessed)
            if not rec.on or not Toggles.GRKeys.Value or gameProcessed then return end
            if input.UserInputType == Enum.UserInputType.Keyboard then
                write('key', { key = tostring(input.KeyCode) })
            elseif input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.MouseButton2 then
                write('key', { key = tostring(input.UserInputType) })
            end
        end))
    end

    -- ============================================================
    --  start / stop
    -- ============================================================
    local snapAccum, snapTick = 0, 0
    local function start()
        if type(writefile) ~= 'function' or type(appendfile) ~= 'function' then
            notify('writefile / appendfile missing in this executor: cannot record.')
            return false
        end
        pcall(function() if not isfolder('Yazu') then makefolder('Yazu') end end)
        pcall(function() if not isfolder(CFG.FOLDER) then makefolder(CFG.FOLDER) end end)
        rec.file = CFG.FOLDER .. '/' .. Pure.fileName(os.time())
        local meta = { placeId = game.PlaceId, gameId = game.GameId, jobId = game.JobId,
            expectedPlaceVersion = CFG.BUILD.placeVersion, player = LocalPlayer.Name,
            executor = (identifyexecutor and select(1, identifyexecutor())) or 'unknown',
            outHook = type(hookmetamethod) == 'function' }
        local ok = pcall(writefile, rec.file, HttpService:JSONEncode({ k = 'meta', d = meta }) .. '\n')
        if not ok then notify('could not create ' .. rec.file) return false end
        rec.on, rec.bytes, rec.lines, rec.dropped, rec.seq = true, 0, 0, 0, 0
        rec.started = os.clock()
        queue, counts, animWatched, animCount, inConns = {}, {}, {}, 0, {}
        snapAccum, snapTick = 0, 0
        if Toggles.GROut.Value and not installOutHook() then notify('hookmetamethod missing: outgoing remotes not recorded.') end
        watchAllRemotes()
        watchWorld()
        watchQuest()
        watchKeys()
        hookMessages()
        refreshAnimWatch()
        snapshot(true)
        notify('recording to workspace/' .. rec.file)
        return true
    end

    local function stop()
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
        unhookMessages()
        notify(string.format('saved %s (%.2f MB, %d events, %d dropped)', rec.file or '?', Pure.megabytes(rec.bytes), rec.seq, rec.dropped))
    end

    -- ============================================================
    --  UI
    -- ============================================================
    local G = Tabs.GPO:AddRightGroupbox('Recorder')
    G:AddToggle('GRRecord', { Text = 'Record', Default = false, Callback = function(v)
        if v then
            if not start() then Toggles.GRRecord:SetValue(false) end
        else
            stop()
        end
    end })
    pcall(function() Toggles.GRRecord:AddKeyPicker('GRRecordKey', { Default = 'None', SyncToggleState = true, Mode = 'Toggle', Text = 'Record' }) end)
    G:AddToggle('GROut', { Text = 'My remotes (needs hookmetamethod)', Default = true })
    G:AddToggle('GRIn', { Text = 'Server events (everyone\'s effects)', Default = true })
    G:AddToggle('GRAnim', { Text = 'Animations (all players + bosses)', Default = true })
    G:AddToggle('GRWorld', { Text = 'World changes + quest', Default = true })
    G:AddToggle('GRSnap', { Text = 'Snapshots (stats, bosses, tools)', Default = true })
    G:AddToggle('GRMsg', { Text = 'Game messages', Default = true })
    G:AddToggle('GRKeys', { Text = 'My key presses', Default = true })
    G:AddSlider('GRSnapEvery', { Text = 'Snapshot every (s)', Default = 5, Min = 2, Max = 30, Rounding = 0 })
    G:AddInput('GRNote', { Text = 'Note', Default = '', Placeholder = 'what you are about to do' })
    G:AddButton({ Text = 'Mark moment', Func = function()
        if not rec.on then return notify('Start recording first.') end
        write('mark', { note = clean(Options.GRNote.Value or ''), pos = pos(LocalPlayer.Character) })
        notify('marked')
    end })
    G:AddButton({ Text = 'Snapshot now', Func = function() if rec.on then snapshot(true) end end })
    G:AddButton({ Text = 'Copy file path', Func = function()
        if rec.file and type(setclipboard) == 'function' then setclipboard(rec.file) notify('copied ' .. rec.file) end
    end })
    local info = G:AddLabel('not recording', true)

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
        if Toggles.GRSnap.Value and snapAccum >= Options.GRSnapEvery.Value then
            snapAccum = 0
            snapTick = snapTick + 1
            snapshot(snapTick % 4 == 0)
        end
    end)

    Library:OnUnload(function()
        stop()
        pcall(function() conn:Disconnect() end)
        unhookMessages()
    end)

    if game.PlaceId ~= CFG.BUILD.placeId then
        notify('PlaceId differs from the dumped build (' .. CFG.BUILD.placeId .. ').')
    end
end
