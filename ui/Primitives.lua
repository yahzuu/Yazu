-- ================================================================
--  Yazu UI | ui/Primitives.lua
--  The shared surfaces every widget is built on. Depends on Theme, Util.
--
--  Aurora's look is three things: a dark ground with two coloured light
--  sources behind it, panels that sit ON that ground at ~22% transparency
--  with a lit top edge, and one accent that glows.
--
--  Roblox has no backdrop blur for GUI objects. The only real blur it has
--  is a Lighting.BlurEffect, which blurs the whole 3D scene behind every
--  GUI. Primitives.backdropBlur() offers that as an opt-in; the panels
--  themselves fake depth with gradients and a lit inner stroke, which is
--  what actually sells it without touching Lighting.
-- ================================================================

return function(Theme, Util)
    local Primitives = {}

    local Lighting = game:GetService('Lighting')

    -- ── panel ─────────────────────────────────────────────────
    --- A card surface: gradient fill, hairline border, lit top edge.
    -- Returns { frame, repaint } so the accent swap can reach it.
    function Primitives.panel(props)
        props = props or {}
        local frame = Util.new('Frame', {
            Size = props.Size or UDim2.fromScale(1, 0),
            Position = props.Position,
            AnchorPoint = props.AnchorPoint,
            AutomaticSize = props.AutomaticSize or Enum.AutomaticSize.Y,
            BackgroundColor3 = Theme.color.panel,
            BackgroundTransparency = Theme.alpha.panel,
            BorderSizePixel = 0,
            LayoutOrder = props.LayoutOrder or 0,
            Name = props.Name or 'Panel',
            ClipsDescendants = props.ClipsDescendants or false,
            Parent = props.Parent,
        })
        Util.corner(props.radius or Theme.radius.card, frame)
        -- Flat. The card used to fade from panel to panelDeep top to bottom,
        -- which with real surface colours makes the bottom of every card look
        -- like a different surface from its top.
        local grad = Util.gradient(Theme.color.panel, Theme.color.panel, frame, 90)
        local border = Util.stroke(Theme.color.stroke, Theme.alpha.stroke, frame)

        -- The lit top edge. A one-pixel line inset by the corner radius reads
        -- as a highlight catching a light source above the panel.
        local lit = Util.new('Frame', {
            Size = UDim2.new(1, -(props.radius or Theme.radius.card), 0, 1),
            Position = UDim2.new(0, (props.radius or Theme.radius.card) / 2, 0, 0),
            BackgroundColor3 = Theme.color.strokeLit,
            BackgroundTransparency = Theme.alpha.strokeLit,
            BorderSizePixel = 0,
            ZIndex = 2,
            Parent = frame,
        })

        return {
            frame = frame,
            repaint = function()
                frame.BackgroundColor3 = Theme.color.panel
                frame.BackgroundTransparency = Theme.alpha.panel
                grad.Color = ColorSequence.new(Theme.color.panel, Theme.color.panel)
                border.Color = Theme.color.stroke
                border.Transparency = Theme.alpha.stroke
                lit.BackgroundColor3 = Theme.color.strokeLit
                lit.BackgroundTransparency = Theme.alpha.strokeLit
            end,
        }
    end

    -- ── sunken ────────────────────────────────────────────────
    --- An inset surface: dropdown bodies, text inputs, code blocks.
    function Primitives.sunken(props)
        props = props or {}
        local frame = Util.new('Frame', {
            Size = props.Size or UDim2.new(1, 0, 0, Theme.size.controlHeight),
            Position = props.Position,
            AutomaticSize = props.AutomaticSize or Enum.AutomaticSize.None,
            BackgroundColor3 = Theme.color.sunken,
            BackgroundTransparency = Theme.alpha.sunken,
            BorderSizePixel = 0,
            LayoutOrder = props.LayoutOrder or 0,
            Name = props.Name or 'Sunken',
            ClipsDescendants = props.ClipsDescendants or false,
            Parent = props.Parent,
        })
        Util.corner(props.radius or Theme.radius.control, frame)
        local border = Util.stroke(Theme.color.stroke, Theme.alpha.stroke, frame)

        local state = { active = false }

        local function paint()
            if state.active then
                -- A focused input keeps the sunken fill and takes an accent
                -- border at full strength. Washing the fill with accentGlow at
                -- 90% was invisible once the surfaces stopped being white.
                frame.BackgroundColor3 = Theme.color.sunken
                frame.BackgroundTransparency = Theme.alpha.sunken
                border.Color = Theme.color.accent
                border.Transparency = 0
            else
                frame.BackgroundColor3 = Theme.color.sunken
                frame.BackgroundTransparency = Theme.alpha.sunken
                border.Color = Theme.color.stroke
                border.Transparency = Theme.alpha.stroke
            end
        end

        return {
            frame = frame,
            repaint = paint,
            setActive = function(active)
                state.active = active and true or false
                paint()
            end,
            setHover = function(hovering)
                if state.active then
                    return
                end
                Util.tween(frame, Theme.motion.fast, {
                    BackgroundTransparency = hovering and Theme.alpha.sunkenHover or Theme.alpha.sunken,
                })
            end,
        }
    end

    -- ── text ──────────────────────────────────────────────────
    --- A label. Defaults are the body style; pass what differs.
    function Primitives.label(props)
        props = props or {}
        return Util.new('TextLabel', {
            Size = props.Size or UDim2.new(1, 0, 0, Theme.size.rowHeight),
            Position = props.Position,
            AnchorPoint = props.AnchorPoint,
            AutomaticSize = props.AutomaticSize or Enum.AutomaticSize.None,
            BackgroundTransparency = 1,
            Text = props.Text or '',
            TextColor3 = props.TextColor3 or Theme.color.text,
            TextSize = props.TextSize or Theme.text.body,
            Font = props.Font or Theme.font.regular,
            TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left,
            TextYAlignment = props.TextYAlignment or Enum.TextYAlignment.Center,
            TextWrapped = props.TextWrapped or false,
            TextTruncate = props.TextTruncate or Enum.TextTruncate.None,
            RichText = props.RichText or false,
            LayoutOrder = props.LayoutOrder or 0,
            Name = props.Name or 'Label',
            ZIndex = props.ZIndex or 1,
            -- Visible was not in this list, so every caller that passed
            -- Visible = false got a visible label and no error. That is how a
            -- stray breadcrumb separator and two dead page headings ended up
            -- drawn on top of the content.
            Visible = props.Visible ~= false,
            Parent = props.Parent,
        })
    end

    -- ── invisible button over a row ───────────────────────────
    --- A transparent TextButton filling its parent, for whole-row clicks.
    -- Keeping the hit target as a real TextButton means keyboard focus and
    -- MouseButton1Down both work, which a Frame with an InputBegan handler
    -- does not. Every caller listens on MouseButton1Down rather than
    -- Activated, so a control reacts on the press instead of on the release.
    function Primitives.hit(parent, zIndex)
        return Util.new('TextButton', {
            Size = UDim2.fromScale(1, 1),
            BackgroundTransparency = 1,
            Text = '',
            AutoButtonColor = false,
            ZIndex = zIndex or 10,
            Name = 'Hit',
            Parent = parent,
        })
    end

    -- ── scrolling ─────────────────────────────────────────────
    --- A scrolling frame that sizes its canvas from a list layout.
    function Primitives.scroller(props)
        props = props or {}
        local frame = Util.new('ScrollingFrame', {
            Size = props.Size or UDim2.fromScale(1, 1),
            Position = props.Position,
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            ScrollBarThickness = Theme.size.scrollBar,
            ScrollBarImageColor3 = Theme.color.textGhost,
            ScrollBarImageTransparency = 0.5,
            CanvasSize = UDim2.new(),
            AutomaticCanvasSize = Enum.AutomaticSize.Y,
            ScrollingDirection = Enum.ScrollingDirection.Y,
            ElasticBehavior = Enum.ElasticBehavior.Never,
            LayoutOrder = props.LayoutOrder or 0,
            Name = props.Name or 'Scroller',
            ClipsDescendants = true,
            Parent = props.Parent,
        })
        local layout
        if props.gap then
            layout = Util.list(props.gap, frame)
        end
        return {
            frame = frame,
            layout = layout,
            repaint = function()
                frame.ScrollBarImageColor3 = Theme.color.textGhost
            end,
        }
    end

    -- ── backdrop lights ───────────────────────────────────────
    --- The two radial lights behind the window. Roblox has no radial
    --- gradient, so each light is a circle with a transparency gradient
    --- fading to nothing at its edge.
    -- Theme.lights is false under the tactical preset: rin called the two
    -- circles blobs and asked for them gone. The holder is still built so
    -- repaint() and the maid have something to hold, it just stays empty.
    function Primitives.lights(parent)
        local holder = Util.new('Frame', {
            Size = UDim2.fromScale(1, 1),
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            ZIndex = 0,
            Name = 'Lights',
            ClipsDescendants = true,
            Parent = parent,
        })
        Util.corner(Theme.radius.window, holder)

        local function light(size, position, colour, strength)
            local circle = Util.new('Frame', {
                Size = size,
                Position = position,
                AnchorPoint = Vector2.new(0.5, 0.5),
                BackgroundColor3 = colour,
                BackgroundTransparency = strength,
                BorderSizePixel = 0,
                ZIndex = 0,
                Parent = holder,
            })
            Util.new('UICorner', {
                CornerRadius = UDim.new(1, 0),
                Parent = circle,
            })
            Util.new('UIGradient', {
                Transparency = NumberSequence.new({
                    NumberSequenceKeypoint.new(0, 0),
                    NumberSequenceKeypoint.new(0.55, 0.45),
                    NumberSequenceKeypoint.new(1, 1),
                }),
                Rotation = 90,
                Parent = circle,
            })
            return circle
        end

        if Theme.lights == false then
            return {
                frame = holder,
                repaint = function() end,
            }
        end

        local top = light(UDim2.fromScale(0.86, 0.78), UDim2.fromScale(0.84, -0.04),
            Theme.color.accentGlow, 0.72)
        local bottom = light(UDim2.fromScale(0.62, 0.58), UDim2.fromScale(0.06, 1.04),
            Color3.fromRGB(190, 120, 255), 0.84)

        return {
            frame = holder,
            repaint = function()
                top.BackgroundColor3 = Theme.color.accentGlow
                -- The lower light stays its own hue: two lights of the same
                -- colour read as one smear rather than as depth.
                bottom.BackgroundColor3 = Color3.fromRGB(190, 120, 255)
            end,
        }
    end

    -- ── optional scene blur ───────────────────────────────────
    --- Blur the 3D scene while the menu is open. Off by default: it is a
    --- global Lighting change, it is visible in screenshots and recordings,
    --- and on a weak client it costs real frames.
    -- Returns { setEnabled, destroy }.
    function Primitives.backdropBlur(size)
        local effect
        local target = size or 14

        local function ensure()
            if effect and effect.Parent then
                return effect
            end
            local ok, made = pcall(function()
                local blur = Instance.new('BlurEffect')
                blur.Name = 'YazuBackdrop'
                blur.Size = 0
                blur.Enabled = false
                blur.Parent = Lighting
                return blur
            end)
            effect = ok and made or nil
            return effect
        end

        return {
            setEnabled = function(enabled)
                local blur = ensure()
                if not blur then
                    return false
                end
                blur.Enabled = true
                Util.tween(blur, Theme.motion.slow, { Size = enabled and target or 0 })
                if not enabled then
                    task.delay(Theme.motion.slow + 0.02, function()
                        if blur and blur.Parent and blur.Size <= 0.01 then
                            blur.Enabled = false
                        end
                    end)
                end
                return true
            end,
            setSize = function(next)
                target = next
            end,
            destroy = function()
                if effect then
                    pcall(function()
                        effect:Destroy()
                    end)
                    effect = nil
                end
            end,
        }
    end

    -- ── tooltip host ──────────────────────────────────────────
    --- One tooltip bubble shared by the whole window, moved to whatever is
    --- hovered. Creating one per widget is what makes a menu feel heavy.
    function Primitives.tooltipHost(parent)
        local bubble = Util.new('Frame', {
            Size = UDim2.fromOffset(10, 10),
            AutomaticSize = Enum.AutomaticSize.XY,
            BackgroundColor3 = Theme.color.panelDeep,
            BackgroundTransparency = 0.04,
            BorderSizePixel = 0,
            Visible = false,
            ZIndex = 500,
            Name = 'Tooltip',
            Parent = parent,
        })
        Util.corner(9, bubble)
        local border = Util.stroke(Theme.color.stroke, 0.82, bubble)
        Util.padding(bubble, 7, 10, 8, 10)
        local text = Primitives.label({
            Text = '',
            TextSize = Theme.text.small,
            TextColor3 = Theme.color.textDim,
            AutomaticSize = Enum.AutomaticSize.XY,
            Size = UDim2.fromOffset(0, 0),
            ZIndex = 501,
            Parent = bubble,
        })

        local shown = false

        local function hide()
            shown = false
            bubble.Visible = false
        end

        local function show(message, position)
            if type(message) ~= 'string' or message == '' then
                hide()
                return
            end
            shown = true
            text.Text = message
            bubble.Position = UDim2.fromOffset(position.X + 14, position.Y + 16)
            bubble.Visible = true
        end

        --- Attach a tooltip to a GuiObject. Returns a disconnect function.
        local function attach(gui, message)
            local moved
            local enter = gui.MouseEnter:Connect(function(x, y)
                show(message, Vector2.new(x, y))
            end)
            moved = gui.MouseMoved:Connect(function(x, y)
                if shown then
                    bubble.Position = UDim2.fromOffset(x + 14, y + 16)
                end
            end)
            local leave = gui.MouseLeave:Connect(hide)
            return function()
                pcall(function()
                    enter:Disconnect()
                end)
                pcall(function()
                    moved:Disconnect()
                end)
                pcall(function()
                    leave:Disconnect()
                end)
            end
        end

        return {
            frame = bubble,
            attach = attach,
            hide = hide,
            repaint = function()
                bubble.BackgroundColor3 = Theme.color.panelDeep
                border.Color = Theme.color.stroke
                text.TextColor3 = Theme.color.textDim
            end,
        }
    end

    return Primitives
end
