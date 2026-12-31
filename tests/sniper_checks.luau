
-- The webhook URL is no longer in the repo: the sniper reads it from the
-- executor's own workspace at load. Seed the stub filesystem before the file
-- runs, or there is nothing for it to read and the post checks below cannot
-- fire. This is also the check on the new read path -- if it breaks, the
-- default lands empty and the assert two lines under the load catches it.
local FAKE_WEBHOOK = 'https://discord.com/api/webhooks/000000000000000000/stub-not-a-real-token'
FILES['Yazu/webhook.txt'] = FAKE_WEBHOOK .. '\n'

print('== sniper load ==')
local sniper = (function()
--[[SRC]]
end)()
local oks, errs = xpcall(sniper, function(e) return tostring(e) .. "\n" .. debug.traceback() end,
    State, Tabs, Services, Library)
print('  load ok      : ' .. tostring(oks) .. (oks and '' or ('  err: ' .. tostring(errs))))
assert(oks, 'the sniper file threw while loading')
for _, id in ipairs({ 'BLS_Hunt', 'BLS_SweepArenas', 'BLS_Webhook', 'BLS_CopyJobId', 'BLS_BeastEsp' }) do
    assert(Toggles[id], 'missing toggle ' .. id)
end
-- It read the workspace file, trimmed the newline, and turned the alert on
-- because there is somewhere to post. An empty box here means the read path
-- is broken, which would look exactly like "the webhook silently stopped".
print('  webhook from : ' .. tostring(Options.BLS_WebhookUrl and Options.BLS_WebhookUrl.Value))
assert(Options.BLS_WebhookUrl and Options.BLS_WebhookUrl.Value == FAKE_WEBHOOK,
    'the sniper did not read Yazu/webhook.txt into the webhook box')
assert(Toggles.BLS_Webhook.Value == true,
    'a webhook was on disk and the alert toggle still came up off')
print('  beast names  : ' .. tostring(NOTIFIES[#NOTIFIES]))
assert(tostring(NOTIFIES[#NOTIFIES]):find('4 beast names'), 'it did not read the four names out of GameManager')

print('== nothing here ==')
RUN(70)
local beastLine = nil
for _, t in ipairs(BUILT.labels) do
    if type(t) == 'string' and (t:find('no tailed beast') or t:find('Isobu')) then beastLine = t end
end
print('  status       : ' .. tostring(beastLine))
assert(beastLine and beastLine:find('no tailed beast'), 'an empty server should say so')

print('== a beast spawns ==')
HTTP_LOG = {}
BEAST.model.Parent = workspace
RUN(70)
local found = nil
for _, t in ipairs(BUILT.labels) do
    if type(t) == 'string' and t:find('Isobu') and t:find('studs') then found = t end
end
print('  status       : ' .. tostring(found))
assert(found and found:find('100%%') and found:find('Shukaku Arena'), 'the beast, its health and its area must be named')
assert(BEAST.model:FindFirstChildOfClass('Highlight'), 'the beast was not marked')
print('  clipboard    : ' .. tostring(CLIPBOARD))
assert(CLIPBOARD == tostring(game.JobId), 'the job id was not copied')
local posts = 0
for _, h in ipairs(HTTP_LOG) do if h.method == 'POST' then posts = posts + 1 end end
print('  webhook posts: ' .. posts)
assert(posts == 1, 'exactly one webhook post per beast per server')
local body = nil
for _, h in ipairs(HTTP_LOG) do if h.method == 'POST' then body = h.body end end
-- plain find: a job id is full of dashes, which are pattern characters
assert(body:find('Isobu', 1, true) and body:find(tostring(game.JobId), 1, true),
    'the post carries the beast and the job id')
RUN(70)
local posts2 = 0
for _, h in ipairs(HTTP_LOG) do if h.method == 'POST' then posts2 = posts2 + 1 end end
assert(posts2 == 1, 'it must not repost the same beast over and over')

print('== it finds the request function where the executor put it ==')
-- the stub keeps `request` in getgenv only, which is what Wave and Potassium
-- do and what the old rawget check could not see
assert(rawget(getfenv(), 'request') == nil, 'the stub must not expose request as a plain global')
BUILT.buttons['What this executor has for HTTP']()
local httpLine = nil
for _, t in ipairs(BUILT.labels) do
    if type(t) == 'string' and t:find('using: ') then httpLine = t end
end
print('  http report  : ' .. tostring(httpLine))
assert(httpLine and httpLine:find('using: request'), 'it did not find the request function in getgenv')
BUILT.buttons['Test the webhook']()
local testPosts = 0
for _, h in ipairs(HTTP_LOG) do if h.method == 'POST' then testPosts = testPosts + 1 end end
assert(testPosts >= 1, 'the webhook test did not post')
local alertLine = nil
for _, t in ipairs(BUILT.labels) do
    if type(t) == 'string' and (t:find('posted') or t:find('failed')) then alertLine = t end
end
print('  webhook test : ' .. tostring(alertLine))
assert(alertLine and alertLine:find('posted'), 'the webhook test reported a failure')

print('== join by job id ==')
TELEPORTS = {}
Options.BLS_JobId:SetValue('Job ID `2af635f3-e448-41a8-992a-e4dec10ff034` Zero Hub')
BUILT.buttons['Join']()
print('  teleport     : ' .. tostring(TELEPORTS[1] and TELEPORTS[1].job))
assert(TELEPORTS[1] and TELEPORTS[1].job == '2af635f3-e448-41a8-992a-e4dec10ff034', 'the job id out of the message was used')
assert(TELEPORTS[1].place == 10266164381, 'it joined the right place')
TELEPORTS = {}
Options.BLS_JobId:SetValue('https://www.roblox.com/games/123456/Other?jobId=2af635f3-e448-41a8-992a-e4dec10ff034')
BUILT.buttons['Join']()
print('  other game   : ' .. tostring(#TELEPORTS) .. ' teleport(s)')
assert(#TELEPORTS == 0, 'a link for another game must be refused')
CLIPBOARD = 'c1a66cd0-7d12-49c8-8d87-9b5a73b98a42'
BUILT.buttons['Join from clipboard']()
print('  clipboard    : ' .. tostring(TELEPORTS[1] and TELEPORTS[1].job))
assert(TELEPORTS[1] and TELEPORTS[1].job == 'c1a66cd0-7d12-49c8-8d87-9b5a73b98a42', 'the clipboard job id was not used')

print('== it keeps scanning after a find ==')
-- the default: a find is written down and posted, and the scan carries on
assert(Toggles.BLS_JoinOnFind.Value == false, 'staying put must be the opt-in')
local listLine = nil
for _, t in ipairs(BUILT.labels) do
    if type(t) == 'string' and t:find('Isobu') and t:find('/20') then listLine = t end
end
print('  found list   : ' .. tostring(listLine))
assert(listLine, 'the find did not reach the Found tab')
assert(FILES['Yazu/bloodlines_sniper.json']:find('Isobu'), 'the find was not written to disk')
BUILT.buttons['Post the whole list now']()
local listPosts = 0
for _, h in ipairs(HTTP_LOG) do
    if h.method == 'POST' and tostring(h.body):find('Tailed beasts up') then listPosts = listPosts + 1 end
end
print('  list posts   : ' .. listPosts)
assert(listPosts == 1, 'the whole list was not posted when asked')
TELEPORTS = {}
BUILT.buttons['Join the newest find']()
print('  join newest  : ' .. tostring(TELEPORTS[1] and TELEPORTS[1].job))
assert(TELEPORTS[1] and TELEPORTS[1].job == tostring(game.JobId), 'joining the newest find must teleport to its server')
TELEPORTS = {}
Options.BLS_FoundPick:SetValue(listLine)
BUILT.buttons['Join the one picked above']()
print('  join picked  : ' .. tostring(TELEPORTS[1] and TELEPORTS[1].job))
assert(TELEPORTS[1] and TELEPORTS[1].job == tostring(game.JobId), 'joining the picked find must teleport to its server')
TELEPORTS = {}
Options.BLS_FoundPick:SetValue('a label that is no longer in the list')
BUILT.buttons['Join the one picked above']()
assert(#TELEPORTS == 0, 'a stale pick must not teleport anywhere')
BUILT.buttons['Copy the list']()
print('  copied       : ' .. tostring(CLIPBOARD):sub(1, 60))
assert(tostring(CLIPBOARD):find('Isobu'), 'the list was not copied')

print('== the hunt hops ==')
BEAST.model.Parent = nil
RUN(70)
TELEPORTS = {}
SERVER_PAGE = '{"data":[' ..
    '{"id":"11111111-1111-1111-1111-111111111111","playing":3,"maxPlayers":20},' ..
    '{"id":"22222222-2222-2222-2222-222222222222","playing":19,"maxPlayers":20},' ..
    '{"id":"33333333-3333-3333-3333-333333333333","playing":20,"maxPlayers":20}' ..
    '],"nextPageCursor":null}'
Options.BLS_SettleSeconds:SetValue(2)
Toggles.BLS_Hunt:SetValue(true)
local ran = 0
while #SPAWNED > 0 and ran < 6 do
    local fn = table.remove(SPAWNED, 1)
    ran = ran + 1
    local ok, err = pcall(fn)
    if not ok then print('  hunt threw   : ' .. tostring(err)) end
end
print('  hopped to    : ' .. tostring(TELEPORTS[1] and TELEPORTS[1].job))
assert(TELEPORTS[1], 'the hunt did not teleport anywhere')
assert(TELEPORTS[1].job == '22222222-2222-2222-2222-222222222222', 'the fullest joinable server should be tried first')
assert(Toggles.BLS_Hunt.Value == true, 'the scan must still be running after a hop')
local asked = nil
for _, h in ipairs(HTTP_LOG) do if h.method == 'GET' then asked = h.url end end
print('  asked        : ' .. tostring(asked))
assert(asked and asked:find('10266164381') and asked:find('servers/Public'), 'it did not read the public server list')
assert(FILES['Yazu/bloodlines_sniper.json'], 'where it has been was not saved')
assert(FILES['Yazu/bloodlines_sniper.json']:find('22222222'), 'the server it hopped to was not written down')

print('== a find does not park you, unless asked ==')
-- beast up, scanning: it must report and move on
BEAST.model.Parent = workspace
RUN(70)
TELEPORTS = {}
Toggles.BLS_JoinOnFind:SetValue(false)
Options.BLS_SettleSeconds:SetValue(2)
Toggles.BLS_Hunt:SetValue(true)
local ran2 = 0
while #SPAWNED > 0 and ran2 < 6 do
    local fn = table.remove(SPAWNED, 1)
    ran2 = ran2 + 1
    pcall(fn)
end
print('  scanning     : hopped ' .. tostring(#TELEPORTS) .. ', toggle still ' .. tostring(Toggles.BLS_Hunt.Value))
assert(#TELEPORTS == 1, 'with a beast here and scanning on, it must still move to the next server')

-- same again with the stay toggle on
TELEPORTS = {}
SPAWNED = {}
Toggles.BLS_Hunt:SetValue(false)
Toggles.BLS_JoinOnFind:SetValue(true)
Toggles.BLS_Hunt:SetValue(true)
local ran3 = 0
while #SPAWNED > 0 and ran3 < 6 do
    local fn = table.remove(SPAWNED, 1)
    ran3 = ran3 + 1
    pcall(fn)
end
local stayLine = nil
for _, t in ipairs(BUILT.labels) do
    if type(t) == 'string' and t:find('stopped here') then stayLine = t end
end
print('  staying      : hopped ' .. tostring(#TELEPORTS) .. '  |  ' .. tostring(stayLine))
assert(#TELEPORTS == 0, 'told to stay, it must not teleport')
assert(Toggles.BLS_Hunt.Value == false, 'the scan switches itself off when it stays')
assert(stayLine, 'it did not say it stopped where the beast is')
BEAST.model.Parent = nil
Toggles.BLS_JoinOnFind:SetValue(false)

print('== throws: ' .. #WARNS .. ' warnings ==')
for _, w in ipairs(WARNS) do print('   warn: ' .. w) end
print('sniper sweep clean')
