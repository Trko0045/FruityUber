-- What happens while a ride is running, and the rider's buttons.

-- slower for the last metres to a curb, so the car can pull right up to it
local function approachSpeed(point)
    return point.curb and 6.0 or 8.0
end

-- brake in two steps, early enough not to overshoot the stop
local function speedFor(point, metres)
    if metres < 35.0 then return approachSpeed(point) end
    if metres < 70.0 then return 11.0 end
    return Config.DriveSpeed
end

-- a new road point keeps the braking the car has already begun
local function driveTo(ride, point)
    local metres = Uber.dist2d(GetEntityCoords(ride.veh), point)
    Uber.setTask(ride, 'goto', point, speedFor(point, metres))
end

-- true when the car came close to 'point' and is now moving away again
local function wentPast(ride, key, metres, near)
    ride[key] = math.min(ride[key] or metres, metres)
    return ride[key] < near and metres > ride[key] + 4.0
end

local function askPickup(src, ride)
    ride.askedFrom, ride.askedAt = GetEntityCoords(GetPlayerPed(src)), os.time()
    ride.token = Uber.nextToken()
    TriggerClientEvent('fp_uber:findRoad', src, ride.token, 'pickup', ride.askedFrom, nil, GetEntityCoords(ride.veh))
end

RegisterNetEvent('fp_uber:road', function(reply, kind, point)
    local src = source
    local ride = Uber.orders[src]
    if not ride or ride.token ~= reply then return end
    ride.token = nil -- one answer per question
    if kind == 'pickup' and ride.phase == 'coming' then
        local road = Uber.roadPoint(point, GetEntityCoords(GetPlayerPed(src)), 200.0)
        if road then
            ride.pickup, ride.nearPickup = road, nil
            driveTo(ride, road)
        end
    elseif kind == 'dest' and ride.phase == 'riding' then
        local road = Uber.roadPoint(point, ride.dest, 300.0)
        if road then
            -- a second look that finds no curb at the same place must not move the car back mid-road
            if ride.road.curb and not road.curb and Uber.dist2d(road, ride.road) < 12.0 then road = ride.road end
            -- a spot the car has measured beside itself beats one looked up from further away
            if ride.road.measured and Uber.dist2d(road, ride.road) < 35.0 then road = ride.road end
            ride.road, ride.checked, ride.nearDrop = road, true, nil
            driveTo(ride, road)
        end
    end
end)

-- The machine driving the car has measured the curb beside it: that is now where this leg ends.
RegisterNetEvent('fp_uber:curb', function(driverNet, point)
    local src = source
    if type(driverNet) ~= 'number' then return end
    local driver = NetworkGetEntityFromNetworkId(driverNet)
    if driver == 0 or NetworkGetEntityOwner(driver) ~= src then return end
    for _, ride in pairs(Uber.orders) do
        if ride.driver == driver then
            local key = ride.phase == 'coming' and 'pickup' or ride.phase == 'riding' and 'road'
            local old = key and ride[key]
            -- once per road point, and only a short way from it
            if not old or not old.curb or old.measured then return end
            local spot = Uber.roadPoint(point, old, 35.0)
            if not spot then return end
            spot.curb, spot.measured = true, true
            ride[key], ride.nearPickup, ride.nearDrop = spot, nil, nil
            ride.task.x, ride.task.y, ride.task.z = spot.x, spot.y, spot.z
            return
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
    ride.checked, ride.refined, ride.asks, ride.askedDrop, ride.outAt = false, false, 0, 0, nil
    ride.nearDrop = nil
    ride.lastPos, ride.movedAt = GetEntityCoords(ride.veh), os.time()
    ride.best, ride.bestAt = math.huge, os.time()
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

local function setStuck(src, ride, stuck)
    if stuck and not ride.stuck then Uber.notify(src, 'Your driver looks stuck. Open the app and tap Fix.') end
    ride.stuck = stuck
end

-- one handler per phase; each may end the ride
local phases = {}

function phases.coming(src, ride, c)
    local left = Uber.dist2d(c.carPos, ride.pickup)
    local rider = GetEntityCoords(c.ped)
    local toRider = #(c.carPos - rider)
    local close = toRider < 12.0
    -- driving past the rider (or the pickup spot) means stopping there, never looping round again
    local passed = wentPast(ride, 'nearRider', toRider, 15.0) and left < 40.0
    passed = wentPast(ride, 'nearPickup', left, 15.0) or passed
    setStuck(src, ride, left >= 25.0 and (c.now - ride.movedAt >= Config.StuckAfter or c.now - ride.bestAt >= 45))
    if left < ride.best - 15.0 then ride.best, ride.bestAt = left, c.now end

    local there
    if ride.pickup.curb then
        -- drive up to the curb; settle for close by only once the car has stopped there
        there = left < 3.5 or ((close or left < 25.0) and c.now - ride.movedAt >= 4)
    else
        there = close or left < 8.0 or (left < 25.0 and c.now - ride.movedAt >= 6)
    end

    if there or passed then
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
    elseif speedFor(ride.pickup, left) < ride.task.speed then
        Uber.setTask(ride, 'goto', ride.pickup, speedFor(ride.pickup, left))
    end
end

function phases.waiting(src, ride, c)
    ride.stuck = false
    if c.seated then
        if not ride.seatedAt then
            ride.seatedAt = c.now
            Uber.notify(src, 'The ride starts in a few seconds.')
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
    if left < ride.best - 15.0 then ride.best, ride.bestAt = left, c.now end
    -- standing still, or driving around without getting any closer (roads can bend away for a while)
    setStuck(src, ride, ride.mode == 'drive' and c.seated and left >= 15.0
        and (c.now - ride.movedAt >= Config.StuckAfter or c.now - ride.bestAt >= 90))

    if ride.mode == 'fast' then
        if c.seated and c.now - ride.phaseAt >= Config.FastDelay then Uber.fastTravel(src, ride) end
        return
    end

    -- Road data is only detailed nearby, so the drop-off is checked (no tunnel or highway) on the way in.
    if not ride.checked and ride.asks < 4 and left < 250.0 and c.now - ride.askedDrop >= 3 then
        ride.asks, ride.askedDrop, ride.token = ride.asks + 1, c.now, Uber.nextToken()
        TriggerClientEvent('fp_uber:findRoad', src, ride.token, 'dest', ride.dest, Uber.dropOff, c.carPos)
    end
    -- the edge of a road is only known once it is close: look for the curb once more
    if ride.checked and not ride.refined and left < 60.0 then
        ride.refined, ride.token = true, Uber.nextToken()
        TriggerClientEvent('fp_uber:findRoad', src, ride.token, 'dest', ride.dest, Uber.dropOff, c.carPos)
    end
    local mayStop = level and (ride.checked or ride.asks >= 4)

    local reach, patience = 10.0, 10
    if ride.road.curb then reach, patience = 3.5, 8 end
    -- the car is moving sideways to this spot: stopping short would leave it out in the road
    if ride.road.measured then reach, patience = 1.5, 4 end
    local passed = wentPast(ride, 'nearDrop', left, 15.0)
    if mayStop and (passed or left < reach or (left < 15.0 and c.now - ride.movedAt >= patience)) then
        Uber.setTask(ride, 'stop')
        Uber.setPhase(ride, 'arrived')
    elseif speedFor(ride.road, left) < ride.task.speed then
        Uber.setTask(ride, 'goto', ride.road, speedFor(ride.road, left))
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

-- clients only look for an Uber to get into while this is above 0, so they idle the rest of the time
local shownRides = 0
GlobalState.fp_uberRides = 0

local function publishRides()
    local n = 0
    for _ in pairs(Uber.orders) do n = n + 1 end
    if n ~= shownRides then shownRides, GlobalState.fp_uberRides = n, n end
end

CreateThread(function()
    while true do
        Wait(1000)
        for src, ride in pairs(Uber.orders) do tick(src, ride) end
        publishRides()
        Uber.tickReleased()
        Uber.pushViews() -- live driver position for open apps
    end
end)
