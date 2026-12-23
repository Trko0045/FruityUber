local RES = GetCurrentResourceName()
if RES ~= 'fp_jobnet' then return print('^1[fp_jobnet] the resource folder must be named fp_jobnet^7') end

local MAX_JOBS, MAX_LIST = 40, 20
local CONVAR = 'fp_jobnet_held'     -- lives until the SERVER restarts, survives a resource restart

local jobs = {}      -- list of saved jobs (KVP)
local held = {}      -- license -> job id (memory only)
local links = {}     -- job id -> { [ace group] = true } we have added
local opened = {}    -- src -> true once the phone opened the app for them
local roleCache, lastSwitch, lastCall = {}, {}, {}
local dagpenge       -- { on, amount, minutes }, set by admins in the app
local progress = {}  -- license -> { key = job id or '', secs = time towards the next payment }

local MAX_PAY, MAX_MINUTES, TICK = 100000, 1440, 10

---------------------------------------------------------------- helpers

local unlockById = {}
for _, u in ipairs(Config.Unlocks) do
    if type(u.id) == 'string' and u.id:match('^[a-z0-9_]+$') then
        local groups = {}
        for _, g in ipairs(u.groups or {}) do
            if type(g) == 'string' and g:match('^group%.[%w_%.%-]+$') then
                groups[#groups + 1] = g
            else
                print(('^1[fp_jobnet] Config.Unlocks "%s": "%s" is not a valid group, skipped^7'):format(u.id, tostring(g)))
            end
        end
        unlockById[u.id] = { id = u.id, label = tostring(u.label or u.id), groups = groups }
    end
end

local function cleanText(value, max)
    if type(value) ~= 'string' or #value > max * 4 or not utf8.len(value) then return nil end
    local s = value:gsub('[%c<>~]', ' '):gsub('%s+', ' '):match('^%s*(.-)%s*$')
    if utf8.len(s) > max then s = s:sub(1, utf8.offset(s, max + 1) - 1) end
    return s
end

local function whole(value, min, max, default)
    local n = math.tointeger(tonumber(value))
    return n and math.max(min, math.min(n, max)) or default
end

local function payRules(d)
    d = type(d) == 'table' and d or {}
    return { on = d.on == true, amount = whole(d.amount, 0, MAX_PAY, 500), minutes = whole(d.minutes, 1, MAX_MINUTES, 30) }
end

local function findJob(id)
    if type(id) ~= 'string' then return nil end
    for i, job in ipairs(jobs) do
        if job.id == id then return job, i end
    end
end

local function license(src)
    local id = GetPlayerIdentifierByType(src, 'license')
    return id and id:match('^license:%x+$') and id or nil
end

local function jobGroup(id) return 'group.jobnet_' .. id end

local function save() SetResourceKvp('jobs', json.encode(jobs)) end
local function remember() SetConvar(CONVAR, json.encode(held)) end

---------------------------------------------------------------- ACE
-- A player only ever gets group.jobnet_<job>. That group inherits the unlock groups.
-- So leaving a job never removes a permission you gave the player yourself in server.cfg.

local function principal(verb, child, parent)
    ExecuteCommand(('%s_principal %s %s'):format(verb, child, parent))
end

local function syncLinks(job)
    local want = {}
    for _, id in ipairs(job.unlocks) do
        for _, group in ipairs(unlockById[id] and unlockById[id].groups or {}) do want[group] = true end
    end
    local have = links[job.id] or {}
    for group in pairs(have) do
        if not want[group] then principal('remove', jobGroup(job.id), group) end
    end
    for group in pairs(want) do
        if not have[group] then principal('add', jobGroup(job.id), group) end
    end
    links[job.id] = want
end

local function dropLinks(id)
    for group in pairs(links[id] or {}) do principal('remove', jobGroup(id), group) end
    links[id] = nil
end

---------------------------------------------------------------- assignments

local function online()
    local out = {}
    for _, s in ipairs(GetPlayers()) do
        local src = tonumber(s)
        local lic = license(src)
        if lic then out[#out + 1] = { src = src, license = lic } end
    end
    return out
end

local function jobOf(src)
    local lic = license(src)
    return lic and held[lic] or nil
end

local function unlocksOf(id)
    local job = findJob(id)
    local out = {}
    for _, u in ipairs(job and job.unlocks or {}) do
        if unlockById[u] then out[#out + 1] = u end
    end
    return out
end

local function tell(src, notice)
    local id = jobOf(src)
    local job = findJob(id)
    TriggerClientEvent(RES .. ':job', src, id, job and job.name, unlocksOf(id), notice)
end

local function setJob(lic, id, src, notice)
    local old = held[lic]
    if old == id then return end
    if old then principal('remove', 'identifier.' .. lic, jobGroup(old)) end
    held[lic] = id
    progress[lic] = nil
    if id then principal('add', 'identifier.' .. lic, jobGroup(id)) end
    remember()
    if src then
        tell(src, notice)
        TriggerEvent(RES .. ':jobChanged', src, id, old)
    end
end

local function countOnline(id)
    local n = 0
    for _, p in ipairs(online()) do
        if held[p.license] == id then n = n + 1 end
    end
    return n
end

local function removeHolders(id, notice)
    local srcOf = {}
    for _, p in ipairs(online()) do srcOf[p.license] = p.src end
    local list = {}
    for lic, jobId in pairs(held) do
        if jobId == id then list[#list + 1] = lic end
    end
    for _, lic in ipairs(list) do setJob(lic, nil, srcOf[lic], notice) end
end

---------------------------------------------------------------- profiles
-- One per player, kept across restarts. The money itself is in the player's MobilPay account.

local MAX_PAYMENTS = 15

local function profileOf(lic)
    local raw = GetResourceKvpString('p:' .. lic)
    local ok, p = pcall(json.decode, raw or '')
    p = ok and type(p) == 'table' and p or {}
    p.total = math.tointeger(p.total) or 0
    p.payments = type(p.payments) == 'table' and p.payments or {}
    return p
end

local function recordPayment(lic, amount, note)
    local p = profileOf(lic)
    p.total = p.total + amount
    table.insert(p.payments, 1, { amount = amount, note = note, time = os.time() })
    while #p.payments > MAX_PAYMENTS do table.remove(p.payments) end
    SetResourceKvp('p:' .. lic, json.encode(p))
end

-- The number comes from the add-on in FruityPhone/apps/jobnet_link. Say in the console why it is missing.
local warned
local function checkNumber()
    local ok, err = pcall(function() return exports.FruityPhone:GetPlayerNumber(0) end)
    if ok then
        warned = nil
        return print('[fp_jobnet] phone numbers: OK')
    end
    if warned then return end
    warned = true
    if not LoadResourceFile('FruityPhone', 'apps/jobnet_link/server.lua') then
        print('^1[fp_jobnet] no phone numbers: FruityPhone/apps/jobnet_link/server.lua is missing^7')
    else
        print('^1[fp_jobnet] no phone numbers: the add-on file is there but not loaded. Run: refresh, ensure FruityPhone, ensure fp_jobnet^7')
        print('^1[fp_jobnet] if it stays, look for a [jobnet_link] or FruityPhone error above: ' .. tostring(err) .. '^7')
    end
end

-- the player's own profile; never sent to anyone else
local function myProfile(src, lic)
    local p = profileOf(lic)
    local okNumber, number = pcall(function() return exports.FruityPhone:GetPlayerNumber(src) end)
    if not (okNumber and number) then checkNumber() end
    local okBalance, balance = pcall(function() return exports.FruityPhone:GetBalance(src) end)
    return { id = src, name = cleanText(GetPlayerName(src) or '?', 40) or '?',
             number = okNumber and number or nil, balance = okBalance and balance or nil,
             total = p.total, payments = p.payments }
end

---------------------------------------------------------------- pay

-- what this player is earning right now: amount, minutes, note for the bank history, key
local function payFor(lic)
    local job = findJob(held[lic])
    if job then
        if job.pay > 0 then return job.pay, job.payMinutes, 'Løn: ' .. job.name, job.id end
    elseif dagpenge.on and dagpenge.amount > 0 then
        return dagpenge.amount, dagpenge.minutes, 'Dagpenge', ''
    end
end

-- Only online time counts. Changing job starts the clock again, so nobody can switch just before payday.
local function payTick(seconds)
    if GetResourceState('FruityPhone') ~= 'started' then return end
    for _, p in ipairs(online()) do
        local amount, minutes, note, key = payFor(p.license)
        if not amount then
            progress[p.license] = nil
        else
            local at = progress[p.license]
            if not at or at.key ~= key then
                at = { key = key, secs = 0 }
                progress[p.license] = at
            end
            at.secs = at.secs + seconds
            if at.secs >= minutes * 60 then
                at.secs = 0
                local ok, paid = pcall(function() return exports.FruityPhone:AddMoney(p.src, amount, note) end)
                if ok and paid then
                    recordPayment(p.license, amount, note)
                else
                    print(('^3[fp_jobnet] could not pay %d kr to id %d^7'):format(amount, p.src))
                end
            end
        end
    end
end

---------------------------------------------------------------- who may do what

local function discordRoles(src)
    local hit, now = roleCache[src], GetGameTimer()
    if hit and now - hit.at < 60000 then return hit.set end
    local set = {}
    if GetResourceState('Badger_Discord_API') == 'started' then
        local ok, roles = pcall(function() return exports.Badger_Discord_API:GetDiscordRoles(src) end)
        if ok and type(roles) == 'table' then
            for _, id in pairs(roles) do set[tostring(id)] = true end
        end
    end
    roleCache[src] = { at = now, set = set }
    return set
end

local function matches(src, aces, roles)
    for _, ace in ipairs(aces) do
        if IsPlayerAceAllowed(src, ace) then return true end
    end
    if #roles > 0 then
        local mine = discordRoles(src)
        for _, id in ipairs(roles) do
            if mine[tostring(id)] then return true end
        end
    end
    return false
end

local function isAdmin(src) return matches(src, Config.AdminAces, Config.AdminRoles) end

local function mayTake(src, job)
    if #job.aces == 0 and #job.roles == 0 then return true end
    return matches(src, job.aces, job.roles) or isAdmin(src)
end

---------------------------------------------------------------- what the app shows

local function view(src)
    local admin = isAdmin(src)
    local mine = jobOf(src)
    local list = {}
    for _, job in ipairs(jobs) do
        if job.open or admin or job.id == mine then
            local labels = {}
            for _, u in ipairs(unlocksOf(job.id)) do labels[#labels + 1] = unlockById[u].label end
            local row = { id = job.id, name = job.name, about = job.about, colour = job.colour, open = job.open,
                          slots = job.slots, taken = countOnline(job.id), allowed = mayTake(src, job), labels = labels,
                          pay = job.pay, payMinutes = job.payMinutes }
            if admin then row.unlocks, row.roles, row.aces = job.unlocks, job.roles, job.aces end
            list[#list + 1] = row
        end
    end
    local out = { jobs = list, mine = mine, admin = admin, dagpenge = dagpenge }
    local lic = license(src)
    if lic then
        out.me = myProfile(src, lic)
        local amount, minutes, _, key = payFor(lic)
        if amount then
            local at = progress[lic]
            out.nextPay = math.max(0, minutes * 60 - (at and at.key == key and at.secs or 0))
        end
    end
    if admin then
        out.unlocks = {}
        for _, u in ipairs(Config.Unlocks) do
            if unlockById[u.id] then
                out.unlocks[#out.unlocks + 1] = { id = u.id, label = unlockById[u.id].label, groups = unlockById[u.id].groups }
            end
        end
        out.players = {}
        for _, p in ipairs(online()) do
            if held[p.license] then
                out.players[#out.players + 1] = { src = p.src, name = cleanText(GetPlayerName(p.src) or '?', 32) or '?', job = held[p.license] }
            end
        end
    end
    return out
end

---------------------------------------------------------------- actions

local actions, adminOnly = {}, { save = true, delete = true, kick = true, savePay = true }

function actions.list() end

function actions.take(src, d)
    local job = findJob(d.id)
    local lic = license(src)
    if not job or not lic then return 'gone' end
    if held[lic] == job.id then return end
    if not mayTake(src, job) then return 'notAllowed' end   -- may yield (Discord), so checked first
    job = findJob(d.id)
    if not job then return 'gone' end
    if not job.open and not isAdmin(src) then return 'closed' end
    local wait = Config.SwitchCooldown - (os.time() - (lastSwitch[src] or 0))
    if wait > 0 then return 'cooldown', wait end
    if job.slots > 0 and countOnline(job.id) >= job.slots then return 'full' end
    lastSwitch[src] = os.time()
    setJob(lic, job.id, src)
end

function actions.leave(src)
    local lic = license(src)
    if lic then setJob(lic, nil, src) end
end

local function cleanList(value, test)
    local out, seen = {}, {}
    if type(value) ~= 'table' then return out end
    for i = 1, MAX_LIST do
        local v = value[i]
        if type(v) == 'string' and #v <= 64 and not seen[v] and test(v) then
            seen[v] = true
            out[#out + 1] = v
        end
    end
    return out
end

local function fields(d)
    local name = cleanText(d.name, 30)
    if not name or name == '' then return nil end
    local slots = math.tointeger(tonumber(d.slots)) or 0
    return {
        name = name,
        about = cleanText(d.about, 160) or '',
        colour = type(d.colour) == 'string' and d.colour:match('^#%x%x%x%x%x%x$') or '#2f6f4f',
        slots = math.max(0, math.min(slots, 1024)),
        open = d.open ~= false,
        pay = whole(d.pay, 0, MAX_PAY, 0),
        payMinutes = whole(d.payMinutes, 1, MAX_MINUTES, 30),
        unlocks = cleanList(d.unlocks, function(v) return unlockById[v] ~= nil end),
        roles = cleanList(d.roles, function(v) return #v >= 15 and #v <= 21 and v:match('^%d+$') ~= nil end),
        aces = cleanList(d.aces, function(v) return v:match('^[%w%._%-]+$') ~= nil end),
    }
end

local function newId(name)
    local base = name:gsub('Æ', 'ae'):gsub('Ø', 'oe'):gsub('Å', 'aa'):gsub('æ', 'ae'):gsub('ø', 'oe'):gsub('å', 'aa')
    base = base:lower():gsub('[^a-z0-9]+', '_')
    base = base:gsub('^_+', ''):gsub('_+$', ''):sub(1, 24)
    if base == '' then base = 'job' end
    local id, n = base, 1
    while findJob(id) do
        n = n + 1
        id = base .. '_' .. n
    end
    return id
end

local function log(src, what)
    print(('[fp_jobnet] %s (id %d) %s'):format(GetPlayerName(src) or '?', src, what))
end

function actions.save(src, d)
    local new = fields(d)
    if not new then return 'needName' end
    local job, i = findJob(d.id)
    if d.id and not job then return 'gone' end
    if job then
        new.id = job.id
        jobs[i] = new
    else
        if #jobs >= MAX_JOBS then return 'tooMany' end
        new.id = newId(new.name)
        jobs[#jobs + 1] = new
    end
    save()
    syncLinks(new)
    for _, p in ipairs(online()) do
        if held[p.license] == new.id then tell(p.src) end
    end
    log(src, 'saved job ' .. new.id)
end

function actions.delete(src, d)
    local job, i = findJob(d.id)
    if not job then return 'gone' end
    removeHolders(job.id, 'removed')
    dropLinks(job.id)
    table.remove(jobs, i)
    save()
    log(src, 'deleted job ' .. job.id)
end

function actions.kick(src, d)
    local target = math.tointeger(tonumber(d.src))
    if not target or not GetPlayerName(target) then return 'gone' end
    local lic = license(target)
    if not lic or not held[lic] then return 'gone' end
    log(src, ('removed the job of id %d'):format(target))
    setJob(lic, nil, target, 'removed')
end

function actions.savePay(src, d)
    dagpenge = payRules(d)
    SetResourceKvp('dagpenge', json.encode(dagpenge))
    log(src, ('set dagpenge: %s, %d kr every %d min'):format(dagpenge.on and 'on' or 'off', dagpenge.amount, dagpenge.minutes))
end

RegisterNetEvent(RES .. ':req', function(ref, action, data)
    local src = source
    if math.type(ref) ~= 'integer' or type(action) ~= 'string' or not actions[action] then return end
    if data ~= nil and type(data) ~= 'table' then return end
    if not opened[src] then return end   -- only after the phone let them open the app (App rules apply)
    local now = GetGameTimer()
    if now - (lastCall[src] or -1000) < 250 then
        return TriggerClientEvent(RES .. ':res', src, ref, nil, 'slow')
    end
    lastCall[src] = now
    if adminOnly[action] and not isAdmin(src) then
        return TriggerClientEvent(RES .. ':res', src, ref, nil, 'notAllowed')
    end
    local err, extra = actions[action](src, data or {})
    TriggerClientEvent(RES .. ':res', src, ref, view(src), err, extra)
end)

RegisterNetEvent(RES .. ':hello', function()
    local src = source
    if jobOf(src) then tell(src) end
end)

AddEventHandler('playerDropped', function()
    local src = source
    opened[src], roleCache[src], lastSwitch[src], lastCall[src] = nil, nil, nil, nil
end)

---------------------------------------------------------------- phone app

local function register()
    local ok = exports.FruityPhone:RegisterApp(
        { id = 'jobnet', name = 'JobNet', icon = 'bag', colour = '#2f6f4f', about = 'Find and pick your job', category = 'Services' },
        function(src, action)
            opened[src] = true
            TriggerClientEvent(RES .. ':open', src)
            local job = findJob(jobOf(src))
            return { title = 'JobNet', text = job and ('Job: ' .. job.name) or nil, replace = action ~= 'home',
                     items = { { label = 'JobNet', action = 'show' } } }
        end)
    if not ok then print('^1[fp_jobnet] FruityPhone did not accept the app^7') end
end

AddEventHandler('FruityPhone:ready', register)

---------------------------------------------------------------- exports for your other scripts (server)

exports('GetJob', function(src) return jobOf(src) end)

exports('HasJob', function(src, id)
    local mine = jobOf(src)
    if not mine then return false end
    if type(id) == 'table' then
        for _, v in ipairs(id) do
            if v == mine then return true end
        end
        return false
    end
    return mine == id
end)

exports('HasUnlock', function(src, unlock)
    for _, u in ipairs(unlocksOf(jobOf(src))) do
        if u == unlock then return true end
    end
    return false
end)

exports('GetJobPlayers', function(id)
    local out = {}
    for _, p in ipairs(online()) do
        if held[p.license] == id then out[#out + 1] = p.src end
    end
    return out
end)

exports('ClearJob', function(src)
    local lic = license(src)
    if lic then setJob(lic, nil, src, 'removed') end
end)

---------------------------------------------------------------- start / stop

AddEventHandler('onResourceStop', function(resource)
    if resource ~= RES then return end
    for lic, id in pairs(held) do principal('remove', 'identifier.' .. lic, jobGroup(id)) end
    for id in pairs(links) do dropLinks(id) end
end)

CreateThread(function()
    local okPay, rules = pcall(json.decode, GetResourceKvpString('dagpenge') or '')
    dagpenge = payRules(okPay and rules or nil)

    local stored = GetResourceKvpString('jobs')
    local ok, data = pcall(json.decode, stored or '')
    if stored and ok and type(data) == 'table' then
        for _, d in ipairs(data) do
            local job = type(d) == 'table' and type(d.id) == 'string' and d.id:match('^[a-z0-9_]+$') and fields(d)
            if job then
                job.id = d.id
                jobs[#jobs + 1] = job
            end
        end
    elseif not stored then
        for _, d in ipairs(Config.DefaultJobs) do
            local job = fields(d)
            if job then
                job.id = newId(job.name)
                jobs[#jobs + 1] = job
            end
        end
        save()
    else
        print('^1[fp_jobnet] saved jobs could not be read; they were left untouched^7')
    end

    for _, cmd in ipairs({ 'add_principal', 'remove_principal' }) do
        if not IsPrincipalAceAllowed('resource.' .. RES, 'command.' .. cmd) then
            print(('^1[fp_jobnet] missing in server.cfg: add_ace resource.%s command.%s allow^7'):format(RES, cmd))
        end
    end
    for _, job in ipairs(jobs) do syncLinks(job) end

    -- after a resource restart (not a server restart) players keep their job
    local okHeld, before = pcall(json.decode, GetConvar(CONVAR, ''))
    local srcOf = {}
    for _, p in ipairs(online()) do srcOf[p.license] = p.src end
    if okHeld and type(before) == 'table' then
        for lic, id in pairs(before) do
            if type(lic) == 'string' and lic:match('^license:%x+$') and findJob(id) then setJob(lic, id, srcOf[lic]) end
        end
    end

    if GetResourceState('FruityPhone') == 'started' then register() end
    Wait(3000)
    if GetResourceState('FruityPhone') == 'started' then checkNumber() end
end)

CreateThread(function()
    local last = os.time()
    while true do
        Wait(TICK * 1000)
        local now = os.time()
        if dagpenge then payTick(math.max(0, math.min(now - last, TICK * 3))) end
        last = now
    end
end)
