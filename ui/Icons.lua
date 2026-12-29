-- ================================================================
--  Yazu UI | ui/Icons.lua
--  Tab marks loaded from uploaded Roblox images. Depends on Util.
--
--  Glyph.lua draws marks out of Frames because an rbxassetid we did not
--  upload is a guess. This file is the other half: the marks rin uploaded
--  to their own account, which can be arbitrary art rather than whatever
--  three rectangles can spell.
--
--  There are two ways in, tried in this order:
--
--  1. The executor's own workspace. The PNGs live in the repo under
--     assets/icons/; the hub writefiles them once into the executor folder
--     and getcustomasset hands back a content id Roblox will draw. No
--     upload, no moderation, and new art arrives on the next execute.
--     This is the path rin asked for and the one that should win.
--
--  2. Roblox asset ids, for the day an executor turns out to have no
--     getcustomasset. Every id below is 0 until someone uploads the files
--     and sets them. 0 is the unset marker and is never treated as real.
--
--  If both are unavailable every call returns nil and the caller falls back
--  to Glyph's drawn marks. Nothing in the hub depends on either path.
--
--  PROVENANCE: ids are [not set | the workspace path is the live one]
-- ================================================================

return function(Util)
    local Icons = {}

    -- Bump when the art changes. It is part of the file name, so a bump
    -- makes every client fetch again instead of drawing a stale cache.
    Icons.VERSION = 1
    Icons.FOLDER = 'yazu/icons'
    Icons.BASE = 'https://raw.githubusercontent.com/yahzuu/Yazu/main/assets/icons/'

    -- Filled by fetchAll. name -> content id string.
    Icons.CACHE = {}

    -- The sixteen marks, in the order they were drawn. Keys match the tab
    -- ids the window uses, so a lookup is Icons.ASSETS[tabId].
    Icons.ASSETS = {
        -- universal
        aimbot    = 0,
        esp       = 0,
        misc      = 0,
        dumper    = 0,
        spy       = 0,
        settings  = 0,
        -- bloodlines
        overview  = 0,
        farm      = 0,
        dodge     = 0,
        combat    = 0,
        boxesp    = 0,
        drops     = 0,
        recorder  = 0,
        safety    = 0,
        -- marks
        universal = 0,
        logo      = 0,
    }

    -- The order the PNGs are listed in on disk, which is also the order a
    -- bulk upload hands them back. Used by parseIdList when rin pastes a
    -- plain list with no names against it.
    Icons.ORDER = {
        'aimbot', 'boxesp', 'combat', 'dodge', 'drops', 'dumper',
        'esp', 'farm', 'logo', 'misc', 'overview', 'recorder',
        'safety', 'settings', 'spy', 'universal',
    }

    --- Is this a usable Roblox asset id? Pure.
    -- Roblox ids are positive integers. 0 is our "unset" marker and has to
    -- stay distinguishable from a real id, which is why it is rejected here
    -- rather than clamped.
    function Icons.validId(value)
        local n = tonumber(value)
        if n == nil or n ~= n or n == math.huge or n == -math.huge then
            return false
        end
        if n <= 0 then
            return false
        end
        return math.floor(n) == n
    end

    --- Asset URL for an id, or nil when the id is unset or malformed. Pure.
    function Icons.assetUrl(value)
        if not Icons.validId(value) then
            return nil
        end
        return 'rbxassetid://' .. string.format('%d', tonumber(value))
    end

    --- Has this mark been uploaded yet?
    function Icons.has(name)
        return Icons.contentId(name) ~= nil
    end

    --- How many of the sixteen are set, and whether all of them are.
    -- @return number set, number total, boolean complete
    function Icons.ready()
        local set, total = 0, 0
        for _, name in ipairs(Icons.ORDER) do
            total = total + 1
            if Icons.contentId(name) ~= nil then
                set = set + 1
            end
        end
        return set, total, set == total
    end

    --- Pull every asset id out of a block of pasted text. Pure.
    -- rin will paste this back in whatever shape the Roblox site gave it:
    -- bare numbers one per line, full create.roblox.com URLs, an
    -- rbxassetid:// list, or names with ids against them. This takes any of
    -- those and returns the numbers in the order they appeared.
    --
    -- Numbers shorter than seven digits are dropped: Roblox decal ids are
    -- ten digits or more now, and a short number in pasted text is a count,
    -- a date or a pixel size rather than an id.
    -- @param text string
    -- @return table  array of numbers, possibly empty
    function Icons.scanIds(text)
        local found = {}
        if type(text) ~= 'string' then
            return found
        end
        for digits in string.gmatch(text, '%d+') do
            if #digits >= 7 then
                local n = tonumber(digits)
                if n and Icons.validId(n) then
                    found[#found + 1] = n
                end
            end
        end
        return found
    end

    --- Match a pasted block of text to mark names. Pure.
    -- Two passes. First, any line holding a known mark name takes the first
    -- id on that line, which covers "dodge 1234567890" and the shape the
    -- Roblox creations page copies. Then any marks still unset are filled
    -- from the remaining ids in order, which covers a bare list.
    -- @param text string
    -- @param order table|nil  defaults to Icons.ORDER
    -- @return table map of name -> id, number matched
    function Icons.parseIdList(text, order)
        order = order or Icons.ORDER
        local out, matched = {}, 0
        if type(text) ~= 'string' then
            return out, 0
        end

        local named = {}
        for line in string.gmatch(text .. '\n', '([^\n]*)\n') do
            local lower = string.lower(line)
            for _, name in ipairs(order) do
                if out[name] == nil and string.find(lower, name, 1, true) then
                    local ids = Icons.scanIds(line)
                    if ids[1] then
                        out[name] = ids[1]
                        named[ids[1]] = true
                        matched = matched + 1
                    end
                    break
                end
            end
        end

        local pool = {}
        for _, id in ipairs(Icons.scanIds(text)) do
            if not named[id] then
                pool[#pool + 1] = id
            end
        end

        local next_ = 1
        for _, name in ipairs(order) do
            if out[name] == nil and pool[next_] then
                out[name] = pool[next_]
                next_ = next_ + 1
                matched = matched + 1
            end
        end

        return out, matched
    end

    --- Install parsed ids. Rejects anything that is not a usable id, so a
    --- half-parsed paste cannot blank marks that already work.
    -- @param map table name -> id
    -- @return number applied, number skipped
    function Icons.setIds(map)
        local applied, skipped = 0, 0
        if type(map) ~= 'table' then
            return 0, 0
        end
        for name, id in pairs(map) do
            if Icons.ASSETS[name] ~= nil and Icons.validId(id) then
                Icons.ASSETS[name] = math.floor(tonumber(id))
                applied = applied + 1
            else
                skipped = skipped + 1
            end
        end
        return applied, skipped
    end

    -- ── the executor workspace path ───────────────────────────

    --- Where a mark is cached on disk. Pure.
    -- The version is in the file name rather than a folder so that a bump
    -- leaves the old file to be cleaned up by the executor rather than
    -- needing a delete we may not have permission for.
    function Icons.filePath(name)
        return string.format('%s/v%d_%s.png', Icons.FOLDER, Icons.VERSION, tostring(name))
    end

    --- Where a mark is fetched from. Pure.
    function Icons.sourceUrl(name)
        return Icons.BASE .. tostring(name) .. '.png'
    end

    --- Does this string actually begin with a PNG header? Pure.
    -- game:HttpGet returns a Lua string, and some executors run it through a
    -- text path that mangles high bytes. A mangled PNG writes without error
    -- and then draws as nothing, which looks exactly like a missing icon, so
    -- the bytes are checked before the file is trusted.
    function Icons.looksLikePng(bytes)
        if type(bytes) ~= 'string' or #bytes < 67 then
            return false
        end
        return string.byte(bytes, 1) == 137
            and string.sub(bytes, 2, 4) == 'PNG'
            and string.byte(bytes, 5) == 13
            and string.byte(bytes, 6) == 10
            and string.byte(bytes, 7) == 26
            and string.byte(bytes, 8) == 10
    end

    -- The names executors have shipped this under. getcustomasset is the
    -- convention; the others are older or vendor-specific and cost nothing
    -- to try.
    Icons.CUSTOM_NAMES = {
        'getcustomasset', 'getsynasset', 'getcustomassetfunc', 'customasset',
    }
    Icons.WRITE_NAMES = { 'writefile' }
    Icons.ISFILE_NAMES = { 'isfile' }
    Icons.MKDIR_NAMES = { 'makefolder', 'makedir' }

    --- Find the executor functions this needs. Pure given a scope table.
    -- @param scope table  the globals to look in; tests pass a fake
    -- @return table|nil env, string|nil missing
    function Icons.resolveEnv(scope)
        if type(scope) ~= 'table' then
            return nil, 'no scope'
        end
        local function grab(names)
            for _, n in ipairs(names) do
                local f = rawget(scope, n)
                if type(f) == 'function' then
                    return f, n
                end
            end
            return nil, nil
        end

        local custom, customName = grab(Icons.CUSTOM_NAMES)
        if not custom then
            return nil, 'getcustomasset'
        end
        local write = grab(Icons.WRITE_NAMES)
        if not write then
            return nil, 'writefile'
        end
        local isfile = grab(Icons.ISFILE_NAMES)
        local mkdir = grab(Icons.MKDIR_NAMES)

        return {
            custom = custom,
            customName = customName,
            write = write,
            isfile = isfile,
            mkdir = mkdir,
        }, nil
    end

    --- Fetch one mark into the executor workspace and cache its content id.
    -- @param env table      from resolveEnv
    -- @param name string
    -- @param httpGet function(url) -> string
    -- @return boolean ok, string|nil err
    function Icons.fetchOne(env, name, httpGet)
        if type(env) ~= 'table' or type(httpGet) ~= 'function' then
            return false, 'no environment'
        end
        local path = Icons.filePath(name)

        -- Already on disk from an earlier run: take it without the download.
        if env.isfile then
            local present = select(2, pcall(env.isfile, path))
            if present == true then
                local ok, id = pcall(env.custom, path)
                if ok and type(id) == 'string' and #id > 0 then
                    Icons.CACHE[name] = id
                    return true, nil
                end
            end
        end

        local ok, bytes = pcall(httpGet, Icons.sourceUrl(name))
        if not ok then
            return false, 'http failed'
        end
        if not Icons.looksLikePng(bytes) then
            return false, 'not a png'
        end

        local wrote = pcall(env.write, path, bytes)
        if not wrote then
            return false, 'write failed'
        end

        local gotId, id = pcall(env.custom, path)
        if not gotId or type(id) ~= 'string' or #id == 0 then
            return false, 'no content id'
        end

        Icons.CACHE[name] = id
        return true, nil
    end

    --- Fetch every mark. Never raises; a failure leaves that mark on the
    --- drawn fallback and the rest still load.
    -- @return number got, number total, table errs  name -> reason
    function Icons.fetchAll(env, httpGet, order)
        order = order or Icons.ORDER
        local got, errs = 0, {}
        if type(env) ~= 'table' then
            return 0, #order, { _env = 'no environment' }
        end
        if env.mkdir then
            pcall(env.mkdir, 'yazu')
            pcall(env.mkdir, Icons.FOLDER)
        end
        for _, name in ipairs(order) do
            local ok, err = Icons.fetchOne(env, name, httpGet)
            if ok then
                got = got + 1
            else
                errs[name] = err or 'unknown'
            end
        end
        return got, #order, errs
    end

    --- The content id for a mark from whichever path produced one. Pure
    --- lookup; the workspace cache wins over an asset id.
    function Icons.contentId(name)
        local cached = Icons.CACHE[name]
        if type(cached) == 'string' and #cached > 0 then
            return cached
        end
        return Icons.assetUrl(Icons.ASSETS[name])
    end

    --- Build an ImageLabel for a mark, or return nil when it is not uploaded.
    -- The caller treats nil as "fall back to Glyph or to a letter" -- this
    -- function never substitutes a mark of its own, because a wrong mark is
    -- worse than no mark.
    -- @param name string
    -- @param size number  square, in pixels
    -- @param colour Color3
    -- @return table|nil { frame, repaint(Color3) }
    function Icons.image(name, size, colour)
        local url = Icons.contentId(name)
        if url == nil then
            return nil
        end
        local px = math.max(6, math.floor(tonumber(size) or 16))
        local label = Util.new('ImageLabel', {
            Size = UDim2.fromOffset(px, px),
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            Image = url,
            -- The PNGs are white on transparent on purpose: one upload per
            -- mark, tinted per state, rather than three uploads per mark.
            ImageColor3 = colour or Color3.fromRGB(255, 255, 255),
            ScaleType = Enum.ScaleType.Fit,
        })
        return {
            frame = label,
            repaint = function(next_)
                if typeof(next_) == 'Color3' then
                    label.ImageColor3 = next_
                end
            end,
        }
    end

    return Icons
end
