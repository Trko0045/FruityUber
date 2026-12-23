-- The app window: focus, theme and messages between the page and the server.

local isOpen = false
local layout   -- the phone screen and settings, asked from FruityPhone when the app opens
local lastView -- so a settings change shows at once

local function coverPhone(state)
    pcall(function() exports.FruityPhone:SetPhoneCovered(state) end)
end

-- settings the server needs for the driver's tasks
local function sendDrivePrefs()
    TriggerServerEvent('fp_uber:drivePrefs', Client.enabled('uturn'), Client.enabled('lane'))
end

local function send(kind, view)
    lastView = view
    local pos = GetEntityCoords(PlayerPedId())
    local theme, language = Client.choice('theme'), Client.choice('language')
    view.me = { x = pos.x, y = pos.y }
    view.prefs = { theme = theme, language = language,
        safe = Client.enabled('safe'), curb = Client.enabled('curb'), uturn = Client.enabled('uturn'),
        lane = Client.enabled('lane') }
    view.theme = theme ~= 'phone' and theme or (layout and layout.theme) or Config.Theme
    view.language = Client.language()
    view.phoneLanguage = layout ~= nil and layout.lang ~= nil -- FruityPhone 1.36.0 or newer
    view.strings = Locales[view.language] or {}
    view.layout = layout and layout.h and layout or nil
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

-- Leave the app's list page behind, so the phone shows its home screen. This is the command behind
-- the phone's own Home key; it only works while the phone is open and no longer covered.
local function phoneHome()
    local function isPhoneOpen()
        local ok, open = pcall(function() return exports.FruityPhone:isPhoneOpen() end)
        return ok and open
    end
    if isPhoneOpen() then return ExecuteCommand('fruityphonehome') end
    CreateThread(function() -- the phone was put away with the app open: do it when it comes out again
        while not isOpen and GetResourceState('FruityPhone') == 'started' do
            if isPhoneOpen() then
                Wait(200)
                if not isOpen then ExecuteCommand('fruityphonehome') end
                return
            end
            Wait(500)
        end
    end)
end

local function close()
    if not isOpen then return end
    isOpen = false
    SetNuiFocusKeepInput(false)
    SetNuiFocus(false, false)
    coverPhone(false)
    phoneHome()
    SendNUIMessage({ type = 'close' })
    TriggerServerEvent('fp_uber:closed')
end

--- Show a message inside the app. False when the app is closed.
function Client.appToast(text)
    if not isOpen then return false end
    SendNUIMessage({ type = 'toast', text = text })
    return true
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
    layout = Client.phone()
    TriggerServerEvent('fp_uber:lang', Client.language())
    sendDrivePrefs()
    coverPhone(true) -- before taking focus, or the phone closes itself
    SetNuiFocus(true, true)
    SetNuiFocusKeepInput(true)
    send('open', view)
    if not wasOpen then CreateThread(blockControls) end
end)

RegisterNetEvent('fp_uber:view', function(view)
    if isOpen then send('view', view) end
end)

AddEventHandler('FruityPhone:closed', close)
AddEventHandler('FruityPhone:uncovered', close)

RegisterNUICallback('close', function(_, cb)
    cb({})
    close()
end)

RegisterNUICallback('action', function(data, cb)
    cb({})
    if type(data.name) == 'string' then TriggerServerEvent('fp_uber:action', data.name, data.data) end
end)

-- the normal GTA map, to set a waypoint; it then shows in the app as "My waypoint"
RegisterNUICallback('gamemap', function(_, cb)
    cb({})
    if not isOpen then return end
    close()
    CreateThread(function()
        Wait(100) -- let the app give up the mouse first
        ActivateFrontendMenu(joaat('FE_MENU_VERSION_MP_PAUSE'), false, -1)
    end)
end)

-- settings from the app: only known keys and values are stored
local PREFS = {
    theme = { phone = true, dark = true, light = true },
    language = { phone = true, en = true, da = true },
    safe = { on = true, off = true },
    curb = { on = true, off = true },
    uturn = { on = true, off = true },
    lane = { on = true, off = true },
}

RegisterNUICallback('pref', function(data, cb)
    cb({})
    if not PREFS[data.key] or not PREFS[data.key][data.value] then return end
    SetResourceKvp('pref_' .. data.key, data.value)
    TriggerServerEvent('fp_uber:lang', Client.language())
    sendDrivePrefs()
    if isOpen and lastView then send('view', lastView) end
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
        coverPhone(false)
    end
end)
