-- The rider's help buttons: Expedite and Fix.

--- Run red lights from now on, still stop behind traffic. Nothing is moved.
function Uber.expedite(src)
    local ride = Uber.orders[src]
    if not Uber.isDriving(ride) then return false, 'Nothing to expedite' end
    if ride.rush then return false, 'Already expediting' end
    ride.rush = true
    Uber.setTask(ride, 'goto', ride.task, ride.task.speed)
    return true, 'Driver is hurrying'
end

--- Only for a stuck car, and only when the rider asks.
function Uber.fix(src)
    local ride = Uber.orders[src]
    if not Uber.isDriving(ride) or not ride.stuck then return false, 'The car is not stuck' end
    if ride.phase == 'riding' and GetVehiclePedIsIn(GetPlayerPed(src), false) ~= ride.veh then
        return false, 'You need to be in the car'
    end
    if os.time() - (ride.fixAt or 0) < 10 then return false, 'Give it a moment' end
    ride.fixAt, ride.fixToken = os.time(), Uber.nextToken()
    TriggerClientEvent('fp_uber:findAhead', src, ride.fixToken, GetEntityCoords(ride.veh), ride.task,
        ride.phase == 'riding')
    return true, 'Looking for a clear road'
end

RegisterNetEvent('fp_uber:ahead', function(reply, point, heading)
    local src = source
    local ride = Uber.orders[src]
    if not Uber.isDriving(ride) or not ride.stuck or ride.fixToken ~= reply then return end
    ride.fixToken = nil
    if type(point) ~= 'table' or not Uber.isCoord(point.x, point.y, point.z)
        or type(heading) ~= 'number' or heading ~= heading then
        return Uber.notify(src, 'No free road further along. Try again shortly.')
    end
    if not DoesEntityExist(ride.veh) then return end
    local away = Uber.dist2d(GetEntityCoords(ride.veh), point)
    local owner = NetworkGetEntityOwner(ride.driver)
    if away < 8.0 or away > 120.0 or not owner or owner <= 0 then return end
    ride.stuck, ride.movedAt, ride.bestAt = false, os.time(), os.time()
    TriggerClientEvent('fp_uber:place', owner, NetworkGetNetworkIdFromEntity(ride.veh),
        { x = point.x, y = point.y, z = point.z }, heading % 360.0, ride.task)
end)
