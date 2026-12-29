-- Checks for ui/Icons.lua. Everything here is either a pure function or a
-- function driven through injected fakes, so the whole file runs with no
-- Roblox and no network.

local Icons = ICONS_FACTORY(ICON_UTIL)

local passed, failed = 0, 0
local function check(name, condition, got)
    if condition then
        passed = passed + 1
        print('  ok   ' .. name)
    else
        failed = failed + 1
        print('  FAIL ' .. name .. (got ~= nil and ('  -- ' .. tostring(got)) or ''))
    end
end

-- A real PNG header followed by enough bytes to clear the length floor.
local PNG = string.char(137) .. 'PNG' .. string.char(13, 10, 26, 10) .. string.rep('x', 80)

print('icons: what counts as an asset id')
check('a real id passes', Icons.validId(18273645501))
check('a numeric string passes', Icons.validId('18273645501'))
check('zero is the unset marker, not an id', Icons.validId(0) == false)
check('a negative is not an id', Icons.validId(-5) == false)
check('a fraction is not an id', Icons.validId(12.5) == false)
check('nan is not an id', Icons.validId(0 / 0) == false)
check('infinity is not an id', Icons.validId(math.huge) == false)
check('a word is not an id', Icons.validId('dodge') == false)
check('nil is not an id', Icons.validId(nil) == false)
check('a table is not an id', Icons.validId({}) == false)

print('icons: asset urls')
check('an id becomes a url', Icons.assetUrl(123456789) == 'rbxassetid://123456789',
    Icons.assetUrl(123456789))
check('an unset id has no url', Icons.assetUrl(0) == nil)
check('a bad id has no url', Icons.assetUrl('nope') == nil)
check('every mark ships unset', select(1, Icons.ready()) == 0, select(1, Icons.ready()))
check('there are sixteen marks', select(2, Icons.ready()) == 16, select(2, Icons.ready()))

print('icons: png sniffing, because HttpGet can mangle binary')
check('a real header passes', Icons.looksLikePng(PNG))
check('html instead of a png fails', Icons.looksLikePng('<!DOCTYPE html><html>404 not found here either</html>') == false)
check('a truncated png fails', Icons.looksLikePng(string.char(137) .. 'PNG') == false)
check('a long file with the wrong header fails',
    Icons.looksLikePng(string.rep('A', 400)) == false)
check('one mangled byte fails',
    Icons.looksLikePng(string.char(63) .. 'PNG' .. string.char(13, 10, 26, 10) .. string.rep('x', 80)) == false)
check('an empty string fails', Icons.looksLikePng('') == false)
check('a number fails', Icons.looksLikePng(12345) == false)
check('nil fails', Icons.looksLikePng(nil) == false)

print('icons: paths and sources')
check('a cache path carries the version',
    Icons.filePath('dodge') == 'yazu/icons/v1_dodge.png', Icons.filePath('dodge'))
check('a source url points at the repo',
    Icons.sourceUrl('dodge') == 'https://raw.githubusercontent.com/yahzuu/Yazu/main/assets/icons/dodge.png',
    Icons.sourceUrl('dodge'))
do
    local before = Icons.VERSION
    Icons.VERSION = 7
    check('bumping the version changes every path',
        Icons.filePath('dodge') == 'yazu/icons/v7_dodge.png', Icons.filePath('dodge'))
    Icons.VERSION = before
end

print('icons: finding the executor functions')
check('an empty scope is refused', Icons.resolveEnv({}) == nil)
check('and it names what was missing',
    select(2, Icons.resolveEnv({})) == 'getcustomasset',
    select(2, Icons.resolveEnv({})))
check('a scope with no writefile is refused',
    select(2, Icons.resolveEnv({ getcustomasset = function() end })) == 'writefile')
check('a nil scope is refused', Icons.resolveEnv(nil) == nil)
do
    local env = Icons.resolveEnv({
        getcustomasset = function() end,
        writefile = function() end,
        isfile = function() end,
        makefolder = function() end,
    })
    check('a full scope resolves', type(env) == 'table')
    check('and remembers which name it found', env.customName == 'getcustomasset', env.customName)
end
do
    -- the older vendor name, which some builds still ship
    local env = Icons.resolveEnv({ getsynasset = function() end, writefile = function() end })
    check('getsynasset is accepted too', type(env) == 'table' and env.customName == 'getsynasset')
end
do
    -- a scope where the name exists but is not callable
    local env, missing = Icons.resolveEnv({ getcustomasset = 'not a function', writefile = function() end })
    check('a non-function under the right name is not taken', env == nil and missing == 'getcustomasset')
end

print('icons: fetching, driven through fakes')
local function fakeEnv(opts)
    opts = opts or {}
    local written = {}
    return {
        written = written,
        env = {
            custom = function(path)
                if opts.noId then return '' end
                if opts.customThrows then error('nope') end
                return 'rbxasset://' .. path
            end,
            customName = 'getcustomasset',
            write = function(path, bytes)
                if opts.writeThrows then error('read only') end
                written[path] = bytes
            end,
            isfile = opts.isfile,
            mkdir = function() end,
        },
    }
end

do
    Icons.CACHE = {}
    local f = fakeEnv()
    local ok, err = Icons.fetchOne(f.env, 'dodge', function() return PNG end)
    check('a clean fetch succeeds', ok == true and err == nil, err)
    check('and the file was written to the versioned path',
        f.written['yazu/icons/v1_dodge.png'] == PNG)
    check('and the content id was cached',
        Icons.CACHE.dodge == 'rbxasset://yazu/icons/v1_dodge.png', Icons.CACHE.dodge)
    check('contentId now answers from the cache',
        Icons.contentId('dodge') == 'rbxasset://yazu/icons/v1_dodge.png')
end

do
    Icons.CACHE = {}
    local f = fakeEnv()
    local ok, err = Icons.fetchOne(f.env, 'dodge', function() return '<html>404</html>' end)
    check('mangled bytes are refused', ok == false and err == 'not a png', err)
    check('and nothing was written', next(f.written) == nil)
    check('and nothing was cached', Icons.CACHE.dodge == nil)
end

do
    Icons.CACHE = {}
    local f = fakeEnv()
    local ok, err = Icons.fetchOne(f.env, 'dodge', function() error('no route to host') end)
    check('a dead network is refused', ok == false and err == 'http failed', err)
end

do
    Icons.CACHE = {}
    local f = fakeEnv({ writeThrows = true })
    local ok, err = Icons.fetchOne(f.env, 'dodge', function() return PNG end)
    check('a read-only workspace is refused', ok == false and err == 'write failed', err)
end

do
    Icons.CACHE = {}
    local f = fakeEnv({ noId = true })
    local ok, err = Icons.fetchOne(f.env, 'dodge', function() return PNG end)
    check('an empty content id is refused', ok == false and err == 'no content id', err)
end

do
    -- second run on the same machine: the file is already there, so no download
    Icons.CACHE = {}
    local hits = 0
    local f = fakeEnv({ isfile = function() return true end })
    local ok = Icons.fetchOne(f.env, 'dodge', function() hits = hits + 1 return PNG end)
    check('a cached file skips the download', ok == true and hits == 0, hits)
    check('and still produces a content id', Icons.CACHE.dodge ~= nil)
end

do
    Icons.CACHE = {}
    local f = fakeEnv()
    local got, total, errs = Icons.fetchAll(f.env, function() return PNG end)
    check('fetchAll gets every mark', got == 16 and total == 16, got)
    check('and reports no errors', next(errs) == nil)
    check('and every mark now has a content id', select(3, Icons.ready()) == true)
end

do
    Icons.CACHE = {}
    -- half the marks come back as html, which is what a bad CDN day looks like
    local n = 0
    local f = fakeEnv()
    local got, total, errs = Icons.fetchAll(f.env, function()
        n = n + 1
        if n % 2 == 0 then return '<html>nope</html>' end
        return PNG
    end)
    check('a partial failure still loads the rest', got == 8 and total == 16, got)
    check('and names what failed', errs.boxesp == 'not a png', errs.boxesp)
    check('and the ones that worked are usable', Icons.has('aimbot') == true)
    check('and the ones that failed are not', Icons.has('boxesp') == false)
end

do
    Icons.CACHE = {}
    local got, total, errs = Icons.fetchAll(nil, function() return PNG end)
    check('no executor environment means no marks', got == 0 and total == 16)
    check('and it says so rather than erroring', errs._env == 'no environment')
end

print('icons: building the label')
do
    Icons.CACHE = {}
    check('an unfetched mark builds nothing', Icons.image('dodge', 16) == nil)
    Icons.CACHE.dodge = 'rbxasset://yazu/icons/v1_dodge.png'
    local mark = Icons.image('dodge', 16, Color3.fromRGB(255, 0, 0))
    check('a fetched mark builds an ImageLabel',
        type(mark) == 'table' and mark.frame.ClassName == 'ImageLabel')
    check('pointed at the cached file',
        mark.frame.Image == 'rbxasset://yazu/icons/v1_dodge.png', mark.frame.Image)
    check('tinted by the caller', mark.frame.ImageColor3.R == 1)
    mark.repaint(Color3.fromRGB(0, 0, 255))
    check('and repaintable', mark.frame.ImageColor3.B == 1 and mark.frame.ImageColor3.R == 0)
    mark.repaint('not a colour')
    check('repaint ignores nonsense', mark.frame.ImageColor3.B == 1)
    check('a silly size is floored', Icons.image('dodge', 1).frame.Size.X == 6)
    check('a nil size falls back', Icons.image('dodge', nil).frame.Size.X == 16)
end

print('icons: parsing a pasted list, for the asset-id fallback')
do
    local map, n = Icons.parseIdList([[
        dodge 18273645501
        combat 18273645502
    ]])
    check('named lines are matched by name', map.dodge == 18273645501 and map.combat == 18273645502)
    check('and counted', n == 2, n)
end
do
    local map = Icons.parseIdList('18273645501\n18273645502\n18273645503')
    check('a bare list fills in upload order',
        map.aimbot == 18273645501 and map.boxesp == 18273645502 and map.combat == 18273645503)
end
do
    local map = Icons.parseIdList('https://create.roblox.com/dashboard/creations/store/18273645501/configure')
    check('a full url is read', map.aimbot == 18273645501, map.aimbot)
end
do
    local map = Icons.parseIdList('uploaded 16 files on 2026 at 03 41')
    check('short numbers are not mistaken for ids', next(map) == nil)
end
check('parsing nothing yields nothing', next((Icons.parseIdList(nil))) == nil)
check('parsing a table yields nothing', next((Icons.parseIdList({}))) == nil)

do
    local applied, skipped = Icons.setIds({ dodge = 18273645501, nonsense = 123456789, farm = 0 })
    check('only known marks with real ids are installed', applied == 1 and skipped == 2,
        tostring(applied) .. '/' .. tostring(skipped))
    check('and the id landed', Icons.ASSETS.dodge == 18273645501)
    check('a bad id did not blank a good one',
        select(1, Icons.setIds({ dodge = 'nope' })) == 0 and Icons.ASSETS.dodge == 18273645501)
    check('setIds on nonsense does nothing', select(1, Icons.setIds('hello')) == 0)
end

print(string.format('icon checks: %d passed, %d failed', passed, failed))
if failed > 0 then
    error('icon sweep failed')
end
print('icon sweep clean')
