-- ================================================================
--  Yazu | features/bloodlines_esp.lua   (ESP tab > Player Box)
--  The box ESP, format eighteen: brackets round the body, health and chakra rails together on the left
--  on its edges with their true value at the head of the rail, village
--  and bloodline justified against the right side, distance and the
--  held item along the bottom.
--
--  WHERE EVERY NUMBER COMES FROM.
--
--  CONFIRMED -- chakra, maxChakra and blood are NumberValues sitting in
--    each player's Backpack, beside `running`, `streamermode` and
--    `footsteps`. The main-game dump of a live server holds 33 of each
--    against 31 Backpacks, one per player, so these are readable for
--    everyone in the server and not only for you. That is why the rails
--    carry 847 / 1200 rather than a percentage: the real numbers are
--    there to be read. features/bloodlines.lua already reads them the
--    same way at its own ESP, which is where this was taken from.
--
--  CONFIRMED -- health is Humanoid.Health and Humanoid.MaxHealth.
--
--  CONFIRMED -- in-game name, clan, village and rank come from the
--    game's own GetPlayerList answer, which features/bloodlines.lua
--    captures and now exports as State.BloodlinesPlayerInfo. The
--    screenshot's two top lines are that answer's GameName over the
--    Roblox username.
--
--  CONFIRMED -- a bloodline is a boolean attribute on the CHARACTER,
--    true for exactly one of the known names. The list and the flags to
--    ignore come from features/bloodlines.lua, exported as
--    State.BloodlinesNames, so there is one list and not two.
--
--  DERIVED -- the box itself. The head and the root are projected to
--    the screen and the width is taken as a fixed fraction of the
--    height. Roblox rigs are near enough the same proportions that this
--    tracks the body; it is geometry, not a game value.
--
--  UNKNOWN -- the tags Zero Hub shows (Sensing, Gripping, Knocked,
--    Carrying, Sub cooldown, Arms, Staff). Each needs the attribute or
--    value the game sets for it, and none of them is named in any dump
--    I have. The row is built and its toggle is there; it draws nothing
--    until TAG_SOURCES below is filled in, and filling one in is one
--    line. Nothing else in the file is gated on them.
--
--  Drawing objects, not a BillboardGui: a billboard sized in studs
--  shrinks its text with distance, and one sized in pixels will not
--  frame the body. Twenty-three drawings per player, so the number of
--  players drawn is capped and the cap is a slider.
-- ================================================================

return function(State, Tabs, Services, Library)
    local genv = (type(getgenv) == 'function' and getgenv()) or _G
    local Toggles = genv.Toggles or Toggles
    local Options = genv.Options or Options

    local RunService = Services.RunService
    local Players = Services.Players
    local Workspace = Services.Workspace or game:GetService('Workspace')
    local LocalPlayer = Services.LocalPlayer or Players.LocalPlayer

    local Tab = Tabs and (Tabs.blPlayers or Tabs.blEsp or Tabs.ESP or Tabs.Esp or Tabs.esp)
    if not Tab then
        warn('[Yazu] box esp: no ESP tab, nothing to attach to')
        return
    end

    if type(Drawing) ~= 'table' or type(Drawing.new) ~= 'function' then
        local Grp = Tab:AddLeftGroupbox('Player Box ESP')
        Grp:AddLabel('This executor has no Drawing API, so the box ESP cannot run. '
            .. 'The text ESP on the Bloodlines tab still works.', true)
        return
    end

    local BloodPure = State.BloodlinesPure
    local playerInfo = State.BloodlinesPlayerInfo
    local names = State.BloodlinesNames

    -- ── pure ──────────────────────────────────────────────────

    local Pure = {}

    --- '847 / 1200', or '847' when there is no maximum worth printing.
    --- Nil when there is no current value, which is how a rail that has
    --- nothing to say draws nothing instead of drawing a zero.
    function Pure.valueText(current, maximum)
        if type(current) ~= 'number' or current ~= current then return nil end
        if current < 0 then current = 0 end
        if type(maximum) == 'number' and maximum == maximum and maximum > 0 then
            return string.format('%d / %d', math.floor(current + 0.5), math.floor(maximum + 0.5))
        end
        return string.format('%d', math.floor(current + 0.5))
    end

    --- The readout Zero Hub puts at the head of its health rail: a whole
    --- percentage with no space before the sign. A missing or zero maximum has
    --- no percentage to give, so it falls back to nothing rather than to 100.
    function Pure.percentText(current, maximum)
        if type(current) ~= 'number' or current ~= current then return nil end
        if type(maximum) ~= 'number' or maximum ~= maximum or maximum <= 0 then return nil end
        if current < 0 then current = 0 end
        if current > maximum then current = maximum end
        return string.format('%d%%', math.floor(current / maximum * 100 + 0.5))
    end

    --- The readout for a rail, in whichever style is asked for.
    function Pure.railText(style, current, maximum)
        if style == 'Percent' then
            return Pure.percentText(current, maximum) or Pure.valueText(current, maximum)
        end
        return Pure.valueText(current, maximum)
    end

    --- How full a rail is, 0 to 1. A missing maximum means a full rail,
    --- because a bar with no scale should not read as empty.
    function Pure.fillOf(current, maximum)
        if type(current) ~= 'number' or current ~= current or current <= 0 then return 0 end
        if type(maximum) ~= 'number' or maximum ~= maximum or maximum <= 0 then return 1 end
        local fraction = current / maximum
        if fraction < 0 then return 0 end
        if fraction > 1 then return 1 end
        return fraction
    end

    --- The box, from the two projected points. Returns left, top, width,
    --- height. Width is a fixed fraction of height, floored so a distant
    --- player still has a box rather than a line.
    function Pure.boxFrom(topX, topY, bottomY, ratio)
        local height = bottomY - topY
        if type(height) ~= 'number' or height ~= height then height = 6 end
        if height < 6 then height = 6 end
        -- Capped. WorldToViewportPoint reports a player standing in the camera
        -- as on screen with a foot point thousands of pixels below the
        -- viewport, and the box then fills the screen and hides the fight.
        -- 1600 is taller than any monitor's usable height and still bounded.
        if height > 1600 then height = 1600 end
        local width = height * (ratio or 0.52)
        if type(width) ~= 'number' or width ~= width then width = 4 end
        if width < 4 then width = 4 end
        if width > 900 then width = 900 end
        return topX - width / 2, topY, width, height
    end

    --- Health green when healthy, amber when hurt, red when nearly out.
    --- Returns r, g, b in 0-255, so the caller can build the Color3.
    function Pure.healthColour(fraction)
        if type(fraction) ~= 'number' or fraction ~= fraction then return 160, 160, 160 end
        if fraction > 1 then fraction = 1 elseif fraction < 0 then fraction = 0 end
        if fraction >= 0.5 then
            -- green to amber over the top half
            local t = (1 - fraction) * 2
            return math.floor(63 + t * (255 - 63)), math.floor(224 - t * (224 - 180)), math.floor(125 - t * 48)
        end
        -- amber to red over the bottom half
        local t = 1 - fraction * 2
        return 255, math.floor(180 - t * 180), math.floor(77 - t * 17)
    end

    --- 'Rogue - S Rated', or whichever half is known, or nil.
    function Pure.villageText(entry)
        if type(entry) ~= 'table' then return nil end
        if entry.village and entry.rank then return entry.village .. ' - ' .. entry.rank end
        return entry.village or entry.rank
    end

    --- The bottom line: distance first because that is what you glance
    --- for, then whatever is in their hand.
    function Pure.bottomText(distance, held)
        local bits = {}
        if type(distance) == 'number' and distance == distance then
            bits[#bits + 1] = string.format('%dm', math.floor(distance + 0.5))
        end
        if type(held) == 'string' and held ~= '' then bits[#bits + 1] = held end
        if #bits == 0 then return nil end
        return table.concat(bits, '  -  ')
    end

    --- The one attribute that names a bloodline. `ignore` holds the
    --- boolean attributes that are true but mean something else.
    function Pure.bloodlineOf(attributes, list, ignore)
        if type(attributes) ~= 'table' or type(list) ~= 'table' then return nil end
        local skip = {}
        if type(ignore) == 'table' then
            for _, name in ipairs(ignore) do skip[name] = true end
        end
        for _, name in ipairs(list) do
            if attributes[name] == true and not skip[name] then return name end
        end
        return nil
    end

    --- Which players get drawn: the nearest `limit`, inside `maxDistance`.
    --- `entries` is an array of { player = ..., d = number }.
    function Pure.pickDrawn(entries, maxDistance, limit)
        local out = {}
        for _, entry in ipairs(entries) do
            if type(entry.d) == 'number' and entry.d <= maxDistance then out[#out + 1] = entry end
        end
        table.sort(out, function(a, b) return a.d < b.d end)
        while #out > limit do table.remove(out) end
        return out
    end

    State.BloodlinesBoxEspPure = Pure

    -- ── tags ──────────────────────────────────────────────────
    --
    -- Fill one of these in and that tag starts drawing. Each entry is
    -- the label and a function given the character model and the player;
    -- return true to show it. They are all false because no dump I have
    -- names the attribute or value the game sets for any of them, and a
    -- guessed attribute name silently never fires, which is worse than
    -- an empty row.
    local TAG_SOURCES = {
        { label = 'SENSING',  urgent = true,  read = function() return false end },
        { label = 'GRIPPING', urgent = true,  read = function() return false end },
        { label = 'KNOCKED',  urgent = true,  read = function() return false end },
        { label = 'CARRYING', urgent = false, read = function() return false end },
        { label = 'STAFF',    urgent = false, read = function() return false end },
    }
    local TAGS_READY = false
    for _, tag in ipairs(TAG_SOURCES) do
        if tag.read ~= nil and tag.read() == true then TAGS_READY = true end
    end

    -- ── drawing ───────────────────────────────────────────────

    local Camera = Workspace.CurrentCamera

    local COLOUR = {
        -- Retuned to sit with the hub's palette, which is no longer blue. The
        -- ESP keeps its own table on purpose: it draws over the game, where
        -- the menu's surface colours mean nothing and only contrast does.
        bracket  = Color3.fromRGB(224, 88, 88),
        friendly = Color3.fromRGB(61, 220, 132),
        name     = Color3.fromRGB(255, 255, 255),
        user     = Color3.fromRGB(94, 196, 255),
        village  = Color3.fromRGB(224, 164, 88),
        blood    = Color3.fromRGB(198, 150, 255),
        bottom   = Color3.fromRGB(176, 176, 184),
        chakra   = Color3.fromRGB(94, 166, 255),
        bloodBar = Color3.fromRGB(224, 88, 88),
        railBg   = Color3.fromRGB(40, 40, 46),
        urgent   = Color3.fromRGB(255, 120, 120),
        calm     = Color3.fromRGB(61, 220, 132),
    }

    local BLACK = Color3.new(0, 0, 0)

    local function draw(kind, props)
        local object = Drawing.new(kind)
        for key, value in pairs(props) do object[key] = value end
        return object
    end

    local function text(size, colour, centre)
        return draw('Text', {
            Visible = false, Size = size, Font = 2, Outline = true,
            OutlineColor = BLACK, Color = colour, Center = centre == true,
        })
    end

    local function line()
        return draw('Line', { Visible = false, Thickness = 1, Color = COLOUR.bracket, Transparency = 1 })
    end

    local function square(colour, filled)
        return draw('Square', {
            Visible = false, Thickness = 1, Filled = filled == true,
            Color = colour, Transparency = 1,
        })
    end

    local entries = {}

    local function makeEntry()
        local e = {
            corners = {},
            box = square(COLOUR.bracket, false),
            railBg = {}, railFill = {},
            name = text(14, COLOUR.name, true),
            user = text(12, COLOUR.user, true),
            tags = text(11, COLOUR.urgent, true),
            hpText = text(12, COLOUR.name, false),
            ckText = text(11, COLOUR.chakra, false),
            blText = text(11, COLOUR.bloodBar, false),
            side1 = text(12, COLOUR.village, false),
            side2 = text(12, COLOUR.blood, false),
            bottom = text(12, COLOUR.bottom, true),
        }
        for index = 1, 8 do e.corners[index] = line() end
        for index = 1, 3 do
            e.railBg[index] = square(COLOUR.railBg, true)
            e.railFill[index] = square(COLOUR.chakra, true)
        end
        return e
    end

    local function hideEntry(e)
        for _, object in ipairs(e.corners) do object.Visible = false end
        e.box.Visible = false
        for index = 1, 3 do
            e.railBg[index].Visible = false
            e.railFill[index].Visible = false
        end
        e.name.Visible = false
        e.user.Visible = false
        e.tags.Visible = false
        e.hpText.Visible = false
        e.ckText.Visible = false
        e.blText.Visible = false
        e.side1.Visible = false
        e.side2.Visible = false
        e.bottom.Visible = false
    end

    local function removeEntry(key)
        local e = entries[key]
        if not e then return end
        for _, object in ipairs(e.corners) do pcall(function() object:Remove() end) end
        pcall(function() e.box:Remove() end)
        for index = 1, 3 do
            pcall(function() e.railBg[index]:Remove() end)
            pcall(function() e.railFill[index]:Remove() end)
        end
        pcall(function() e.name:Remove() end)
        pcall(function() e.user:Remove() end)
        pcall(function() e.tags:Remove() end)
        pcall(function() e.hpText:Remove() end)
        pcall(function() e.ckText:Remove() end)
        pcall(function() e.blText:Remove() end)
        pcall(function() e.side1:Remove() end)
        pcall(function() e.side2:Remove() end)
        pcall(function() e.bottom:Remove() end)
        entries[key] = nil
    end

    local function clearAll()
        for key in pairs(entries) do removeEntry(key) end
    end

    --- The eight short lines that make four corner brackets.
    local function paintCorners(e, left, top, width, height, colour, arm)
        local right, bottom = left + width, top + height
        local parts = {
            { left, top, left + arm, top }, { left, top, left, top + arm },
            { right, top, right - arm, top }, { right, top, right, top + arm },
            { left, bottom, left + arm, bottom }, { left, bottom, left, bottom - arm },
            { right, bottom, right - arm, bottom }, { right, bottom, right, bottom - arm },
        }
        for index, part in ipairs(parts) do
            local object = e.corners[index]
            object.From = Vector2.new(part[1], part[2])
            object.To = Vector2.new(part[3], part[4])
            object.Color = colour
            object.Visible = true
        end
    end

    --- One rail: a background the full height and a fill growing from the
    --- bottom, which is how a bar on a vertical edge should read.
    local function paintRail(e, index, x, top, height, fraction, colour, thickness)
        local bg, fill = e.railBg[index], e.railFill[index]
        bg.Size = Vector2.new(thickness, height)
        bg.Position = Vector2.new(x, top)
        bg.Color = COLOUR.railBg
        bg.Visible = true
        local filled = height * fraction
        if filled < 1 and fraction > 0 then filled = 1 end
        fill.Size = Vector2.new(thickness, filled)
        fill.Position = Vector2.new(x, top + height - filled)
        fill.Color = colour
        fill.Visible = filled > 0
    end

    local function backpackNumber(player, name)
        local pack = player:FindFirstChild('Backpack')
        local value = pack and pack:FindFirstChild(name)
        if value and value:IsA('ValueBase') and type(value.Value) == 'number' then return value.Value end
        return nil
    end

    local function heldName(character)
        local tool = character:FindFirstChildOfClass('Tool')
        if tool then return tool.Name end
        return nil
    end

    local function tagsFor(character, player)
        if not TAGS_READY then return nil, false end
        local shown, urgent = {}, false
        for _, tag in ipairs(TAG_SOURCES) do
            local ok, result = pcall(tag.read, character, player)
            if ok and result == true then
                shown[#shown + 1] = tag.label
                if tag.urgent then urgent = true end
            end
        end
        if #shown == 0 then return nil, false end
        return table.concat(shown, '  '), urgent
    end

    -- ── the loop ──────────────────────────────────────────────

    local function enabled()
        return Toggles and Toggles.BLE_Box and Toggles.BLE_Box.Value == true
    end
    State.BloodlinesBoxEspOn = enabled

    local function option(flag, fallback)
        local entry = Options and Options[flag]
        if entry and entry.Value ~= nil then return entry.Value end
        return fallback
    end

    local function toggled(flag, fallback)
        local entry = Toggles and Toggles[flag]
        if entry and entry.Value ~= nil then return entry.Value end
        return fallback
    end

    RunService.RenderStepped:Connect(function()
        if not enabled() then
            for key in pairs(entries) do hideEntry(entries[key]) end
            return
        end

        Camera = Workspace.CurrentCamera
        local myChar = LocalPlayer.Character
        local myRoot = myChar and myChar:FindFirstChild('HumanoidRootPart')
        if not Camera or not myRoot then
            for key in pairs(entries) do hideEntry(entries[key]) end
            return
        end

        local candidates = {}
        for _, player in ipairs(Players:GetPlayers()) do
            if player ~= LocalPlayer then
                local character = player.Character
                local root = character and character:FindFirstChild('HumanoidRootPart')
                local head = character and character:FindFirstChild('Head')
                local humanoid = character and character:FindFirstChildOfClass('Humanoid')
                if root and head and humanoid and humanoid.Health > 0 then
                    candidates[#candidates + 1] = {
                        player = player, character = character, root = root,
                        head = head, humanoid = humanoid,
                        d = (root.Position - myRoot.Position).Magnitude,
                    }
                end
            end
        end

        local drawn = Pure.pickDrawn(candidates,
            option('BLE_Distance', 2000), option('BLE_MaxDrawn', 12))

        local seen = {}
        local textSize = option('BLE_TextSize', 13)
        local railWidth = option('BLE_RailWidth', 3)

        for _, item in ipairs(drawn) do
            local key = item.player
            local topPoint, topVisible = Camera:WorldToViewportPoint(item.head.Position + Vector3.new(0, 0.7, 0))
            local bottomPoint = Camera:WorldToViewportPoint(item.root.Position - Vector3.new(0, 3.2, 0))

            if topVisible then
                seen[key] = true
                local e = entries[key]
                if not e then
                    e = makeEntry()
                    entries[key] = e
                end

                local left, top, width, height = Pure.boxFrom(topPoint.X, topPoint.Y, bottomPoint.Y,
                    option('BLE_BoxRatio', 0.52))
                local right = left + width

                local hpFraction = Pure.fillOf(item.humanoid.Health, item.humanoid.MaxHealth)
                local r, g, b = Pure.healthColour(hpFraction)
                local hpColour = Color3.fromRGB(r, g, b)
                local frameColour = toggled('BLE_HealthColour', true) and hpColour or COLOUR.bracket

                -- the frame: brackets, a full box, or neither
                local style = option('BLE_Style', 'Brackets')
                for _, object in ipairs(e.corners) do object.Visible = false end
                e.box.Visible = false
                if style == 'Brackets' then
                    paintCorners(e, left, top, width, height, frameColour,
                        math.max(4, math.min(width, height) * 0.3))
                elseif style == 'Box' then
                    e.box.Size = Vector2.new(width, height)
                    e.box.Position = Vector2.new(left, top)
                    e.box.Color = frameColour
                    e.box.Visible = true
                end

                -- left edge: health, with its true value at the head of the rail
                for index = 1, 3 do
                    e.railBg[index].Visible = false
                    e.railFill[index].Visible = false
                end
                e.hpText.Visible = false
                e.ckText.Visible = false
                e.blText.Visible = false

                local valueStyle = option('BLE_ValueStyle', 'Percent')
                local leftCursor = left - railWidth - 3
                if toggled('BLE_HealthBar', true) then
                    paintRail(e, 1, leftCursor, top, height, hpFraction, hpColour, railWidth)
                    local label = Pure.railText(valueStyle, item.humanoid.Health, item.humanoid.MaxHealth)
                    if label and toggled('BLE_Values', true) then
                        e.hpText.Text = label
                        e.hpText.Size = textSize - 1
                        e.hpText.Color = hpColour
                        e.hpText.Position = Vector2.new(leftCursor - 4 - e.hpText.TextBounds.X, top - 1)
                        e.hpText.Visible = true
                    end
                    leftCursor = leftCursor - railWidth - 2
                end

                -- chakra sits beside health on the left, the way Zero Hub draws it,
                -- rather than across the body on the right edge
                if toggled('BLE_ChakraBar', true) then
                    local chakra = backpackNumber(item.player, 'chakra')
                    local maxChakra = backpackNumber(item.player, 'maxChakra')
                    if chakra then
                        paintRail(e, 2, leftCursor, top, height,
                            Pure.fillOf(chakra, maxChakra), COLOUR.chakra, railWidth)
                        local label = Pure.railText(valueStyle, chakra, maxChakra)
                        if label and toggled('BLE_Values', true) then
                            e.ckText.Text = label
                            e.ckText.Size = textSize - 2
                            e.ckText.Color = COLOUR.chakra
                            e.ckText.Position = Vector2.new(leftCursor - 4 - e.ckText.TextBounds.X, top - 1 + textSize)
                            e.ckText.Visible = true
                        end
                        leftCursor = leftCursor - railWidth - 2
                    end
                end

                -- blood keeps the right edge to itself
                local rightCursor = right + 3
                if toggled('BLE_BloodBar', true) then
                    local blood = backpackNumber(item.player, 'blood')
                    if blood then
                        paintRail(e, 3, rightCursor, top, height,
                            Pure.fillOf(blood, 100), COLOUR.bloodBar, railWidth)
                        local label = Pure.railText(valueStyle, blood, 100)
                        if label and toggled('BLE_Values', true) then
                            e.blText.Text = label
                            e.blText.Size = textSize - 2
                            e.blText.Position = Vector2.new(rightCursor, top - 1)
                            e.blText.Visible = true
                        end
                        rightCursor = rightCursor + railWidth + 3
                    end
                end

                -- above the box: in-game name, username, tags
                local info = playerInfo and playerInfo(item.player.UserId) or nil
                local cursor = top - 4

                e.tags.Visible = false
                if toggled('BLE_Tags', true) then
                    local tagText, urgent = tagsFor(item.character, item.player)
                    if tagText then
                        e.tags.Text = tagText
                        e.tags.Size = textSize - 2
                        e.tags.Color = urgent and COLOUR.urgent or COLOUR.calm
                        e.tags.Position = Vector2.new(left + width / 2, cursor - (textSize - 2))
                        e.tags.Visible = true
                        cursor = cursor - (textSize - 2) - 1
                    end
                end

                e.user.Visible = false
                if toggled('BLE_Username', true) then
                    e.user.Text = '@' .. item.player.Name
                    e.user.Size = textSize - 2
                    e.user.Position = Vector2.new(left + width / 2, cursor - (textSize - 2))
                    e.user.Visible = true
                    cursor = cursor - (textSize - 2) - 1
                end

                e.name.Text = (info and info.gameName) or item.player.DisplayName or item.player.Name
                e.name.Size = textSize + 1
                e.name.Color = COLOUR.name
                e.name.Position = Vector2.new(left + width / 2, cursor - (textSize + 1))
                e.name.Visible = true

                -- right of the rails: village and rank, then bloodline
                local sideX = rightCursor + 2
                local sideY = top + 1

                e.side1.Visible = false
                if toggled('BLE_Village', true) then
                    local village = Pure.villageText(info)
                    if village then
                        e.side1.Text = village
                        e.side1.Size = textSize - 1
                        e.side1.Position = Vector2.new(sideX, sideY)
                        e.side1.Visible = true
                        sideY = sideY + textSize
                    end
                end

                e.side2.Visible = false
                if toggled('BLE_Bloodline', true) and names then
                    local attributes = item.character:GetAttributes()
                    local bloodline = Pure.bloodlineOf(attributes, names.list, names.ignore)
                    if bloodline then
                        e.side2.Text = bloodline
                        e.side2.Size = textSize - 1
                        e.side2.Position = Vector2.new(sideX, sideY)
                        e.side2.Visible = true
                    end
                end

                -- along the bottom: distance, then what is in their hand
                e.bottom.Visible = false
                local held = toggled('BLE_Held', true) and heldName(item.character) or nil
                local bottomText = Pure.bottomText(toggled('BLE_Distance2', true) and item.d or nil, held)
                if bottomText then
                    e.bottom.Text = bottomText
                    e.bottom.Size = textSize - 1
                    e.bottom.Position = Vector2.new(left + width / 2, top + height + 3)
                    e.bottom.Visible = true
                end
            end
        end

        for key, e in pairs(entries) do
            if not seen[key] then hideEntry(e) end
        end
    end)

    Players.PlayerRemoving:Connect(function(player) removeEntry(player) end)

    -- ── UI ────────────────────────────────────────────────────

    local Grp = Tab:AddRightGroupbox('Player Box ESP')
    -- Twenty controls on one card, already divided into three blocks by
    -- two dividers. The dividers become cards: what the box looks like,
    -- what is written on it, and how big and how far.
    local EspBox = {
        labels = Tab:AddLeftGroupbox('Labels'),
        size   = Tab:AddLeftGroupbox('Size And Range'),
    }

    Grp:AddToggle('BLE_Box', {
        Text = 'Player ESP',
        Default = false,
        Tooltip = 'Replaces the text labels on players. NPCs, items and fruits keep theirs.',
        Callback = function(on)
            if not on then
                for key in pairs(entries) do hideEntry(entries[key]) end
            end
        end,
    })
    Grp:AddDropdown('BLE_Style', {
        Text = 'Frame', Default = 1, Values = { 'Brackets', 'Box', 'None' },
    })
    Grp:AddToggle('BLE_HealthColour', { Text = 'Frame follows health', Default = false,
        Tooltip = 'Off: the brackets stay white and only the health rail carries the colour, which is how Zero Hub draws it.' })
    Grp:AddDropdown('BLE_ValueStyle', { Text = 'Rail readout', Values = { 'Percent', 'Exact' },
        Default = 'Percent', Tooltip = 'Percent reads 100%. Exact reads 100 / 100.' })
    Grp:AddToggle('BLE_Values', {
        Text = 'True values, not percentages',
        Default = true,
        Tooltip = 'Prints 847 / 1200 at the head of each rail. Off leaves the bars with no numbers.',
    })

    EspBox.labels:AddToggle('BLE_HealthBar', { Text = 'Health bar (left edge)', Default = true })
    EspBox.labels:AddToggle('BLE_ChakraBar', { Text = 'Chakra bar (left, beside health)', Default = true })
    EspBox.labels:AddToggle('BLE_BloodBar', { Text = 'Blood bar (right edge)', Default = false })
    EspBox.labels:AddToggle('BLE_Username', { Text = '@username under the name', Default = true })
    EspBox.labels:AddToggle('BLE_Village', { Text = 'Village and rank', Default = true })
    EspBox.labels:AddToggle('BLE_Bloodline', { Text = 'Bloodline', Default = true })
    EspBox.labels:AddToggle('BLE_Distance2', { Text = 'Distance (bottom)', Default = true })
    EspBox.labels:AddToggle('BLE_Held', { Text = 'Held item (bottom)', Default = true })
    EspBox.labels:AddToggle('BLE_Tags', {
        Text = 'Tags',
        Default = true,
        Tooltip = 'Sensing, Gripping, Knocked and the rest. The row is built but draws nothing until the game value behind each one is known.',
    })

    EspBox.size:AddSlider('BLE_Distance', { Text = 'Max Distance', Default = 2000, Min = 100, Max = 5000, Rounding = 0 })
    EspBox.size:AddSlider('BLE_MaxDrawn', {
        Text = 'Draw Nearest', Default = 12, Min = 1, Max = 30, Rounding = 0,
        Tooltip = 'Each player costs twenty-three drawings. Twelve is comfortable; thirty is a full server and will cost frames.',
    })
    EspBox.size:AddSlider('BLE_TextSize', { Text = 'Text Size', Default = 13, Min = 9, Max = 22, Rounding = 0 })
    EspBox.size:AddSlider('BLE_RailWidth', { Text = 'Bar Thickness', Default = 3, Min = 2, Max = 8, Rounding = 0 })
    EspBox.size:AddSlider('BLE_BoxRatio', { Text = 'Box Width', Default = 0.52, Min = 0.3, Max = 1, Rounding = 2 })

    if not TAGS_READY then
        Grp:AddLabel('Tags are wired but silent: no dump names the value the game sets '
            .. 'for Sensing, Gripping or Knocked. One line each in TAG_SOURCES turns them on.', true)
    end

    Grp:AddButton({ Text = 'Clear Drawings', Func = function()
        clearAll()
        Library:Notify('Box ESP: drawings cleared', 3)
    end })
end
