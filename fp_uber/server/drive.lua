-- What happens while a ride is running, and the rider's buttons.

local function askPickup(src, ride)
    ride.askedFrom, ride.askedAt = GetEntityCoords(GetPlayerPed(src)), os.time()
    ride.token = Uber.nextToken()
    TriggerClientEvent('fp_uber:findRoad', src, ride.token, 'pickup', ride.askedFrom)
end

RegisterNetEvent('fp_uber:road', function(reply, kind, point)
    local src = source
    local ride = Uber.orders[src]
    if not ride or ride.token ~= reply then return end
    ride.token = nil -- one answer per question
    if kind == 'pickup' and ride.phase == 'coming' then
        local road = Uber.roadPoint(point, GetEntityCoords(GetPlayerPed(src)), 200.0)
        if road then
            ride.pickup = road
            Uber.setTask(ride, 'goto', road)
        end
    elseif kind == 'dest' and ride.phase == 'riding' then
        local road = Uber.roadPoint(point, ride.dest, 300.0)
        if road then
            ride.road, ride.checked, ride.slowed = road, true, false
            Uber.setTask(ride, 'goto', road)
        end
    end
end)

function Uber.start(src)
    local ride = Uber.orders[src]
    if not ride or ride.phase ~= 'waiting' then return false, 'Your car is not waiting' end
    if GetVehiclePedIsIn(GetPlayerPed(src), false) ~= ride.veh then return false, 'Get in the car first' end
    if not ride.paid then
        if not exports.FruityPhone:RemoveMoney(src, ride.price, Translate(Uber.lang[src], 'Ride to %s', Translate(Uber.lang[src], ride.dest.name))) then
            return false, 'Not enough money'
        end
        ride.paid = true
    end
    Uber.setPhase(ride, 'riding')
    Uber.setTask(ride, 'goto', ride.road)
    ride.checked, ride.asks, ride.askedDrop, ride.slowed, ride.outAt = false, 0, 0, false, nil
    ride.lastPos, ride.movedAt = GetEntityCoords(ride.veh), os.time()
    return true
end

--- Free new car after a paid one was lost.
function Uber.replace(src)
    local ride = Uber.orders[src]
    if not ride or ride.phase ~= 'stranded' then return false, 'You do not need a new car' end
    if GetVehiclePedIsIn(GetPlayerPed(src), false) ~= 0 then return false, 'Get out of your vehicle first' end
    Uber.removeEntities(ride)
    ride.veh, ride.driver, ride.busy = nil, nil, false
    ride.token = Uber.nextToken()
    Uber.setPhase(ride, 'spawning')
    TriggerClientEvent('fp_uber:findSpawn', src, ride.token, ride.road, Uber.dropOff)
    return true
end

--- The driver is on a leg the rider can speed up or repair.
function Uber.isDriving(ride)
    return ride ~= nil and (ride.phase == 'coming' or (ride.phase == 'riding' and ride.mode == 'drive'))
end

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

local function setStuck(src, ride, stuck)
    if stuck and not ride.stuck then Uber.notify(src, 'Your driver looks stuck. Open the app and tap Fix.') end
    ride.stuck = stuck
end

-- slower for the last metres to a curb, so the car can pull right up to it
local function approachSpeed(point)
    return point.curb and 6.0 or 8.0
end

-- one handler per phase; each may end the ride
local phases = {}

function phases.coming(src, ride, c)
    local left = Uber.dist2d(c.carPos, ride.pickup)
    local close = #(c.carPos - GetEntityCoords(c.ped)) < 12.0
    setStuck(src, ride, left >= 25.0 and (c.now - ride.movedAt >= Config.StuckAfter or c.now - ride.bestAt >= 45))
    if left < ride.best - 15.0 then ride.best, ride.bestAt = left, c.now end

    local there
    if ride.pickup.curb then
        -- drive up to the curb; settle for close by only once the car has stopped there
        there = left < 3.5 or ((close or left < 25.0) and c.now - ride.movedAt >= 4)
    else
        there = close or left < 8.0 or (left < 25.0 and c.now - ride.movedAt >= 6)
    end

    if there then
        Uber.setTask(ride, 'stop')
        Uber.setPhase(ride, 'waiting')
        Uber.notify(src, 'Your car is here. Press F to get in.')
        if Config.Honk and c.owner and c.owner > 0 then
            TriggerClientEvent('fp_uber:honk', c.owner, NetworkGetNetworkIdFromEntity(ride.veh))
        end
    elseif c.now - ride.phaseAt > Config.PickupTimeout then
        if not ride.paid then return Uber.finish(src, 'Your driver could not reach you. You were not charged.') end
        Uber.removeEntities(ride)
        Uber.setPhase(ride, 'stranded')
        Uber.notify(src, 'Your driver could not reach you. Try again in the app.')
    elseif c.now - ride.askedAt >= 5 and Uber.dist2d(GetEntityCoords(c.ped), ride.askedFrom) > 25.0 then
        askPickup(src, ride) -- follow a rider who walked off
    elseif left < 40.0 and ride.task.speed > approachSpeed(ride.pickup) then
        Uber.setTask(ride, 'goto', ride.pickup, approachSpeed(ride.pickup))
    end
end

function phases.waiting(src, ride, c)
    ride.stuck = false
    if c.seated then
        if not ride.seatedAt then
            ride.seatedAt = c.now
            Uber.notify(src, 'Open the app and tap Start ride when everyone is in.')
        elseif c.now - ride.seatedAt >= Config.AutoStart and not ride.autoTried then
            ride.autoTried = true
            local ok, why = Uber.start(src)
            if not ok then Uber.notify(src, why) end
        end
    else
        ride.seatedAt, ride.autoTried = nil, nil
    end
    if ride.phase == 'waiting' and not ride.paid and c.now - ride.phaseAt > Config.WaitTimeout then
        Uber.finish(src, 'Your driver left. You were not charged.')
    end
end

function phases.riding(src, ride, c)
    if c.seated then
        ride.outAt = nil
    else
        ride.outAt = ride.outAt or c.now
        if c.now - ride.outAt > 20 then return Uber.finish(src, 'Ride ended.') end
    end

    local left = Uber.dist2d(c.carPos, ride.road)
    local level = math.abs(c.carPos.z - ride.road.z) < 6.0 -- not on a bridge above or a road below
    setStuck(src, ride, ride.mode == 'drive' and c.seated and left >= 25.0
        and c.now - ride.movedAt >= Config.StuckAfter)

    if ride.mode == 'fast' then
        if c.seated and c.now - ride.phaseAt >= Config.FastDelay then Uber.fastTravel(src, ride) end
        return
    end

    -- Road data is only detailed nearby, so the drop-off is checked (no tunnel or highway) on the way in.
    if not ride.checked and ride.asks < 4 and left < 250.0 and c.now - ride.askedDrop >= 3 then
        ride.asks, ride.askedDrop, ride.token = ride.asks + 1, c.now, Uber.nextToken()
        TriggerClientEvent('fp_uber:findRoad', src, ride.token, 'dest', ride.dest, Uber.dropOff)
    end
    local mayStop = level and (ride.checked or ride.asks >= 4)

    local reach, patience = 10.0, 10
    if ride.road.curb then reach, patience = 3.5, 5 end
    if mayStop and (left < reach or (left < 15.0 and c.now - ride.movedAt >= patience)) then
        Uber.setTask(ride, 'stop')
        Uber.setPhase(ride, 'arrived')
    elseif left < 40.0 and not ride.slowed then
        ride.slowed = true
        Uber.setTask(ride, 'goto', ride.road, approachSpeed(ride.road))
    end
end

function phases.arrived(src, ride, c)
    local waited = c.now - ride.phaseAt
    if waited >= 4 then
        for _, id in ipairs(Uber.seatedPlayers(ride.veh)) do
            TriggerClientEvent('fp_uber:leave', id, NetworkGetNetworkIdFromEntity(ride.veh))
        end
    end
    if (waited >= 7 and #Uber.seatedPlayers(ride.veh) == 0) or waited >= 30 then
        Uber.release(src, 'You have arrived. Thanks for riding.')
    end
end

local function tick(src, ride)
    local now = os.time()
    if ride.phase == 'spawning' then
        if now - ride.phaseAt > 15 then
            if not ride.paid then return Uber.finish(src, 'No driver found. You were not charged.') end
            ride.token = nil
            Uber.setPhase(ride, 'stranded')
        end
        return
    end
    if ride.phase == 'gone' or ride.phase == 'stranded' then return end

    if not DoesEntityExist(ride.veh) or not DoesEntityExist(ride.driver) then
        if ride.phase == 'arrived' then return Uber.finish(src) end
        if not ride.paid then return Uber.finish(src, 'Your driver could not make it. You were not charged.') end
        if ride.mode == 'fast' then return Uber.fastTravel(src, ride) end
        Uber.removeEntities(ride)
        Uber.setPhase(ride, 'stranded')
        TriggerClientEvent('fp_uber:blip', src, nil)
        return Uber.notify(src, 'Your car was lost. Open the app for a free new one.')
    end

    local c = { now = now, ped = GetPlayerPed(src), carPos = GetEntityCoords(ride.veh),
        owner = NetworkGetEntityOwner(ride.driver) }
    c.seated = GetVehiclePedIsIn(c.ped, false) == ride.veh
    if #(c.carPos - ride.lastPos) > 3.0 then ride.lastPos, ride.movedAt = c.carPos, now end

    phases[ride.phase](src, ride, c)
    if Uber.orders[src] ~= ride or not DoesEntityExist(ride.veh) then return end

    -- whoever owns the driver right now has to give him his task
    if c.owner and c.owner > 0 then
        TriggerClientEvent('fp_uber:task', c.owner, NetworkGetNetworkIdFromEntity(ride.veh),
            NetworkGetNetworkIdFromEntity(ride.driver), ride.seq, ride.task)
    end
    TriggerClientEvent('fp_uber:blip', src, c.carPos.x, c.carPos.y, c.carPos.z, ride.service.name)
end

CreateThread(function()
    while true do
        Wait(1000)
        for src, ride in pairs(Uber.orders) do tick(src, ride) end
        Uber.tickReleased()
        Uber.pushViews() -- live driver position for open apps
    end
end)
