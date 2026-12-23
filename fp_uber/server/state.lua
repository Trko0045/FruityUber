-- Shared server state and small helpers. Loaded first.
Uber = {
    orders = {},    -- src -> ride
    sessions = {},  -- src -> open app: { service, dest, shownRide }
    waypoints = {}, -- src -> waypoint the player's game reported
    lastOrder = {},
    drivePrefs = {}, -- src -> { avoidUturn, rightSide } from the player's settings, both on if unknown
    serviceName = {}, -- src -> 'Uber' or 'Taxi', the heading of the player's messages
    lang = {},      -- src -> language code, for texts the server writes (MobilPay history)
    released = {},  -- cars that finished a ride and now drive around as traffic
}

local token = 0

-- drop-off rules: config defaults, overridden by what admins saved
Uber.dropOff = {}
for key, default in pairs(Config.DropOff) do
    local saved = GetResourceKvpString('dropoff_' .. key)
    Uber.dropOff[key] = default
    if saved then Uber.dropOff[key] = saved == '1' end
end

function Uber.isAdmin(src)
    for _, ace in ipairs(Config.AdminAces) do
        if IsPlayerAceAllowed(src, ace) then return true end
    end
    return false
end

--- A new number for every question the server asks a client, so old answers are ignored.
function Uber.nextToken()
    token = token + 1
    return token
end

--- True when the values are real numbers inside the game world (client input check).
function Uber.isCoord(x, y, z)
    if type(x) ~= 'number' or type(y) ~= 'number' or type(z) ~= 'number' then return false end
    if x ~= x or y ~= y or z ~= z then return false end -- NaN
    return math.abs(x) <= 10000.0 and math.abs(y) <= 10000.0 and z >= -200.0 and z <= 2000.0
end

--- A client may only move a point onto a road close to where the server expects it.
function Uber.roadPoint(value, near, range)
    if type(value) ~= 'table' or not Uber.isCoord(value.x, value.y, value.z) then return end
    if Uber.dist2d(value, near) > range then return end
    return { x = value.x, y = value.y, z = value.z, curb = value.curb == true or nil }
end

function Uber.dist2d(a, b)
    local dx, dy = a.x - b.x, a.y - b.y
    return math.sqrt(dx * dx + dy * dy)
end

--- message is the English text; the player's game translates it.
function Uber.notify(src, message, ...)
    TriggerClientEvent('fp_uber:notify', src, Uber.serviceName[src], message, ...)
end

function Uber.price(src, dest, service, car)
    local from = GetEntityCoords(GetPlayerPed(src))
    local fare = (service.base + service.perKm * Uber.dist2d(from, dest) / 1000.0) * car.multi
    return math.max(1, math.floor(fare)) -- MobilPay only takes whole amounts above 0
end

function Uber.seatedPlayers(veh)
    local list = {}
    for _, id in ipairs(GetPlayers()) do
        local src = tonumber(id)
        local ped = GetPlayerPed(src)
        if ped ~= 0 and GetVehiclePedIsIn(ped, false) == veh then list[#list + 1] = src end
    end
    return list
end

function Uber.playerNear(pos, range)
    for _, id in ipairs(GetPlayers()) do
        local ped = GetPlayerPed(tonumber(id))
        if ped ~= 0 and #(GetEntityCoords(ped) - pos) < range then return true end
    end
    return false
end
