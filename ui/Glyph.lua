-- ================================================================
--  Yazu UI | ui/Glyph.lua
--  Icons drawn from primitives. Depends on Util.
--
--  Roblox cannot render inline vectors in a GUI, and an rbxassetid we did
--  not upload ourselves is a guess that breaks the day it is moderated.
--  So every glyph here is built out of Frames and UICorners -- it always
--  renders, it tints with the theme, and it costs nothing to load.
--
--  Each builder returns a Frame sized `size` square, with a `repaint(colour)`
--  function attached to the returned table so widgets can recolour it.
--
--  Usage:
--      local g = Glyph.chevron(10, Theme.color.textFaint)
--      g.frame.Parent = row
--      g.repaint(Theme.color.accent)
--      g.rotate(180)              -- chevron only
-- ================================================================

return function(Util)
    local Glyph = {}

    local function bar(parent, width, height, position, rotation, colour, rounded)
        local f = Util.new('Frame', {
            Size = UDim2.fromOffset(width, height),
            Position = position,
            AnchorPoint = Vector2.new(0.5, 0.5),
            Rotation = rotation,
            BackgroundColor3 = colour,
            BorderSizePixel = 0,
            Parent = parent,
        })
        if rounded then
            Util.corner(math.floor(height / 2 + 0.5), f)
        end
        return f
    end

    local function shell(size)
        return Util.new('Frame', {
            Size = UDim2.fromOffset(size, size),
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
        })
    end

    --- A downward chevron. rotate(180) turns it into an upward one.
    function Glyph.chevron(size, colour)
        local frame = shell(size)
        local arm = math.max(2, math.floor(size * 0.46))
        local thick = math.max(1, math.floor(size * 0.14 + 0.5))
        local left = bar(frame, arm, thick,
            UDim2.new(0.5, -math.floor(arm * 0.33), 0.5, 0), 45, colour, true)
        local right = bar(frame, arm, thick,
            UDim2.new(0.5, math.floor(arm * 0.33), 0.5, 0), -45, colour, true)
        local parts = { left, right }
        return {
            frame = frame,
            repaint = function(next)
                for index = 1, #parts do
                    parts[index].BackgroundColor3 = next
                end
            end,
            rotate = function(degrees)
                frame.Rotation = degrees
            end,
        }
    end

    --- A tick. Two bars meeting at the lower left.
    function Glyph.check(size, colour)
        local frame = shell(size)
        local thick = math.max(2, math.floor(size * 0.2 + 0.5))
        local shortArm = math.max(3, math.floor(size * 0.38))
        local longArm = math.max(5, math.floor(size * 0.66))
        local a = bar(frame, shortArm, thick,
            UDim2.new(0.5, -math.floor(size * 0.22), 0.5, math.floor(size * 0.14)),
            45, colour, true)
        local b = bar(frame, longArm, thick,
            UDim2.new(0.5, math.floor(size * 0.09), 0.5, math.floor(size * 0.02)),
            -45, colour, true)
        local parts = { a, b }
        return {
            frame = frame,
            repaint = function(next)
                for index = 1, #parts do
                    parts[index].BackgroundColor3 = next
                end
            end,
        }
    end

    --- A magnifier: ring plus handle.
    function Glyph.search(size, colour)
        local frame = shell(size)
        local ringSize = math.max(5, math.floor(size * 0.62))
        local ring = Util.new('Frame', {
            Size = UDim2.fromOffset(ringSize, ringSize),
            Position = UDim2.new(0, 0, 0, 0),
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            Parent = frame,
        })
        Util.corner(math.floor(ringSize / 2 + 0.5), ring)
        local ringStroke = Util.stroke(colour, 0, ring,
            math.max(1, math.floor(size * 0.12 + 0.5)))
        local handleLength = math.max(3, math.floor(size * 0.34))
        local handle = bar(frame, handleLength,
            math.max(1, math.floor(size * 0.13 + 0.5)),
            UDim2.new(0, ringSize + math.floor(handleLength * 0.3),
                      0, ringSize + math.floor(handleLength * 0.1)),
            -45, colour, true)
        return {
            frame = frame,
            repaint = function(next)
                ringStroke.Color = next
                handle.BackgroundColor3 = next
            end,
        }
    end

    --- A filled dot, optionally with a glow behind it.
    function Glyph.dot(size, colour, glow)
        local frame = shell(size)
        local halo
        if glow then
            halo = Util.new('Frame', {
                Size = UDim2.fromOffset(size * 2, size * 2),
                Position = UDim2.fromScale(0.5, 0.5),
                AnchorPoint = Vector2.new(0.5, 0.5),
                BackgroundColor3 = colour,
                BackgroundTransparency = 0.82,
                BorderSizePixel = 0,
                Parent = frame,
            })
            Util.corner(size, halo)
        end
        local core = Util.new('Frame', {
            Size = UDim2.fromScale(1, 1),
            BackgroundColor3 = colour,
            BorderSizePixel = 0,
            Parent = frame,
        })
        Util.corner(math.floor(size / 2 + 0.5), core)
        return {
            frame = frame,
            repaint = function(next)
                core.BackgroundColor3 = next
                if halo then
                    halo.BackgroundColor3 = next
                end
            end,
            setGlow = function(visible)
                if halo then
                    halo.Visible = visible
                end
            end,
        }
    end

    --- A settings mark: a ring with a centre dot. Not a cogwheel -- a cog
    --- drawn from eight rotated Frames costs more than it reads.
    function Glyph.gear(size, colour)
        local frame = shell(size)
        local ring = Util.new('Frame', {
            Size = UDim2.fromScale(1, 1),
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            Parent = frame,
        })
        Util.corner(math.floor(size / 2 + 0.5), ring)
        local ringStroke = Util.stroke(colour, 0, ring,
            math.max(1, math.floor(size * 0.11 + 0.5)))
        local centre = math.max(2, math.floor(size * 0.3))
        local core = Util.new('Frame', {
            Size = UDim2.fromOffset(centre, centre),
            Position = UDim2.fromScale(0.5, 0.5),
            AnchorPoint = Vector2.new(0.5, 0.5),
            BackgroundColor3 = colour,
            BorderSizePixel = 0,
            Parent = frame,
        })
        Util.corner(math.floor(centre / 2 + 0.5), core)
        return {
            frame = frame,
            repaint = function(next)
                ringStroke.Color = next
                core.BackgroundColor3 = next
            end,
        }
    end

    --- An X.
    function Glyph.close(size, colour)
        local frame = shell(size)
        local arm = math.max(4, math.floor(size * 0.74))
        local thick = math.max(1, math.floor(size * 0.13 + 0.5))
        local a = bar(frame, arm, thick, UDim2.fromScale(0.5, 0.5), 45, colour, true)
        local b = bar(frame, arm, thick, UDim2.fromScale(0.5, 0.5), -45, colour, true)
        local parts = { a, b }
        return {
            frame = frame,
            repaint = function(next)
                for index = 1, #parts do
                    parts[index].BackgroundColor3 = next
                end
            end,
        }
    end

    --- A horizontal rule used as a collapse mark.
    function Glyph.dash(size, colour)
        local frame = shell(size)
        local line = bar(frame, math.max(5, math.floor(size * 0.72)),
            math.max(1, math.floor(size * 0.13 + 0.5)),
            UDim2.fromScale(0.5, 0.5), 0, colour, true)
        return {
            frame = frame,
            repaint = function(next)
                line.BackgroundColor3 = next
            end,
        }
    end

    return Glyph
end
