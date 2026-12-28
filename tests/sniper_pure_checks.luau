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
-- ==== checks ====
assert(Pure.parseJobId('2af635f3-e448-41a8-992a-e4dec10ff034') == '2af635f3-e448-41a8-992a-e4dec10ff034', 'a bare job id')
assert(Pure.parseJobId('Job ID\n`df858b45-6b50-4e5b-8002-c5d4a2e06707`\nZero Hub') == 'df858b45-6b50-4e5b-8002-c5d4a2e06707',
    'a job id out of a pasted message')
assert(Pure.parseJobId('DF858B45-6B50-4E5B-8002-C5D4A2E06707') == 'df858b45-6b50-4e5b-8002-c5d4a2e06707', 'case is normalised')
assert(Pure.parseJobId('no uuid here') == nil, 'text with no job id')
assert(Pure.parseJobId(nil) == nil, 'nil is not a job id')
assert(Pure.parsePlaceId('https://www.roblox.com/games/10266164381/Bloodlines') == 10266164381, 'place id from a link')
assert(Pure.parsePlaceId('placeId=123&gameInstanceId=x') == 123, 'place id from a query')
assert(Pure.parsePlaceId('c1a66cd0-7d12-49c8-8d87-9b5a73b98a42') == nil, 'a bare job id carries no place id')

local now = 1000000
local visited = { ['aaaaaaaa-0000-0000-0000-000000000001'] = now - 60 }
local function server(id, playing, max) return { id = id, playing = playing, maxPlayers = max } end
assert(Pure.serverUsable(server('bbbbbbbb-0000-0000-0000-000000000002', 10, 20), 'cccc', visited, now, 600) == true, 'a joinable server is usable')
assert(Pure.serverUsable(server('bbbbbbbb-0000-0000-0000-000000000002', 20, 20), 'cccc', visited, now, 600) == false, 'a full server is not')
assert(Pure.serverUsable(server('aaaaaaaa-0000-0000-0000-000000000001', 5, 20), 'cccc', visited, now, 600) == false, 'a server visited a minute ago is not')
assert(Pure.serverUsable(server('aaaaaaaa-0000-0000-0000-000000000001', 5, 20), 'cccc', visited, now, 30) == true, 'the same one is fine once the skip has passed')
assert(Pure.serverUsable(server('CCCC', 5, 20), 'cccc', visited, now, 600) == false, 'the server we are in is skipped, whatever its case')
assert(Pure.serverUsable({ playing = 1 }, 'c', visited, now, 600) == false, 'an entry with no job id is skipped')
assert(Pure.serverUsable('nonsense', 'c', visited, now, 600) == false, 'junk is skipped')

local list = {
    server('11111111-0000-0000-0000-000000000000', 3, 20),
    server('22222222-0000-0000-0000-000000000000', 19, 20),
    server('33333333-0000-0000-0000-000000000000', 20, 20),
    server('aaaaaaaa-0000-0000-0000-000000000001', 18, 20),
}
local pick, pool = Pure.pickServer(list, 'zzzz', visited, now, 600, 'fullest', 0)
assert(pick.id:sub(1, 8) == '22222222' and pool == 2, 'fullest joinable, full and recent ones left out')
assert(Pure.pickServer(list, 'zzzz', visited, now, 600, 'emptiest', 0).id:sub(1, 8) == '11111111', 'emptiest when asked')
assert(Pure.pickServer(list, 'zzzz', visited, now, 600, 'random', 0).id:sub(1, 8) == '11111111', 'random with a roll of 0 takes the first')
assert(Pure.pickServer(list, 'zzzz', visited, now, 600, 'random', 0.99).id:sub(1, 8) == '22222222', 'random with a roll near 1 takes the last')
assert(Pure.pickServer({}, 'zzzz', visited, now, 600, 'fullest', 0) == nil, 'an empty list picks nothing')
assert(Pure.pickServer({ server('33333333-0000-0000-0000-000000000000', 20, 20) }, 'z', visited, now, 600, 'fullest', 0) == nil,
    'a page of full servers picks nothing')

local kept, dropped = Pure.pruneVisited({ a = now - 10, b = now - 5000 }, now, 600)
assert(kept.a and not kept.b and dropped == 1, 'old visits are forgotten, recent ones kept')

assert(Pure.huntLine({ running = false }) == 'idle', 'not running reads idle')
assert(Pure.huntLine({ running = true, checked = 3, hopped = 2, pool = 7, step = 'looking here' }):find('3 server'), 'the hunt line counts servers')
assert(Pure.huntLine({ found = 'Isobu' }):find('FOUND Isobu'), 'a find is reported')

local embed = Pure.beastEmbed('Three-Tailed Isobu', 'Biyo Sea', '2af635f3-e448-41a8-992a-e4dec10ff034', 17, 20, 10266164381)
assert(embed.embeds[1].title == 'Three-Tailed Isobu spawned', 'the embed titles the beast')
assert(embed.embeds[1].fields[1].value == '17/20', 'the embed carries the player count')
assert(embed.embeds[1].fields[3].value:find('2af635f3'), 'the embed carries the job id')
assert(embed.embeds[1].description:find('Biyo Sea'), 'the embed names the area')
assert(Pure.beastEmbed('Isobu', '', 'x', 1, 20, 1).embeds[1].description:find('is up%.'), 'an unknown area is left out cleanly')
-- ==== the found list ====
local rows = {}
local isNew
rows, isNew = Pure.addFind(rows, 'Isobu', 'Biyo Sea', 'AAAA-1', 17, 20, 100, 40)
assert(isNew and #rows == 1, 'the first find goes in')
rows, isNew = Pure.addFind(rows, 'Isobu', 'Biyo Sea', 'aaaa-1', 18, 20, 120, 40)
assert(not isNew and #rows == 1 and rows[1].playing == 18,
    'the same beast in the same server updates the row instead of adding one')
rows, isNew = Pure.addFind(rows, 'Matatabi', 'Sand Fountain', 'BBBB-2', 19, 20, 130, 40)
assert(isNew and #rows == 2 and rows[1].beast == 'Matatabi', 'a new find goes on top')
local many = {}
for i = 1, 50 do many = Pure.addFind(many, 'Isobu', '', 'id-' .. i, 1, 20, 100 + i, 10) end
assert(#many == 10, 'the list is capped')
assert(many[1].jobId == 'id-50', 'the cap drops the oldest, not the newest')

local kept = Pure.pruneFinds({ { at = 1000, beast = 'a' }, { at = 100, beast = 'b' } }, 1200, 600)
assert(#kept == 1 and kept[1].beast == 'a', 'an old find is forgotten')

assert(Pure.findLabel(rows[1]):find('Matatabi') and Pure.findLabel(rows[1]):find('19/20'),
    'a row reads as beast, area, players and the short job id')
assert(Pure.findLabel(rows[1]):find('Sand Fountain'), 'the area is in the label')
assert(Pure.findLabel({ beast = 'Isobu', area = '', jobId = '12345678-x', playing = 1, maxPlayers = 20 })
    :find('Isobu  1/20'), 'no area leaves no gap')

local listed = Pure.listEmbed(rows, 10, 10266164381)
assert(listed.embeds[1].title == 'Tailed beasts up (2)', 'the list embed counts the finds')
assert(listed.embeds[1].description:find('Matatabi') and listed.embeds[1].description:find('AAAA-1', 1, true),
    'the list embed carries every row')
assert(Pure.listEmbed(rows, 1, 1).embeds[1].description:find('Isobu') == nil, 'the limit cuts the list')
assert(Pure.listEmbed({}, 10, 1).embeds[1].description == 'nothing found yet', 'an empty list says so')

assert(Pure.huntLine({ running = true, checked = 2, hopped = 1, finds = 3, pool = 4 }):find('3 found'),
    'the scan line counts finds')
assert(Pure.huntLine({ running = true, found = 'Isobu', checked = 1 }):find('scanning'),
    'a find while scanning does not read as stopped')
assert(Pure.huntLine({ running = false, found = 'Isobu' }):find('stopped here'),
    'a find that ended the scan reads as stopped')
print('bloodlines sniper pure checks passed')

