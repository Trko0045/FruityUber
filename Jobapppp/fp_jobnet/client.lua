local RES = GetCurrentResourceName()
if RES ~= 'fp_jobnet' then return end

local shown, job, jobName, unlocks = false, nil, nil, {}
local pending, ref = {}, 0

local function locale()
    local saved = GetResourceKvpString('locale')
    return (saved == 'da' or saved == 'en') and saved or Config.Locale
end

local function close()
    if not shown then return end
    shown = false
    SetNuiFocus(false, false)
    SendNUIMessage({ type = 'close' })
    if GetResourceState('FruityPhone') == 'started' then exports.FruityPhone:SetPhoneCovered(false) end
end

RegisterNetEvent(RES .. ':open', function()
    if shown or GetResourceState('FruityPhone') ~= 'started' then return end
    if not exports.FruityPhone:SetPhoneCovered(true) then return end
    shown = true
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

RegisterNetEvent(RES .. ':job', function(id, name, list, notice)
    local old = job
    job, jobName, unlocks = id, name, list or {}
    if notice == 'removed' then
        BeginTextCommandThefeedPost('STRING')
        AddTextComponentSubstringPlayerName(locale() == 'da' and 'JobNet: dit job er blevet fjernet' or 'JobNet: your job was removed')
        EndTextCommandThefeedPostTicker(false, false)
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
