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

function Client.notify(message, ...)
    BeginTextCommandThefeedPost('STRING')
    AddTextComponentSubstringPlayerName(Translate(Client.language(), message, ...))
    EndTextCommandThefeedPostTicker(false, true)
end

RegisterNetEvent('fp_uber:notify', Client.notify)

--- The entity for a network id, or 0 while it is not streamed to us.
function Client.entityFrom(netId)
    if not NetworkDoesNetworkIdExist(netId) then return 0 end
    return NetworkGetEntityFromNetworkId(netId)
end
