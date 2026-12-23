local RES = GetCurrentResourceName()
if RES ~= 'fp_jobnet' then return end

local shown, job, jobName, unlocks = false, nil, nil, {}
local pending, ref = {}, 0
local opens, needHome = 0, false

local function locale()
    local saved = GetResourceKvpString('locale')
    return (saved == 'da' or saved == 'en') and saved or Config.Locale
end

-- The phone's own page for this app is under ours. Send the phone home so it is never seen.
-- 'fruityphonehome' is the phone's Home key command; it does nothing while the phone is put away.
local function goHome()
    if exports.FruityPhone:isPhoneOpen() then
        needHome = false
        ExecuteCommand('fruityphonehome')
        return
    end
    if needHome then return end
    needHome = true   -- the phone was put away: do it the next time it comes out
    CreateThread(function()
        while needHome and GetResourceState('FruityPhone') == 'started' do
            Wait(100)
            if needHome and exports.FruityPhone:isPhoneOpen() then
                needHome = false
                Wait(100)
                ExecuteCommand('fruityphonehome')
            end
        end
        needHome = false
    end)
end

local function close()
    if not shown then return end
    shown = false
    SetNuiFocus(false, false)
    if GetResourceState('FruityPhone') == 'started' then
        exports.FruityPhone:SetPhoneCovered(false)
        goHome()
    end
    local mine = opens
    SetTimeout(150, function()   -- hide after the phone has reached its home screen
        if mine == opens then SendNUIMessage({ type = 'close' }) end
    end)
end

RegisterNetEvent(RES .. ':open', function()
    if shown or GetResourceState('FruityPhone') ~= 'started' then return end
    if not exports.FruityPhone:SetPhoneCovered(true) then return end
    shown, needHome = true, false
    opens = opens + 1
    SetNuiFocus(true, true)
    SendNUIMessage({ type = 'open', layout = exports.FruityPhone:GetPhoneLayout(), locale = locale() })
end)

AddEventHandler('FruityPhone:closed', close)     -- the phone was put away
AddEventHandler('FruityPhone:uncovered', close)  -- a call is coming in

RegisterNUICallback('close', function(_, cb)
    close()
    cb({})
end)

RegisterNUICallback('locale', function(data, cb)
    if data.locale == 'da' or data.locale == 'en' then SetResourceKvp('locale', data.locale) end
    cb({})
end)

RegisterNUICallback('req', function(data, cb)
    if not shown or type(data.action) ~= 'string' then return cb({ err = 'gone' }) end
    ref = ref + 1
    local id = ref
    pending[id] = cb
    TriggerServerEvent(RES .. ':req', id, data.action, data.data)
    SetTimeout(8000, function()
        if pending[id] then
            pending[id] = nil
            cb({ err = 'noAnswer' })
        end
    end)
end)

RegisterNetEvent(RES .. ':res', function(id, view, err, extra)
    local cb = pending[id]
    if not cb then return end
    pending[id] = nil
    cb({ view = view, err = err, extra = extra })
end)

-- The phone's own notification (FruityPhone 1.41.0+), the game's popup on older versions.
local function notify(text)
    local ok, sent = pcall(function()
        return exports.FruityPhone:Notify('JobNet', text, { icon = 'bag', colour = '#2f6f4f' })
    end)
    if ok and sent then return end
    BeginTextCommandThefeedPost('STRING')
    AddTextComponentSubstringPlayerName('JobNet: ' .. text)
    EndTextCommandThefeedPostTicker(false, false)
end

RegisterNetEvent(RES .. ':job', function(id, name, list, notice)
    local old = job
    job, jobName, unlocks = id, name, list or {}
    if notice == 'removed' then
        local text = locale() == 'da' and 'Dit job er blevet fjernet' or 'Your job was removed'
        -- with JobNet open the phone's card would be hidden under our page
        if shown then SendNUIMessage({ type = 'toast', text = text }) else notify(text) end
    end
    -- for your other client scripts
    TriggerEvent(RES .. ':jobChanged', job, old, unlocks)
    SendNUIMessage({ type = 'refresh' })
end)

exports('GetJob', function() return job, jobName end)
exports('HasJob', function(id) return job ~= nil and job == id end)
exports('HasUnlock', function(unlock)
    for _, u in ipairs(unlocks) do
        if u == unlock then return true end
    end
    return false
end)

AddEventHandler('onResourceStop', function(resource)
    if resource == RES or resource == 'FruityPhone' then close() end
end)

CreateThread(function()
    Wait(2000)
    TriggerServerEvent(RES .. ':hello')
end)
