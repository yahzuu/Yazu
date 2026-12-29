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
--  WHAT IT WORKS OUT WHILE IT RECORDS. The file is not a pile of samples
--  to decipher afterwards; the correlation is done live, at the moment it
--  still has the context:
--    dodge    a jump that walking cannot account for, written with the
--             animations that preceded it (newest first, with their age and
--             how far away the thing that played them was), the boss it was
--             fighting, and where you stood in THAT BOSS'S OWN FRAME before
--             and after, named as a quadrant. One of these lines is a
--             mapping; the dodge table is read straight off them.
--    outcome  the verdict on each dodge two seconds later: clean, hit or
--             died. A failure is worth as much as a success, because it
--             says the hub's answer to that attack is wrong or absent.
--    hit      damage taken with no dodge in front of it, with its own
--             animation candidates. These name the attacks nothing handles.
--    mobs     everything else in range, every two seconds. Minions appear
--             here the moment they spawn, which is the samurai's whole tell.
--    tick     an anchor every minute: elapsed, lines, size, health, boss,
--             how many NPCs and players. A three-hour file can be read from
--             any point without counting from the top.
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

    local Tab = Tabs and (Tabs.blRecorder or Tabs.bloodlines or Tabs.Bloodlines)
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

    --- Which quadrant of the boss you are standing in, named from the boss's
    --- own facing. `ahead` and `right` are your offset in the boss's frame, as
    --- Pure.relative returns them. The Wooden Golem's quadrant dodge is
    --- described in exactly these four names, which is why they exist.
    function Pure.quadrantOf(ahead, right)
        if type(ahead) ~= 'number' or type(right) ~= 'number' then return '?' end
        if math.abs(ahead) < 1 and math.abs(right) < 1 then return 'on top' end
        local front = ahead >= 0 and 'front' or 'back'
        local side = right >= 0 and 'right' or 'left'
        return front .. '-' .. side
    end

    --- The animations that could have caused something at `at`. Newest first,
    --- only those inside `window` seconds before it, at most `limit` of them.
    --- This is the correlation the whole recording exists to produce: a dodge
    --- with three candidate animations attached is a mapping you can read,
    --- where a dodge alone is a line in a log.
    function Pure.animCandidates(ring, at, window, limit)
        if type(ring) ~= 'table' then return {} end
        window = tonumber(window) or 2
        limit = tonumber(limit) or 4
        local out = {}
        for index = #ring, 1, -1 do
            local entry = ring[index]
            if type(entry) == 'table' and type(entry.t) == 'number' then
                local age = at - entry.t
                if age >= 0 and age <= window then
                    out[#out + 1] = {
                        id = entry.id, who = entry.who,
                        age = Pure.round(age, 2), d = entry.d,
                    }
                    if #out >= limit then break end
                end
            end
        end
        return out
    end

    --- A jump, described the way a dodge is described: how far, and in which
    --- direction relative to where you were facing.
    function Pure.jumpVector(fromX, fromY, fromZ, toX, toY, toZ, lookX, lookZ)
        local dx, dy, dz = toX - fromX, toY - fromY, toZ - fromZ
        local ahead, right, up = Pure.relative(lookX, lookZ, dx, dy, dz)
        local flat = math.sqrt(dx * dx + dz * dz)
        local kind
        if math.abs(dy) > 40 and math.abs(dy) > flat then
            kind = dy > 0 and 'lifted' or 'dropped'
        elseif flat > 300 then
            kind = 'leashed'
        elseif flat > 15 then
            kind = 'sidestep'
        else
            kind = 'small'
        end
        return {
            d = Pure.round(math.sqrt(dx * dx + dy * dy + dz * dz), 1),
            flat = Pure.round(flat, 1),
            ahead = ahead, right = right, up = up,
            kind = kind,
        }
    end

    --- Did the dodge work. `before` and `after` are health readings.
    --- Anything that took damage inside the window failed, and a failure is
    --- worth as much as a success when the table is being built.
    function Pure.dodgeOutcome(before, after)
        if type(before) ~= 'number' or type(after) ~= 'number' then return 'unknown' end
        if after <= 0 then return 'died' end
        local lost = before - after
        if lost <= 0.5 then return 'clean' end
        return 'hit'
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

    -- The last few animations anyone near you played, newest last. A dodge is
    -- written out with the contents of this ring attached, which is what turns
    -- a log into a mapping.
    local animRing = {}
    local ANIM_RING = 24
    -- Dodges waiting to be judged: each holds the health you had when it
    -- started and the time its verdict is due.
    local pending = {}
    local lastHealth = nil
    local lastTick = 0
    local lastMobs = 0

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

    --- Every living NPC within range, nearest first. The samurai's minions
    --- arrive as new models, so a recording that only follows the nearest
    --- one loses the moment that matters.
    local function npcsNear(root, range)
        local out = {}
        for _, model in ipairs(Workspace:GetChildren()) do
            if model:IsA('Model') and model ~= LocalPlayer.Character
                and not Players:GetPlayerFromCharacter(model) then
                local hum = model:FindFirstChildOfClass('Humanoid')
                local part = model:FindFirstChild('HumanoidRootPart')
                if hum and part and hum.Health > 0 then
                    local dist = (part.Position - root.Position).Magnitude
                    if dist <= range then
                        out[#out + 1] = { model = model, part = part, hum = hum, d = dist }
                    end
                end
            end
        end
        table.sort(out, function(a, b) return a.d < b.d end)
        return out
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
            local id = animation and tostring(animation.AnimationId) or '?'
            local now = os.clock() - session.started

            -- How far away whatever played it was, at the moment it played.
            -- An animation 600 studs away did not move you.
            local distance
            do
                local _, _, root = character()
                local part = root and instance:FindFirstChild('HumanoidRootPart')
                if root and part then
                    distance = Pure.round((part.Position - root.Position).Magnitude)
                end
            end

            animRing[#animRing + 1] = { t = now, who = who, id = id, d = distance }
            if #animRing > ANIM_RING then table.remove(animRing, 1) end

            put('anim', {
                who = who,
                id = id,
                d = distance,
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
        animRing = {}
        pending = {}
        lastHealth, lastTick, lastMobs = nil, 0, 0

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
            kinds = { 'meta', 'track', 'dodge', 'outcome', 'hit', 'npc', 'mobs',
                'anim', 'in', 'world', 'tick', 'mark', 'stop' },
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

        local look = root.CFrame.LookVector
        local npcRange = (Options.BLW_NpcRange and Options.BLW_NpcRange.Value) or 400
        local near = npcsNear(root, npcRange)
        local boss = near[1]

        -- Everything in range gets its animations watched, not only the
        -- nearest model, because the thing that moved you is often not the
        -- thing standing closest to you.
        for _, entry in ipairs(near) do
            watchAnimator(entry.model, entry.model.Name)
        end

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

            -- THE RECORD THAT MATTERS. A jump that walking cannot explain is
            -- another hub dodging for you. Written with the animations that
            -- preceded it, the boss it was fighting, and where you stood in
            -- that boss's own frame before and after. Read this line and the
            -- dodge table writes itself.
            if teleported and lastTrack then
                local jump = Pure.jumpVector(lastTrack.x, lastTrack.y, lastTrack.z,
                    position.X, position.Y, position.Z, look.X, look.Z)
                local row = {
                    jump = jump,
                    from = { x = Pure.round(lastTrack.x), y = Pure.round(lastTrack.y), z = Pure.round(lastTrack.z) },
                    to = { x = Pure.round(position.X), y = Pure.round(position.Y), z = Pure.round(position.Z) },
                    cands = Pure.animCandidates(animRing, now, 2.5, 5),
                    hp = Pure.round(hum.Health),
                }
                if boss then
                    local bossLook = boss.part.CFrame.LookVector
                    local before = Vector3.new(lastTrack.x, lastTrack.y, lastTrack.z) - boss.part.Position
                    local after = position - boss.part.Position
                    local ba, br, bu = Pure.relative(bossLook.X, bossLook.Z, before.X, before.Y, before.Z)
                    local aa, ar, au = Pure.relative(bossLook.X, bossLook.Z, after.X, after.Y, after.Z)
                    row.boss = boss.model.Name
                    row.bossHp = Pure.round(boss.hum.Health)
                    row.wasAt = { ahead = ba, right = br, up = bu, q = Pure.quadrantOf(ba, br),
                        d = Pure.round(before.Magnitude) }
                    row.nowAt = { ahead = aa, right = ar, up = au, q = Pure.quadrantOf(aa, ar),
                        d = Pure.round(after.Magnitude) }
                end
                put('dodge', row)

                -- Judge it in a moment, by whether it cost you health.
                pending[#pending + 1] = {
                    due = now + 2,
                    hp = hum.Health,
                    at = Pure.round(now, 2),
                    boss = boss and boss.model.Name or nil,
                    cands = row.cands,
                }
            end

            lastTrack = { x = position.X, y = position.Y, z = position.Z, t = now }
        end

        -- Damage, whether or not a dodge was attempted. A hit with no dodge in
        -- front of it names an attack nothing is handling yet.
        if lastHealth and hum.Health < lastHealth - 0.5 then
            put('hit', {
                lost = Pure.round(lastHealth - hum.Health, 1),
                hp = Pure.round(hum.Health),
                boss = boss and boss.model.Name or nil,
                d = boss and Pure.round(boss.d) or nil,
                cands = Pure.animCandidates(animRing, now, 2, 4),
            })
        end
        lastHealth = hum.Health

        -- Resolve the dodges whose verdict is due.
        for index = #pending, 1, -1 do
            local entry = pending[index]
            if now >= entry.due then
                put('outcome', {
                    at = entry.at,
                    verdict = Pure.dodgeOutcome(entry.hp, hum.Health),
                    lost = Pure.round(math.max(0, entry.hp - hum.Health), 1),
                    boss = entry.boss,
                    cands = entry.cands,
                })
                table.remove(pending, index)
            end
        end

        if boss then
            local offset = boss.part.Position - position
            local ahead, right, up = Pure.relative(look.X, look.Z, offset.X, offset.Y, offset.Z)
            local bossLook = boss.part.CFrame.LookVector
            local mine = position - boss.part.Position
            local ba, br = Pure.relative(bossLook.X, bossLook.Z, mine.X, mine.Y, mine.Z)
            local bossVel = boss.part.AssemblyLinearVelocity
            local row = {
                name = boss.model.Name,
                d = Pure.round(boss.d),
                ahead = ahead, right = right, up = up,
                hp = Pure.round(boss.hum.Health),
                max = Pure.round(boss.hum.MaxHealth),
                -- where YOU stand in the boss's frame, which is what a
                -- quadrant dodge is actually expressed in
                q = Pure.quadrantOf(ba, br),
                myAhead = ba, myRight = br,
                bv = { x = Pure.round(bossVel.X), y = Pure.round(bossVel.Y), z = Pure.round(bossVel.Z) },
                state = tostring(boss.hum:GetState()),
                flags = settingsFlags(boss.model),
            }
            local key = string.format('%s|%s|%s|%s|%s|%s', row.name, row.d, row.ahead, row.right,
                tostring(row.hp), row.q)
            if key ~= lastNpc then
                lastNpc = key
                put('npc', row)
            end
        end

        -- Everything else in range, every two seconds. Minions appear here
        -- the moment they spawn, which is the samurai's whole tell.
        if #near > 1 and now - lastMobs >= 2 then
            lastMobs = now
            local list = {}
            for index = 2, math.min(#near, 12) do
                local entry = near[index]
                list[#list + 1] = {
                    name = entry.model.Name,
                    d = Pure.round(entry.d),
                    hp = Pure.round(entry.hum.Health),
                }
            end
            put('mobs', { n = #near - 1, list = list })
        end

        -- An anchor every minute, so a three-hour file can be read from any
        -- point without counting from the top.
        if now - lastTick >= 60 then
            lastTick = now
            put('tick', {
                mins = Pure.round(now / 60, 1),
                lines = session.lines,
                mb = Pure.round(session.bytes / 1048576, 2),
                hp = Pure.round(hum.Health),
                boss = boss and boss.model.Name or nil,
                near = #near,
                players = #Players:GetPlayers(),
            })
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
