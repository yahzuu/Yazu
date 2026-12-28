-- ================================================================
--  Yazu UI | ui/Tabbox.lua
--  A card whose body is a set of inner tabs. Depends on Theme, Util,
--  Primitives, Glyph, Card.
--
--  The hub uses these where one card would otherwise run to forty rows
--  (Shooting / Ball / Defense, Read / Opponent Book / Aim). Each inner tab is
--  a real Card with its header hidden, so every add* method, the flag capture
--  and the destroy walk all behave exactly as they do on a normal card.
-- ================================================================

return function(Theme, Util, Primitives, Glyph, Card)
    local Tabbox = {}
    Tabbox.__index = Tabbox

    local STRIP = 32
    local CHIP_PAD = 11

    function Tabbox.new(parent, options)
        options = options or {}
        local self = setmetatable({}, Tabbox)
        self._maid = Util.maid()
        self._overlay = options.overlay
        self._tabs = {}
        self._active = nil
        self.kind = 'tabbox'

        self._panel = Primitives.panel({
            Size = UDim2.new(1, 0, 0, 0),
            AutomaticSize = Enum.AutomaticSize.Y,
            LayoutOrder = options.order or 0,
            Name = 'Tabbox',
            ClipsDescendants = true,
            Parent = parent,
        })
        self.frame = self._panel.frame
        self._maid:give(self.frame)

        self._strip = Util.new('Frame', {
            Size = UDim2.new(1, -(Theme.pad.card * 2), 0, STRIP),
            Position = UDim2.fromOffset(Theme.pad.card, 6),
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            ZIndex = 3,
            Name = 'Strip',
            Parent = self.frame,
        })
        Util.new('UIListLayout', {
            Padding = UDim.new(0, 6),
            FillDirection = Enum.FillDirection.Horizontal,
            VerticalAlignment = Enum.VerticalAlignment.Center,
            SortOrder = Enum.SortOrder.LayoutOrder,
            Parent = self._strip,
        })

        self._body = Util.new('Frame', {
            Size = UDim2.new(1, 0, 0, 0),
            Position = UDim2.fromOffset(0, STRIP + 6),
            AutomaticSize = Enum.AutomaticSize.Y,
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            ZIndex = 2,
            Name = 'Body',
            Parent = self.frame,
        })

        self._maid:give(Theme.onRepaint(function()
            self:_paint()
        end))
        self:_paint()
        return self
    end

    function Tabbox:_paint()
        self._panel.repaint()
        for index = 1, #self._tabs do
            self._tabs[index].paint()
        end
    end

    --- @return a Card, with its header hidden, plus the usual add* methods
    function Tabbox:addTab(name)
        local chip = Util.new('Frame', {
            Size = UDim2.fromOffset(10, 24),
            AutomaticSize = Enum.AutomaticSize.X,
            BackgroundColor3 = Theme.color.stroke,
            BackgroundTransparency = Theme.alpha.tileIdle,
            BorderSizePixel = 0,
            LayoutOrder = #self._tabs + 1,
            ZIndex = 4,
            Name = 'Chip',
            Parent = self._strip,
        })
        Util.corner(Theme.radius.pill, chip)
        local chipBorder = Util.stroke(Theme.color.stroke, 1, chip)
        Util.padding(chip, 0, CHIP_PAD, 0, CHIP_PAD)

        local chipText = Primitives.label({
            Text = tostring(name),
            TextSize = Theme.text.label,
            TextColor3 = Theme.color.textDim,
            AutomaticSize = Enum.AutomaticSize.X,
            Size = UDim2.fromOffset(0, 24),
            ZIndex = 5,
            Parent = chip,
        })

        local chipHit = Primitives.hit(chip, 6)

        -- The inner card carries the widgets. Its own header is switched off:
        -- the chip above is the title.
        local card = Card.new(self._body, {
            title = tostring(name),
            overlay = self._overlay,
            order = #self._tabs + 1,
        })
        card._header.Visible = false
        card._body.Position = UDim2.fromOffset(0, 0)
        card.frame.Visible = false
        -- The inner card is a plain container: the tabbox panel already draws
        -- the border and the shadow, so a second one inside reads as a seam.
        card.frame.BackgroundTransparency = 1
        for _, child in ipairs(card.frame:GetChildren()) do
            if child:IsA('UIStroke') then
                child.Enabled = false
            end
        end

        local entry = {
            name = tostring(name),
            card = card,
            chip = chip,
        }

        function entry.paint()
            local active = self._active == entry
            chipText.TextColor3 = active and Theme.color.text or Theme.color.textDim
            chipText.Font = active and Theme.font.medium or Theme.font.regular
            chip.BackgroundColor3 = active and Theme.color.accent or Theme.color.stroke
            chip.BackgroundTransparency = active and 0.87 or Theme.alpha.tileIdle
            chipBorder.Color = active and Theme.color.accent or Theme.color.stroke
            chipBorder.Transparency = active and 0.62 or 1
            card.frame.Visible = active
        end

        self._maid:give(chipHit.Activated:Connect(function()
            self:select(entry)
        end))

        self._tabs[#self._tabs + 1] = entry

        if not self._active then
            self:select(entry)
        else
            entry.paint()
        end

        return card
    end

    function Tabbox:select(entry)
        if type(entry) == 'string' then
            for index = 1, #self._tabs do
                if self._tabs[index].name == entry then
                    entry = self._tabs[index]
                    break
                end
            end
        end
        if type(entry) ~= 'table' then
            return false
        end
        self._active = entry
        for index = 1, #self._tabs do
            self._tabs[index].paint()
        end
        return true
    end

    function Tabbox:getTab(name)
        for index = 1, #self._tabs do
            if self._tabs[index].name == name then
                return self._tabs[index].card
            end
        end
        return nil
    end

    function Tabbox:setVisible(visible)
        self.frame.Visible = visible and true or false
    end

    function Tabbox:destroy()
        for index = #self._tabs, 1, -1 do
            pcall(function()
                self._tabs[index].card:destroy()
            end)
        end
        self._tabs = {}
        self._maid:destroy()
    end

    return Tabbox
end
