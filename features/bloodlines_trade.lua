-- ================================================================
--  Yazu | features/bloodlines_trade.lua
--  The bank, selling, and the event shops.
--
--  rin: "the bank storage, inventory stuff, auto sell stuff like gems and
--  trinkets, the candy shop, the reanimated shop, stuff like that. Make sure
--  everything is functional."
--
--  None of it was built. Not broken, absent. What the hub had was a comment
--  at bloodlines.lua:2002 listing the remote names out of the dump, and "The
--  Banker" as an NPC coordinate in bloodlines_data.lua that nothing reads. No
--  toggle, no button, no call. The only hits for bank, sell and shop across
--  the whole hub were in gpo.lua, which is a different game.
--
--  Every call below is CONFIRMED from the client dump, with the line it came
--  off. Nothing here is a guessed argument order.
--
--      DataEvent:FireServer("openBank")                          L449463
--      DataEvent:FireServer("closeBank")                         L456021
--      DataFunction:InvokeServer("insertToBank",   <slot>)       L455109
--      DataFunction:InvokeServer("removeFromBank", <slot>)       L459674
--      DataFunction:InvokeServer("depositRyo",  <amount>)        L459725
--      DataFunction:InvokeServer("withdrawRyo", <amount>)        L459760
--      DataFunction:InvokeServer("SellTrinket", <item>, <price>, nil, <part>)
--      DataFunction:InvokeServer("SellFood",    <item>, <price>, nil, <part>)
--      DataEvent:FireServer("buy<Name>ShopItem", <key>)          L458492
--      DataEvent:FireServer("open<Name>Shop")
--
--  WHAT insertToBank ACTUALLY TAKES. The decompile shows it invoked with
--  Value50.SlotText.Text, which I first read as a slot index. rin's own
--  captured traffic from the 2026-12-28 session settles it, and it is the
--  item's name:
--
--      insertToBank("Life Up Fruit")     InvokeServer -> false
--      removeFromBank("Life Up Fruit")   InvokeServer -> the whole save table
--      withdrawRyo("200")                InvokeServer -> the whole save table
--      Notification("Bank is full!")     incoming
--
--  So SlotText.Text holds the item's name, and the capture beats my reading
--  of the decompile because it is the call the server actually received.
--  A deposit answers false on failure with "Bank is full!" beside it, which
--  is the failure shape rather than an error.
--
--  THE BANK IS GATED. The game shows the bank only when Value.InDanger is
--  false, and fires openBank at the same moment. Whether the SERVER also
--  refuses a deposit with the bank closed is UNKNOWN -- the dump shows the
--  client's gate and not the server's handler. So the bank is opened first
--  and the answer the server gives is reported rather than assumed.
--
--  THE SELL PRICE. The game does not send the item and let the server price
--  it. It computes the price itself and sends it:
--
--      V = GameManager:getPrice(v.Selected)
--      V = GameManager:getModifiedPrice(V, getVillageRelationship(
--              Value.Village, dialogPart:GetAttribute("Village")),
--              getEconomy(dialogPart:GetAttribute("Village")), "Sell")
--
--  with PriceModifiers CONFIRMED at L3334: Own/Allied/Neutral/War against
--  Booming/Average/Struggling. Selling in your own booming village pays 1.2x;
--  selling to a village at war with yours pays 0.5x. All of that is
--  reproduced here rather than sending the base price, because a price the
--  server did not expect is a sale the server refuses.
--
--  THE dialogPart. The fifth argument is the merchant's own part, which the
--  game holds as v.dialogPart while its dialog is open. That is client state
--  this hub cannot read, so the part is found instead: the game reads
--  dialogPart:GetAttribute("Village"), so a merchant part is one carrying a
--  Village attribute. Selling therefore only works standing at a merchant,
--  which is the game's own constraint and not this hub's.
--
--  THE SHOPS. There is no shop called candy or reanimated anywhere in the
--  client. There are five, each with one open and one buy remote: Xmas,
--  Halloween, Wipe, Valentine, EventCollection. Halloween's currency is
--  Candy, so "candy shop" is taken to mean that one until rin says
--  otherwise. "Reanimated" is UNKNOWN: the only Reanimated in the game is the
--  flag on the life force bar after a revive, and no shop carries the name.
--  All five are wired because they share one remote shape, so whichever he
--  meant is in here.
-- ================================================================

return function(State, Tabs, Services, Library)
    local genv = (type(getgenv) == 'function' and getgenv()) or _G
    local Toggles = genv.Toggles or Toggles
    local Options = genv.Options or Options

    local Players = Services.Players or game:GetService('Players')
    local RunService = Services.RunService or game:GetService('RunService')
    local ReplicatedStorage = Services.ReplicatedStorage or game:GetService('ReplicatedStorage')
    local Workspace = Services.Workspace or game:GetService('Workspace')
    local LocalPlayer = Players.LocalPlayer

    local Tab = Tabs.blItems or Tabs.blFarm or Tabs.bloodlines or Tabs.main
    if not Tab then return end

    -- ── remotes ───────────────────────────────────────────────
    local function events()
        return ReplicatedStorage:FindFirstChild('Events')
    end
    local function dataFunction()
        local folder = events()
        local remote = folder and folder:FindFirstChild('DataFunction')
        return (remote and remote:IsA('RemoteFunction')) and remote or nil
    end
    local function dataEvent()
        local folder = events()
        local remote = folder and folder:FindFirstChild('DataEvent')
        return (remote and remote:IsA('RemoteEvent')) and remote or nil
    end

    --- Invoke and hand back everything, because several of these return two
    --- values and the second is the one that holds the bank.
    local function invoke(action, ...)
        local remote = dataFunction()
        if not remote then return nil, 'no DataFunction' end
        local packed = table.pack(pcall(function(...)
            return remote:InvokeServer(action, ...)
        end, ...))
        if not packed[1] then return nil, tostring(packed[2]) end
        return { table.unpack(packed, 2, packed.n) }, nil
    end

    local function fire(action, ...)
        local remote = dataEvent()
        if not remote then return false, 'no DataEvent' end
        local ok, err = pcall(function(...) remote:FireServer(action, ...) end, ...)
        if not ok then return false, tostring(err) end
        return true, nil
    end

    -- ── the game's own tables ─────────────────────────────────
    local gmCache, gmTried = nil, false
    local function gm()
        if gmTried then return gmCache end
        gmTried = true
        local module = ReplicatedStorage:FindFirstChild('GameManager')
        local ok, data = pcall(function() return module and require(module) or nil end)
        if ok and type(data) == 'table' then gmCache = data end
        return gmCache
    end

    -- ── the GUI the slots live on ─────────────────────────────
    local function loadoutGui()
        local gui = LocalPlayer:FindFirstChild('PlayerGui')
        local client = gui and gui:FindFirstChild('ClientGui')
        local mainframe = client and client:FindFirstChild('Mainframe')
        return mainframe and mainframe:FindFirstChild('Loadout') or nil
    end

    --- What is in the inventory slots, by the name the bank call wants. nil
    --- when the GUI is not there -- not an empty list, because "nothing in
    --- the slots" and "cannot see the slots" are different answers.
    local function slotLabels()
        local loadout = loadoutGui()
        if not loadout then return nil end
        -- The hotbar's ten slots AND the bag's twelve. The bag is a child of
        -- the hotbar two frames down, which the client builds at
        -- bl_source.txt:440935-440936, and reading only the hotbar is what
        -- made the item tally blind for five builds.
        local slots = {}
        for _, child in ipairs(loadout:GetChildren()) do
            slots[#slots + 1] = child
        end
        local bag = loadout:FindFirstChild('Inventory')
        bag = bag and bag:FindFirstChild('InventoryScroll')
        bag = bag and bag:FindFirstChild('Frame')
        if bag then
            for _, child in ipairs(bag:GetChildren()) do
                slots[#slots + 1] = child
            end
        end
        local out = {}
        for _, child in ipairs(slots) do
            if string.find(child.Name, 'Slot', 1, true) then
                local label = child:FindFirstChild('SlotText')
                if label and label.Text ~= '' then
                    out[#out + 1] = { slot = label.Text, holder = child.Name }
                end
            end
        end
        table.sort(out, function(a, b) return a.slot < b.slot end)
        return out
    end

    -- ================================================================
    --  BANK
    -- ================================================================
    local BankGrp = Tab:AddLeftGroupbox('Bank')
    local bankLabel = BankGrp:AddLabel('Bank: nothing done yet.', true)

    -- What he is carrying, with the game's own picture for each, and a click
    -- that puts the name in the slot box so the deposit and withdraw buttons
    -- have something to work on without typing.
    local bagList = BankGrp:AddIconList({
        emptyText = 'Nothing read yet.',
        rowHeight = 26,
    })

    local bagIconCache = {}
    local function bagIcon(name)
        if type(name) ~= 'string' or name == '' then return nil end
        if bagIconCache[name] ~= nil then
            return bagIconCache[name] ~= false and bagIconCache[name] or nil
        end
        local data = State.BloodlinesData
        local url = nil
        if data and type(data.itemIcon) == 'function' then
            local okIcon, got = pcall(data.itemIcon, name, gm())
            if okIcon and type(got) == 'string' then url = got end
        end
        bagIconCache[name] = url or false
        return url
    end

    local function drawBag()
        local slots = slotLabels()
        if slots == nil then
            bagList:SetRows({})
            bankLabel:SetText('Bank: the Loadout GUI is not up, so nothing can be read.')
            return 0
        end
        local rows = {}
        for _, entry in ipairs(slots) do
            rows[#rows + 1] = {
                icon = bagIcon(entry.slot),
                text = entry.slot,
                detail = tostring(entry.holder),
                onClick = function()
                    pcall(function() Options.BL_BankSlot:SetValue(entry.slot) end)
                    Library:Notify('Picked ' .. entry.slot, 4)
                end,
            }
        end
        bagList:SetRows(rows)
        return #rows
    end

    BankGrp:AddButton({ Text = 'Read What I Am Carrying', Func = function()
        local count = drawBag()
        local line = count .. ' slot(s) read, hotbar and bag. Click one to pick it.'
        bankLabel:SetText(line)
        Library:Notify(line, 8)
    end })

    local function openBank()
        local ok, err = fire('openBank')
        if not ok then return false, err end
        -- The game sets Bank.Visible itself on the same frame; this hub does
        -- not touch the GUI, because a visible bank with no server session is
        -- a lie about the state.
        return true, nil
    end

    local function bankBalanceFrom(result)
        if type(result) ~= 'table' then return nil end
        for _, value in ipairs(result) do
            if type(value) == 'table' and type(value.Bank) == 'table' then
                return tonumber(value.Bank.Ryo)
            end
        end
        return nil
    end

    BankGrp:AddButton({ Text = 'Open The Bank', Func = function()
        local ok, err = openBank()
        Library:Notify(ok and 'openBank fired' or ('openBank failed: ' .. tostring(err)), 8)
    end })
    BankGrp:AddButton({ Text = 'Close The Bank', Func = function()
        local ok, err = fire('closeBank')
        Library:Notify(ok and 'closeBank fired' or ('closeBank failed: ' .. tostring(err)), 8)
    end })

    BankGrp:AddInput('BL_BankAmount', { Text = 'Ryo Amount', Default = '', Numeric = true,
        Placeholder = 'How much',
        Tooltip = 'Sent as text, the way the game sends its own text box' })

    local function moveRyo(action)
        local amount = tostring(Options.BL_BankAmount.Value or '')
        if amount == '' or tonumber(amount) == nil then
            Library:Notify('Put a number in Ryo Amount first', 6)
            return
        end
        openBank()
        task.wait(0.4)
        -- The game sends the text box's own string, not a number, so the
        -- same string is sent here rather than a converted value.
        local result, err = invoke(action, amount)
        if result == nil then
            bankLabel:SetText(action .. ' failed: ' .. tostring(err))
            Library:Notify(action .. ' failed: ' .. tostring(err), 8)
            return
        end
        local balance = bankBalanceFrom(result)
        local line = action .. ' ' .. amount
            .. (balance and (', bank now ' .. tostring(balance)) or ', the server returned no bank figure')
        bankLabel:SetText(line)
        Library:Notify(line, 10)
    end

    BankGrp:AddButton({ Text = 'Deposit Ryo', Func = function() task.spawn(moveRyo, 'depositRyo') end })
    BankGrp:AddButton({ Text = 'Withdraw Ryo', Func = function() task.spawn(moveRyo, 'withdrawRyo') end })

    BankGrp:AddInput('BL_BankSlot', { Text = 'Item', Default = '',
        Placeholder = 'The item\'s name',
        Tooltip = 'rin\'s own capture shows insertToBank takes the item name' })

    BankGrp:AddButton({ Text = 'Store That Item', Func = function()
        task.spawn(function()
            local slot = tostring(Options.BL_BankSlot.Value or '')
            if slot == '' then Library:Notify('Put an item name in first', 6) return end
            openBank()
            task.wait(0.4)
            local result, err = invoke('insertToBank', slot)
            -- false is the documented failure, with "Bank is full!" alongside
            -- it, so a bare "it answered" would report a full bank as a win.
            local refused = type(result) == 'table' and result[1] == false
            local line = result == nil and ('insertToBank failed: ' .. tostring(err))
                or (refused and ('insertToBank ' .. slot .. ' REFUSED (bank full, or not held)')
                    or ('stored ' .. slot))
            bankLabel:SetText(line)
            Library:Notify(line, 10)
        end)
    end })

    BankGrp:AddButton({ Text = 'Take That Item Out', Func = function()
        task.spawn(function()
            local slot = tostring(Options.BL_BankSlot.Value or '')
            if slot == '' then Library:Notify('Put an item name in first', 6) return end
            openBank()
            task.wait(0.4)
            local result, err = invoke('removeFromBank', slot)
            local line = result ~= nil and ('removeFromBank ' .. slot .. ' answered')
                or ('removeFromBank failed: ' .. tostring(err))
            bankLabel:SetText(line)
            Library:Notify(line, 10)
        end)
    end })

    State.BloodlinesBankSlots = slotLabels

    --- Deposit one named item and hand back exactly what the server said.
    --- rin's own capture has insertToBank taking the item name and answering
    --- false when it refuses, so false is reported as a refusal rather than as
    --- a failure: they are different and only one of them is a fault.
    State.BloodlinesBankStore = function(name)
        if type(name) ~= 'string' or name == '' then return nil, 'no item named' end
        local result, err = invoke('insertToBank', name)
        if result == nil then return nil, tostring(err) end
        local refused = type(result) == 'table' and result[1] == false
        return not refused, refused and 'the server refused it' or 'stored'
    end

    --- Take one named item back out. This is what makes a deposit test
    --- reversible, so proving the bank does not cost rin the item.
    State.BloodlinesBankTake = function(name)
        if type(name) ~= 'string' or name == '' then return nil, 'no item named' end
        local result, err = invoke('removeFromBank', name)
        if result == nil then return nil, tostring(err) end
        return true, 'asked for it back'
    end

    BankGrp:AddButton({ Text = 'Store Everything', Func = function()
        task.spawn(function()
            local slots = slotLabels()
            if slots == nil then
                bankLabel:SetText('Bank: the inventory slots are not on screen.')
                Library:Notify('Cannot read the inventory slots; open your inventory once', 8)
                return
            end
            if #slots == 0 then
                bankLabel:SetText('Bank: no slots carry a label, so nothing to store.')
                return
            end
            openBank()
            task.wait(0.5)
            local sent, failed = 0, 0
            for _, row in ipairs(slots) do
                local result = invoke('insertToBank', row.slot)
                local good = type(result) == 'table' and result[1] ~= false
                if good then sent = sent + 1 else failed = failed + 1 end
                -- The game puts a cooldown flag around each slot click, so
                -- these are spaced rather than fired in one burst.
                task.wait(0.35)
            end
            local line = string.format('Stored %d item(s), %d refused.', sent, failed)
            bankLabel:SetText(line)
            Library:Notify(line, 12)
        end)
    end })

    -- ================================================================
    --  SELLING
    -- ================================================================
    local SellGrp = Tab:AddRightGroupbox('Auto Sell')
    local sellLabel = SellGrp:AddLabel('Sell: nothing sold yet.', true)

    --- A merchant's own part. The game reads dialogPart:GetAttribute('Village'),
    --- so a part carrying that attribute is the thing the server expects.
    --- Nearest first, because the one in front of him is the one he means.
    local function merchantPart()
        local char = LocalPlayer.Character
        local root = char and char:FindFirstChild('HumanoidRootPart')
        if not root then return nil, 'no character' end
        local origin = root.Position
        local best, bestDist = nil, math.huge
        local ok = pcall(function()
            for _, inst in ipairs(Workspace:GetDescendants()) do
                if inst:IsA('BasePart') then
                    local village = inst:GetAttribute('Village')
                    if type(village) == 'string' and village ~= '' then
                        local dist = (inst.Position - origin).Magnitude
                        if dist < bestDist then best, bestDist = inst, dist end
                    end
                end
            end
        end)
        if not ok then return nil, 'the world sweep threw' end
        if best == nil then return nil, 'no part in the world carries a Village attribute' end
        return best, nil, bestDist
    end

    local function myVillage()
        local char = LocalPlayer.Character
        local settings = char and char:FindFirstChild('Settings')
        local village = settings and settings:FindFirstChild('Village')
        if village then return village.Value end
        local shared = ReplicatedStorage:FindFirstChild('Settings')
        local mine = shared and char and shared:FindFirstChild(char.Name)
        village = mine and mine:FindFirstChild('Village')
        return village and village.Value or nil
    end

    --- The sell price, computed the way the game computes it. nil when any
    --- part of the chain is missing, because sending a price the server did
    --- not expect is a refused sale, and sending the base price when a
    --- modifier applies is exactly that.
    local function sellPrice(itemName, part)
        local data = gm()
        if type(data) ~= 'table' then return nil, 'GameManager not loaded' end
        local base = nil
        if type(data.Items) == 'table' and type(data.Items[itemName]) == 'table' then
            base = tonumber(data.Items[itemName].SalePrice)
        end
        if base == nil and type(data.Clothing) == 'table'
            and type(data.Clothing[itemName]) == 'table' then
            base = tonumber(data.Clothing[itemName].SalePrice)
        end
        if base == nil then return nil, 'no SalePrice for ' .. tostring(itemName) end

        local theirs = part and part:GetAttribute('Village') or nil
        local mine = myVillage()
        local modifiers = data.PriceModifiers
        if type(modifiers) ~= 'table' or theirs == nil or mine == nil then
            -- getModifiedPrice itself returns the base price when either side
            -- is missing, so this matches the game rather than guessing.
            return base, 'unmodified: village unknown'
        end

        local relationship
        if mine == 'Rogue' or theirs == 'Rogue' then relationship = 'War'
        elseif mine == 'Neutral' or theirs == 'Neutral' then relationship = 'Neutral'
        elseif mine == theirs then relationship = 'Own'
        else
            local villages = data.Villages
            local a = type(villages) == 'table' and villages[mine] or nil
            local b = type(villages) == 'table' and villages[theirs] or nil
            local function listed(side, who)
                local politics = side and side.Politics
                local rows = politics and politics.Alliances
                return type(rows) == 'table' and table.find(rows, who) ~= nil
            end
            local function atWar(side, who)
                local politics = side and side.Politics
                local rows = politics and politics.Wars
                return type(rows) == 'table' and table.find(rows, who) ~= nil
            end
            if listed(a, theirs) or listed(b, mine) then relationship = 'Allied'
            elseif atWar(a, theirs) or atWar(b, mine) then relationship = 'War'
            else relationship = 'Neutral' end
        end

        local economy
        if theirs == 'Rogue' then economy = 'Struggling'
        elseif theirs == 'Neutral' then economy = 'Average'
        else
            local villages = data.Villages
            local side = type(villages) == 'table' and villages[theirs] or nil
            local politics = side and side.Politics
            economy = politics and politics.Economy or 'Average'
        end

        local row = modifiers[relationship] and modifiers[relationship][economy]
        local factor = row and tonumber(row.Sell)
        if factor == nil then return base, 'unmodified: no modifier row' end
        return math.max(1, math.floor(base * factor)),
            string.format('%s / %s / %.2fx', relationship, economy, factor)
    end

    State.BloodlinesSellPrice = sellPrice

    --- Everything in the backpack whose item entry says it is of a kind the
    --- given action sells.
    local function sellable(kind)
        local data = gm()
        local items = type(data) == 'table' and data.Items or nil
        local out = {}
        local backpack = LocalPlayer:FindFirstChild('Backpack')
        local seen = {}
        local function consider(container)
            if not container then return end
            for _, item in ipairs(container:GetChildren()) do
                local entry = items and items[item.Name]
                if type(entry) == 'table' and not seen[item] then
                    local itemKind = tostring(entry.Type)
                    local matches = (kind == 'Trinket' and (itemKind == 'Trinket' or itemKind == 'Gem'))
                        or (kind == 'Food' and itemKind == 'Consumable')
                    if matches then
                        seen[item] = true
                        out[#out + 1] = { inst = item, name = item.Name, kind = itemKind }
                    end
                end
            end
        end
        consider(backpack)
        consider(LocalPlayer.Character)
        return out
    end

    SellGrp:AddDropdown('BL_SellKinds', { Text = 'Sell', Multi = true,
        Values = { 'Trinkets and gems', 'Food and fruit' },
        Default = { ['Trinkets and gems'] = true },
        Tooltip = 'Trinkets and gems go through SellTrinket, consumables through SellFood' })
    SellGrp:AddInput('BL_SellKeep', { Text = 'Never Sell', Default = 'Chakra Fruit, Life Up Fruit',
        Placeholder = 'Part of a name, comma separated',
        Tooltip = 'Checked first. The two life force fruits are kept by default.' })
    SellGrp:AddSlider('BL_SellMin', { Text = 'Only Above (ryo)', Default = 0,
        Min = 0, Max = 500, Rounding = 0,
        Tooltip = 'Skips anything the modified price values under this' })

    local function kindPicked(which)
        local pick = Options.BL_SellKinds and Options.BL_SellKinds.Value
        if type(pick) ~= 'table' then return false end
        if pick[which] == true then return true end
        for key, entry in pairs(pick) do
            if type(key) == 'number' and entry == which then return true end
        end
        return false
    end

    local function kept(name)
        local lowered = string.lower(tostring(name))
        local list = tostring(Options.BL_SellKeep and Options.BL_SellKeep.Value or '')
        for piece in string.gmatch(list, '[^,]+') do
            local trimmed = string.lower((string.gsub(piece, '^%s*(.-)%s*$', '%1')))
            if trimmed ~= '' and string.find(lowered, trimmed, 1, true) then return true end
        end
        return false
    end

    local function sellRun()
        local part, why, dist = merchantPart()
        if part == nil then
            local line = 'Cannot sell: ' .. tostring(why)
            sellLabel:SetText(line)
            Library:Notify(line .. '. Stand at a merchant.', 10)
            return
        end

        local jobs = {}
        if kindPicked('Trinkets and gems') then
            for _, row in ipairs(sellable('Trinket')) do
                row.action = 'SellTrinket'
                jobs[#jobs + 1] = row
            end
        end
        if kindPicked('Food and fruit') then
            for _, row in ipairs(sellable('Food')) do
                row.action = 'SellFood'
                jobs[#jobs + 1] = row
            end
        end

        if #jobs == 0 then
            sellLabel:SetText('Nothing to sell of the kinds picked.')
            return
        end

        local sold, refused, skipped = 0, 0, 0
        for _, row in ipairs(jobs) do
            if kept(row.name) then
                skipped = skipped + 1
            else
                local price, note = sellPrice(row.name, part)
                if price == nil then
                    skipped = skipped + 1
                elseif price < Options.BL_SellMin.Value then
                    skipped = skipped + 1
                else
                    local result = invoke(row.action, row.name, price, nil, part)
                    -- The game checks the answer is true before playing its
                    -- sell sound, so true is the success test here as well.
                    local good = type(result) == 'table' and result[1] == true
                    if good then sold = sold + 1 else refused = refused + 1 end
                    sellLabel:SetText(string.format('%s %s at %d (%s): %s',
                        row.action, row.name, price, tostring(note), good and 'sold' or 'refused'))
                    task.wait(0.3)
                end
            end
        end

        local line = string.format('Sold %d, refused %d, skipped %d, at a merchant %.0f studs away.',
            sold, refused, skipped, dist or 0)
        sellLabel:SetText(line)
        Library:Notify(line, 12)
    end

    State.BloodlinesSellRun = sellRun

    SellGrp:AddButton({ Text = 'Sell Now', Func = function() task.spawn(sellRun) end })
    SellGrp:AddButton({ Text = 'What Would It Pay', Func = function()
        task.spawn(function()
            local part, why = merchantPart()
            local rows = {}
            for _, row in ipairs(sellable('Trinket')) do rows[#rows + 1] = row end
            for _, row in ipairs(sellable('Food')) do rows[#rows + 1] = row end
            if #rows == 0 then
                Library:Notify('Nothing sellable in the backpack', 8)
                return
            end
            local total, counted = 0, 0
            for _, row in ipairs(rows) do
                local price = sellPrice(row.name, part)
                if price then total = total + price counted = counted + 1 end
            end
            Library:Notify(string.format('%d item(s) priced, %d ryo in total%s',
                counted, total, part and '' or ' (no merchant found, so unmodified)'), 12)
        end)
    end })

    -- ================================================================
    --  EVENT SHOPS
    -- ================================================================
    local ShopGrp = Tab:AddRightGroupbox('Event Shops')
    local shopLabel = ShopGrp:AddLabel('Shops: nothing bought yet.', true)

    --  Name as the remote spells it, and the table in GameManager that
    --  carries its stock. All five CONFIRMED present in the client.
    local SHOPS = {
        { label = 'Halloween (candy)', remote = 'Halloween',       table_ = 'HalloweenShopItems' },
        { label = 'Xmas',              remote = 'Xmas',            table_ = 'XmasShopItems' },
        { label = 'Wipe',              remote = 'Wipe',            table_ = 'WipeShopItems' },
        { label = 'Valentine',         remote = 'Valentine',       table_ = 'ValentineShopItems' },
        { label = 'Event collection',  remote = 'EventCollection', table_ = 'EventCollectionShopItems' },
    }
    local SHOP_LABELS = {}
    for _, row in ipairs(SHOPS) do SHOP_LABELS[#SHOP_LABELS + 1] = row.label end

    local function shopByLabel(label)
        for _, row in ipairs(SHOPS) do
            if row.label == label then return row end
        end
        return nil
    end

    ShopGrp:AddDropdown('BL_ShopPick', { Text = 'Shop', Default = SHOP_LABELS[1],
        Values = SHOP_LABELS,
        Tooltip = 'Halloween is the one whose currency is Candy' })
    ShopGrp:AddDropdown('BL_ShopItem', { Text = 'Item', Values = {}, AllowNull = true,
        Tooltip = 'Filled from the shop\'s own stock table when you list it' })

    local function listShop()
        local row = shopByLabel(Options.BL_ShopPick.Value)
        if row == nil then return nil, 'no shop picked' end
        local data = gm()
        local stock = type(data) == 'table' and data[row.table_] or nil
        if type(stock) ~= 'table' then return nil, row.table_ .. ' is not in GameManager here' end
        local names = {}
        for name in pairs(stock) do names[#names + 1] = name end
        table.sort(names)
        return names, nil, stock, row
    end

    State.BloodlinesShopStock = listShop

    -- The stock used to be four names crammed into a label. rin asked for the
    -- game's own pictures where he can see and use them, so the shop draws
    -- its stock the way the drop list does: a row each, its icon, its price
    -- and currency, and a click that picks it for the buy button.
    local shopList = ShopGrp:AddIconList({
        emptyText = 'No stock listed yet.',
        rowHeight = 26,
    })

    local shopIconCache = {}
    local function shopIcon(name)
        if type(name) ~= 'string' or name == '' then return nil end
        if shopIconCache[name] ~= nil then
            return shopIconCache[name] ~= false and shopIconCache[name] or nil
        end
        local data = State.BloodlinesData
        local url = nil
        if data and type(data.itemIcon) == 'function' then
            local okIcon, got = pcall(data.itemIcon, name, gm())
            if okIcon and type(got) == 'string' then url = got end
        end
        shopIconCache[name] = url or false
        return url
    end

    ShopGrp:AddButton({ Text = 'List The Stock', Func = function()
        local names, err, stock = listShop()
        if names == nil then
            shopLabel:SetText('Shops: ' .. tostring(err))
            shopList:SetRows({})
            Library:Notify(tostring(err), 8)
            return
        end
        pcall(function() Options.BL_ShopItem:SetValues(names) end)
        local rows, priced = {}, 0
        for _, name in ipairs(names) do
            local entry = stock[name]
            local cost = type(entry) == 'table' and entry.Price or nil
            local kind = type(entry) == 'table' and entry.PriceType or nil
            if cost then priced = priced + 1 end
            rows[#rows + 1] = {
                icon = shopIcon(name),
                text = name,
                detail = cost and (tostring(cost) .. (kind and (' ' .. tostring(kind)) or ''))
                    or 'no price',
                onClick = function()
                    pcall(function() Options.BL_ShopItem:SetValue(name) end)
                    Library:Notify('Picked ' .. name, 4)
                end,
            }
        end
        shopList:SetRows(rows)
        local line = #names .. ' item(s), ' .. priced .. ' priced. Click one to pick it.'
        shopLabel:SetText(line)
        Library:Notify(line, 8)
    end })

    ShopGrp:AddButton({ Text = 'Open The Shop', Func = function()
        local row = shopByLabel(Options.BL_ShopPick.Value)
        if row == nil then Library:Notify('Pick a shop first', 6) return end
        local ok, err = fire('open' .. row.remote .. 'Shop')
        shopLabel:SetText(ok and ('open' .. row.remote .. 'Shop fired')
            or ('open' .. row.remote .. 'Shop failed: ' .. tostring(err)))
        Library:Notify(shopLabel and ('open' .. row.remote .. 'Shop sent') or 'sent', 8)
    end })

    local function buyOnce()
        local row = shopByLabel(Options.BL_ShopPick.Value)
        if row == nil then return false, 'no shop picked' end
        local item = Options.BL_ShopItem and Options.BL_ShopItem.Value
        if type(item) ~= 'string' or item == '' then return false, 'no item picked' end
        fire('open' .. row.remote .. 'Shop')
        task.wait(0.4)
        -- buyXmasShopItem is fired with the item's key, which is its name in
        -- the stock table. The buy is an event and returns nothing, so the
        -- only honest report is that it was sent.
        local ok, err = fire('buy' .. row.remote .. 'ShopItem', item)
        if not ok then return false, tostring(err) end
        return true, item
    end

    State.BloodlinesShopBuy = buyOnce

    ShopGrp:AddButton({ Text = 'Buy The Picked Item', Func = function()
        task.spawn(function()
            local ok, note = buyOnce()
            local line = ok and ('buy sent for ' .. tostring(note))
                or ('buy not sent: ' .. tostring(note))
            shopLabel:SetText(line)
            Library:Notify(line .. '. The remote answers nothing, so check your inventory.', 12)
        end)
    end })

    return function()
        State.BloodlinesBankSlots = nil
        State.BloodlinesBankStore = nil
        State.BloodlinesBankTake = nil
        State.BloodlinesSellRun = nil
        State.BloodlinesShopBuy = nil
    end
end
