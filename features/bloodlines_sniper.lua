-- ================================================================
--  features/bloodlines_sniper.lua
--  Tailed Beast Sniper for Bloodlines (PlaceId 10266164381).
--  Built against Universal_10266164381_1798425942.txt
--  (generated 2026-12-28T02:45:42Z, PlaceVersion 1695, executor Wave 1.6.6_RC6_2).
--
--  CONFIRMED in that dump:
--    * GameManager.isTailedBeast (gm L14080) reads the NPC's own name out of
--      its Settings folder and answers with GameManager.NPC[name].TailedBeast:
--          local Settings = Data2:getSettings(model)
--          local NPCName = Settings:FindFirstChild("NPCName") and Settings.NPCName.Value
--          return Data2.NPC[NPCName].TailedBeast
--      So the game itself holds the list, and this file asks it rather than
--      carrying a guessed one.
--    * Exactly four NPC entries carry TailedBeast = true in 1695:
--          Shukaku   (MaxHealth 3500)   gm L45910
--          Shukaku2  (MaxHealth 3500)   gm L45985
--          Matatabi  (MaxHealth 3500)   gm L46059
--          Isobu     (MaxHealth 4000)   gm L46134
--      The names above are the keys in GameManager.NPC, which is what
--      Settings.NPCName carries, not necessarily the model's own name.
--    * GameManager.getNPCName (gm L11046) is
--          Settings and Settings:FindFirstChild("NPCName") and
--          Settings.NPCName.Value or model.Name
--    * Every NPC in this game sits in Workspace as a Model (or MeshPart) with
--      a Settings folder, a StringValue named NPC, and the attributes
--      Initiated and SpawnCF. The world dump shows Cratos, Chef, Choji,
--      Crabuto and the rest all present in one client's tree, so NPC models
--      replicate across the map rather than only within streaming range.
--    * In the dumped server no beast model existed - only the permanent
--      scenery: Workspace."Shukaku Arena", Workspace."Matatabi Arena",
--      and the folders "Shukaku Barriers", "Isobu Barriers",
--      "Matatabi Barriers", "IsobuButtons". So a beast model being present
--      IS the spawn; there is no announcement remote anywhere in the 1381
--      decompiled scripts.
--
--  UNVERIFIED, and said plainly rather than assumed:
--    * that a beast model always replicates to a client standing far away.
--      If a server answers "no beast" while one is up, that is the reason,
--      and the arena-sweep option below is the answer to it.
--    * what the game does to a beast that is already being fought, so a
--      server reported as having one may still be a server where it dies a
--      second after you land.
--    * nothing here can see a server it has not joined. There is no public
--      Roblox API that reports a server's contents. A feed like the Discord
--      one works by having many clients report what they found; this file
--      can be one of those clients (Webhook below), and it can join a Job ID
--      that a feed gives you, but on its own it has to look.
-- ================================================================

local Pure = {}

function Pure.isFinite(n)
    return type(n) == 'number' and n == n and n ~= math.huge and n ~= -math.huge
end

-- A Job ID is a UUID. People paste it alone, inside a share link, or inside a
-- whole Discord message. Pull the first UUID out of whatever arrives.
function Pure.parseJobId(text)
    if type(text) ~= 'string' then return nil end
    local found = string.match(text, '%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x')
    if found then return string.lower(found) end
    return nil
end

-- A place id out of a share link, so a pasted roblox.com/games/<id>/...
-- link is not mistaken for this game.
function Pure.parsePlaceId(text)
    if type(text) ~= 'string' then return nil end
    local id = string.match(text, 'games/(%d+)') or string.match(text, 'placeId=(%d+)')
    return id and tonumber(id) or nil
end

-- One server out of the Roblox server list, kept only if it is worth a try.
-- `now` is os.time(). A server is skipped when it is the one we are in, when
-- it is full, or when it was visited inside `skipSeconds`.
function Pure.serverUsable(entry, currentJobId, visited, now, skipSeconds)
    if type(entry) ~= 'table' then return false, 'not a server' end
    local id = entry.id
    if type(id) ~= 'string' or id == '' then return false, 'no job id' end
    if currentJobId and string.lower(id) == string.lower(currentJobId) then return false, 'this server' end
    local playing = tonumber(entry.playing) or 0
    local max = tonumber(entry.maxPlayers) or 0
    if max > 0 and playing >= max then return false, 'full' end
    local seen = visited and visited[string.lower(id)]
    if seen and Pure.isFinite(seen) and Pure.isFinite(now) and (now - seen) < (skipSeconds or 0) then
        return false, 'visited recently'
    end
    return true, 'usable'
end

-- Which server to try next. `mode` is 'fullest', 'emptiest' or 'random'.
-- Fullest first is the default because a beast draws a crowd, which is what
-- the spawn feeds show: 17/20, 17/20, 19/20.
function Pure.pickServer(list, currentJobId, visited, now, skipSeconds, mode, roll)
    local usable = {}
    for _, entry in ipairs(list or {}) do
        if Pure.serverUsable(entry, currentJobId, visited, now, skipSeconds) then
            usable[#usable + 1] = entry
        end
    end
    if #usable == 0 then return nil, 0 end
    if mode == 'random' then
        local index = 1
        if Pure.isFinite(roll) then index = math.max(1, math.min(#usable, math.floor(roll * #usable) + 1)) end
        return usable[index], #usable
    end
    local best = usable[1]
    for _, entry in ipairs(usable) do
        local a = tonumber(entry.playing) or 0
        local b = tonumber(best.playing) or 0
        if mode == 'emptiest' then
            if a < b then best = entry end
        else
            if a > b then best = entry end
        end
    end
    return best, #usable
end

-- Drops visited entries older than `keepSeconds`, so the memory of where we
-- have been does not grow without end. Returns the kept table and how many went.
function Pure.pruneVisited(visited, now, keepSeconds)
    local kept, dropped = {}, 0
    for id, at in pairs(visited or {}) do
        if Pure.isFinite(at) and Pure.isFinite(now) and (now - at) < (keepSeconds or 0) then
            kept[id] = at
        else
            dropped = dropped + 1
        end
    end
    return kept, dropped
end

-- The line the hunt shows while it runs.
function Pure.huntLine(state)
    if type(state) ~= 'table' then return 'idle' end
    if state.found and not state.running then
        return string.format('FOUND %s - stopped here', tostring(state.found))
    end
    if not state.running then return 'idle' end
    local checked = tonumber(state.checked) or 0
    local hopped = tonumber(state.hopped) or 0
    local pool = tonumber(state.pool) or 0
    return string.format('scanning: %d server(s) checked, %d hop(s), %d found, %d in the pool  |  %s',
        checked, hopped, tonumber(state.finds) or 0, pool, tostring(state.step or 'working'))
end

-- The running list of what the scan found, newest first, one row per
-- beast per server. `rows` is the list as it stands; the answer is the new
-- list and whether this one was new.
function Pure.addFind(rows, beast, area, jobId, playing, maxPlayers, at, cap)
    rows = rows or {}
    local key = string.lower(tostring(jobId)) .. '/' .. tostring(beast)
    for _, row in ipairs(rows) do
        if row.key == key then
            row.at = at
            row.playing = playing
            return rows, false
        end
    end
    table.insert(rows, 1, { key = key, beast = tostring(beast), area = tostring(area or ''),
                            jobId = tostring(jobId), playing = tonumber(playing) or 0,
                            maxPlayers = tonumber(maxPlayers) or 0, at = at })
    while #rows > (cap or 40) do table.remove(rows) end
    return rows, true
end

-- Drops rows older than `keepSeconds`: a beast from an hour ago is gone.
function Pure.pruneFinds(rows, now, keepSeconds)
    local kept = {}
    for _, row in ipairs(rows or {}) do
        if Pure.isFinite(row.at) and Pure.isFinite(now) and (now - row.at) < (keepSeconds or 0) then
            kept[#kept + 1] = row
        end
    end
    return kept
end

-- How a row reads in the menu and in the dropdown.
function Pure.findLabel(row)
    if type(row) ~= 'table' then return '' end
    local where = row.area ~= '' and (' - ' .. row.area) or ''
    return string.format('%s%s  %d/%d  %s', row.beast, where,
        row.playing or 0, row.maxPlayers or 0, string.sub(row.jobId, 1, 8))
end

-- The whole list as one Discord message. Discord takes 25 fields and 4096
-- characters of description, so the list is cut to `limit` rows.
function Pure.listEmbed(rows, limit, placeId)
    local lines = {}
    for i, row in ipairs(rows or {}) do
        if i > (limit or 10) then break end
        local where = row.area ~= '' and (' at **' .. row.area .. '**') or ''
        lines[#lines + 1] = string.format('**%s**%s  %d/%d\n`%s`', row.beast, where,
            row.playing or 0, row.maxPlayers or 0, row.jobId)
    end
    if #lines == 0 then lines[1] = 'nothing found yet' end
    return {
        username = 'Yazu',
        embeds = { {
            title = string.format('Tailed beasts up (%d)', #(rows or {})),
            description = table.concat(lines, '\n\n'),
            color = 15158332,
            footer = { text = 'Yazu sniper - place ' .. tostring(placeId) },
        } },
    }
end

-- The Discord embed for a beast, as a plain table ready for JSONEncode.
-- Colour is a decimal int, which is what Discord wants.
function Pure.beastEmbed(beast, area, jobId, playing, maxPlayers, placeId)
    return {
        username = 'Yazu',
        embeds = { {
            title = tostring(beast) .. ' spawned',
            description = string.format('**%s** is up%s.\nPaste the Job ID into Join by Job ID.',
                tostring(beast), area and area ~= '' and (' at **' .. tostring(area) .. '**') or ''),
            color = 5814783,
            fields = {
                { name = 'Players', value = string.format('%d/%d', tonumber(playing) or 0, tonumber(maxPlayers) or 0), inline = true },
                { name = 'Place', value = tostring(placeId), inline = true },
                { name = 'Job ID', value = '`' .. tostring(jobId) .. '`', inline = false },
            },
        } },
    }
end

return function(State, Tabs, Services, Library)

State.BloodlinesSniperPure = Pure

local Players           = Services.Players
local RunService        = Services.RunService
local ReplicatedStorage = Services.ReplicatedStorage
local LocalPlayer       = Services.LocalPlayer
local HttpService       = game:GetService('HttpService')
local TeleportService   = game:GetService('TeleportService')

local PLACE_ID = 10266164381
if game.PlaceId ~= PLACE_ID then return end

local Tab = Tabs.blBeasts or Tabs.blFarm or Tabs.bloodlines or Tabs.combat
if not Tab then
    pcall(function() warn('[Yazu] bloodlines_sniper: no tab to attach to') end)
    return
end

-- ---------------------------------------------------------------
--  cleanup registry, one path for a failed start and for Unload
-- ---------------------------------------------------------------
local cleanups = {}
local function onCleanup(fn) cleanups[#cleanups + 1] = fn end
local function runCleanups()
    for i = #cleanups, 1, -1 do pcall(cleanups[i]) end
    cleanups = {}
end
if type(Library.OnUnload) == 'function' then Library:OnUnload(runCleanups) end

local function connect(signal, fn)
    local conn = signal:Connect(fn)
    onCleanup(function() conn:Disconnect() end)
    return conn
end

local function setLabel(label, text)
    pcall(function() label:SetText(text) end)
end

-- ---------------------------------------------------------------
--  Finding what the executor gives you
--
--  An executor's functions are not always in this script's own environment
--  table. Some put them in getgenv(), some only expose them through the
--  environment's __index chain. rawget sees through none of that, so a check
--  written with rawget reports "missing" on an executor that has the
--  function. Read the name the ordinary way instead, in a pcall, and look in
--  getgenv() and _G as well.
-- ---------------------------------------------------------------
local function lookup(name)
    local value
    pcall(function() value = (getfenv and getfenv() or _G)[name] end)
    if value == nil and type(getgenv) == 'function' then
        pcall(function()
            local genv = getgenv()
            if type(genv) == 'table' then value = genv[name] end
        end)
    end
    if value == nil then pcall(function() value = _G[name] end) end
    return value
end

-- The request function, whatever this executor calls it. Returns the
-- function and the name it was found under, so the status line can say.
local function requestFunction()
    for _, name in ipairs({ 'request', 'http_request' }) do
        local fn = lookup(name)
        if type(fn) == 'function' then return fn, name end
    end
    for _, holder in ipairs({ 'syn', 'http', 'fluxus', 'krnl', 'getgenv' }) do
        if holder ~= 'getgenv' then
            local tbl = lookup(holder)
            if type(tbl) == 'table' and type(tbl.request) == 'function' then
                return tbl.request, holder .. '.request'
            end
        end
    end
    return nil, nil
end

-- ---------------------------------------------------------------
--  the shared method ledger from features/bloodlines.lua, when it is loaded
-- ---------------------------------------------------------------
local share = State.BloodlinesLedger
local function record(feature, method, ok, why)
    if share and share.record then pcall(share.record, feature, method, ok, why) end
end
local function trail(text)
    if share and share.trail then pcall(share.trail, text) end
end

-- ---------------------------------------------------------------
--  GameManager, for the beast list the game itself keeps
-- ---------------------------------------------------------------
local GameManager
do
    local node = ReplicatedStorage:FindFirstChild('GameManager')
    if node then
        local ok, mod = pcall(require, node)
        if ok and type(mod) == 'table' then GameManager = mod end
    end
end

-- The four names the 1695 dump flags, used only when GameManager cannot be
-- read. Provenance is in the header; this is a fallback, not the source.
local FALLBACK_BEASTS = { Shukaku = true, Shukaku2 = true, Matatabi = true, Isobu = true }

-- Every NPC name the game marks as a tailed beast, asked of the game first.
local function beastNames()
    local names, from = {}, 'GameManager.NPC'
    local npc = GameManager and rawget(GameManager, 'NPC')
    if type(npc) == 'table' then
        for name, entry in pairs(npc) do
            if type(entry) == 'table' and entry.TailedBeast then names[tostring(name)] = true end
        end
    end
    if next(names) == nil then
        from = 'the 1695 dump (GameManager.NPC unreadable)'
        for name in pairs(FALLBACK_BEASTS) do names[name] = true end
    end
    return names, from
end

-- The NPC name of a model, the way the game reads it (gm L11046).
local function npcNameOf(model)
    local settings = model:FindFirstChild('Settings')
    local value = settings and settings:FindFirstChild('NPCName')
    if value and value:IsA('StringValue') and value.Value ~= '' then return value.Value end
    return model.Name
end

local function rootOf(model)
    if model:IsA('BasePart') then return model end
    return model:FindFirstChild('HumanoidRootPart')
        or model:FindFirstChildWhichIsA('BasePart', true)
end

-- Every beast model in this server, with where it is and how healthy it is.
local function beastsHere()
    local names = beastNames()
    local found = {}
    for _, inst in ipairs(workspace:GetChildren()) do
        local ok = pcall(function()
            if inst:IsA('Model') or inst:IsA('BasePart') then
                local name = npcNameOf(inst)
                if names[name] then
                    local part = rootOf(inst)
                    local hum = inst:FindFirstChildOfClass('Humanoid')
                    found[#found + 1] = {
                        model = inst,
                        name = name,
                        part = part,
                        position = part and part.Position or nil,
                        health = hum and hum.Health or nil,
                        maxHealth = hum and hum.MaxHealth or nil,
                    }
                end
            end
        end)
        if not ok then trail('sniper: a workspace child could not be read') end
    end
    return found
end

-- The area name the game would show for a position, out of GameManager.Locations
-- when it carries one, otherwise the nearest named arena part.
local ARENA_PARTS = { 'Shukaku Arena', 'Matatabi Arena' }
local function areaNear(position)
    if not position then return '' end
    local best, bestDist = '', math.huge
    for _, name in ipairs(ARENA_PARTS) do
        local part = workspace:FindFirstChild(name)
        if part and part:IsA('BasePart') then
            local d = (part.Position - position).Magnitude
            if d < bestDist then best, bestDist = name, d end
        end
    end
    if bestDist < 1200 then return best end
    local v = lookup('v')
    if type(v) == 'table' and type(rawget(v, 'currentLocation')) == 'string' then
        return v.currentLocation
    end
    return ''
end

-- ---------------------------------------------------------------
--  HTTP, as a ladder: executors spell this several different ways
-- ---------------------------------------------------------------
local function httpMethods()
    local out = {}
    local req, reqName = requestFunction()
    if type(req) == 'function' then
        out[#out + 1] = { name = reqName or 'request', run = function(url)
            local res = req({ Url = url, Method = 'GET' })
            if type(res) ~= 'table' then return nil, 'no response table' end
            if res.StatusCode and res.StatusCode >= 400 then return nil, 'status ' .. tostring(res.StatusCode) end
            return res.Body, nil
        end }
    end
    out[#out + 1] = { name = 'game:HttpGet', run = function(url)
        return game:HttpGet(url, true), nil
    end }
    return out
end

-- Fetches a URL through whichever method works, recording each in the ledger.
-- Returns body, methodName, reason.
local function httpGet(url)
    local methods = httpMethods()
    local lastWhy = 'no http method on this executor'
    for _, method in ipairs(methods) do
        local ok, body, why = pcall(method.run, url)
        if ok and type(body) == 'string' and body ~= '' then
            record('http', method.name, true, 'answered ' .. tostring(#body) .. ' bytes')
            return body, method.name, nil
        end
        lastWhy = (not ok and tostring(body)) or why or 'empty answer'
        record('http', method.name, false, lastWhy)
    end
    return nil, nil, lastWhy
end

local function httpPost(url, bodyTable)
    local req, reqName = requestFunction()
    if type(req) ~= 'function' then
        record('http', 'post', false, 'no request function found')
        return false, 'no request function found under request, http_request, syn.request, http.request, fluxus.request or krnl.request'
    end
    local okJson, body = pcall(function() return HttpService:JSONEncode(bodyTable) end)
    if not okJson then
        record('http', 'post', false, 'encode failed')
        return false, 'could not encode the message'
    end
    local ok, res = pcall(req, {
        Url = url,
        Method = 'POST',
        Headers = { ['Content-Type'] = 'application/json' },
        Body = body,
    })
    if not ok then
        record('http', 'post', false, tostring(res))
        return false, tostring(res)
    end
    local status = type(res) == 'table' and (res.StatusCode or res.status_code) or nil
    local good = status == nil or (status >= 200 and status < 300)
    local detail = string.format('%s -> status %s', tostring(reqName), tostring(status))
    record('http', 'post', good, detail)
    if good then return true, 'sent through ' .. tostring(reqName) end
    local answer = type(res) == 'table' and tostring(res.Body or ''):sub(1, 120) or ''
    return false, detail .. (answer ~= '' and (' ' .. answer) or '')
end

-- ---------------------------------------------------------------
--  where we have been, kept on disk so a teleport does not lose it
-- ---------------------------------------------------------------
local VISITED_FILE = 'Yazu/bloodlines_sniper.json'
local store = { visited = {}, hunting = false, checked = 0, hopped = 0, startedAt = 0,
                finds = {}, sinceList = 0 }

local function storeSave()
    if type(writefile) ~= 'function' then return false end
    pcall(function()
        if type(isfolder) == 'function' and type(makefolder) == 'function' and not isfolder('Yazu') then
            makefolder('Yazu')
        end
    end)
    local payload = {
        visited = store.visited,
        hunting = store.hunting,
        checked = store.checked,
        hopped = store.hopped,
        startedAt = store.startedAt,
        finds = store.finds,
        sinceList = store.sinceList,
        savedAt = os.time(),
    }
    local okJson, body = pcall(function() return HttpService:JSONEncode(payload) end)
    if not okJson then return false end
    return (pcall(writefile, VISITED_FILE, body))
end

local function storeLoad()
    if type(readfile) ~= 'function' or type(isfile) ~= 'function' or not isfile(VISITED_FILE) then return false end
    local okRead, body = pcall(readfile, VISITED_FILE)
    if not okRead then return false end
    local okJson, decoded = pcall(function() return HttpService:JSONDecode(body) end)
    if not okJson or type(decoded) ~= 'table' then return false end
    store.visited = type(decoded.visited) == 'table' and decoded.visited or {}
    store.hunting = decoded.hunting == true
    store.checked = tonumber(decoded.checked) or 0
    store.hopped = tonumber(decoded.hopped) or 0
    store.startedAt = tonumber(decoded.startedAt) or 0
    store.finds = type(decoded.finds) == 'table' and decoded.finds or {}
    store.sinceList = tonumber(decoded.sinceList) or 0
    return true
end

-- Declared here because the Found tab's buttons are built above the code
-- that fills the list, and a button must capture the local, not a global.
local postList, refreshFinds

-- ---------------------------------------------------------------
--  UI
-- ---------------------------------------------------------------
-- Hunting and joining go on Tailed Beasts; the webhook alert goes on the
-- Webhooks page with the other webhook settings, so there is one place that
-- answers "where do my Discord messages come from".
local HuntGrp    = (Tabs.blBeasts or Tab):AddLeftGroupbox('Tailed Beasts')
local JoinGrp    = (Tabs.blBeasts or Tab):AddRightGroupbox('Join a Server')
local AlertGrp   = (Tabs.blWebhooks or Tab):AddLeftGroupbox('Beast Alerts')

HuntGrp:AddLabel('Finds a beast by joining servers and looking', true)
local BeastStatus = HuntGrp:AddLabel('checking this server...', true)
HuntGrp:AddToggle('BLS_Hunt', { Text = 'Tailed Beasts', Default = false,
    -- Checks this server, then keeps moving through the server list, reporting
    -- every beast it finds to the webhook and to the list below. It does not
    -- park you anywhere unless the toggle under it says to.
    Tooltip = 'Hop servers looking for tailed beasts' })
HuntGrp:AddToggle('BLS_JoinOnFind', { Text = 'Stay When Found', Default = false,
    -- Off: it reports the find and carries on scanning. On: the scan stops in
    -- the first server where a beast is up and leaves you there.
    Tooltip = 'Stay in the server where a beast is up' })
HuntGrp:AddSlider('BLS_ScanLimit', { Text = 'Servers Per Run', Default = 0, Min = 0, Max = 200, Rounding = 0 })
HuntGrp:AddDropdown('BLS_Order', { Text = 'Try servers', Default = 'Fullest first',
    Values = { 'Fullest first', 'Emptiest first', 'Random' },
    Tooltip = 'A beast draws a crowd, so the fullest joinable servers are tried first by default.' })
HuntGrp:AddSlider('BLS_SettleSeconds', { Text = 'Look For This Long', Default = 6, Min = 2, Max = 30, Rounding = 0,
    Tooltip = 'How long to let the world replicate before deciding a server has no beast.' })
HuntGrp:AddSlider('BLS_RevisitMinutes', { Text = 'Do Not Revisit For', Default = 25, Min = 1, Max = 240, Rounding = 0 })
HuntGrp:AddToggle('BLS_SweepArenas', { Text = 'Walk the arenas before giving up', Default = false,
    -- Teleports to the arena parts and looks there, in case the beast model had
    -- not replicated. Uses the movement exploits, so it carries their risk.
    Tooltip = 'Teleport to the arena to check' })
local HuntStatus = HuntGrp:AddLabel('idle', true)
local PoolStatus = HuntGrp:AddLabel('', true)

-- Left over from the tabbox this page used to be. SniperBox stopped existing
-- when the tabboxes went and this line errored the whole sniper file on load.
local ListGrp = (Tabs.blBeasts or Tab):AddRightGroupbox('Found')
ListGrp:AddLabel('What the scan has found', true)
local ListBody = ListGrp:AddLabel('nothing found yet', true)
ListGrp:AddDropdown('BLS_FoundPick', { Text = 'Join one of these', Default = 1, Values = { 'nothing found yet' } })
ListGrp:AddSlider('BLS_FindKeepMinutes', { Text = 'Forget a find after (min)', Default = 20, Min = 2, Max = 180, Rounding = 0 })
ListGrp:AddSlider('BLS_ListEvery', { Text = 'Post The List Every', Default = 5, Min = 0, Max = 25, Rounding = 0 })

ListGrp:AddButton({ Text = 'Join the one picked above', Func = function()
    local label = Options.BLS_FoundPick.Value
    local row = nil
    for _, r in ipairs(store.finds) do
        if Pure.findLabel(r) == label then row = r end
    end
    if not row then
        Library:Notify(#store.finds > 0
            and 'That pick is no longer in the list - pick again, or use Join the newest find'
            or 'Nothing found yet', 8)
        return
    end
    local ok, err = pcall(function()
        TeleportService:TeleportToPlaceInstance(PLACE_ID, row.jobId, LocalPlayer)
    end)
    record('sniper', 'join from the list', ok, ok and row.beast or tostring(err))
    if not ok then Library:Notify('Teleport refused: ' .. tostring(err), 8) end
end })
ListGrp:AddButton({ Text = 'Join the newest find', Func = function()
    local row = store.finds[1]
    if not row then
        Library:Notify('Nothing found yet', 6)
        return
    end
    local ok, err = pcall(function()
        TeleportService:TeleportToPlaceInstance(PLACE_ID, row.jobId, LocalPlayer)
    end)
    record('sniper', 'join the newest find', ok, ok and row.beast or tostring(err))
    if not ok then Library:Notify('Teleport refused: ' .. tostring(err), 8) end
end })
ListGrp:AddButton({ Text = 'Post the whole list now', Func = function()
    local ok = postList('asked for')
    Library:Notify(ok and 'List posted' or 'List post failed; see the Alert tab', 8)
end })
ListGrp:AddButton({ Text = 'Copy the list', Func = function()
    if type(setclipboard) ~= 'function' then
        Library:Notify('setclipboard missing on this executor', 6)
        return
    end
    local lines = {}
    for _, row in ipairs(store.finds) do
        lines[#lines + 1] = string.format('%s%s %d/%d %s', row.beast,
            row.area ~= '' and (' at ' .. row.area) or '', row.playing, row.maxPlayers, row.jobId)
    end
    pcall(setclipboard, #lines > 0 and table.concat(lines, '\n') or 'nothing found yet')
    Library:Notify(string.format('Copied %d find(s)', #lines), 6)
end })
ListGrp:AddButton({ Text = 'Clear the list', Func = function()
    store.finds = {}
    store.sinceList = 0
    storeSave()
    refreshFinds()
end })

JoinGrp:AddLabel('Join a server by its Job ID', true)
JoinGrp:AddInput('BLS_JobId', { Default = '', Text = 'Job ID', Placeholder = 'paste the whole message if you like',
    Tooltip = 'Takes a bare Job ID, a share link, or a whole pasted Discord message - the first UUID in it is used.' })
local JoinStatus = JoinGrp:AddLabel('nothing pasted', true)

AlertGrp:AddLabel('Tell yourself when a beast is found', true)
-- NO WEBHOOK URL LIVES IN THIS REPO. 2026-12-30: the hard-coded one was
-- scraped out of the public repository by a bot within two days of being
-- pushed and used to spam the server it pointed at. A webhook URL is a
-- password that anyone holding it can post with, and raw.githubusercontent
-- serves this file to the whole internet.
--
-- The URL is read from the executor's own workspace instead, so it stays on
-- the machine that uses it. Put it in Yazu/webhook.txt, one line, nothing
-- else, or paste it into the box below and it is saved there.
local WEBHOOK_FILE = 'Yazu/webhook.txt'

local function savedWebhook()
    if type(readfile) ~= 'function' or type(isfile) ~= 'function' then return '' end
    local okF, exists = pcall(isfile, WEBHOOK_FILE)
    if not okF or not exists then return '' end
    local okR, text = pcall(readfile, WEBHOOK_FILE)
    if not okR or type(text) ~= 'string' then return '' end
    return text:match('^%s*(.-)%s*$') or ''
end

local function rememberWebhook(url)
    if type(writefile) ~= 'function' then return end
    pcall(writefile, WEBHOOK_FILE, type(url) == 'string' and url or '')
end

local DEFAULT_WEBHOOK = savedWebhook()
AlertGrp:AddToggle('BLS_Webhook', { Text = 'Beast Alerts', Default = DEFAULT_WEBHOOK ~= '',
    Tooltip = 'Posts the beast, the area, the player count and the Job ID to the webhook below as soon as one is found.' })
AlertGrp:AddInput('BLS_WebhookUrl', { Default = DEFAULT_WEBHOOK, Text = 'Webhook URL', Finished = true,
    Placeholder = 'paste yours once, it is saved to Yazu/webhook.txt',
    Tooltip = 'Press Enter after pasting. It is kept in your executor workspace, never in the repo.',
    Callback = function(v)
        rememberWebhook(type(v) == 'string' and (v:match('^%s*(.-)%s*$') or '') or '')
    end })
AlertGrp:AddToggle('BLS_CopyJobId', { Text = 'Copy The Job ID', Default = true })
AlertGrp:AddToggle('BLS_BeastEsp', { Text = 'Mark The Beast', Default = true })
local AlertStatus = AlertGrp:AddLabel('', true)

-- ---------------------------------------------------------------
--  what is in this server, checked every second
-- ---------------------------------------------------------------
local hunt = { running = false, checked = 0, hopped = 0, pool = 0, step = 'idle', found = nil }
local marks = {}

local function clearMarks()
    for model, mark in pairs(marks) do
        pcall(function() mark:Destroy() end)
        marks[model] = nil
    end
end
onCleanup(clearMarks)

local function markBeast(entry)
    if marks[entry.model] or not entry.part then return end
    local ok = pcall(function()
        local hl = Instance.new('Highlight')
        hl.Name = 'YazuBeast'
        hl.FillColor = Color3.fromRGB(255, 90, 60)
        hl.OutlineColor = Color3.fromRGB(255, 220, 120)
        hl.FillTransparency = 0.6
        hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
        hl.Adornee = entry.model
        hl.Parent = entry.model
        marks[entry.model] = hl
    end)
    if not ok then trail('sniper: could not mark the beast model') end
end

local lastSeen = nil

local function describeBeasts(list)
    if #list == 0 then return 'no tailed beast in this server' end
    local parts = {}
    for _, entry in ipairs(list) do
        local hp = ''
        if entry.health and entry.maxHealth and entry.maxHealth > 0 then
            hp = string.format(' %d%%', math.floor(entry.health / entry.maxHealth * 100 + 0.5))
        end
        local where = areaNear(entry.position)
        local dist = ''
        local char = LocalPlayer.Character
        local root = char and char:FindFirstChild('HumanoidRootPart')
        if root and entry.position then
            dist = string.format(' %d studs', math.floor((root.Position - entry.position).Magnitude))
        end
        parts[#parts + 1] = string.format('%s%s%s%s', entry.name, hp,
            where ~= '' and (' at ' .. where) or '', dist)
    end
    return table.concat(parts, '\n')
end

-- One post per beast per server. The heartbeat pass calls this through
-- checkHere, and a beast stands around for a while.
local posted = {}
function postList(reason)
    local url = Options.BLS_WebhookUrl.Value
    if type(url) ~= 'string' or not string.find(url, '^https://') then
        setLabel(AlertStatus, 'the webhook URL is empty or does not start with https://')
        return false
    end
    local rows = Pure.pruneFinds(store.finds, os.time(), Options.BLS_FindKeepMinutes.Value * 60)
    store.finds = rows
    local ok, why = httpPost(url, Pure.listEmbed(rows, 10, PLACE_ID))
    setLabel(AlertStatus, ok and ('posted the list (' .. tostring(reason) .. ')')
        or ('list post failed: ' .. tostring(why)))
    return ok
end

-- Refreshes the Found tab and the dropdown you can join from.
function refreshFinds()
    store.finds = Pure.pruneFinds(store.finds, os.time(), Options.BLS_FindKeepMinutes.Value * 60)
    local lines, values = {}, {}
    for _, row in ipairs(store.finds) do
        local label = Pure.findLabel(row)
        lines[#lines + 1] = label
        values[#values + 1] = label
    end
    setLabel(ListBody, #lines > 0 and table.concat(lines, '\n') or 'nothing found yet')
    if #values == 0 then values[1] = 'nothing found yet' end
    pcall(function() Options.BLS_FoundPick:SetValues(values) end)
end

local function announce(entry)
    local jobId = tostring(game.JobId)
    local where = areaNear(entry.position)
    local playing, maxPlayers = #Players:GetPlayers(), Players.MaxPlayers
    if Toggles.BLS_CopyJobId.Value and type(setclipboard) == 'function' then
        pcall(setclipboard, jobId)
    end
    Library:Notify(string.format('%s is in this server%s. Job ID copied.', entry.name,
        where ~= '' and (' at ' .. where) or ''), 12)

    -- the list, which is what the scan is for
    local rows, isNew = Pure.addFind(store.finds, entry.name, where, jobId, playing, maxPlayers, os.time(), 40)
    store.finds = rows
    refreshFinds()

    local postKey = jobId .. '/' .. entry.name
    if Toggles.BLS_Webhook.Value and not posted[postKey] then
        posted[postKey] = true
        local url = Options.BLS_WebhookUrl.Value
        if type(url) ~= 'string' or not string.find(url, '^https://') then
            setLabel(AlertStatus, 'the webhook URL is empty or does not start with https://')
        else
            local payload = Pure.beastEmbed(entry.name, where, jobId, playing, maxPlayers, PLACE_ID)
            local ok, why = httpPost(url, payload)
            setLabel(AlertStatus, ok and 'posted to the webhook' or ('webhook failed: ' .. tostring(why)))
        end
        -- and the whole list, every so many finds
        if isNew then
            store.sinceList = store.sinceList + 1
            local every = Options.BLS_ListEvery.Value
            if every > 0 and store.sinceList >= every then
                store.sinceList = 0
                postList('every ' .. tostring(every) .. ' finds')
            end
        end
    end
    storeSave()
    record('sniper', 'beast found', true, entry.name .. (where ~= '' and (' at ' .. where) or ''))
end

local function checkHere()
    local list = beastsHere()
    setLabel(BeastStatus, describeBeasts(list))
    if Toggles.BLS_BeastEsp.Value then
        for _, entry in ipairs(list) do markBeast(entry) end
    else
        clearMarks()
    end
    if #list > 0 then
        local first = list[1]
        if lastSeen ~= first.name then
            lastSeen = first.name
            announce(first)
        end
        return first
    end
    lastSeen = nil
    return nil
end

-- ---------------------------------------------------------------
--  the hunt
-- ---------------------------------------------------------------
local SERVER_URL = 'https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=Desc&limit=100'

-- One page of the public server list. Returns the array and the next cursor.
local function fetchServers(cursor)
    local url = string.format(SERVER_URL, PLACE_ID)
    if cursor and cursor ~= '' then url = url .. '&cursor=' .. cursor end
    local body, method, why = httpGet(url)
    if not body then return nil, nil, why end
    local okJson, decoded = pcall(function() return HttpService:JSONDecode(body) end)
    if not okJson or type(decoded) ~= 'table' or type(decoded.data) ~= 'table' then
        return nil, nil, 'the server list did not come back as JSON'
    end
    trail(string.format('sniper: server list page of %d through %s', #decoded.data, tostring(method)))
    return decoded.data, decoded.nextPageCursor, nil
end

-- Walks the arena parts, for the case where a beast exists but had not
-- replicated. Uses the hub's own travel when it is there, and nothing else.
local function sweepArenas()
    local travel = State.BloodlinesTravel
    if type(travel) ~= 'function' then
        record('sniper', 'arena sweep', false, 'features/bloodlines.lua did not share a travel function')
        return nil
    end
    -- the arena parts first (where the beast stands), then the exact reward
    -- room coordinates Zero Hub recorded (where its drops land once it dies).
    for _, name in ipairs(ARENA_PARTS) do
        local part = workspace:FindFirstChild(name)
        if part and part:IsA('BasePart') then
            hunt.step = 'walking to ' .. name
            setLabel(HuntStatus, Pure.huntLine(hunt))
            local ok = pcall(travel, 'sniper', CFrame.new(part.Position + Vector3.new(0, 8, 0)))
            record('sniper', 'arena sweep', ok and true or false, ok and ('reached ' .. name) or 'travel refused')
            task.wait(1.5)
            local found = checkHere()
            if found then return found end
        end
    end
    local data = State.BloodlinesData
    if type(data) == 'table' and type(data.RewardRooms) == 'table' then
        for _, beast in ipairs({ 'Shukaku', 'Isobu', 'Matatabi' }) do
            local room = data.rewardRoomFor and data.rewardRoomFor(beast) or data.RewardRooms[beast]
            if typeof(room) == 'Vector3' then
                hunt.step = 'walking to ' .. beast .. ' reward room'
                setLabel(HuntStatus, Pure.huntLine(hunt))
                local ok = pcall(travel, 'sniper', CFrame.new(room + Vector3.new(0, 8, 0)))
                record('sniper', 'reward room', ok and true or false,
                    ok and ('reached ' .. beast .. ' reward room (Zero Hub coord, unverified)') or 'travel refused')
                task.wait(1.5)
                local found = checkHere()
                if found then return found end
            end
        end
    end
    return nil
end

local function hopTo(entry)
    store.visited[string.lower(entry.id)] = os.time()
    store.hopped = store.hopped + 1
    store.hunting = true
    storeSave()
    hunt.hopped = store.hopped
    hunt.step = string.format('joining %s (%s/%s)', string.sub(entry.id, 1, 8),
        tostring(entry.playing), tostring(entry.maxPlayers))
    setLabel(HuntStatus, Pure.huntLine(hunt))
    local ok, err = pcall(function()
        TeleportService:TeleportToPlaceInstance(PLACE_ID, entry.id, LocalPlayer)
    end)
    record('sniper', 'TeleportToPlaceInstance', ok, ok and 'sent' or tostring(err))
    if not ok then
        Library:Notify('Teleport refused: ' .. tostring(err), 8)
        return false
    end
    return true
end

local huntRun = 0
local function startHunt()
    huntRun = huntRun + 1
    local mine = huntRun
    task.spawn(function()
        hunt.running = true
        hunt.found = nil
        store.hunting = true
        store.startedAt = store.startedAt > 0 and store.startedAt or os.time()
        storeSave()

        -- this server first: it may already be the one
        hunt.step = 'looking here'
        setLabel(HuntStatus, Pure.huntLine(hunt))
        local settle = Options.BLS_SettleSeconds.Value
        local waited = 0
        local found = nil
        while waited < settle and mine == huntRun and Toggles.BLS_Hunt.Value do
            found = checkHere()
            if found then break end
            task.wait(0.5)
            waited = waited + 0.5
        end
        if not found and Toggles.BLS_SweepArenas.Value and mine == huntRun and Toggles.BLS_Hunt.Value then
            found = sweepArenas()
        end
        store.checked = store.checked + 1
        hunt.checked = store.checked
        storeSave()
        if found then
            hunt.found = found.name
            if Toggles.BLS_JoinOnFind.Value then
                -- asked to stay: the scan ends here, in this server
                hunt.running = false
                hunt.step = 'stayed where ' .. found.name .. ' is'
                store.hunting = false
                storeSave()
                setLabel(HuntStatus, Pure.huntLine(hunt))
                pcall(function() Toggles.BLS_Hunt:SetValue(false) end)
                return
            end
            -- the normal case: it is written down and posted, and the scan carries on
            hunt.finds = (hunt.finds or 0) + 1
            hunt.step = string.format('found %s here, carrying on', found.name)
            setLabel(HuntStatus, Pure.huntLine(hunt))
            task.wait(1)
        end
        if mine ~= huntRun or not Toggles.BLS_Hunt.Value then
            hunt.running = false
            setLabel(HuntStatus, Pure.huntLine(hunt))
            return
        end

        local limit = Options.BLS_ScanLimit.Value
        if limit > 0 and store.checked >= limit then
            hunt.running = false
            hunt.step = string.format('checked %d servers, which is the limit', store.checked)
            store.hunting = false
            storeSave()
            setLabel(HuntStatus, Pure.huntLine(hunt))
            if Toggles.BLS_Webhook.Value then postList('end of the run') end
            pcall(function() Toggles.BLS_Hunt:SetValue(false) end)
            return
        end

        -- on to the next server
        local skipSeconds = Options.BLS_RevisitMinutes.Value * 60
        store.visited = Pure.pruneVisited(store.visited, os.time(), math.max(skipSeconds, 3600))
        local cursor, pages = nil, 0
        while mine == huntRun and Toggles.BLS_Hunt.Value and pages < 6 do
            hunt.step = 'reading the server list'
            setLabel(HuntStatus, Pure.huntLine(hunt))
            local list, nextCursor, why = fetchServers(cursor)
            pages = pages + 1
            if not list then
                hunt.running = false
                hunt.step = 'server list unavailable: ' .. tostring(why)
                setLabel(HuntStatus, Pure.huntLine(hunt))
                Library:Notify('Could not read the server list: ' .. tostring(why), 10)
                pcall(function() Toggles.BLS_Hunt:SetValue(false) end)
                return
            end
            local mode = Options.BLS_Order.Value
            local wanted = (mode == 'Emptiest first' and 'emptiest')
                or (mode == 'Random' and 'random') or 'fullest'
            local entry, pool = Pure.pickServer(list, game.JobId, store.visited, os.time(),
                skipSeconds, wanted, math.random())
            hunt.pool = pool
            setLabel(PoolStatus, string.format('%d server(s) worth trying on this page', pool))
            if entry then
                hopTo(entry)
                return      -- the teleport ends this session; the hunt resumes on the other side
            end
            cursor = nextCursor
            if not cursor or cursor == '' then break end
        end
        hunt.running = false
        hunt.step = 'every server in the list has been tried recently'
        store.hunting = false
        storeSave()
        setLabel(HuntStatus, Pure.huntLine(hunt))
        if Toggles.BLS_Webhook.Value then postList('end of the sweep') end
        Library:Notify('No server left to try. Lower "do not revisit" or wait a few minutes.', 10)
        pcall(function() Toggles.BLS_Hunt:SetValue(false) end)
    end)
end

Toggles.BLS_Hunt:OnChanged(function()
    if Toggles.BLS_Hunt.Value then
        startHunt()
    else
        huntRun = huntRun + 1
        hunt.running = false
        hunt.step = 'stopped'
        store.hunting = false
        storeSave()
        setLabel(HuntStatus, Pure.huntLine(hunt))
    end
end)

HuntGrp:AddButton({ Text = 'Check this server now', Func = function()
    local found = checkHere()
    Library:Notify(found and (found.name .. ' is here') or 'No tailed beast in this server', 6)
end })
HuntGrp:AddButton({ Text = 'Forget where it has been', Func = function()
    store.visited = {}
    storeSave()
    setLabel(PoolStatus, 'visited list cleared')
end })

-- ---------------------------------------------------------------
--  join by job id
-- ---------------------------------------------------------------
local function joinJobId(text)
    local jobId = Pure.parseJobId(text)
    if not jobId then
        setLabel(JoinStatus, 'no Job ID in that text')
        Library:Notify('No Job ID found in that text', 6)
        return false
    end
    local place = Pure.parsePlaceId(text)
    if place and place ~= PLACE_ID then
        setLabel(JoinStatus, string.format('that link is for place %d, not Bloodlines', place))
        Library:Notify('That link is for another game', 8)
        return false
    end
    if string.lower(tostring(jobId)) == string.lower(tostring(game.JobId)) then
        setLabel(JoinStatus, 'you are already in that server')
        return false
    end
    setLabel(JoinStatus, 'joining ' .. jobId)
    local ok, err = pcall(function()
        TeleportService:TeleportToPlaceInstance(PLACE_ID, jobId, LocalPlayer)
    end)
    record('sniper', 'join by job id', ok, ok and 'sent' or tostring(err))
    if not ok then
        setLabel(JoinStatus, 'teleport refused: ' .. tostring(err))
        Library:Notify('Teleport refused: ' .. tostring(err), 8)
        return false
    end
    return true
end

JoinGrp:AddButton({ Text = 'Join', Func = function() joinJobId(Options.BLS_JobId.Value) end })
JoinGrp:AddButton({ Text = 'Join from clipboard', Func = function()
    local getter = lookup('getclipboard') or lookup('toclipboard') or lookup('getclipboardtext')
    if type(getter) ~= 'function' then
        setLabel(JoinStatus, 'this executor cannot read the clipboard; paste into the box instead')
        record('sniper', 'getclipboard', false, 'not on this executor')
        return
    end
    local ok, text = pcall(getter)
    record('sniper', 'getclipboard', ok, ok and 'read' or tostring(text))
    if not ok then
        setLabel(JoinStatus, 'clipboard read failed')
        return
    end
    joinJobId(text)
end })
JoinGrp:AddButton({ Text = 'Copy this server\'s Job ID', Func = function()
    if type(setclipboard) ~= 'function' then
        setLabel(JoinStatus, 'setclipboard missing on this executor')
        return
    end
    pcall(setclipboard, tostring(game.JobId))
    setLabel(JoinStatus, 'copied ' .. tostring(game.JobId))
end })
JoinGrp:AddButton({ Text = 'Rejoin this server', Func = function()
    local ok, err = pcall(function()
        TeleportService:TeleportToPlaceInstance(PLACE_ID, game.JobId, LocalPlayer)
    end)
    if not ok then setLabel(JoinStatus, 'rejoin refused: ' .. tostring(err)) end
end })

AlertGrp:AddButton({ Text = 'What this executor has for HTTP', Func = function()
    local names = { 'request', 'http_request', 'syn.request', 'http.request', 'fluxus.request', 'krnl.request' }
    local have = {}
    for _, name in ipairs(names) do
        local holder, field = string.match(name, '(%w+)%.(%w+)')
        local fn
        if holder then
            local tbl = lookup(holder)
            fn = type(tbl) == 'table' and tbl[field] or nil
        else
            fn = lookup(name)
        end
        if type(fn) == 'function' then have[#have + 1] = name end
    end
    local chosen = select(2, requestFunction())
    local text = (#have > 0 and ('found: ' .. table.concat(have, ', ')) or 'found none of them')
        .. '  |  using: ' .. tostring(chosen or 'nothing')
    setLabel(AlertStatus, text)
    Library:Notify(text, 12)
end })
AlertGrp:AddButton({ Text = 'Test the webhook', Func = function()
    local url = Options.BLS_WebhookUrl.Value
    if type(url) ~= 'string' or not string.find(url, '^https://') then
        setLabel(AlertStatus, 'put the webhook URL in first')
        return
    end
    local payload = Pure.beastEmbed('Test', 'nowhere', tostring(game.JobId),
        #Players:GetPlayers(), Players.MaxPlayers, PLACE_ID)
    local ok, why = httpPost(url, payload)
    setLabel(AlertStatus, ok and 'posted' or ('failed: ' .. tostring(why)))
    Library:Notify(ok and 'Webhook posted' or ('Webhook failed: ' .. tostring(why)), 8)
end })

Options.BLS_JobId:OnChanged(function()
    local jobId = Pure.parseJobId(Options.BLS_JobId.Value)
    setLabel(JoinStatus, jobId and ('ready: ' .. jobId) or 'no Job ID in that text')
end)

-- ---------------------------------------------------------------
--  the one pass: beast state and the status lines, once a second
-- ---------------------------------------------------------------
do
    local since = 0
    connect(RunService.Heartbeat, function(dt)
        since = since + dt
        if since < 1 then return end
        since = 0
        local ok, err = pcall(function()
            checkHere()
            setLabel(HuntStatus, Pure.huntLine(hunt))
        end)
        if not ok then trail('sniper pass failed: ' .. tostring(err)) end
    end)
end

-- Picks the hunt back up after a teleport, when the file says one was running.
task.spawn(function()
    storeLoad()
    hunt.checked, hunt.hopped = store.checked, store.hopped
    local beast = checkHere()
    if beast and Toggles.BLS_JoinOnFind.Value then
        store.hunting = false
        storeSave()
        return
    end
    refreshFinds()
    if store.hunting then
        setLabel(HuntStatus, 'picking the hunt back up after the teleport')
        task.wait(2)
        pcall(function() Toggles.BLS_Hunt:SetValue(true) end)
    end
end)

Library:Notify('Tailed Beast Sniper loaded. It knows ' .. (function()
    local n = 0
    for _ in pairs(beastNames()) do n = n + 1 end
    return tostring(n)
end)() .. ' beast names from the game itself.', 6)

end
