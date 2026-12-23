-- The app window: focus, theme and messages between the page and the server.

local isOpen = false

local function theme()
    local phone = Config.PhoneTheme()
    if phone == 'dark' or phone == 'light' then return phone, true end
    return GetResourceKvpString('theme') or Config.Theme, false
end

local function send(kind, view)
    local pos = GetEntityCoords(PlayerPedId())
    view.me = { x = pos.x, y = pos.y }
    view.theme, view.themeLocked = theme()
    SendNUIMessage({ type = kind, view = view })
end

-- While the app is open the player can still walk and press F,
-- but the mouse belongs to the app.
local BLOCKED = {
    1, 2,                             -- look around
    24, 25, 140, 141, 142, 257,       -- attack and aim
    14, 15, 16, 17, 37, 99, 100,      -- weapon wheel and scroll
    172, 173, 174, 175, 176, 177,     -- the GTA phone underneath
    199, 200, 322,                    -- pause menu (Esc closes the app)
}

local function close()
    if not isOpen then return end
    isOpen = false
    SetNuiFocusKeepInput(false)
    SetNuiFocus(false, false)
    SendNUIMessage({ type = 'close' })
    TriggerServerEvent('fp_uber:closed')
end

local function blockControls()
    local closedAt
    while true do
        if isOpen and IsEntityDead(PlayerPedId()) then close() end
        if not isOpen then
            closedAt = closedAt or GetGameTimer()
            if GetGameTimer() - closedAt > 300 then return end -- swallow the Esc that closed us
        end
        for _, control in ipairs(BLOCKED) do DisableControlAction(0, control, true) end
        Wait(0)
    end
end

RegisterNetEvent('fp_uber:open', function(view)
    local wasOpen = isOpen
    isOpen = true
    SetNuiFocus(true, true)
    SetNuiFocusKeepInput(true)
    send('open', view)
    if not wasOpen then CreateThread(blockControls) end
end)

RegisterNetEvent('fp_uber:view', function(view)
    if isOpen then send('view', view) end
end)

RegisterNUICallback('close', function(_, cb)
    cb({})
    close()
end)

RegisterNUICallback('action', function(data, cb)
    cb({})
    if type(data.name) == 'string' then TriggerServerEvent('fp_uber:action', data.name, data.data) end
end)

RegisterNUICallback('theme', function(data, cb)
    cb({})
    if data.theme == 'dark' or data.theme == 'light' then SetResourceKvp('theme', data.theme) end
end)

-- the page sends a game position picked on the map; snap it to a road before the server sees it
RegisterNUICallback('spot', function(data, cb)
    cb({})
    if type(data.x) ~= 'number' or type(data.y) ~= 'number' then return end
    local point = Client.roadNear(vector3(data.x, data.y, 0.0), 0.0)
    if not point then return Client.notify('No road near that spot.') end
    TriggerServerEvent('fp_uber:action', 'spot', point)
end)

AddEventHandler('onResourceStop', function(resource)
    if resource == GetCurrentResourceName() and isOpen then
        SetNuiFocusKeepInput(false)
        SetNuiFocus(false, false)
    end
end)
