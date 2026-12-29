-- ================================================================
--  Yazu UI | ui/Config.lua
--  Flag registry plus save/load/delete/autoload against the executor's
--  filesystem. Depends on Theme, Util.
--
--  Every widget given a .flag registers here. A config file is a flat JSON
--  map of flag -> value, so a file written by an older build still loads:
--  unknown flags are skipped, missing flags leave their widget alone.
--  That is the behaviour you want when the hub updates mid-session.
-- ================================================================

return function(Theme, Util)
    local HttpService = game:GetService('HttpService')

    local Config = {}
    Config.__index = Config

    local EXT = '.json'

    -- The executor filesystem API is not a given. Resolve each function once
    -- and record what is missing instead of erroring at the first save.
    local function resolveIO()
        local io = {
            writefile = Util.lookupGlobal('writefile'),
            readfile = Util.lookupGlobal('readfile'),
            isfile = Util.lookupGlobal('isfile'),
            isfolder = Util.lookupGlobal('isfolder'),
            makefolder = Util.lookupGlobal('makefolder'),
            listfiles = Util.lookupGlobal('listfiles'),
            delfile = Util.lookupGlobal('delfile'),
        }
        local missing = {}
        for _, name in ipairs({ 'writefile', 'readfile', 'isfile', 'isfolder', 'makefolder', 'listfiles' }) do
            if type(io[name]) ~= 'function' then
                missing[#missing + 1] = name
            end
        end
        io.ok = #missing == 0
        io.missing = missing
        return io
    end

    --- @param options .folder string   e.g. 'yazu' -> yazu/configs/<name>.json
    ---                .onStatus function(text, kind)  optional, for toasts
    function Config.new(options)
        options = options or {}
        local self = setmetatable({}, Config)
        self.kind = 'config'
        self.folder = tostring(options.folder or 'yazu')
        self.subfolder = self.folder .. '/configs'
        self.onStatus = options.onStatus
        self.flags = {}
        self._order = {}
        self._ignored = {}
        self.io = resolveIO()
        self.lastError = nil

        if self.io.ok then
            local ok = pcall(function()
                if not self.io.isfolder(self.folder) then
                    self.io.makefolder(self.folder)
                end
                if not self.io.isfolder(self.subfolder) then
                    self.io.makefolder(self.subfolder)
                end
            end)
            if not ok then
                self.io.ok = false
                self.lastError = 'could not create ' .. self.subfolder
            end
        else
            self.lastError = 'executor is missing: ' .. table.concat(self.io.missing, ', ')
        end

        return self
    end

    function Config:_status(text, kind)
        Util.safeCall(self.onStatus, text, kind or 'info')
    end

    --- Register a widget handle under its flag. Called by the library for
    --- every widget created with a .flag; safe to call directly too.
    function Config:register(flag, handle)
        if type(flag) ~= 'string' or flag == '' or type(handle) ~= 'table' then
            return false
        end
        if self.flags[flag] and self.flags[flag] ~= handle then
            -- Two widgets on one flag is always a copy-paste bug. Keep the
            -- first, say which flag, carry on.
            warn('[yazu-ui] duplicate config flag: ' .. flag)
            return false
        end
        if not self.flags[flag] then
            self._order[#self._order + 1] = flag
        end
        self.flags[flag] = handle
        return true
    end

    --- Exclude a flag from save and load without removing the widget.
    function Config:ignore(flag, ignored)
        self._ignored[flag] = ignored ~= false
    end

    function Config:unregister(flag)
        if not self.flags[flag] then
            return false
        end
        self.flags[flag] = nil
        for index = #self._order, 1, -1 do
            if self._order[index] == flag then
                table.remove(self._order, index)
            end
        end
        return true
    end

    --- Current value of every registered flag, as a plain table.
    function Config:snapshot()
        local out = {}
        for index = 1, #self._order do
            local flag = self._order[index]
            if not self._ignored[flag] then
                local handle = self.flags[flag]
                if handle and type(handle.getValue) == 'function' then
                    local ok, value = pcall(handle.getValue, handle)
                    if ok and value ~= nil then
                        out[flag] = value
                    end
                end
            end
        end
        return out
    end

    --- Push a table of flag -> value into the widgets.
    --- @return applied, skipped   counts; skipped are flags with no widget
    function Config:apply(values, silent)
        if type(values) ~= 'table' then
            return 0, 0
        end
        local applied, skipped = 0, 0
        for flag, value in pairs(values) do
            local handle = self.flags[flag]
            if handle and not self._ignored[flag] and type(handle.setValue) == 'function' then
                local ok = pcall(handle.setValue, handle, value, silent and true or false)
                if ok then
                    applied = applied + 1
                else
                    skipped = skipped + 1
                end
            else
                skipped = skipped + 1
            end
        end
        return applied, skipped
    end

    function Config:_path(name)
        return self.subfolder .. '/' .. name .. EXT
    end

    local function cleanName(name)
        name = tostring(name or '')
        name = name:gsub('[^%w%-%_%. ]', '')
        name = name:gsub('^%s+', ''):gsub('%s+$', '')
        return name
    end

    --- @return ok, messageOrPath
    --- @param silent boolean|nil  true writes without a toast
    -- rin: "it auto-saves my config every time I apply a new change. Can
    -- you just do that silently? I don't need no notification to tell me
    -- that it's saved." An autosave the user did not ask for should not
    -- announce itself; a Save button they pressed still should.
    function Config:save(name, silent)
        name = cleanName(name)
        if name == '' then
            return false, 'name is empty'
        end
        if not self.io.ok then
            return false, self.lastError or 'no filesystem'
        end
        local payload = {
            version = 1,
            saved = os.time(),
            accent = Theme.accentHex(),
            values = self:snapshot(),
        }
        local ok, encoded = pcall(function()
            return HttpService:JSONEncode(payload)
        end)
        if not ok then
            return false, 'encode failed: ' .. tostring(encoded)
        end
        local path = self:_path(name)
        local wrote, err = pcall(self.io.writefile, path, encoded)
        if not wrote then
            return false, 'write failed: ' .. tostring(err)
        end
        if not silent then
            self:_status('Saved ' .. name, 'good')
        end
        return true, path
    end

    --- @return ok, messageOrCounts
    function Config:load(name, silent)
        name = cleanName(name)
        if name == '' then
            return false, 'name is empty'
        end
        if not self.io.ok then
            return false, self.lastError or 'no filesystem'
        end
        local path = self:_path(name)
        local exists = select(2, pcall(self.io.isfile, path))
        if not exists then
            return false, 'no config named ' .. name
        end
        local read, raw = pcall(self.io.readfile, path)
        if not read then
            return false, 'read failed: ' .. tostring(raw)
        end
        local decoded, payload = pcall(function()
            return HttpService:JSONDecode(raw)
        end)
        if not decoded or type(payload) ~= 'table' then
            return false, name .. ' is not valid JSON'
        end
        -- version 1 nests under .values; a bare flat map is accepted too so a
        -- hand-written file still loads.
        local values = type(payload.values) == 'table' and payload.values or payload
        -- The Linoria shape, which is what sits on disk from before this
        -- library existed: { objects = { { idx, type, value|text }, ... } }.
        -- Read without it, `values` is a map whose only key is "objects", so
        -- every saved setting is silently dropped.
        if type(payload.objects) == 'table' then
            local flat = {}
            for _, entry in ipairs(payload.objects) do
                if type(entry) == 'table' and type(entry.idx) == 'string' then
                    local value = entry.value
                    if value == nil then value = entry.text end
                    if value == nil then value = entry.key end
                    if value ~= nil then flat[entry.idx] = value end
                end
            end
            values = flat
        end
        if type(payload.accent) == 'string' then
            local colour = Theme.fromHex(payload.accent)
            if colour then
                Theme.setAccent(colour)
            end
        end
        local applied, skipped = self:apply(values, silent)
        self:_status('Loaded ' .. name .. ' (' .. applied .. ' set, ' .. skipped .. ' skipped)', 'good')
        return true, { applied = applied, skipped = skipped }
    end

    function Config:delete(name)
        name = cleanName(name)
        if name == '' then
            return false, 'name is empty'
        end
        if type(self.io.delfile) ~= 'function' then
            return false, 'executor is missing delfile'
        end
        local path = self:_path(name)
        local ok, err = pcall(self.io.delfile, path)
        if not ok then
            return false, 'delete failed: ' .. tostring(err)
        end
        self:_status('Deleted ' .. name, 'warn')
        return true, path
    end

    --- Names only, extension stripped, sorted.
    function Config:list()
        local names = {}
        if not self.io.ok then
            return names
        end
        local ok, files = pcall(self.io.listfiles, self.subfolder)
        if not ok or type(files) ~= 'table' then
            return names
        end
        for index = 1, #files do
            local entry = tostring(files[index])
            local name = entry:match('([^/\\]+)%.json$')
            if name then
                names[#names + 1] = name
            end
        end
        table.sort(names)
        return names
    end

    -- ── autoload ──────────────────────────────────────────────
    -- Stored next to the configs, one line, so it survives a hub update.

    function Config:_autoPath()
        return self.subfolder .. '/autoload.txt'
    end

    function Config:getAutoload()
        if not self.io.ok then
            return nil
        end
        local path = self:_autoPath()
        local exists = select(2, pcall(self.io.isfile, path))
        if not exists then
            return nil
        end
        local ok, raw = pcall(self.io.readfile, path)
        if not ok then
            return nil
        end
        local name = cleanName(raw)
        if name == '' then
            return nil
        end
        return name
    end

    function Config:setAutoload(name)
        if not self.io.ok then
            return false, self.lastError or 'no filesystem'
        end
        name = cleanName(name)
        if name == '' then
            if type(self.io.delfile) == 'function' then
                pcall(self.io.delfile, self:_autoPath())
            end
            self:_status('Autoload cleared', 'info')
            return true, nil
        end
        local ok, err = pcall(self.io.writefile, self:_autoPath(), name)
        if not ok then
            return false, 'write failed: ' .. tostring(err)
        end
        self:_status('Autoload set to ' .. name, 'good')
        return true, name
    end

    --- Load the autoload config if there is one. Returns name or nil.
    function Config:runAutoload()
        local name = self:getAutoload()
        if not name then
            return nil
        end
        local ok = self:load(name, false)
        if not ok then
            return nil
        end
        return name
    end

    --- Build the standard config card on a page. Returns the card so a caller
    --- can bolt extra rows on. Kept here, not in Page, because the card is
    --- entirely config behaviour and nothing else needs it.
    function Config:buildCard(page, side)
        local card = page:addCard(side or 'right', {
            title = 'Configuration',
            note = self.io.ok and self.subfolder or 'unavailable',
        })

        if not self.io.ok then
            card:addLabel('Config is disabled. ' .. tostring(self.lastError))
            return card
        end

        local selected = nil

        local list = card:addDropdown({
            text = 'Saved configs',
            values = self:list(),
            empty = 'No configs saved',
            allowNone = true,
            callback = function(value)
                selected = value
            end,
        })

        local nameBox = card:addInput({
            text = 'Config name',
            placeholder = 'default',
            maxLength = 48,
        })

        local function refresh()
            list:setValues(self:list(), true)
        end

        card:addButton({
            text = 'Save',
            variant = 'accent',
            callback = function()
                local name = nameBox:getValue()
                if name == '' then
                    name = selected or 'default'
                end
                local ok, message = self:save(name)
                if not ok then
                    self:_status(tostring(message), 'bad')
                end
                refresh()
            end,
        })

        card:addButton({
            text = 'Load',
            callback = function()
                local name = selected
                if not name or name == '' then
                    name = nameBox:getValue()
                end
                if not name or name == '' then
                    self:_status('Pick a config first', 'warn')
                    return
                end
                local ok, message = self:load(name, false)
                if not ok then
                    self:_status(tostring(message), 'bad')
                end
            end,
        })

        card:addButton({
            text = 'Refresh list',
            callback = refresh,
        })

        card:addButton({
            text = 'Delete',
            variant = 'danger',
            confirm = true,
            callback = function()
                local name = selected
                if not name or name == '' then
                    self:_status('Pick a config first', 'warn')
                    return
                end
                local ok, message = self:delete(name)
                if not ok then
                    self:_status(tostring(message), 'bad')
                end
                selected = nil
                refresh()
            end,
        })

        card:addDivider()

        local auto = self:getAutoload()
        local autoLabel = card:addLabel('Autoload: ' .. (auto or 'off'))

        card:addButton({
            text = 'Set autoload to selection',
            callback = function()
                local name = selected
                if not name or name == '' then
                    self:_status('Pick a config first', 'warn')
                    return
                end
                local ok, message = self:setAutoload(name)
                if ok then
                    autoLabel:setText('Autoload: ' .. tostring(message))
                else
                    self:_status(tostring(message), 'bad')
                end
            end,
        })

        card:addButton({
            text = 'Clear autoload',
            callback = function()
                local ok = self:setAutoload('')
                if ok then
                    autoLabel:setText('Autoload: off')
                end
            end,
        })

        return card
    end

    return Config
end
