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
-- Aurora: a cool near-black ground, two light sources, one accent.
-- Alpha values are Roblox transparency (0 = opaque, 1 = invisible).

Theme.color = {
    ground       = Color3.fromRGB(8, 10, 17),    -- behind everything
    panel        = Color3.fromRGB(28, 31, 46),   -- card top of gradient
    panelDeep    = Color3.fromRGB(16, 18, 28),   -- card bottom of gradient
    rail         = Color3.fromRGB(12, 14, 22),   -- sidebar
    sunken       = Color3.fromRGB(255, 255, 255), -- used at high transparency
    stroke       = Color3.fromRGB(255, 255, 255), -- used at high transparency
    strokeLit    = Color3.fromRGB(255, 255, 255), -- inner top highlight

    text         = Color3.fromRGB(244, 245, 250),
    textDim      = Color3.fromRGB(155, 161, 184),
    textFaint    = Color3.fromRGB(115, 122, 148),
    textGhost    = Color3.fromRGB(99, 106, 132),

    accent       = Color3.fromRGB(143, 168, 255),
    accentDeep   = Color3.fromRGB(91, 111, 224),
    accentGlow   = Color3.fromRGB(124, 155, 255),

    good         = Color3.fromRGB(91, 214, 160),
    warn         = Color3.fromRGB(232, 163, 61),
    bad          = Color3.fromRGB(232, 92, 111),

    knob         = Color3.fromRGB(255, 255, 255),
    shadow       = Color3.fromRGB(0, 0, 0),
}

-- Transparencies, kept separate so a colour can be reused at several weights.
Theme.alpha = {
    panel        = 0.22,  -- cards sit over the ground, not on it
    rail         = 0.30,
    stroke       = 0.915,
    strokeLit    = 0.93,
    sunken       = 0.955, -- inputs, dropdown bodies
    sunkenHover  = 0.93,
    trackOff     = 0.88,
    navIdle      = 1,
    navActive    = 0.93,
    tileIdle     = 0.965,
    scrim        = 0.45,
}

-- ── metrics ───────────────────────────────────────────────────

Theme.radius = {
    window   = 20,
    card     = 18,
    control  = 11,
    pill     = 999,
    check    = 5,
    chip     = 999,
}

Theme.size = {
    railWidth     = 214,
    headerHeight  = 86,
    rowHeight     = 21,
    controlHeight = 36,
    navHeight     = 34,
    tileHeight    = 33,
    toggleWidth   = 36,
    toggleHeight  = 20,
    knob          = 16,
    checkBox      = 15,
    sliderTrack   = 6,
    sliderKnob    = 14,
    scrollBar     = 3,
    minWidth      = 760,
    minHeight     = 440,
    defaultWidth  = 1100,
    defaultHeight = 720,
    dropdownMax   = 208,   -- open list height cap before it scrolls
}

Theme.pad = {
    card      = 18,
    cardTop   = 17,
    page      = 28,
    rail      = 14,
    gap       = 15,
    gapTight  = 10,
    gapRow    = 12,
    gapLabel  = 8,
}

Theme.text = {
    title     = 27,
    heading   = 13,
    body      = 13,
    label     = 12,
    small     = 11,
    tiny      = 10,
    stat      = 25,
    mono      = 11,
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

return Theme
