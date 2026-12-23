-- Small client helpers. Loaded first.
Client = {}

function Client.notify(message)
    BeginTextCommandThefeedPost('STRING')
    AddTextComponentSubstringPlayerName(message)
    EndTextCommandThefeedPostTicker(false, true)
end

RegisterNetEvent('fp_uber:notify', Client.notify)

--- The entity for a network id, or 0 while it is not streamed to us.
function Client.entityFrom(netId)
    if not NetworkDoesNetworkIdExist(netId) then return 0 end
    return NetworkGetEntityFromNetworkId(netId)
end
