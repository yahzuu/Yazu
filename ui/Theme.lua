-- ================================================================
--  Yazu UI | ui/Theme.lua
--  Design tokens for the Aurora look. No dependencies.
--
--  Every colour, radius, gap and duration the library draws with lives
--  here. Nothing else in the library may hardcode a Color3 or a number
--  that means a size -- if you find one, it belongs in this file.
--
--  Theme.setAccent(Color3) recolours the whole UI at runtime: widgets
--  register a repaint function with Theme.onRepaint and are called in
--  registration order.
-- ================================================================

local Theme = {}

-- ── palette ───────────────────────────────────────────────────
-- A neutral near-black ground with a flat card one step above it and a
-- sunken control one step below. The old Aurora palette put a blue cast on
-- everything and leaned on gradients and transparency; cards read as glass
-- floating over the game rather than as surfaces, which is most of why the
-- hub looked busier than the references at the same spacing.
--
-- Alpha values are Roblox transparency (0 = opaque, 1 = invisible), and they
-- are now near zero on the surfaces: a panel is a colour, not a veil.

Theme.color = {
    ground       = Color3.fromRGB(11, 11, 13),   -- behind everything
    panel        = Color3.fromRGB(20, 20, 23),   -- a card
    panelDeep    = Color3.fromRGB(14, 14, 16),   -- rail, header, footer
    rail         = Color3.fromRGB(14, 14, 16),
    sunken       = Color3.fromRGB(26, 26, 30),   -- inputs, dropdowns, tracks
    stroke       = Color3.fromRGB(35, 35, 39),   -- every border
    strokeLit    = Color3.fromRGB(48, 48, 54),   -- a border under the pointer

    text         = Color3.fromRGB(233, 233, 236),
    textDim      = Color3.fromRGB(155, 155, 162),
    textFaint    = Color3.fromRGB(138, 138, 146),
    textGhost    = Color3.fromRGB(122, 122, 130),

    accent       = Color3.fromRGB(61, 220, 132),
    accentDeep   = Color3.fromRGB(38, 170, 100),
    accentGlow   = Color3.fromRGB(94, 236, 158),

    good         = Color3.fromRGB(61, 220, 132),
    warn         = Color3.fromRGB(224, 164, 88),
    bad          = Color3.fromRGB(224, 88, 88),

    knob         = Color3.fromRGB(255, 255, 255),
    shadow       = Color3.fromRGB(0, 0, 0),
}

-- Transparencies. These are deliberately near zero now: the colours above are
-- the real values, rather than white at 95% over whatever the game is drawing.
Theme.alpha = {
    panel        = 0,
    rail         = 0,
    stroke       = 0,
    -- The lit top edge on every panel is off. It read as a light catching the
    -- card from above, which suited a glassy look and suits a flat one badly:
    -- Zero Hub, Obsidian and Fluent all draw a card as one colour and one
    -- border, nothing else. strokeLit stays as a colour for hover borders.
    strokeLit    = 1,
    sunken       = 0,
    sunkenHover  = 0,
    trackOff     = 0,
    navIdle      = 1,
    navActive    = 0,
    -- A chip or pill that is not selected paints nothing at all. This used to
    -- be 0.965, which only worked because every surface colour was white; with
    -- real colours it has to be a full 1 or an idle chip reads as a selected
    -- one.
    tileIdle     = 1,
    scrim        = 0.45,
}

-- ── metrics ───────────────────────────────────────────────────

-- Corner radii, tightened against the libraries: Obsidian ships CornerRadius
-- = 4, Fluent runs 4 to 8, WindUI 8. A 20px window corner reads as a phone
-- app rather than a tool, and it eats the corner of the first card.
Theme.radius = {
    window   = 12,
    card     = 10,
    control  = 7,
    pill     = 999,
    check    = 5,
    chip     = 999,
}

Theme.size = {
    railWidth     = 186,
    headerHeight  = 68,
    rowHeight     = 22,
    controlHeight = 32,
    navHeight     = 30,
    tileHeight    = 31,
    toggleWidth   = 36,
    toggleHeight  = 20,
    knob          = 16,
    checkBox      = 15,
    sliderTrack   = 6,
    sliderKnob    = 14,
    scrollBar     = 3,
    -- Obsidian opens at 720x600 and clamps to 480x360. 1100x720 was most of a
    -- 1366x768 laptop screen, which is where the "takes up a chunk" came from.
    minWidth      = 620,
    minHeight     = 380,
    defaultWidth  = 880,
    defaultHeight = 580,
    dropdownMax   = 208,   -- open list height cap before it scrolls
}

-- Spacing, tightened the same way. Obsidian's groupboxes run 8px of padding
-- with 6px between rows; Linoria 8 and 4. 18 and 28 left the cards floating
-- in whitespace and pushed everything below the fold.
Theme.pad = {
    card      = 12,
    cardTop   = 12,
    page      = 16,
    rail      = 10,
    gap       = 11,
    gapTight  = 7,
    gapRow    = 8,
    gapLabel  = 6,
}

-- Every library in the reference set sets 14 as its body size: Obsidian uses
-- TextSize 14 in 42 places, Linoria in 29, Fluent and WindUI 14 to 15. The
-- old ladder topped out at 13 and bottomed at 10, which is why the hub read
-- as cramped on a 1080p screen before anyone touched a setting.
Theme.text = {
    title     = 22,
    heading   = 14,
    body      = 14,
    label     = 13,
    small     = 12,
    tiny      = 11,
    stat      = 22,
    mono      = 12,
}

-- Built-in fonts. Gotham is the closest thing Roblox ships to Inter and is
-- present on every client, which a custom FontFace asset is not.
Theme.font = {
    regular = Enum.Font.Gotham,
    medium  = Enum.Font.GothamMedium,
    bold    = Enum.Font.GothamBold,
    mono    = Enum.Font.Code,
}

Theme.motion = {
    fast   = 0.11,
    normal = 0.17,
    slow   = 0.26,
    easing = Enum.EasingStyle.Quint,
    dir    = Enum.EasingDirection.Out,
}

-- ── presets ───────────────────────────────────────────────────
--
-- rin picked the Tactical look off the mockups: the dense monospace idiom
-- that Neverlose, Seere, Obelus and Specter all share. It is not a recolour
-- of Aurora -- the type is monospace, the corners are nearly square, the
-- spacing is tighter and the ladder is two sizes smaller, which is what
-- makes it fit three columns where Aurora fits two.
--
-- Aurora is kept because it is what every screenshot in the thread so far
-- was taken against, and because a look is a preference rather than a
-- correctness matter. Theme.setPreset swaps between them at runtime.

local PRESETS = {}

PRESETS.aurora = {
    color = {
        ground = Color3.fromRGB(11, 11, 13),
        panel = Color3.fromRGB(20, 20, 23),
        panelDeep = Color3.fromRGB(14, 14, 16),
        rail = Color3.fromRGB(14, 14, 16),
        sunken = Color3.fromRGB(26, 26, 30),
        stroke = Color3.fromRGB(35, 35, 39),
        strokeLit = Color3.fromRGB(48, 48, 54),
        text = Color3.fromRGB(233, 233, 236),
        textDim = Color3.fromRGB(155, 155, 162),
        textFaint = Color3.fromRGB(138, 138, 146),
        textGhost = Color3.fromRGB(122, 122, 130),
        accent = Color3.fromRGB(61, 220, 132),
    },
    radius = { window = 12, card = 10, control = 7, check = 5, chip = 999 },
    text = { title = 22, heading = 14, body = 14, label = 13, small = 12, tiny = 11, stat = 22, mono = 12 },
    pad = { card = 12, cardTop = 12, page = 16, rail = 10, gap = 11, gapTight = 7, gapRow = 8, gapLabel = 6 },
    size = { railWidth = 186, headerHeight = 68, rowHeight = 22, navHeight = 30 },
    font = { regular = Enum.Font.Gotham, medium = Enum.Font.GothamMedium, bold = Enum.Font.GothamBold },
    lights = true,
}

PRESETS.tactical = {
    color = {
        ground = Color3.fromRGB(10, 10, 12),
        panel = Color3.fromRGB(13, 13, 17),
        panelDeep = Color3.fromRGB(17, 17, 21),
        rail = Color3.fromRGB(17, 17, 21),
        sunken = Color3.fromRGB(21, 21, 26),
        stroke = Color3.fromRGB(35, 35, 43),
        strokeLit = Color3.fromRGB(52, 52, 63),
        -- Brighter across the board. rin asked for it and the monospace
        -- face at 11px needs the contrast more than Gotham at 14 did: a
        -- dim secondary label was readable in the mockup and is not
        -- readable on a game behind it.
        text = Color3.fromRGB(243, 243, 248),
        textDim = Color3.fromRGB(203, 203, 213),
        textFaint = Color3.fromRGB(172, 172, 183),
        textGhost = Color3.fromRGB(142, 142, 154),
        accent = Color3.fromRGB(179, 136, 255),
    },
    -- Nearly square. Seere and Obelus draw a groupbox as a 1px rectangle
    -- with the title notched into the top edge; a 10px corner makes that
    -- read as a card instead, which is the whole difference.
    radius = { window = 3, card = 2, control = 2, check = 2, chip = 2 },
    -- Two sizes down across the board. 14px Gotham and 12px Code occupy
    -- about the same width, so the monospace does not cost anything here.
    text = { title = 15, heading = 12, body = 12, label = 11, small = 11, tiny = 10, stat = 18, mono = 11 },
    pad = { card = 9, cardTop = 10, page = 11, rail = 8, gap = 9, gapTight = 5, gapRow = 5, gapLabel = 4 },
    size = { railWidth = 168, headerHeight = 52, rowHeight = 19, navHeight = 25 },
    font = { regular = Enum.Font.Code, medium = Enum.Font.Code, bold = Enum.Font.Code },
    -- The two circles behind the window. rin called them blobs; they are off
    -- here and stay on under aurora, which was built around them.
    lights = false,
}

Theme.preset = 'tactical'

--- Names of the looks this ships with. Pure.
function Theme.presets()
    local out = {}
    for name in pairs(PRESETS) do
        out[#out + 1] = name
    end
    table.sort(out)
    return out
end

--- Is this a look we have? Pure.
function Theme.hasPreset(name)
    return type(name) == 'string' and PRESETS[string.lower(name)] ~= nil
end

--- Switch the whole look. Widgets already on screen repaint their colours
--- but keep the size they were built at, so this is best called before the
--- window opens; the UI Settings control says so.
-- @param name string 'tactical' or 'aurora'
-- @return boolean ok, string|nil why
function Theme.setPreset(name)
    if type(name) ~= 'string' then
        return false, 'setPreset expects a string'
    end
    local key = string.lower(name)
    local preset = PRESETS[key]
    if not preset then
        return false, 'no such preset: ' .. name
    end
    for group, values in pairs(preset) do
        if type(values) == 'table' then
            local target = Theme[group]
            if type(target) == 'table' then
                for field, value in pairs(values) do
                    target[field] = value
                end
            end
        else
            -- A scalar setting such as `lights`, which is not a group of
            -- fields and would be dropped by the loop above.
            Theme[group] = values
        end
    end
    Theme.preset = key
    -- The accent carries its derived shades, so it goes through the accent
    -- path rather than being written straight in.
    Theme.setAccent(preset.color.accent)
    return true
end

-- ── accent swapping ───────────────────────────────────────────

local repainters = {}

--- Register a function to be called whenever the accent changes.
-- @param fn function(Theme) -- called immediately is NOT done; call it yourself
-- @return function  a disconnect function
function Theme.onRepaint(fn)
    assert(type(fn) == 'function', 'Theme.onRepaint expects a function')
    repainters[#repainters + 1] = fn
    return function()
        for i = #repainters, 1, -1 do
            if repainters[i] == fn then
                table.remove(repainters, i)
                break
            end
        end
    end
end

local function shift(c, amount)
    local h, s, v = Color3.toHSV(c)
    v = math.clamp(v + amount, 0, 1)
    return Color3.fromHSV(h, s, v)
end

--- Set the accent colour and repaint every registered widget.
-- Derived accents (deep, glow) are computed, so a single colour is enough.
function Theme.setAccent(colour)
    if typeof(colour) ~= 'Color3' then
        return false, 'setAccent expects a Color3'
    end
    Theme.color.accent = colour
    Theme.color.accentDeep = shift(colour, -0.22)
    Theme.color.accentGlow = shift(colour, 0.06)
    for i = 1, #repainters do
        local ok, err = pcall(repainters[i], Theme)
        if not ok then
            warn('[yazu-ui] repaint failed: ' .. tostring(err))
        end
    end
    return true
end

--- Current accent as a hex string, for config files.
function Theme.accentHex()
    local c = Theme.color.accent
    return string.format('%02X%02X%02X',
        math.floor(c.R * 255 + 0.5),
        math.floor(c.G * 255 + 0.5),
        math.floor(c.B * 255 + 0.5))
end

--- Apply the shipped default look. Called once at load, below.
local function applyDefaultPreset()
    Theme.setPreset(Theme.preset)
end

--- Parse a hex string back into a Color3. Returns nil on a malformed string.
function Theme.fromHex(hex)
    if type(hex) ~= 'string' then
        return nil
    end
    hex = hex:gsub('^#', '')
    if #hex ~= 6 then
        return nil
    end
    local r = tonumber(hex:sub(1, 2), 16)
    local g = tonumber(hex:sub(3, 4), 16)
    local b = tonumber(hex:sub(5, 6), 16)
    if not r or not g or not b then
        return nil
    end
    return Color3.fromRGB(r, g, b)
end

applyDefaultPreset()

return Theme
