-- ================================================================
--  Yazu | features/bloodlines_watch.lua   (Bloodlines tab > Session Watch)
--  A recorder with no hooks at all.
--
--  WHY THIS EXISTS, AND WHAT IT IS AND IS NOT:
--
--  features/bloodlines_record.lua hooks __namecall through hookmetamethod,
--  which is how it captures the remotes your client sends. That hook is the
--  only part of it another script in the same process can notice: a replaced
--  __namecall is observable to anything that compares it against the original
--  or checks whether it is still a C closure.
--
--  This file hooks nothing. It reads properties and connects to events the
--  game already fires. Running two hubs at once is also how __namecall hooks
--  end up wrapping each other, which breaks one of them regardless of who is
--  looking, so for a session recorded while another hub drives the character
--  this is the correct tool rather than merely the quieter one.
--
--  WHAT IT CAPTURES (all reads, no hooks):
--    track  your position, velocity, humanoid state and health, at a rate you set
--    npc    the boss or NPC you are fighting: position, health, distance,
--           its Settings flags, and its offset from you broken into the
--           components a dodge needs (ahead, right, up)
--    anim   every animation played by you, by other players and by the boss,
--           with its id, length and priority -- this is read off the Animator,
--           which is a plain event, not a hook
--    in     every RemoteEvent the SERVER sends your client. OnClientEvent is a
--           normal connection; nothing is replaced to listen to it
--    world  models appearing and disappearing within a radius of you
--    mark   a note you drop by hand
--
--  WHAT IT CANNOT CAPTURE, deliberately: the remotes your client sends. That
--  genuinely requires a hook. If you need those, use the Recorder tab instead
--  and accept the hook.
--
--  You do not need the outgoing side to read another hub's dodges. What that
--  hub does to your character is motion, and motion is in `track`; what the
--  boss did to trigger it is in `anim`, timestamped on the same clock. The
--  animation id immediately before a jump in your position is the mapping the
--  dodge table wants.
-- ================================================================

return function(State, Tabs, Services, Library)
    local genv = (type(getgenv) == 'function' and getgenv()) or _G
    local Toggles = genv.Toggles or Toggles
    local Options = genv.Options or Options

    local RunService = Services.RunService
    local Players = Services.Players
    local Workspace = Services.Workspace or game:GetService('Workspace')
    local ReplicatedStorage = Services.ReplicatedStorage or game:GetService('ReplicatedStorage')
    local HttpService = game:GetService('HttpService')
    local LocalPlayer = Services.LocalPlayer or Players.LocalPlayer

    local Tab = Tabs and (Tabs.bloodlines or Tabs.Bloodlines)
    if not Tab then
        warn('[Yazu] watch: no Bloodlines tab, nothing to attach to')
        return
    end

    local DIR = 'Yazu/bloodlines_watch'

    -- ── pure ──────────────────────────────────────────────────

    local Pure = {}

    function Pure.round(n, places)
        if type(n) ~= 'number' or n ~= n then return 0 end
        local mult = 10 ^ (places or 1)
        return math.floor(n * mult + 0.5) / mult
    end

    --- The boss's offset from you, in your own frame of reference: how far
    --- ahead it is, how far to your right, how far above. A dodge is described
    --- in these three numbers, not in world coordinates, which is why the
    --- recording stores them.
    function Pure.relative(lookX, lookZ, dx, dy, dz)
        local len = math.sqrt(lookX * lookX + lookZ * lookZ)
        if len < 1e-6 then lookX, lookZ, len = 0, 1, 1 end
        local fx, fz = lookX / len, lookZ / len
        local rx, rz = -fz, fx   -- right-hand perpendicular in the XZ plane
        return Pure.round(dx * fx + dz * fz, 1),   -- ahead
               Pure.round(dx * rx + dz * rz, 1),   -- right
               Pure.round(dy, 1)                   -- up
    end

    --- Whether a sample is worth writing. Standing still for a minute should
    --- not fill the file, but a jump of any size always matters.
    function Pure.worthWriting(previous, x, y, z, minMove, now, maxGap)
        if type(previous) ~= 'table' then return true end
        if type(previous.t) == 'number' and (now - previous.t) >= (maxGap or 1) then return true end
        local dx, dy, dz = x - (previous.x or 0), y - (previous.y or 0), z - (previous.z or 0)
        local moved = math.sqrt(dx * dx + dy * dy + dz * dz)
        return moved >= (minMove or 0)
    end

    --- A teleport, as opposed to walking: more ground covered in one sample
    --- than running could account for. This is the marker that says another
    --- hub just moved you, which is the whole point of the recording.
    function Pure.looksTeleported(previous, x, y, z, now, walkSpeed)
        if type(previous) ~= 'table' or type(previous.t) ~= 'number' then return false end
        local gap = now - previous.t
        if gap <= 0 or gap > 1 then return false end
        local dx, dy, dz = x - (previous.x or 0), y - (previous.y or 0), z - (previous.z or 0)
        local moved = math.sqrt(dx * dx + dy * dy + dz * dz)
        -- Three times what the character could cover at its own speed, plus a
        -- floor so a small stutter is not called a teleport.
        local allowed = math.max(18, (tonumber(walkSpeed) or 16) * gap * 3)
        return moved > allowed, Pure.round(moved, 1)
    end

    State.BloodlinesWatchPure = Pure

    -- ── writer ────────────────────────────────────────────────

    local session = {
        on = false,
        file = nil,
        index = 0,
        started = 0,
        lines = 0,
        bytes = 0,
        buffer = {},
    }
    local statusLabel

    local function canWrite()
        return type(writefile) == 'function' and type(appendfile) == 'function'
    end

    local function flush()
        if #session.buffer == 0 or not session.file then return end
        local body = table.concat(session.buffer, '\n') .. '\n'
        session.buffer = {}
        local ok = pcall(appendfile, session.file, body)
        if not ok then
            session.on = false
            if statusLabel then statusLabel:SetText('Write failed; recording stopped.') end
        end
    end

    local function put(kind, data)
        if not session.on then return end
        session.index = session.index + 1
        local ok, line = pcall(function()
            return HttpService:JSONEncode({
                i = session.index,
                t = Pure.round(os.clock() - session.started, 3),
                k = kind,
                d = data,
            })
        end)
        if not ok then return end
        session.lines = session.lines + 1
        session.bytes = session.bytes + #line
        session.buffer[#session.buffer + 1] = line
        if #session.buffer >= 40 then flush() end
        local cap = ((Options.BLW_MaxMB and Options.BLW_MaxMB.Value) or 25) * 1024 * 1024
        if session.bytes >= cap then
            put('stop', { why = 'size cap reached' })
            session.on = false
            flush()
            if statusLabel then
                statusLabel:SetText(string.format('Stopped at the %d MB cap, %d lines.',
                    (Options.BLW_MaxMB and Options.BLW_MaxMB.Value) or 25, session.lines))
            end
        end
    end

    -- ── what it watches ───────────────────────────────────────

    local lastTrack = nil
    local lastNpc = nil
    local animConnections = setmetatable({}, { __mode = 'k' })

    local function character()
        local char = LocalPlayer.Character
        if not char then return nil end
        local hum = char:FindFirstChildOfClass('Humanoid')
        local root = char:FindFirstChild('HumanoidRootPart')
        if not hum or not root then return nil end
        return char, hum, root
    end

    local function settingsFlags(model)
        local folder = model and model:FindFirstChild('Settings')
        if not folder then return nil end
        local out, count = {}, 0
        for _, child in ipairs(folder:GetChildren()) do
            if child:IsA('BoolValue') and child.Value == true then
                count = count + 1
                out[#out + 1] = child.Name
                if count >= 12 then break end
            end
        end
        if #out == 0 then return nil end
        return out
    end

    local function nearestNpc(root)
        local range = (Options.BLW_NpcRange and Options.BLW_NpcRange.Value) or 400
        local best, bestDist, bestPart = nil, range, nil
        for _, model in ipairs(Workspace:GetChildren()) do
            if model:IsA('Model') and model ~= LocalPlayer.Character
                and not Players:GetPlayerFromCharacter(model) then
                local hum = model:FindFirstChildOfClass('Humanoid')
                local part = model:FindFirstChild('HumanoidRootPart')
                if hum and part and hum.Health > 0 then
                    local dist = (part.Position - root.Position).Magnitude
                    if dist < bestDist then best, bestDist, bestPart = model, dist, part end
                end
            end
        end
        return best, bestPart, bestDist
    end

    local function watchAnimator(instance, who)
        if not instance or animConnections[instance] then return end
        local hum = instance:FindFirstChildOfClass('Humanoid')
        local controller = instance:FindFirstChildOfClass('AnimationController')
        local animator = (hum and hum:FindFirstChildOfClass('Animator'))
            or (controller and controller:FindFirstChildOfClass('Animator'))
        local source = animator or hum or controller
        if not source then return end
        animConnections[instance] = source.AnimationPlayed:Connect(function(track)
            if not session.on then return end
            local animation = track and track.Animation
            put('anim', {
                who = who,
                id = animation and tostring(animation.AnimationId) or '?',
                len = Pure.round(track.Length or 0, 2),
                prio = tostring(track.Priority),
                loop = track.Looped == true,
            })
        end)
    end

    local function startSession()
        if session.on then return end
        if not canWrite() then
            Library:Notify('Session watch: this executor has no writefile', 6)
            return
        end
        if type(makefolder) == 'function' then
            pcall(function()
                if type(isfolder) == 'function' and not isfolder('Yazu') then makefolder('Yazu') end
                if type(isfolder) == 'function' and not isfolder(DIR) then makefolder(DIR) end
            end)
        end
        session.file = DIR .. '/watch_' .. tostring(os.time()) .. '.jsonl'
        session.index, session.lines, session.bytes = 0, 0, 0
        session.buffer = {}
        session.started = os.clock()
        lastTrack, lastNpc = nil, nil

        local ok = pcall(writefile, session.file, '')
        if not ok then
            Library:Notify('Session watch: could not create the file', 6)
            return
        end
        session.on = true

        put('meta', {
            place = game.PlaceId,
            version = game.PlaceVersion,
            job = game.JobId,
            hooks = false,
            note = 'no hooks: reads and events only; outgoing remotes are not captured',
            rate = (Options.BLW_Rate and Options.BLW_Rate.Value) or 10,
        })

        -- animations: us, every other player, and whatever we are fighting
        local char = LocalPlayer.Character
        if char then watchAnimator(char, LocalPlayer.Name) end
        for _, player in ipairs(Players:GetPlayers()) do
            if player.Character then watchAnimator(player.Character, player.Name) end
        end

        if statusLabel then statusLabel:SetText('Recording to ' .. session.file) end
        Library:Notify('Session watch: recording, no hooks installed', 5)
    end

    local function stopSession(why)
        if not session.on then return end
        put('stop', { why = tostring(why or 'stopped by hand') })
        session.on = false
        flush()
        if statusLabel then
            statusLabel:SetText(string.format('Stopped. %d lines in %s', session.lines,
                tostring(session.file)))
        end
        Library:Notify(string.format('Session watch: %d lines written', session.lines), 6)
    end

    -- ── UI ────────────────────────────────────────────────────

    local Grp = Tab:AddLeftGroupbox('Session Watch')

    Grp:AddToggle('BLW_Record', {
        Text = 'Record session (no hooks)',
        Default = false,
        Tooltip = 'Reads and events only. Nothing is replaced, so running another hub at the same time cannot collide with it.',
        Callback = function(state)
            if state then startSession() else stopSession('switched off') end
        end,
    })
    Grp:AddSlider('BLW_Rate', {
        Text = 'Samples Per Second', Default = 10, Min = 1, Max = 30, Rounding = 0,
        Tooltip = 'Ten a second is enough to see a dodge. Thirty makes the file three times the size for the same answer.',
    })
    Grp:AddSlider('BLW_MinMove', {
        Text = 'Ignore Movement Under (studs)', Default = 0.5, Min = 0, Max = 20, Rounding = 1,
    })
    Grp:AddSlider('BLW_NpcRange', {
        Text = 'Watch NPCs Within (studs)', Default = 400, Min = 50, Max = 2000, Rounding = 0,
    })
    Grp:AddSlider('BLW_WorldRange', {
        Text = 'Log World Changes Within (studs)', Default = 250, Min = 0, Max = 2000, Rounding = 0,
        Tooltip = 'Zero switches world logging off. The world around a boss changes constantly and most of it is debris.',
    })
    Grp:AddSlider('BLW_MaxMB', {
        Text = 'Stop At (MB)', Default = 25, Min = 1, Max = 200, Rounding = 0,
    })
    Grp:AddToggle('BLW_Incoming', {
        Text = 'Record incoming server events',
        Default = true,
        Tooltip = 'OnClientEvent is a plain connection, not a hook. This is where Stun, InDanger and deleteFruit show up.',
    })
    Grp:AddDivider()

    statusLabel = Grp:AddLabel('Idle.', true)

    Grp:AddInput('BLW_Note', { Text = 'Note', Placeholder = 'samurai spawned minions here' })
    Grp:AddButton({ Text = 'Mark This Moment', Func = function()
        if not session.on then
            Library:Notify('Session watch: not recording', 3)
            return
        end
        put('mark', { note = (Options.BLW_Note and Options.BLW_Note.Value) or '' })
        Library:Notify('Session watch: moment marked', 3)
    end })
    Grp:AddButton({ Text = 'Copy File Path', Func = function()
        if not session.file then
            Library:Notify('Session watch: nothing recorded yet', 3)
            return
        end
        if type(setclipboard) == 'function' then
            setclipboard(session.file)
            Library:Notify('Copied ' .. session.file, 5)
        else
            Library:Notify(session.file, 8)
        end
    end })

    -- ── loops ─────────────────────────────────────────────────

    Players.PlayerAdded:Connect(function(player)
        player.CharacterAdded:Connect(function(char) watchAnimator(char, player.Name) end)
    end)
    for _, player in ipairs(Players:GetPlayers()) do
        player.CharacterAdded:Connect(function(char) watchAnimator(char, player.Name) end)
    end
    LocalPlayer.CharacterAdded:Connect(function(char) watchAnimator(char, LocalPlayer.Name) end)

    do
        local events = ReplicatedStorage:FindFirstChild('Events')
        local dataEvent = events and events:FindFirstChild('DataEvent')
        if dataEvent and dataEvent:IsA('RemoteEvent') then
            dataEvent.OnClientEvent:Connect(function(...)
                if not session.on then return end
                if not (Toggles.BLW_Incoming and Toggles.BLW_Incoming.Value) then return end
                local args = table.pack(...)
                local first = args[1]
                if type(first) ~= 'string' then first = tostring(first) end
                local second = args[2]
                if type(second) ~= 'number' and type(second) ~= 'string' then second = nil end
                put('in', { action = first, arg = second, argc = args.n })
            end)
        end
    end

    local accumulated = 0
    RunService.Heartbeat:Connect(function(delta)
        if not session.on then return end
        local rate = (Options.BLW_Rate and Options.BLW_Rate.Value) or 10
        accumulated = accumulated + delta
        if accumulated < (1 / math.max(rate, 1)) then return end
        accumulated = 0

        local char, hum, root = character()
        if not char then return end
        local position = root.Position
        local now = os.clock() - session.started

        local teleported, distance = Pure.looksTeleported(lastTrack,
            position.X, position.Y, position.Z, now, hum.WalkSpeed)

        if teleported or Pure.worthWriting(lastTrack, position.X, position.Y, position.Z,
            (Options.BLW_MinMove and Options.BLW_MinMove.Value) or 0.5, now, 1) then
            local velocity = root.AssemblyLinearVelocity
            put('track', {
                p = { x = Pure.round(position.X), y = Pure.round(position.Y), z = Pure.round(position.Z) },
                v = { x = Pure.round(velocity.X), y = Pure.round(velocity.Y), z = Pure.round(velocity.Z) },
                hp = Pure.round(hum.Health),
                max = Pure.round(hum.MaxHealth),
                state = tostring(hum:GetState()),
                speed = Pure.round(hum.WalkSpeed),
                tp = teleported or nil,
                moved = teleported and distance or nil,
            })
            lastTrack = { x = position.X, y = position.Y, z = position.Z, t = now }
        end

        local model, part, dist = nearestNpc(root)
        if model and part then
            local look = root.CFrame.LookVector
            local offset = part.Position - position
            local ahead, right, up = Pure.relative(look.X, look.Z, offset.X, offset.Y, offset.Z)
            local hum2 = model:FindFirstChildOfClass('Humanoid')
            local row = {
                name = model.Name,
                d = Pure.round(dist),
                ahead = ahead, right = right, up = up,
                hp = hum2 and Pure.round(hum2.Health) or nil,
                max = hum2 and Pure.round(hum2.MaxHealth) or nil,
                flags = settingsFlags(model),
            }
            -- Only when something changed, so a stationary boss is one line.
            local key = string.format('%s|%s|%s|%s|%s', row.name, row.d, row.ahead, row.right,
                tostring(row.hp))
            if key ~= lastNpc then
                lastNpc = key
                put('npc', row)
            end
            watchAnimator(model, model.Name)
        end
    end)

    do
        local range = 0
        local function nearMe(instance)
            range = (Options.BLW_WorldRange and Options.BLW_WorldRange.Value) or 250
            if range <= 0 then return false end
            local _, _, root = character()
            if not root then return false end
            local part = instance:IsA('BasePart') and instance
                or instance:FindFirstChildWhichIsA('BasePart')
            if not part then return false end
            return (part.Position - root.Position).Magnitude <= range
        end
        Workspace.ChildAdded:Connect(function(instance)
            if not session.on then return end
            if not nearMe(instance) then return end
            put('world', { op = 'added', name = instance.Name, class = instance.ClassName })
        end)
        Workspace.ChildRemoved:Connect(function(instance)
            if not session.on then return end
            put('world', { op = 'removed', name = instance.Name, class = instance.ClassName })
        end)
    end

    RunService.Heartbeat:Connect(function()
        if session.on and #session.buffer > 0 and (os.clock() % 2) < 0.02 then flush() end
    end)
end
