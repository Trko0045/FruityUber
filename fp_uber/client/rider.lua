-- The players in the car: getting in, getting out and fast travel.

RegisterNetEvent('fp_uber:leave', function(vehNet)
    local veh, ped = Client.entityFrom(vehNet), PlayerPedId()
    if veh ~= 0 and IsPedInVehicle(ped, veh, false) then TaskLeaveVehicle(ped, veh, 0) end
end)

-- F next to an Uber puts you in a passenger seat, instead of stealing the car
local function nearbyUber(ped)
    local pos, best, bestDist = GetEntityCoords(ped), nil, 6.0
    for _, veh in ipairs(GetGamePool('CVehicle')) do
        local state = Entity(veh).state.fp_uber
        if state then
            local away = #(GetEntityCoords(veh) - pos)
            if away < bestDist then best, bestDist = veh, away end
        end
    end
    return best
end

local function freeSeat(veh)
    local passengers = GetVehicleMaxNumberOfPassengers(veh)
    for seat = 1, passengers - 1 do
        if IsVehicleSeatFree(veh, seat) then return seat end
    end
    if IsVehicleSeatFree(veh, 0) then return 0 end
end

CreateThread(function()
    local veh, nextScan = nil, 0
    while true do
        local ped, sleep = PlayerPedId(), 1000
        if (GlobalState.fp_uberRides or 0) > 0 and not IsPedInAnyVehicle(ped, false) then
            sleep = 500
            if GetGameTimer() >= nextScan then
                veh, nextScan = nearbyUber(ped), GetGameTimer() + 500
            end
            if veh and DoesEntityExist(veh) then
                sleep = 0
                DisableControlAction(0, 23, true) -- INPUT_ENTER
                if IsDisabledControlJustPressed(0, 23) then
                    local state = Entity(veh).state.fp_uber
                    local seat = freeSeat(veh)
                    if state and state.riding then
                        Client.notify('This ride has already started.')
                    elseif not seat then
                        Client.notify('The car is full.')
                    else
                        TaskEnterVehicle(ped, veh, 10000, seat, 1.0, 1, 0)
                    end
                end
            end
        end
        Wait(sleep)
    end
end)

RegisterNetEvent('fp_uber:travel', function(x, y, z, index, rules)
    DoScreenFadeOut(500)
    local giveUp = GetGameTimer() + 2000
    while not IsScreenFadedOut() and GetGameTimer() < giveUp do Wait(10) end

    local ped = PlayerPedId()
    ClearPedTasksImmediately(ped)
    FreezeEntityPosition(ped, true)
    SetEntityCoords(ped, x, y, z + 1.0, false, false, false, false)
    RequestCollisionAtCoord(x, y, z)
    giveUp = GetGameTimer() + 5000
    while not HasCollisionLoadedAroundEntity(ped) and GetGameTimer() < giveUp do Wait(10) end

    -- now the roads here are loaded: never leave anyone in a tunnel or on a highway
    Wait(500)
    local drop = Client.dropOff({ x = x, y = y, z = z }, rules)
    if drop and (drop.x ~= x or drop.y ~= y) then
        x, y, z = drop.x, drop.y, drop.z
        SetEntityCoords(ped, x, y, z + 1.0, false, false, false, false)
        RequestCollisionAtCoord(x, y, z)
        giveUp = GetGameTimer() + 5000
        while not HasCollisionLoadedAroundEntity(ped) and GetGameTimer() < giveUp do Wait(10) end
    end

    -- step onto the pavement, spread out so passengers do not stack
    local found, safe = GetSafeCoordForPed(x, y, z, true, 16)
    local tx, ty, tz = x, y, z
    if found then tx, ty, tz = safe.x, safe.y, safe.z end
    SetEntityCoords(ped, tx + index * 0.8, ty, tz, false, false, false, false)

    FreezeEntityPosition(ped, false)
    DoScreenFadeIn(500)
    Client.notify('You have arrived.')
end)
