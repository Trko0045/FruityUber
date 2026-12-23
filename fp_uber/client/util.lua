-- Small client helpers. Loaded first.
Client = {}

--- What FruityPhone says about the player: { theme, lang, h, right, bottom }, or nil.
function Client.phone()
    local ok, result = pcall(function() return exports.FruityPhone:GetPhoneLayout() end)
    return ok and type(result) == 'table' and result or nil
end

--- The player's choice ('phone', or a fixed value), kept on their PC.
function Client.choice(key)
    return GetResourceKvpString('pref_' .. key) or 'phone'
end

--- A player's own on/off setting. On until they switch it off.
function Client.enabled(key)
    return GetResourceKvpString('pref_' .. key) ~= 'off'
end

function Client.language()
    local choice = Client.choice('language')
    if choice ~= 'phone' then return choice end
    local phone = Client.phone()
    return phone and phone.lang or Config.Language
end

local serviceName -- heading for messages the server did not send

local function serviceColour(name)
    for _, service in ipairs(Config.Services) do
        if service.name == name then return service.colour end
    end
end

--- Tell the player something. FruityPhone shows its own notification, with the phone out or away.
--- While this app is open it lies over the phone screen, so the message is shown inside the app instead.
local function show(title, message, ...)
    title = title or Config.Services[1].name
    local text = Translate(Client.language(), message, ...)
    if Client.appToast(text) then return end

    local ok = pcall(function()
        exports.FruityPhone:Notify(title, text, { icon = 'map', colour = serviceColour(title), seconds = 6 })
    end)
    if not ok then -- phone not running, or older than 1.41.0: do not lose the message
        BeginTextCommandThefeedPost('STRING')
        AddTextComponentSubstringPlayerName(text)
        EndTextCommandThefeedPostTicker(false, true)
    end
end

function Client.notify(message, ...)
    show(serviceName, message, ...)
end

RegisterNetEvent('fp_uber:notify', function(title, message, ...)
    serviceName = title or serviceName
    show(serviceName, message, ...)
end)

--- The entity for a network id, or 0 while it is not streamed to us.
function Client.entityFrom(netId)
    if not NetworkDoesNetworkIdExist(netId) then return 0 end
    return NetworkGetEntityFromNetworkId(netId)
end
