-- Stub for the icon suite. Util.new records what was asked for instead of
-- touching Roblox, and typeof/Color3/UDim2/Enum are the few globals Icons
-- reaches for when it builds an ImageLabel.
ICONS_FACTORY = nil

local function stubColor3(r, g, b)
    return { __kind = 'Color3', R = r / 255, G = g / 255, B = b / 255 }
end

Color3 = {
    fromRGB = stubColor3,
    new = function(r, g, b) return { __kind = 'Color3', R = r, G = g, B = b } end,
}

UDim2 = {
    fromOffset = function(x, y) return { __kind = 'UDim2', X = x, Y = y } end,
}

Enum = {
    ScaleType = { Fit = 'Fit' },
}

function typeof(v)
    if type(v) == 'table' and v.__kind then
        return v.__kind
    end
    return type(v)
end

ICON_UTIL = {
    new = function(class, props)
        local inst = { ClassName = class }
        for k, v in pairs(props or {}) do
            inst[k] = v
        end
        return inst
    end,
}
