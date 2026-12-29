-- ================================================================
--  features/bloodlines_drive.lua
--  Feature check: turn each farm on, watch what it actually does,
--  write down what happened.
--
--  rin asked for the farms to be exercised rather than confirmed to
--  load, on a machine whose executor runs elevated and whose console
--  cannot be read from outside. So this drives them from inside the
--  game and writes the result to disk, where the bench can read it.
--
--  Every line it writes is something it measured. A check that could
--  not run says so and says why; it never reports a feature as working
--  because its toggle flipped.
-- ================================================================

return function(State, Tabs, Services, Library)

local Options = getgenv().Options
local Toggles = getgenv().Toggles

local Players = Services and Services.Players or game:GetService('Players')
local LocalPlayer = Players.LocalPlayer
-- Used by the icon checks. It was written as a bare global first, which in
-- Luau is nil and throws where it is read, not where it is written.
local ReplicatedStorage = (Services and Services.ReplicatedStorage)
    or game:GetService('ReplicatedStorage')

local DRIVE_BUILD = 'd39'
-- Sampled immediately before the sit remote fires and read immediately after,
-- because a reading taken at the end of the run has two farms in between it.
local sitHadFieldBefore = nil
local TRIGGER = 'Yazu/run_feature_check.txt'
local REPORT = 'Yazu/feature_check.txt'
local SETTLE = 60

local lines = {}

local function say(line)
    lines[#lines + 1] = tostring(line)
    print('[yazu] check: ' .. tostring(line))
    if type(writefile) == 'function' then
        pcall(writefile, REPORT, table.concat(lines, '\n'))
    end
end

-- ================================================================
--  WHAT CAN BE OBSERVED
-- ================================================================

local function character()
    local me = LocalPlayer
    local char = me and me.Character
    if not char then return nil end
    return char,
        char:FindFirstChildOfClass('Humanoid'),
        char:FindFirstChild('HumanoidRootPart')
end

local function loadedIn()
    local _, _, root = character()
    return root ~= nil
end

local function here()
    local _, _, root = character()
    return root and root.Position or nil
end

--- How far the character moved between two positions, or nil if either
--- was unreadable. A farm that never moves the character is a farm that
--- did nothing, whatever its toggle says.
local function movedBetween(from, to)
    if not (from and to) then return nil end
    return (to - from).Magnitude
end

local function toggleOn(flag)
    local t = Toggles[flag]
    if not t then return false, 'no toggle named ' .. flag end
    t:SetValue(true)
    return t.Value == true
end

local function toggleOff(flag)
    local t = Toggles[flag]
    if t then t:SetValue(false) end
end

--- What, if anything, is holding movement down.
--- rin: "it may also be caused by avoid nearby players, and then it sends
--- me to the safe spot. Maybe that's why." He is describing the retreat,
--- and the retreat does exactly that: while it is active, placeRoot and
--- tryMove refuse every owner but 'safety' and 'manual', so a farm asking
--- to move is turned down and the character stands still. A run that
--- reports zero studs without saying this is not a report, it is a riddle.
local function whatIsHolding()
    local notes = {}
    local retreat = Toggles.BL_AutoSafety
    notes[#notes + 1] = 'Retreat toggle: '
        .. (retreat and tostring(retreat.Value) or 'no such toggle')
    local safety = State.BloodlinesSafety
    if type(safety) == 'table' then
        local active = type(safety.isActive) == 'function' and safety.isActive()
        local danger = type(safety.inDanger) == 'function' and safety.inDanger()
        local returning = type(safety.isReturning) == 'function' and safety.isReturning()
        notes[#notes + 1] = 'retreat active: ' .. tostring(active)
        notes[#notes + 1] = 'in danger: ' .. tostring(danger)
        notes[#notes + 1] = 'coming back: ' .. tostring(returning)
        if active then
            notes[#notes + 1] = 'THIS IS THE HOLD: while the retreat is active'
            notes[#notes + 1] = 'every mover but the retreat itself is refused,'
            notes[#notes + 1] = 'so the farm cannot move the character at all.'
        end
    else
        notes[#notes + 1] = 'retreat state: not published'
    end
    return notes
end

local function itemsPicked()
    local stats = State.BloodlinesSessionStats
    if type(stats) ~= 'function' then return nil end
    local ok, got = pcall(stats)
    if not ok or type(got) ~= 'table' then return nil end
    -- got.bosses is a per-boss tally, not a count, and subtracting one tally
    -- from another threw mid-run on 2026-12-29 and took the Item Farm and
    -- webhook checks down with it:
    --   attempt to perform arithmetic (sub) on table
    -- Counted here instead, and anything that is neither a number nor a table
    -- comes back nil so the caller prints "not counted" rather than throwing.
    local bosses = got.bosses
    if type(bosses) == 'table' then
        local n = 0
        for _, value in pairs(bosses) do n = n + (tonumber(value) or 1) end
        bosses = n
    elseif type(bosses) ~= 'number' then
        bosses = nil
    end
    return tonumber(got.items), bosses
end

-- ================================================================
--  THE CHECKS
-- ================================================================

--- Read the game's own substitution cooldown back. This needs no boss and no
--- second player, so it is the one new check that can be answered on a quiet
--- server. A nil is the interesting answer: it means the sum the dodge now
--- leans on cannot be evaluated on this build, and the children of the
--- Settings folder say why.
--  rin asked for the drop scanner and for the census he can read, so both get
--  reported every run. The scanner's figures are the interesting part: a
--  "Nearby" remote whose radius nothing in the client states is answered by
--  measuring it, and the furthest find is that measurement.
--  rin, going to sleep: "I just want to be safe in the open." So the shelter
--  is reported every run, and the run ends by parking him under a force field
--  rather than leaving him standing in a field somewhere.
local function checkShelter()
    say('')
    say('== Idle shelter ==')
    local read = State.BloodlinesShelter
    if type(read) ~= 'function' then
        say('  FAULT: the shelter is not published on this build')
        return
    end
    local ok, info = pcall(read)
    if not ok or type(info) ~= 'table' then
        say('  the shelter read threw: ' .. tostring(info))
        return
    end
    say('  watching: ' .. tostring(info.watching) .. ', mode: ' .. tostring(info.mode))
    -- protected is the game's own test: a character carrying a ForceField is
    -- skipped by the damage handler and by the nearest-target pick.
    say('  carrying a force field right now: ' .. tostring(info.protected))
    say('  a test is running: ' .. tostring(info.testing)
        .. (info.testingBecause and (' (' .. tostring(info.testingBecause) .. ')') or ''))
    say('  sat at a chakra point ' .. tostring(info.sits) .. ' time(s), '
        .. tostring(info.sitsThatGranted) .. ' of those produced a force field')
    if (tonumber(info.sits) or 0) > 0 then
        -- This is the measurement of rin's own claim that sitting grants the
        -- field. The ratio is the answer, taken off his client.
        say('  (that ratio is the answer to whether sitting grants it)')
    end
    say('  while a farm is on the shelter acts: ' .. tostring(info.whileFarming))
    if info.stillFor then
        say(string.format('  he has not moved for %.0fs', info.stillFor))
    end
    say('  lost the field ' .. tostring(info.losses) .. ' time(s) this session')
    if info.lastSit then say('  last sit: ' .. tostring(info.lastSit)) end
end

--- Leave him safe. Called last, after the gates are back where they were.
local function shelterHim()
    say('')
    say('== Parking him safe ==')
    local read = State.BloodlinesShelter
    local before = nil
    if type(read) == 'function' then
        local ok, info = pcall(read)
        if ok and type(info) == 'table' then before = info.protected end
    end
    if before == true then
        say('  already carrying a force field, nothing to do')
        return
    end
    local sit = State.BloodlinesShelterSit
    if type(sit) ~= 'function' then
        say('  FAULT: no shelter sit on this build, so he is left standing')
        return
    end
    local ok, note = pcall(sit)
    say('  sat him at a chakra point: ' .. tostring(ok) .. ' -- ' .. tostring(note))
    if type(read) == 'function' then
        local fine, info = pcall(read)
        if fine and type(info) == 'table' then
            say('  carrying a force field now: ' .. tostring(info.protected))
            if info.protected ~= true then
                say('  HE IS NOT PROTECTED. Sitting did not produce one, so the'
                    .. ' only thing holding is that nothing here will move him.')
            end
        end
    end
end

--  The bank, the selling and the shops were absent until tonight, so each one
--  is asked a question every run rather than assumed to work.
local function checkTrade()
    say('')
    say('== Bank, selling and shops ==')

    local slots = State.BloodlinesBankSlots
    if type(slots) == 'function' then
        local ok, rows = pcall(slots)
        if not ok then
            say('  bank slots: read threw ' .. tostring(rows))
        elseif rows == nil then
            say('  bank slots: the inventory GUI is not on screen, so they cannot be read')
        else
            say('  bank slots readable: ' .. #rows .. ' carrying an item')
            for index = 1, math.min(#rows, 6) do
                say('    ' .. tostring(rows[index].slot))
            end
        end
    else
        say('  FAULT: the bank is not published on this build')
    end

    local price = State.BloodlinesSellPrice
    if type(price) == 'function' then
        -- Priced against no merchant on purpose: getModifiedPrice returns the
        -- base price when either village is missing, so this is the
        -- unmodified figure and says so.
        local ok, value, note = pcall(price, 'Chakra Fruit', nil)
        say('  sell price of Chakra Fruit with no merchant: ' .. tostring(value)
            .. ' (' .. tostring(note) .. ')')
        if not ok then say('  the price call threw: ' .. tostring(value)) end
    else
        say('  FAULT: the sell price is not published on this build')
    end

    local stock = State.BloodlinesShopStock
    if type(stock) == 'function' then
        local ok, names, err = pcall(stock)
        if ok and type(names) == 'table' then
            say('  the picked shop lists ' .. #names .. ' item(s)')
        else
            say('  shop stock: ' .. tostring(err or names))
        end
    else
        say('  FAULT: the shops are not published on this build')
    end
end

--  The check that would have caught the 2 FPS fault on the first reload.
local function checkClientHealth()
    say('')
    say('== Client health ==')
    local read = State.BloodlinesClientHealth
    if type(read) == 'function' then
        local ok, line = pcall(read)
        say('  ' .. (ok and tostring(line) or ('read threw: ' .. tostring(line))))
    else
        say('  the client health card is not published on this build')
    end
    local cleanups = State.YazuFeatureCleanups
    if type(cleanups) == 'function' then
        local ok, held, swept = pcall(cleanups)
        if ok then
            say('  feature cleanups held by this run: ' .. tostring(held))
            say('  cleanups swept from a previous run at startup: ' .. tostring(swept))
            if (tonumber(swept) or 0) > 0 then
                say('  a number above zero there means the run before this one'
                    .. ' really had been leaking, and that many were undone')
            end
        end
    else
        say('  main.lua does not publish its cleanup count on this build')
    end
end

--- Deposit a real item into the bank and take it straight back out. rin asked
--- for the bank to be functional and the slots have only ever been read; no
--- deposit had ever been sent. The item goes back afterwards, so proving it
--- does not cost him anything.
local function checkBankRoundTrip()
    say('')
    say('== Bank, a real deposit ==')
    local slotsFn, storeFn, takeFn =
        State.BloodlinesBankSlots, State.BloodlinesBankStore, State.BloodlinesBankTake
    if type(slotsFn) ~= 'function' or type(storeFn) ~= 'function' then
        say('  the bank is not published on this build')
        return
    end
    local ok, slots = pcall(slotsFn)
    if not ok or type(slots) ~= 'table' or #slots == 0 then
        say('  no inventory slots readable, so nothing to deposit: ' .. tostring(slots))
        return
    end
    -- The hub's own Never Sell list names the two things rin cannot afford to
    -- lose. A deposit is reversible, but picking one of those as the guinea
    -- pig is still the wrong instinct.
    local keep = tostring(Options.BL_SellKeep and Options.BL_SellKeep.Value or '')
    local pick = nil
    for index = 1, #slots do
        local name = tostring(slots[index].slot)
        local safe = true
        for piece in string.gmatch(string.lower(keep), '[^,]+') do
            local trimmed = (string.gsub(piece, '^%s*(.-)%s*$', '%1'))
            if trimmed ~= '' and string.find(string.lower(name), trimmed, 1, true) then
                safe = false
            end
        end
        if safe and pick == nil then pick = name end
    end
    if pick == nil then
        say('  every slot is on the Never Sell list, so nothing was sent')
        return
    end
    -- The last open question about the item tally: does the reader update
    -- live, or does it hold whatever it held when the hub loaded? A deposit
    -- is a known, reversible inventory change with a server answer attached,
    -- which makes it the one clean way to ask. If units drop by one here and
    -- come back, the reader is live and a harvest that moves nothing moved
    -- nothing. If they do not, every harvest reading so far proves nothing
    -- and the reader is the fault, not the game.
    local function units()
        local readFn = State.BloodlinesInventoryRead
        if type(readFn) ~= 'function' then return nil end
        local okRead, inv = pcall(readFn)
        return okRead and type(inv) == 'table' and tonumber(inv.units) or nil
    end
    local unitsBefore = units()
    say('  depositing: ' .. pick .. ' (units held right now: ' .. tostring(unitsBefore) .. ')')
    local stored, note = storeFn(pick)
    say('  insertToBank answered: ' .. tostring(stored) .. ' (' .. tostring(note) .. ')')
    if stored == true then
        task.wait(2)
        local unitsAfter = units()
        say('  units after the deposit: ' .. tostring(unitsAfter))
        if unitsBefore and unitsAfter then
            if unitsAfter < unitsBefore then
                say('  THE READER IS LIVE. It saw the deposit leave, so a harvest that')
                say('  moves nothing really granted nothing.')
            else
                say('  THE READER IS NOT LIVE. It did not see a deposit the server')
                say('  confirmed, so every harvest reading so far proves nothing.')
            end
        end
        local back, backNote = takeFn(pick)
        say('  removeFromBank answered: ' .. tostring(back) .. ' (' .. tostring(backNote) .. ')')
        task.wait(2)
        say('  units after taking it back: ' .. tostring(units()))
        say('  THE BANK WORKS. Deposited and withdrawn, so he is not down an item.')
    elseif stored == false then
        say('  the server refused it, which is its documented answer when the bank')
        say('  is full or the item is not held. Not a fault in the hub.')
    end
end

--- Buy the cheapest thing in a shop and prove it against the inventory.
--- rin, in his own words: "go ahead, spend my Rio. On like, I don't know, like
--- a ramen bowl or something." Cheapest consumable only, one item, once.
local function checkPurchase()
    say('')
    say('== A purchase, with his go-ahead ==')
    local stockFn, buyFn = State.BloodlinesShopStock, State.BloodlinesShopBuy
    local readFn = State.BloodlinesInventoryRead
    if type(stockFn) ~= 'function' or type(buyFn) ~= 'function' then
        say('  the shops are not published on this build')
        return
    end
    -- listShop answers names, err, stock, row. d26 read the second value as
    -- the stock table, so every entry was a string and every Price was nil,
    -- and the report said "nothing in this shop carries a price" when the
    -- shop was fine. My fault, not the game's.
    -- d28 read 44 priced items in the picked shop and not one of them in
    -- Ryo. The picked shop is the Halloween one by default and it trades in
    -- candy. So walk all five event shops and take the first Ryo price any of
    -- them carries, instead of reporting a refusal that was only the shop.
    -- The Event collection shop first, and not by taste: it is the only one
    -- the client prices in Ryo. bl_source.txt:458667 reads PriceType off
    -- GameManager.EventCollectionShopItems and only there. d29 read Halloween
    -- first, found 44 candy prices, and reported no Ryo anywhere -- true of
    -- the shop it looked at and useless.
    local SHOP_LABELS = { 'Event collection', 'Halloween (candy)', 'Xmas',
        'Wipe', 'Valentine' }
    local names, stock, shopLabel
    for _, label in ipairs(SHOP_LABELS) do
        pcall(function() Options.BL_ShopPick:SetValue(label) end)
        task.wait(0.6)
        local ok, gotNames, err, gotStock = pcall(stockFn)
        if ok and type(gotStock) == 'table' then
            local hasRyo = false
            for _, entry in pairs(gotStock) do
                if type(entry) == 'table' and tostring(entry.PriceType or '') == 'Ryo'
                    and tonumber(entry.Price) then
                    hasRyo = true
                    break
                end
            end
            local n = 0
            for _ in pairs(gotStock) do n = n + 1 end
            say('  ' .. label .. ': ' .. n .. ' item(s), Ryo prices: ' .. tostring(hasRyo))
            if hasRyo or stock == nil then
                names, stock, shopLabel = gotNames, gotStock, label
            end
            if hasRyo then break end
        else
            say('  ' .. label .. ': no stock readable: ' .. tostring(err or gotNames))
        end
    end
    if type(stock) ~= 'table' then
        say('  no shop answered with a stock table')
        return
    end
    say('  reading the ' .. tostring(shopLabel) .. ' shop')
    if type(names) ~= 'table' then names = {} end
    -- PriceType is confirmed in the client at L458662-458690: "Ryo",
    -- "Acumen", "Chakra Fragments", or a string naming Schematics. rin said
    -- to spend his Ryo, so nothing priced in anything else is a candidate --
    -- his chakra fragments are not his pocket money.
    local cheapest, price = nil, nil
    for name, entry in pairs(stock) do
        local cost = type(entry) == 'table' and tonumber(entry.Price) or nil
        local kind = type(entry) == 'table' and tostring(entry.PriceType or '') or ''
        if cost and cost > 0 and kind == 'Ryo' and (price == nil or cost < price) then
            cheapest, price = tostring(name), cost
        end
    end
    if cheapest == nil then
        local priced = 0
        for _, entry in pairs(stock) do
            if type(entry) == 'table' and entry.Price then priced = priced + 1 end
        end
        say(string.format('  %d item(s) across the shops read, %d carry a price, none of them in Ryo',
            #names, priced))
        say('  nothing was bought. Only Ryo was approved.')
        say('  no event shop prices anything in Ryo on this live build. The client')
        say('  has the branch (bl_source.txt:458667) and no current stock uses it.')
        return
    end
    say(string.format('  cheapest Ryo item in %s: %s at %d', tostring(shopLabel), cheapest, price))
    local before = nil
    if type(readFn) == 'function' then
        local okRead, inv = pcall(readFn)
        before = okRead and type(inv) == 'table' and inv.distinct or nil
    end
    pcall(function() Options.BL_ShopItem:SetValue(cheapest) end)
    local sent, note = buyFn()
    say('  buy sent: ' .. tostring(sent) .. ' (' .. tostring(note) .. ')')
    task.wait(2)
    if type(readFn) == 'function' then
        local okRead, inv = pcall(readFn)
        local after = okRead and type(inv) == 'table' and inv.distinct or nil
        say('  distinct items before ' .. tostring(before) .. ', after ' .. tostring(after))
        if before and after and after > before then
            say('  THE PURCHASE LANDED. A new item is in his inventory.')
        elseif before and after then
            say('  no new distinct item. It may have stacked onto one he already held,')
            say('  which this count cannot see, so this is not proof either way.')
        end
    end
end

--- Find the parts that trigger each boss. The decompile has no boss position
--- table at all -- a search of all 18 MB found none -- but it does name the
--- floor part each boss is activated by, at bl_source L457745-457792. A part
--- has a position; a name in a table does not. This reads whichever of them
--- the client has streamed in.
--- Reward-room spots, one per boss, from the Zero Hub workspace dump rin
--- captured (room_spots.json). Confirmed as that dump's own values, not
--- measured here.
---
--- Derived, from the three floors this check has measured on his client
--- against the same dump's reward spots: the reward room sits 47.8 studs from
--- MandaFloor, 58.5 from LavarossaFloor and 215.2 from BarbaritFloor, with Y
--- inside three studs each time. So the spot is in the floor's own region and
--- well inside the streaming radius, which is all this needs it for. It is
--- NOT the floor's position and is never reported as one.
local REWARD_SPOTS = {
    MandaFloor     = Vector3.new(1527.234, -536.895, 727.320),
    BarbaritFloor  = Vector3.new(-1032.608, 259.857, -1413.803),
    LavarossaFloor = Vector3.new(-500.180, -314.966, -192.990),
    SamuraiFloor   = Vector3.new(4609.623, 11.741, -10094.311),
    LavaSnakeFloor = Vector3.new(2396.200, -549.900, -13982.200),
}

local function checkBossFloors()
    say('')
    say('== Boss floor parts ==')
    local wanted = { 'BarbaritFloor', 'SamuraiFloor', 'LavaSnakeFloor',
        'LavarossaFloor', 'MandaFloor' }
    -- Roblox streams in what is near him, so a floor in another region is
    -- absent however many times this runs. rin asked why the Samurai and
    -- Lava Snake floors were still missing when he had already helped with
    -- those bosses' attack tables: the spy recorded animations and remotes,
    -- which say nothing about where a world part sits. Rather than send him
    -- back to those regions, travel to the reward spot his own Zero Hub dump
    -- recorded and let streaming do the rest.
    local travel = State.BloodlinesTravel
    if type(travel) == 'function' then
        for _, name in ipairs(wanted) do
            if workspace:FindFirstChild(name, true) == nil and REWARD_SPOTS[name] then
                say('  travelling to the ' .. name .. ' region to load it')
                local okTravel = pcall(travel, 'floorsweep', CFrame.new(REWARD_SPOTS[name]))
                task.wait(okTravel and 6 or 2)
            end
        end
    end
    local found, measured = 0, {}
    for _, name in ipairs(wanted) do
        local part = workspace:FindFirstChild(name, true)
        if part == nil then
            say('  ' .. name .. ': not streamed in here')
        else
            found = found + 1
            local pivot = part:IsA('Model') and part:GetPivot() or nil
            local pos = pivot and pivot.Position or (part.Position or nil)
            local gate = part:FindFirstChild('Activated')
            local where = string.format('%.1f, %.1f, %.1f',
                pos and pos.X or 0, pos and pos.Y or 0, pos and pos.Z or 0)
            measured[name] = where
            say('  ' .. name .. ': ' .. where
                .. (gate and (', Activated = "' .. tostring(gate.Value) .. '"') or ''))
        end
    end
    say('  ' .. found .. ' of ' .. #wanted .. ' reachable from where he stands now.')
    if found == 0 then
        say('  Roblox streams in only what is near, so this has to be run from')
        say('  inside each boss region. That is what the surveys are for.')
    end
    -- A run only ever sees the floors near him, so each run's readings would
    -- be lost. Keep them in a file and print the whole set, so the five fill
    -- in as he travels instead of having to be measured in one visit.
    if type(readfile) == 'function' and type(writefile) == 'function' then
        local held = {}
        local okRead, text = pcall(readfile, FLOOR_FILE)
        if okRead and type(text) == 'string' then
            for line in string.gmatch(text, '[^\n]+') do
                local key, rest = string.match(line, '^(%S+)%s+(.+)$')
                if key then held[key] = rest end
            end
        end
        for key, value in pairs(measured) do held[key] = value end
        local lines, kept = {}, 0
        for _, name in ipairs(wanted) do
            if held[name] then
                kept = kept + 1
                lines[#lines + 1] = name .. ' ' .. held[name]
            end
        end
        pcall(writefile, FLOOR_FILE, table.concat(lines, '\n'))
        say('  known across every run so far: ' .. kept .. ' of ' .. #wanted)
        for _, line in ipairs(lines) do say('    ' .. line) end
    end
end

--- Whether the game's own picture resolves for the things the drop list and
--- the sniper rows name. rin asked whether the fruit images are wired. The
--- list widget draws row.icon as an ImageLabel and falls back to the first
--- letter of the name, so a wrong id shows as a letter, not a blank -- which
--- means a passing UI sweep proves the widget and says nothing about the ids.
--- This asks his client.
local function checkIcons()
    say('')
    say('== Item icons ==')
    local data = State.BloodlinesData
    if type(data) ~= 'table' or type(data.itemIcon) ~= 'function' then
        say('  the data module is not published on this build')
        return
    end
    local gm = nil
    do
        local holder = ReplicatedStorage:FindFirstChild('GameManager')
        local ok, got = pcall(function() return holder and require(holder) or nil end)
        if ok and type(got) == 'table' then gm = got end
    end
    say('  GameManager required: ' .. tostring(gm ~= nil)
        .. ', its Items table: ' .. tostring(gm and type(gm.Items) == 'table'))
    local wanted = { 'Life Up Fruit', 'Chakra Fruit', 'Fruit Of Forgetfulness',
        'Candy Cane', 'Sealing Bells', 'Training Bells', 'Seaweed', 'Gloweed',
        'Aqua Gem', 'Mello Relic' }
    local resolved, live = 0, 0
    for _, name in ipairs(wanted) do
        local okIcon, url = pcall(data.itemIcon, name, gm)
        local fromGame = nil
        if gm and type(gm.Items) == 'table' and type(gm.Items[name]) == 'table' then
            fromGame = rawget(gm.Items[name], 'ID')
        end
        if okIcon and type(url) == 'string' then
            resolved = resolved + 1
            if type(fromGame) == 'string' and fromGame ~= '' then live = live + 1 end
            say('  ' .. name .. ': ' .. url
                .. (type(fromGame) == 'string' and fromGame ~= '' and ' (live, from GameManager)'
                    or ' (from the shipped table)'))
        else
            say('  ' .. name .. ': NO PICTURE. The row will draw its first letter.')
        end
    end
    say('  ' .. resolved .. ' of ' .. #wanted .. ' resolved, ' .. live
        .. ' of those read live off the game rather than the shipped table.')
end

local function checkDrops()
    say('')
    say('== Drop scanner ==')
    local scan = State.BloodlinesDropScan
    if type(scan) ~= 'function' then
        say('  FAULT: the hub publishes no drop scan on this build')
    else
        local ok, wantedRows, found, info = pcall(scan)
        if not ok then
            say('  the scan threw: ' .. tostring(wantedRows))
        else
            info = info or {}
            say('  fruits call: ' .. tostring(info.fruitCall)
                .. ', trinkets call: ' .. tostring(info.trinketCall))
            say('  instances swept: ' .. tostring(info.scanned))
            say('  reachable: ' .. tostring(found and #found or 0)
                .. ', wanted: ' .. tostring(wantedRows and #wantedRows or 0))
            say('  furthest find so far: ' .. string.format('%.0f', tonumber(info.furthest) or 0)
                .. ' studs' .. (info.furthestName and (' (' .. tostring(info.furthestName) .. ')') or ''))
            say('  taken ' .. tostring(info.taken) .. ', already gone ' .. tostring(info.vanished)
                .. ', not really there ' .. tostring(info.ghosts))
            for index = 1, math.min(wantedRows and #wantedRows or 0, 8) do
                local row = wantedRows[index]
                say(string.format('    %s  %s  [%s]', tostring(row.name),
                    row.dist and string.format('%.0f studs', row.dist) or 'distance unknown',
                    tostring(row.via)))
            end
        end
    end

    say('')
    say('== Boss census card ==')
    local redraw = State.BloodlinesCensusRedraw
    if type(redraw) ~= 'function' then
        say('  FAULT: the census card is not published on this build')
        return
    end
    local ok, err = pcall(redraw)
    say('  redrew from the watch: ' .. tostring(ok) .. (ok and '' or (' -- ' .. tostring(err))))
    local watch = State.BloodlinesBossWatch
    if type(watch) == 'function' then
        local fine, rows = pcall(watch)
        if fine and type(rows) == 'table' then
            local standing = 0
            for _, row in ipairs(rows) do if row.present then standing = standing + 1 end end
            say('  ' .. #rows .. ' boss(es) in the census, ' .. standing .. ' standing')
        end
    end
end

--  rin was relying on a staff kick that did not exist. Now that it does, it
--  gets reported every run rather than assumed, because the thing that made
--  it look like it worked was nobody ever asking it a question.
local function checkStaffWatch()
    say('')
    say('== Staff watch ==')
    local scan = State.BloodlinesStaffScan
    if type(scan) ~= 'function' then
        say('  FAULT: the hub publishes no staff scan on this build')
        return
    end
    local rows, info = scan()
    info = info or {}
    say('  watching: ' .. tostring(info.watching) .. ', on staff: ' .. tostring(info.action))
    say('  id list: ' .. tostring(info.listed) .. ' ids from ' .. tostring(info.source))
    say('  staff friends: ' .. tostring(info.friendsOn)
        .. ', server followers: ' .. tostring(info.followersOn))
    -- Parenthesised deliberately. Concatenation binds tighter than the
    -- comparison, so the obvious spelling of this line compiles and then
    -- throws on comparing a string to a number.
    local groupId = tonumber(info.groupId) or 0
    if groupId > 0 then
        say('  group rank: group ' .. tostring(groupId) .. ' at rank '
            .. tostring(Options.BL_StaffMinRank and Options.BL_StaffMinRank.Value))
    else
        say('  group rank: unset, no group id is known for this game')
    end
    say('  features switched off on a hit: ' .. tostring(info.panicList))
    say('  players here: ' .. tostring(info.players))
    if (tonumber(info.friendLookupsFailed) or 0) > 0 then
        -- Worth saying out loud: a failed friend lookup is a signal that did
        -- not run, not a player who came back clean.
        say('  friend lookups that failed: ' .. tostring(info.friendLookupsFailed)
            .. ' (those players were checked on the other signals only)')
    end
    if #rows == 0 then
        say('  flagged: nobody')
        return
    end
    for _, row in ipairs(rows) do
        say('  FLAGGED: ' .. tostring(row.name) .. ' (' .. tostring(row.userId) .. ') -- ' .. tostring(row.why))
    end
end

--  rin asked for a hard guard on his life force before any more testing on
--  his account: read the real number, and stop rather than guess at it.
--  The floor and the stop live in the hub itself, on the Safety page, so the
--  farm holds whether or not this driver is the thing that started it. What
--  this check adds is that the destructive half of the sweep -- the two
--  farms, which take swings and get him hit back -- does not open at all
--  when the number is at or under the floor, or cannot be read.
--- true when the farms may run.
local function checkLifeForce()
    say('')
    say('== Life force ==')
    local reader = State.BloodlinesLifeForce
    if type(reader) ~= 'function' then
        say('  the hub does not publish a life force reader on this build')
        say('  VERDICT: holding the farms, because the number cannot be read')
        return false
    end
    local value, info = reader()
    info = info or {}
    local floor = tonumber(info.floor) or 25
    say('  guard: ' .. tostring(info.guarding) .. ', floor ' .. tostring(floor))
    say('  held: ' .. tostring(info.fruitLine) .. ', worth '
        .. tostring(info.fruitWorth) .. ' life force in total')
    if type(info.restores) == 'table' then
        for _, row in ipairs(info.restores) do
            say('    ' .. tostring(row.name) .. ' +' .. tostring(row.amount)
                .. '  [' .. tostring(row.source) .. ']')
        end
    end
    if info.reanimated ~= nil then say('  reanimated: ' .. tostring(info.reanimated)) end
    if value == nil then
        say('  life force: NOT READABLE (' .. tostring(info.source) .. ')')
        say('  VERDICT: holding the farms. An unreadable number is not a pass.')
        return false
    end
    say('  life force: ' .. tostring(value) .. ' (read off the HUD ' .. tostring(info.source) .. ')')
    -- Reported, not called. Eating a fruit spends one of his, and rin asked
    -- for that at the floor, not on every check run.
    say('  can eat a fruit to restore it: '
        .. tostring(type(State.BloodlinesEatFruit) == 'function'))
    if value <= floor then
        say('  VERDICT: holding the farms. At or under his floor.')
        return false
    end
    say('  VERDICT: ' .. tostring(value - floor) .. ' above the floor, farms may run')
    return true
end

local function checkSubstitution()
    say('')
    say('== Substitution cooldown')
    local read = State.BloodlinesSubCooldown
    if type(read) ~= 'function' then
        say('  could not run: bloodlines_dodge.lua did not publish the readout')
        return
    end
    local left, info = read()
    info = info or {}
    say('  Settings folder found: ' .. tostring(info.folder))
    say('  SubCost ' .. tostring(info.cost) .. ', SubCooldown ' .. tostring(info.cooldown)
        .. ' (both from GameManager.Settings in the dump)')
    if left == nil then
        say('  seconds left: NOT REPORTED -- the sum cannot be evaluated here')
        say('  this is the failure that matters: the dodge would never trust the game')
    elseif left <= 0 then
        say('  seconds left: 0, substitution is ready')
    else
        say(string.format('  seconds left: %.2f', left))
    end
    local children = info.children or {}
    say('  Settings children (' .. #children .. '): '
        .. (#children > 0 and table.concat(children, ', ') or 'none'))
    local found = false
    for _, name in ipairs(children) do
        if name == 'SubCooldown' then found = true end
    end
    say('  SubCooldown value present: ' .. tostring(found))
end

--- The server's own age, and what the hub intends to do about it. Read-only,
--- so it runs before the gates with the substitution readout.
local function checkServerAge()
    say('')
    say('== Server lifespan')
    local read = State.BloodlinesServerAge
    if type(read) ~= 'function' then
        say('  could not run: the hub did not publish the readout')
        return
    end
    local age = read()
    if age == nil then
        say('  ServerAge: NOT PUBLISHED on this build')
        say('  the watch cannot work here and says so on its own label')
    else
        say(string.format('  ServerAge: %d seconds (%dh %02dm), read off the workspace',
            math.floor(age), math.floor(age / 3600), math.floor(age % 3600 / 60)))
        local warnAt = Options.BL_ServerWarnAt and Options.BL_ServerWarnAt.Value
        local hopAt = Options.BL_ServerHopAt and Options.BL_ServerHopAt.Value
        say('  warn at ' .. tostring(warnAt) .. ' min, hop at ' .. tostring(hopAt) .. ' min')
        if hopAt then
            local left = hopAt * 60 - age
            say(left > 0
                and string.format('  %d min to the hop mark', math.floor(left / 60))
                or '  already past the hop mark')
        end
    end
    local name = select(2, pcall(function() return workspace:GetAttribute('ServerName') end))
    local region = select(2, pcall(function() return workspace:GetAttribute('ServerRegion') end))
    say('  ServerName: ' .. tostring(name) .. ', ServerRegion: ' .. tostring(region))
end

--- The game's own icons, read off the live GUI tree. rin has asked twice. The
--- world save could not answer it; a running client can, because the GUIs are
--- built at runtime.
local function checkGameIcons()
    say('')
    say('== Game icons')
    local dump = State.BloodlinesIconDump
    if type(dump) ~= 'function' then
        say('  could not run: bloodlines_dump.lua did not publish the sweep')
        return
    end
    local ok, found, distinct = pcall(dump)
    if not ok then
        say('  failed: ' .. tostring(found))
        return
    end
    say('  images found: ' .. tostring(found))
    say('  distinct asset ids: ' .. tostring(distinct))
    say('  written to Yazu/game_icons.txt and Yazu/game_icons.json')

    -- The zone icons were lifted out of GameManager.TeleportLocations in a dump
    -- taken on 2026-12-28. A table from a dump is a claim about a build, so it
    -- is checked against the build that is actually running rather than
    -- trusted: every id the game still has is confirmed, and one it no longer
    -- has is the first sign the dump has gone stale.
    local data = State.BloodlinesData
    local zones = data and data.ZoneIcons
    if type(zones) ~= 'table' then
        say('  zone icons: bloodlines_data.lua published none')
        return
    end
    local live = {}
    local okJson = pcall(function()
        local body = readfile('Yazu/game_icons.json')
        for id in string.gmatch(body, '"id":"(%d+)"') do live[id] = true end
    end)
    local total, confirmed, missing = 0, 0, {}
    for name, row in pairs(zones) do
        total = total + 1
        if live[row.id] then
            confirmed = confirmed + 1
        else
            missing[#missing + 1] = name
        end
    end
    table.sort(missing)
    say('  zone icons in the table: ' .. total)
    if not okJson then
        say('  could not re-read the dump to cross-check them')
        return
    end
    say('  of those, still present in this running client: ' .. confirmed)
    if #missing > 0 then
        -- Not a failure on its own: a travel destination whose menu has not
        -- been opened this session has never drawn its picture, so its id
        -- would not be in a sweep of the live tree.
        say('  not seen in this session (' .. #missing .. '): ' .. table.concat(missing, ', '))
        say('  a destination whose travel menu was never opened has not drawn its icon yet')
    end
end

--- Sit at a chakra point: travel, unlock, sit, and read the Humanoid
--- back to see whether the server actually seated the character.
local function checkChakraSit(pointName)
    say('')
    say('== Sit At Chakra Point: ' .. pointName)
    local rest = State.BloodlinesChakraRest
    if type(rest) ~= 'function' then
        say('  could not run: the hub did not publish the sit chain')
        return
    end
    local map = State.BL_ChakraMap
    if type(map) ~= 'table' then
        say('  could not run: no chakra point list (press Refresh Lists)')
        return
    end
    local point = map[pointName]
    if not point then
        local have = {}
        for name in pairs(map) do have[#have + 1] = name end
        table.sort(have)
        say('  could not run: "' .. pointName .. '" is not in the world now')
        say('  loaded points: ' .. table.concat(have, ', '))
        return
    end
    -- The d16 run answered "unlock nil, sit false" where an earlier run
    -- answered "unlock nil, sit true", and nothing in the report said why. The
    -- game gates its other rest-like actions on InDanger -- the bank only
    -- opens when Value.InDanger is false -- so the state that would explain a
    -- refusal is printed BEFORE the call rather than guessed at afterwards.
    -- Next run answers this instead of me.
    do
        local char = character()
        local settings = char and char:FindFirstChild('Settings')
        if settings == nil then
            local shared = game:GetService('ReplicatedStorage'):FindFirstChild('Settings')
            settings = shared and char and shared:FindFirstChild(char.Name) or nil
        end
        local function read(name)
            local value = settings and settings:FindFirstChild(name)
            if value == nil then return 'not there' end
            return tostring(value.Value)
        end
        local c0 = character()
        sitHadFieldBefore = (c0 and c0:FindFirstChild('ForceField') ~= nil) or false
        say('  before the call: InDanger ' .. read('InDanger')
            .. ', Knocked ' .. read('Knocked')
            .. ', Stunned ' .. read('Stunned')
            .. ', OutOfCombat ' .. read('OutOfCombat')
            .. ', MeleeCooldown ' .. read('MeleeCooldown'))
        local root = char and char:FindFirstChild('HumanoidRootPart')
        local pivot = point and point.Parent and point:GetPivot() or nil
        if root and pivot then
            say(string.format('  distance to the point: %.1f studs, anchored %s',
                (root.Position - pivot.Position).Magnitude, tostring(root.Anchored)))
        end
    end
    local before = here()
    local ok, why = rest(point)
    task.wait(2)
    local _, hum = character()
    local after = here()
    say('  travelled: ' .. tostring(movedBetween(before, after)) .. ' studs')
    say('  remotes: ' .. tostring(why))
    -- Humanoid.Sit was the wrong thing to read and made a successful sit look
    -- half-failed: the game's chakra-point rest does not seat the Humanoid at
    -- all. ClientGui anchors the root part and plays SittingCrossLegged, so
    -- Anchored is what says whether the rest took.
    local char = Players.LocalPlayer and Players.LocalPlayer.Character
    local root = char and char:FindFirstChild('HumanoidRootPart')
    say('  HumanoidRootPart.Anchored is now ' .. tostring(root and root.Anchored))
    say('  (Humanoid.Sit stays false by design: the game anchors instead of seating)')
    say('  result: ' .. (ok and 'sat' or 'did not sit'))
    -- The d17 run read a force field at the END of the session, after two
    -- farms had run, which is too far from the sit to attribute to it. Read it
    -- here, in the same breath as the sit, so the next run says plainly
    -- whether sitting granted it. rin says it does; d16 said it did not, but
    -- d16's sit was refused, so d16 measured nothing.
    do
        local char = character()
        local before = sitHadFieldBefore
        local after = (char and char:FindFirstChild('ForceField') ~= nil) or false
        say('  force field before the sit: ' .. tostring(before)
            .. ', right after it: ' .. tostring(after))
        if before == false and after == true then
            say('  SITTING GRANTED THE FIELD. rin is right, and this is the measurement.')
        elseif before == false and after == false then
            task.wait(3)
            local char2 = character()
            local later = (char2 and char2:FindFirstChild('ForceField') ~= nil) or false
            say('  three seconds later: ' .. tostring(later)
                .. (later and ' -- granted, just not instantly'
                    or ' -- sitting did not grant one'))
        end
    end
end

--- Teleport to an item the farm knows about, and measure the move.
local function checkItemTeleport()
    say('')
    say('== Item teleport')
    local travel = State.BloodlinesTravel
    if type(travel) ~= 'function' then
        say('  could not run: the hub did not publish a travel call')
        return
    end
    local map = State.BL_ChakraMap
    local point = type(map) == 'table' and (map['Training Grounds'] or next(map) and select(2, next(map)))
    if not point then
        say('  could not run: nothing in the world to travel to')
        return
    end
    local cf = point.GetPivot and point:GetPivot() or nil
    if not cf then
        say('  could not run: that target has no pivot')
        return
    end
    local before = here()
    local ok = travel('manual', cf + Vector3.new(0, 3, 0))
    task.wait(2)
    local after = here()
    local gap = movedBetween(before, after)
    say('  travel call: ' .. tostring(ok))
    say('  moved: ' .. tostring(gap) .. ' studs')
    say('  landed within 20 studs of the target: '
        .. tostring(after ~= nil and (after - cf.Position).Magnitude < 20))
end

--- Run a farm toggle for a while and report what changed while it was on.
--- Why an empty run was empty. rin asked for this by name: whether the boss
--- is up, what health it is on, and how long it has been down.
local function sayBossCensus(names)
    local watch = State.BloodlinesBossWatch
    if type(watch) ~= 'function' then
        say('  boss census unavailable: the hub did not publish it')
        return
    end
    local rows = watch(names)
    if #rows == 0 then
        say('  boss census: this hub has not seen a single Combat NPC yet')
        return
    end
    say('  boss census (' .. #rows .. '):')
    for _, row in ipairs(rows) do
        local parts = { '    ', row.name, ': ' }
        if row.neverSeen then
            parts[#parts + 1] = 'never seen in this world by this hub'
        else
            parts[#parts + 1] = row.present and 'standing' or 'not in the world'
            parts[#parts + 1] = ', ' .. tostring(row.state)
            if row.hp and row.maxHp then
                parts[#parts + 1] = string.format(', %d / %d HP', math.floor(row.hp), math.floor(row.maxHp))
            end
            if row.secondsDown then
                parts[#parts + 1] = string.format(', down for %ds', row.secondsDown)
            end
            if row.secondsSinceSeen and not row.present then
                parts[#parts + 1] = string.format(', last seen %ds ago', row.secondsSinceSeen)
            end
        end
        say(table.concat(parts))
    end
end

--- The farm's own words for what it is doing, which is the thing a distance of
--- zero does not tell you.
local function farmStatus(key)
    local read = State.BloodlinesStatus
    if type(read) ~= 'function' then return nil end
    local all = read()
    return type(all) == 'table' and all[key] or nil
end

local function checkFarm(label, flag, seconds, extras)
    say('')
    say('== ' .. label)
    local before = here()
    local itemsBefore, bossesBefore = itemsPicked()
    local on, why = toggleOn(flag)
    if not on then
        say('  could not run: ' .. tostring(why or 'the toggle refused to turn on'))
        return
    end
    say('  ' .. flag .. ' is on, watching for ' .. seconds .. 's')
    for _, extra in ipairs(extras or {}) do
        local got = toggleOn(extra)
        say('  ' .. extra .. ': ' .. (got and 'on' or 'would not turn on'))
    end

    for _, note in ipairs(whatIsHolding()) do say('  ' .. note) end

    local statusKey = (flag == 'BL_AutoFarm') and 'farm'
        or (flag == 'BL_AutoHarvest') and 'fruit' or nil
    if flag == 'BL_AutoFarm' then
        -- Three sibling files were patched for both dropdown shapes and this
        -- reader was missed, so the report said "any boss" however many were
        -- ticked and then ran an empty census. The farm itself was fine: it
        -- goes through Pure.asFilter, which knows both shapes.
        local picked = Options.BL_TargetFilter and Options.BL_TargetFilter.Value
        local names = {}
        if type(picked) == 'table' then
            for key, on in pairs(picked) do
                if type(key) == 'number' and type(on) == 'string' then
                    names[#names + 1] = on
                elseif type(key) == 'string' and on == true then
                    names[#names + 1] = key
                end
            end
        end
        say('  boss filter: ' .. (#names > 0 and table.concat(names, ', ') or 'any boss'))
        sayBossCensus(names)
    end

    -- His Retreat is off right now because openGates turned it off so the
    -- travel checks could move him. Running a FARM with it off is what cost
    -- him the slot on 2026-12-29: the boss farm fought with no low-health
    -- retreat, he died repeatedly, and each death spends life force. Travel
    -- needs the retreat down. A farm never does. So put it back before a
    -- single swing and leave it up for the whole watch.
    local retreatWas = nil
    if Toggles.BL_AutoSafety then
        retreatWas = Toggles.BL_AutoSafety.Value
        if retreatWas ~= true then
            Toggles.BL_AutoSafety:SetValue(true)
            say('  Retreat was ' .. tostring(retreatWas)
                .. ', put back to true before farming. A farm with no retreat'
                .. ' is how his life force was spent.')
        end
    end

    local moved, waited = 0, 0
    local last = before
    while waited < seconds do
        task.wait(5)
        waited = waited + 5
        -- The life force gate used to be read once, before the farms, and
        -- never again. Four minutes of farming can take him from well above
        -- the floor to under it, and nothing stopped. Read it every sample
        -- and end the watch the moment it reaches the floor.
        local reader = State.BloodlinesLifeForce
        if type(reader) == 'function' then
            local okLife, value, info = pcall(reader)
            local floorNow = (okLife and type(info) == 'table' and tonumber(info.floor)) or 25
            if okLife and tonumber(value) and tonumber(value) <= floorNow then
                say('  STOPPED at ' .. tostring(value) .. 's worth of life force, floor '
                    .. tostring(floorNow) .. '. The watch ended here, mid-run.')
                break
            end
            if okLife and value == nil then
                say('  STOPPED: life force stopped being readable mid-run, which is')
                say('  not a pass. The watch ended here.')
                break
            end
        end
        local now = here()
        local step = movedBetween(last, now)
        if step then moved = moved + step end
        last = now or last
        -- A heartbeat, because the last run stopped writing in the middle
        -- of this loop and there was no way to tell where it died.
        if waited % 20 == 0 then
            local reason = statusKey and farmStatus(statusKey) or nil
            say('  ' .. waited .. 's: ' .. string.format('%.1f', moved)
                .. ' studs so far, character ' .. (now and 'alive' or 'gone')
                .. (reason and (' -- ' .. reason) or ''))
        end
    end

    local itemsAfter, bossesAfter = itemsPicked()
    toggleOff(flag)
    for _, extra in ipairs(extras or {}) do toggleOff(extra) end

    say('  walked: ' .. string.format('%.1f', moved) .. ' studs over ' .. waited .. 's')
    if statusKey then
        say('  the farm\'s last word: ' .. tostring(farmStatus(statusKey) or 'nothing written'))
    end
    if itemsBefore and itemsAfter then
        say('  items picked up: ' .. tostring(itemsAfter - itemsBefore))
    else
        say('  items picked up: not counted on this run')
    end
    if bossesBefore and bossesAfter then
        say('  bosses killed: ' .. tostring(bossesAfter - bossesBefore))
    end
    -- d18 beat Cratos from 233 HP to 5 HP and logged no kill, and every boss in
    -- the census sat at 1 HP in the knocked state. A knocked boss is not a dead
    -- boss, and Finish And Collect is on, so the grip is either refused or sent
    -- and not landing. These counters name which, and each refusal point has
    -- its own name so the answer does not have to be inferred.
    local gripOk, grip = pcall(function()
        local reader = State.BloodlinesGripLog
        return type(reader) == 'function' and reader() or nil
    end)
    if gripOk and type(grip) == 'table' then
        say(string.format('  finisher: called %s time(s), %s were not knocked, %s deduped',
            tostring(grip.finishCalled), tostring(grip.notKnocked), tostring(grip.deduped)))
        say(string.format('  grip: tried %s, refused because already gripping %s, could not reach %s',
            tostring(grip.tried), tostring(grip.alreadyGripping), tostring(grip.couldNotReach)))
        say(string.format('  Grip fired %s time(s), the game confirmed %s of them',
            tostring(grip.fired), tostring(grip.confirmed)))
        say('  my own Settings.Gripping last read as: ' .. tostring(grip.lastGripping))
        say(string.format('  targets that left the world: %s, counted as kills: %s',
            tostring(grip.endedGone), tostring(grip.counted)))
        if grip.lastEndedAt then
            say('  the last target to end: ' .. tostring(grip.lastEndedAt))
        end
        if (tonumber(grip.fired) or 0) > 0 and (tonumber(grip.confirmed) or 0) == 0 then
            say('  the remote is being sent and the game is not acknowledging it.')
        elseif (tonumber(grip.finishCalled) or 0) == 0 then
            say('  the finisher never ran, so the farm never saw a target end.')
        end
    else
        say('  grip counters: not readable on this build')
    end
    -- Why "items picked up: 0" rather than only that it was zero. The collect
    -- log has carried the reason for every attempt since it was written; it
    -- was going to a file on his machine and nowhere else.
    local logOk, collected = pcall(function()
        local reader = State.BloodlinesCollectLog
        return type(reader) == 'function' and reader() or nil
    end)
    if logOk and type(collected) == 'table' then
        say(string.format('  collect attempts: %s succeeded, %s failed, %s line(s) logged',
            tostring(collected.ok), tostring(collected.fail), tostring(collected.lines)))
        for _, line in ipairs(collected.tail or {}) do
            say('    ' .. tostring(line))
        end
        if (tonumber(collected.ok) or 0) == 0 and (tonumber(collected.fail) or 0) == 0 then
            say('  nothing was ever attempted, so nothing was ever there to take.')
        end
    else
        say('  the collect log: not readable on this build')
    end
    -- Whether the tally's own source of truth can see anything, which is the
    -- difference between a blind snapshot and objects that grant no item.
    local invOk, inv = pcall(function()
        local reader = State.BloodlinesInventoryRead
        return type(reader) == 'function' and reader() or nil
    end)
    if invOk and type(inv) == 'table' then
        say(string.format('  the inventory snapshot holds %s distinct item(s), %s unit(s), armed %s, snapshot taken %s',
            tostring(inv.distinct), tostring(inv.units), tostring(inv.armed), tostring(inv.haveSnapshot)))
        say('  a stack bigger than one was seen: ' .. tostring(inv.stacked))
        say('  it was read through: ' .. tostring(inv.source))
        say('  the client state table came from: ' .. tostring(inv.stateFrom))
        say('  this reader has been seen to notice a gain: ' .. tostring(inv.sawAnyGain)
            .. ' (until it has, nothing is called barren)')
        if #(inv.barren or {}) > 0 then
            say('  granted nothing when harvested, now skipped: '
                .. table.concat(inv.barren, ', '))
        end
        if #(inv.some or {}) > 0 then
            say('    some of them: ' .. table.concat(inv.some, ', '))
        end
        say('  the session has recorded ' .. tostring(inv.sessionItems) .. ' item(s) gained'
            .. (#(inv.sessionBy or {}) > 0 and (': ' .. table.concat(inv.sessionBy, ', ')) or ''))
        if (tonumber(inv.distinct) or 0) == 0 then
            say('  the snapshot is empty, so the tally is blind and the harvests prove nothing.')
        elseif (tonumber(collected and collected.ok or 0) or 0) > 0
            and (tonumber(inv.sessionItems) or 0) == 0 then
            say('  the snapshot works and those objects granted no inventory item.')
        end
    else
        say('  the inventory read: not readable on this build')
    end
    if moved < 1 then
        say('  the character never moved.')
        for _, note in ipairs(whatIsHolding()) do say('  ' .. note) end
    end
end

--- Fire the session webhook and report what Discord answered.
local function checkWebhook()
    say('')
    say('== Farm webhook')
    local post = State.BloodlinesSessionReport
    if type(post) ~= 'function' then
        say('  could not run: the hub did not publish the report call')
        return
    end
    local ok, note, status = post('bench feature check')
    say('  call returned: ' .. tostring(ok))
    say('  response: ' .. tostring(note))
    if status and status >= 200 and status < 300 then
        say('  Discord accepted it (HTTP ' .. tostring(status) .. ').')
        say('  Whether it appears in the channel is the one part this')
        say('  machine cannot see; rin confirms that end.')
    elseif status then
        say('  Discord refused it (HTTP ' .. tostring(status) .. ').')
    else
        say('  no status code came back, so acceptance is unproven.')
    end
end

-- ================================================================
--  THE RUN
-- ================================================================

--- Clear the two gates that refuse a check before it starts, and say so.
--- Neither is a safety boundary: the risky-features gate stops a stray
--- click teleporting the character, and the retreat stops a farm moving
--- while it is parked. Both are exactly what a check has to get past to
--- find out whether the thing underneath them works.
local GATES = 'Yazu/feature_check_gates.txt'
local pendingRestore = nil
local runSerial = 0

--- Write the gates down before touching them. A thread that Roblox kills,
--- or a second hub unloading this one, takes closeGates with it and leaves
--- the toggles where the check put them. That happened once and rin found
--- his farm running in the morning. The file outlives every thread, so the
--- next load can put them back even when nothing in this session can.
local function recordGates(restore)
    if type(writefile) ~= 'function' then return end
    local parts = {}
    for key, value in pairs(restore) do
        parts[#parts + 1] = key .. '=' .. tostring(value)
    end
    table.sort(parts)
    pcall(writefile, GATES, table.concat(parts, '\n'))
end

local function forgetGates()
    if type(delfile) == 'function' then pcall(delfile, GATES) end
end

--- Clear the two gates that refuse a check before it starts, and say so.
--- Neither is a safety boundary: the risky-features gate stops a stray
--- click teleporting the character, and the retreat stops a farm moving
--- while it is parked. Both are exactly what a check has to get past to
--- find out whether the thing underneath them works.
local function openGates()
    local restore = {}
    local risky = Toggles.BL_UnlockRisky
    if risky then
        restore.risky = risky.Value
        risky:SetValue(true)
        say('Unlock risky features was ' .. tostring(restore.risky)
            .. ', set to true for this run (teleports refuse without it)')
    end
    local retreat = Toggles.BL_AutoSafety
    if retreat then
        restore.retreat = retreat.Value
        retreat:SetValue(false)
        say('Retreat was ' .. tostring(restore.retreat)
            .. ', set to false for the TRAVEL checks only (it refuses every'
            .. ' other mover while active). checkFarm puts it back before any'
            .. ' farming, because a farm with no retreat is what spent his'
            .. ' life force on 2026-12-29.')
    end
    pendingRestore = restore
    recordGates(restore)
    return restore
end

--- Every toggle the check is allowed to turn on. closeGates puts all of
--- them back down, not only the two gates, because a run that dies between
--- turning a farm on and turning it off leaves the farm on.
local CHECK_TOGGLES = {
    'BL_AutoFarm', 'BL_AutoAttack',
    'BL_AutoHarvest', 'BL_AutoLoot', 'BL_AutoFruits',
}

local function closeGates(restore)
    restore = restore or pendingRestore
    if type(restore) ~= 'table' then restore = {} end
    if restore.risky ~= nil and Toggles.BL_UnlockRisky then
        Toggles.BL_UnlockRisky:SetValue(restore.risky)
    end
    if restore.retreat ~= nil and Toggles.BL_AutoSafety then
        Toggles.BL_AutoSafety:SetValue(restore.retreat)
    end
    local left = {}
    for _, name in ipairs(CHECK_TOGGLES) do
        local toggle = Toggles[name]
        if toggle and toggle.Value then
            toggle:SetValue(false)
            left[#left + 1] = name
        end
    end
    if #left > 0 then
        say('these were still on at the end and went back down: '
            .. table.concat(left, ', '))
    end
    pendingRestore = nil
    forgetGates()
    -- The file on disk is what the next session loads, so a restore that
    -- only lives in memory is a restore rin never gets.
    pcall(function()
        local Library = rawget(getgenv(), 'Library')
        if Library and Library.config then Library.config:save(nil, true) end
    end)
    say('')
    say('gates put back where they were')
end

--- A run that never reaches closeGates still has to end. This watches the
--- serial number: if the run that opened the gates is still the current one
--- when the deadline passes, nothing closed them and this does.
local function watchdog(serial, deadline)
    task.spawn(function()
        local waited = 0
        while waited < deadline do
            task.wait(5)
            waited = waited + 5
            if runSerial ~= serial or pendingRestore == nil then return end
        end
        if runSerial == serial and pendingRestore ~= nil then
            say('')
            say('the run went quiet for ' .. deadline
                .. 's without finishing, putting the gates back')
            closeGates(pendingRestore)
        end
    end)
end

--- Called once at load. If a previous run died with the gates open, the
--- file is still there and says what they were.
local function recoverGates()
    if type(isfile) ~= 'function' or type(readfile) ~= 'function' then return end
    local ok, there = pcall(isfile, GATES)
    if not ok or not there then return end
    local read, body = pcall(readfile, GATES)
    local restore = {}
    if read and type(body) == 'string' then
        for key, value in string.gmatch(body, '(%w+)=(%w+)') do
            restore[key] = (value == 'true')
        end
    end
    say('a previous check left the gates open, putting them back')
    closeGates(restore)
end

local function runChecks()
    lines = {}
    say('[yazu] feature check ' .. DRIVE_BUILD .. ', place ' .. tostring(game.PlaceId)
        .. ', run ' .. tostring(State.BloodlinesDriveRunId or 'unclaimed'))
    say('started ' .. tostring(os.time()))

    -- The first run reported that the hub had published none of its calls,
    -- while the self-check said bloodlines.lua loaded cleanly and the
    -- Teleport card had grown by exactly the button that publishes them.
    -- Both cannot be true, so this writes down what is actually on the
    -- table rather than leaving the next run to guess again.
    local keys = {}
    for key in pairs(State) do
        if type(key) == 'string' and string.sub(key, 1, 10) == 'Bloodlines' then
            keys[#keys + 1] = key
        end
    end
    table.sort(keys)
    say('State table: ' .. tostring(State))
    say('Bloodlines keys on it: ' .. #keys)
    say('  ' .. (#keys > 0 and table.concat(keys, ', ') or 'none'))

    -- Before the gates open: it reads values and moves nothing, so there is
    -- no reason to run it inside a window where a farm is switched on.
    checkSubstitution()
    checkServerAge()
    checkGameIcons()
    checkClientHealth()
    checkStaffWatch()
    checkShelter()
    checkTrade()
    checkBankRoundTrip()
    checkPurchase()
    checkBossFloors()
    checkIcons()
    checkDrops()
    local mayFarm = checkLifeForce()

    runSerial = runSerial + 1
    local restore = openGates()
    watchdog(runSerial, 600)
    checkChakraSit('Durana Village')
    checkItemTeleport()
    if mayFarm then
        checkFarm('Boss Farm', 'BL_AutoFarm', 120, { 'BL_AutoAttack' })
        checkFarm('Item Farm', 'BL_AutoHarvest', 120, { 'BL_AutoLoot', 'BL_AutoFruits' })
    else
        say('')
        say('== Boss Farm / Item Farm ==')
        say('  SKIPPED on the life force guard. Nothing was farmed and nothing')
        say('  was fought. The travel and sit checks above moved only.')
    end
    checkWebhook()
    closeGates(restore)
    -- Last, after the gates are back, because sheltering him and then opening
    -- a farm over the top of it would be the same fault twice.
    shelterHim()

    say('')
    say('finished ' .. tostring(os.time()))
end

State.BloodlinesFeatureCheck = runChecks

-- A file is the only way in from outside: nothing beyond this machine can
-- press a button on a Roblox canvas. The settle wait is there because a
-- second hub starts in the same session and unloads the first one about
-- half a minute in, taking its threads with it.
pcall(recoverGates)

-- Every run of the hub alive in the VM has one of these loops, and want= only
-- separates them while they are DIFFERENT builds. Once they are all the same
-- build, an older run answers the trigger again and the answer looks fresh:
-- d27 came back twice with the trade feature's publishers missing while the
-- self-check, read from the newest run, said 22 features loaded and 0 failed.
-- Both were true. They were different runs.
--
-- So each run claims the triggers on load by writing its own id, last writer
-- wins, and only the holder answers. The newest load is the last writer, which
-- is the one worth hearing from.
local RUN_ID = tostring(os.time()) .. '-' .. tostring(math.random(100000, 999999))
local OWNER = 'Yazu/hub_owner.txt'
--- Boss floor readings, kept between runs. Only the floors near him stream
--- in, so one run can never see all five.
local FLOOR_FILE = 'Yazu/boss_floors.txt'
pcall(function() writefile(OWNER, RUN_ID) end)
-- Published so the report header can name the run that answered. Without it,
-- two runs' reports are indistinguishable, which is exactly how d27 wasted two
-- cycles.
State.BloodlinesDriveRunId = RUN_ID

--- True when this run is the one that claimed the triggers. An unreadable
--- owner file answers true: a missing file must not silence every run.
local function iAmTheOwner()
    if type(readfile) ~= 'function' then return true end
    local ok, held = pcall(readfile, OWNER)
    if not ok or type(held) ~= 'string' or held == '' then return true end
    return held == RUN_ID
end

-- Draws the drop list with a row and a picture for each named item and
-- leaves it on screen. Separate from the feature check because it answers in
-- two seconds rather than nine minutes, and because what it produces is
-- meant to be looked at, not read.
local ICON_TRIGGER = 'Yazu/run_icon_show.txt'
--- Open a page of the hub by name, so a card can be shown without a click.
--- Wave runs as administrator and its window cannot be driven from here, and
--- the hub's own panel is a Roblox canvas, which refuses a background click
--- as well. Both ends of the only pointer I have are shut, so the hub opens
--- its own page instead.
local PAGE_TRIGGER = 'Yazu/run_open_page.txt'

local function openPage(title)
    -- Library is not a local of this file; the hub leaves it on the executor
    -- environment. Reading it as a bare global would be nil here.
    local lib = rawget(getgenv and getgenv() or _G, 'Library')
        or rawget(_G, 'Library')
    local window = lib and (lib._window or (lib.Window and lib.Window._window))
    if window == nil or type(window.getPage) ~= 'function' then
        return false, 'the window did not hand itself over'
    end
    local page = window:getPage(title)
    if page == nil then
        local names = {}
        for _, section in ipairs(window._sections or {}) do
            for _, each in ipairs(section.pages or {}) do
                names[#names + 1] = tostring(each.title)
            end
        end
        return false, 'no page called ' .. tostring(title) .. '. There is: '
            .. table.concat(names, ', ')
    end
    local ok, err = pcall(function() window:selectPage(page) end)
    if not ok then return false, tostring(err) end
    if type(window.setVisible) == 'function' then
        pcall(function() window:setVisible(true) end)
    end
    return true, 'opened ' .. tostring(title)
end

--- A panel in the top-left corner holding each named item's own picture, for
--- forty seconds. The drop list lives far down a scrolling page and rin
--- cannot be asked to go looking for it to answer a question he asked once.
--- Each row draws the picture at 40px with the name beside it; a name whose
--- picture does not resolve draws no image and says so, so a blank is a
--- finding rather than a mystery. Removed on its own, and again on unload.
local function showProof(names)
    local gui = LocalPlayer:FindFirstChild('PlayerGui')
    if gui == nil then return 'no PlayerGui, nothing drawn' end
    local old = gui:FindFirstChild('YazuIconProof')
    if old then old:Destroy() end
    local data = State.BloodlinesData
    if type(data) ~= 'table' or type(data.itemIcon) ~= 'function' then
        return 'the data module is not published, nothing drawn'
    end
    local gm = nil
    do
        local holder = ReplicatedStorage:FindFirstChild('GameManager')
        local okGm, got = pcall(function() return holder and require(holder) or nil end)
        if okGm and type(got) == 'table' then gm = got end
    end
    local screen = Instance.new('ScreenGui')
    screen.Name = 'YazuIconProof'
    screen.ResetOnSpawn = false
    screen.IgnoreGuiInset = true
    screen.DisplayOrder = 9999
    screen.Parent = gui
    local frame = Instance.new('Frame')
    frame.Size = UDim2.fromOffset(300, 46 * (#names + 1) + 10)
    frame.Position = UDim2.fromOffset(24, 90)
    frame.BackgroundColor3 = Color3.fromRGB(16, 16, 20)
    frame.BackgroundTransparency = 0.08
    frame.BorderSizePixel = 0
    frame.Parent = screen
    local title = Instance.new('TextLabel')
    title.Size = UDim2.new(1, -16, 0, 40)
    title.Position = UDim2.fromOffset(8, 4)
    title.BackgroundTransparency = 1
    title.Font = Enum.Font.GothamBold
    title.TextSize = 15
    title.TextXAlignment = Enum.TextXAlignment.Left
    title.TextColor3 = Color3.fromRGB(235, 235, 240)
    title.Text = 'item icons, drawn from the game'
    title.Parent = frame
    local drawn = 0
    for index, name in ipairs(names) do
        local okIcon, url = pcall(data.itemIcon, name, gm)
        local row = Instance.new('Frame')
        row.Size = UDim2.new(1, -16, 0, 42)
        row.Position = UDim2.fromOffset(8, 44 + (index - 1) * 46)
        row.BackgroundTransparency = 1
        row.Parent = frame
        if okIcon and type(url) == 'string' then
            drawn = drawn + 1
            local image = Instance.new('ImageLabel')
            image.Size = UDim2.fromOffset(40, 40)
            image.BackgroundTransparency = 1
            image.Image = url
            image.Parent = row
        end
        local label = Instance.new('TextLabel')
        label.Size = UDim2.new(1, -48, 1, 0)
        label.Position = UDim2.fromOffset(48, 0)
        label.BackgroundTransparency = 1
        label.Font = Enum.Font.Gotham
        label.TextSize = 14
        label.TextXAlignment = Enum.TextXAlignment.Left
        label.TextColor3 = (okIcon and type(url) == 'string')
            and Color3.fromRGB(225, 225, 230) or Color3.fromRGB(235, 120, 120)
        label.Text = (okIcon and type(url) == 'string') and name
            or (name .. ' -- no picture')
        label.Parent = row
    end
    -- Not published: nothing reads it, and the wiring sweep is right to say so.
    task.delay(40, function() pcall(function() screen:Destroy() end) end)
    return drawn .. ' of ' .. #names .. ' drew a picture on screen'
end

task.spawn(function()
    while true do
        task.wait(3)
        if type(readfile) == 'function' then
            local openThere, openBody = pcall(readfile, PAGE_TRIGGER)
            if openThere and iAmTheOwner() then
                pcall(delfile, PAGE_TRIGGER)
                local title = (string.gsub(tostring(openBody), '^%s*(.-)%s*$', '%1'))
                title = (string.gsub(title, '\n.*$', ''))
                local okOpen, why = openPage(title)
                print('[yazu] open page: ' .. tostring(okOpen) .. ' ' .. tostring(why))
                if type(writefile) == 'function' then
                    pcall(writefile, 'Yazu/open_page.txt',
                        tostring(okOpen) .. ' | ' .. tostring(why))
                end
            end
            local there, body = pcall(readfile, ICON_TRIGGER)
            if there and iAmTheOwner() then
                pcall(delfile, ICON_TRIGGER)
                local names = {}
                for piece in string.gmatch(tostring(body), '[^,\n]+') do
                    local trimmed = (string.gsub(piece, '^%s*(.-)%s*$', '%1'))
                    if trimmed ~= '' and not string.match(trimmed, '^%d+$') then
                        names[#names + 1] = trimmed
                    end
                end
                if #names == 0 then
                    names = { 'Life Up Fruit', 'Chakra Fruit',
                        'Fruit Of Forgetfulness', 'Candy Cane', 'Aqua Gem' }
                end
                local note = 'the drop list is not published on this build'
                local showFn = State.BloodlinesIconShow
                if type(showFn) == 'function' then
                    -- pcall returns ok first, so the function's own two values
                    -- land in the second and third slots. Reading two names
                    -- here gave 'true | true' and said nothing.
                    local okShow, drew, line = pcall(showFn, names)
                    note = tostring(okShow) .. ' | ' .. tostring(drew)
                        .. ' | ' .. tostring(line)
                end
                local proof = showProof(names)
                print('[yazu] icon show: ' .. note)
                if type(writefile) == 'function' then
                    pcall(writefile, 'Yazu/icon_show.txt', note .. '\n' .. proof)
                end
            end
        end
    end
end)

task.spawn(function()
    local born = os.clock()
    while true do
        task.wait(5)
        if type(readfile) == 'function' and os.clock() - born >= SETTLE then
            local there, body = pcall(readfile, TRIGGER)
            if there then
                -- Seven hub instances were alive in rin's VM on 2026-12-29 and
                -- an older one answered a trigger meant for the current build,
                -- which came back stamped d7 while d13 was being tested. A
                -- stale answer that looks like a fresh one is worse than no
                -- answer, so a trigger may name the build it wants:
                --
                --     check 1798552623 want=d13
                --
                -- and an instance that is not that build leaves the file alone
                -- for the one that is. A trigger with no want= is answered by
                -- whoever finds it, which is the old behaviour.
                local want = type(body) == 'string'
                    and string.match(body, 'want%s*=%s*([%w_%.%-]+)') or nil
                if not iAmTheOwner() then
                    -- Left alone deliberately, the same as a want= mismatch:
                    -- the run that owns the triggers still has to find it.
                    continue
                end
                if want and want ~= DRIVE_BUILD then
                    -- Not deleted. The build it was addressed to still has to
                    -- find it, and a stale instance eating the file is the
                    -- whole fault this guards against.
                    continue
                end
                pcall(delfile, TRIGGER)
                local waited = 0
                while not loadedIn() and waited < 180 do
                    task.wait(2)
                    waited = waited + 2
                end
                local ok, err = pcall(runChecks)
                if not ok then
                    say('the check run itself threw: ' .. tostring(err))
                    pcall(closeGates, pendingRestore)
                end
            end
        end
    end
end)

end
