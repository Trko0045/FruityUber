-- Ordering, spawning and ending rides.

function Uber.removeEntities(ride)
    if ride.driver and DoesEntityExist(ride.driver) then DeleteEntity(ride.driver) end
    if ride.veh and DoesEntityExist(ride.veh) then DeleteEntity(ride.veh) end
end

function Uber.setTask(ride, kind, target, speed)
    ride.seq = ride.seq + 1
    ride.task = {
        kind = kind, speed = speed or Config.DriveSpeed,
        style = ride.rush and Config.RushStyle or Config.DrivingStyle,
        x = target and target.x, y = target and target.y, z = target and target.z,
        curb = target and target.curb,
        avoidUturn = ride.avoidUturn,
        rightSide = ride.rightSide,
    }
end

function Uber.setPhase(ride, phase)
    ride.phase, ride.phaseAt = phase, os.time()
    if ride.veh and DoesEntityExist(ride.veh) then
        -- clients use this to offer passenger seats
        Entity(ride.veh).state:set('fp_uber', { riding = phase ~= 'coming' and phase ~= 'waiting' }, true)
    end
end

local function forget(src, message)
    Uber.orders[src] = nil
    if GetPlayerPed(src) ~= 0 then
        TriggerClientEvent('fp_uber:blip', src, nil)
        if message then Uber.notify(src, message) end
    end
end

--- End a ride and delete the car.
function Uber.finish(src, message)
    local ride = Uber.orders[src]
    if not ride then return end
    Uber.removeEntities(ride)
    forget(src, message)
end

--- End a ride but leave the car in the world, driving like normal traffic.
function Uber.release(src, message)
    local ride = Uber.orders[src]
    if not ride then return end
    local veh, driver = ride.veh, ride.driver
    if not veh or not driver or not DoesEntityExist(veh) or not DoesEntityExist(driver) then
        return Uber.finish(src, message)
    end
    Entity(veh).state:set('fp_uber', nil, true)
    SetEntityDistanceCullingRadius(veh, 0.0)
    SetEntityDistanceCullingRadius(driver, 0.0)
    Uber.released[#Uber.released + 1] = { veh = veh, driver = driver, at = os.time() }
    forget(src, message)
end

--- Delete released cars once nobody can see them.
function Uber.tickReleased()
    for i = #Uber.released, 1, -1 do
        local car = Uber.released[i]
        local gone = not DoesEntityExist(car.veh)
        if gone or (os.time() - car.at >= 15 and not Uber.playerNear(GetEntityCoords(car.veh), 200.0)) then
            Uber.removeEntities(car)
            table.remove(Uber.released, i)
        elseif DoesEntityExist(car.driver) then
            local owner = NetworkGetEntityOwner(car.driver)
            if owner and owner > 0 and owner ~= car.owner then
                car.owner = owner
                TriggerClientEvent('fp_uber:release', owner, NetworkGetNetworkIdFromEntity(car.veh),
                    NetworkGetNetworkIdFromEntity(car.driver))
            end
        end
    end
end

function Uber.fastTravel(src, ride)
    local list = ride.veh and DoesEntityExist(ride.veh) and Uber.seatedPlayers(ride.veh) or {}
    local hasRider = false
    for _, id in ipairs(list) do hasRider = hasRider or id == src end
    if not hasRider then table.insert(list, 1, src) end -- the rider paid, they always arrive

    for i, id in ipairs(list) do
        TriggerClientEvent('fp_uber:travel', id, ride.road.x, ride.road.y, ride.road.z, i - 1, Uber.dropOff)
    end
    Uber.setPhase(ride, 'gone')
    SetTimeout(1500, function()
        if Uber.orders[src] == ride then Uber.release(src) end
    end)
end

function Uber.refund(src, ride)
    if not ride.paid then return false end
    if not exports.FruityPhone:AddMoney(src, ride.price, Translate(Uber.lang[src], 'Refund: ride to %s', Translate(Uber.lang[src], ride.dest.name))) then
        print(('[fp_uber] could not refund %d to player %d'):format(ride.price, src))
        return false
    end
    ride.paid = false
    return true
end

local function activeRides()
    local n = 0
    for _ in pairs(Uber.orders) do n = n + 1 end
    return n
end

--- Order a car. dest comes from the app session, car from the config. Returns ok, reason.
function Uber.order(src, service, car, dest, mode)
    if Uber.orders[src] then return false, 'You already have a ride' end
    local ped = GetPlayerPed(src)
    if ped == 0 or GetEntityHealth(ped) <= 101 then return false, 'You cannot order right now' end
    if GetVehiclePedIsIn(ped, false) ~= 0 then return false, 'Get out of your vehicle first' end
    if activeRides() >= Config.MaxActiveRides then return false, 'No driver free yet' end
    if os.time() - (Uber.lastOrder[src] or 0) < Config.Cooldown then return false, 'No driver free yet' end

    Uber.lastOrder[src], Uber.serviceName[src] = os.time(), service.name
    local gender = math.random(2) == 1 and 'male' or 'female'
    local names = Config.DriverNames[gender]
    local ride = {
        service = service, car = car, mode = mode, seq = 0, token = Uber.nextToken(),
        phase = 'spawning', phaseAt = os.time(),
        dest = { name = dest.name, x = dest.x, y = dest.y, z = dest.z },
        avoidUturn = Uber.drivePrefs[src] == nil or Uber.drivePrefs[src].avoidUturn,
        rightSide = Uber.drivePrefs[src] == nil or Uber.drivePrefs[src].rightSide,
        gender = gender, driverName = names[math.random(#names)],
        rating = ('%.1f'):format(math.random(46, 50) / 10),
    }
    ride.road = ride.dest -- replaced by the nearest road point once the client answers
    ride.price = Uber.price(src, ride.dest, service, car)
    Uber.orders[src] = ride
    TriggerClientEvent('fp_uber:findSpawn', src, ride.token, ride.road, Uber.dropOff)
    return true
end

local function waitFor(entity)
    local tries = 0
    while not DoesEntityExist(entity) and tries < 100 do
        Wait(50)
        tries = tries + 1
    end
    return DoesEntityExist(entity)
end

-- the rider's game found road positions for the car, the pickup and the destination
RegisterNetEvent('fp_uber:spawn', function(reply, x, y, z, heading, pickupPoint, destPoint)
    local src = source
    local ride = Uber.orders[src]
    if not ride or ride.phase ~= 'spawning' or ride.token ~= reply or ride.busy then return end

    local function fail(message)
        if ride.paid then -- never throw away a ride that was paid for
            ride.busy = false
            Uber.removeEntities(ride)
            Uber.setPhase(ride, 'stranded')
            return Uber.notify(src, 'No car could get to you. Try again in the app.')
        end
        Uber.finish(src, message)
    end

    local function reject(why)
        print(('[fp_uber] no car for player %d: %s'):format(src, why))
        return fail('No road nearby. Walk to a street and try again.')
    end

    local me = GetEntityCoords(GetPlayerPed(src))
    if not Uber.isCoord(x, y, z) or type(heading) ~= 'number' or heading ~= heading then
        return reject('the game found no place to spawn the car')
    end
    local away = #(me - vector3(x, y, z))
    if away < 15.0 or away > 300.0 then return reject(('spawn point was %.0f m away'):format(away)) end
    local pickup = Uber.roadPoint(pickupPoint, me, 200.0)
    if not pickup then return reject('no pickup point on a road within 200 m') end
    ride.road = Uber.roadPoint(destPoint, ride.dest, 300.0) or ride.road

    ride.busy = true
    local veh = CreateVehicleServerSetter(joaat(ride.car.model), ride.car.type or 'automobile',
        x, y, z + 0.5, heading % 360.0)
    ride.veh = veh
    local ok = waitFor(veh)
    local driver
    if ok and Uber.orders[src] == ride then
        driver = CreatePed(ride.gender == 'female' and 5 or 4, joaat(ride.service.drivers[ride.gender]), x, y, z + 1.5, heading % 360.0, true, true)
        ride.driver = driver
        ok = waitFor(driver)
    end
    if Uber.orders[src] ~= ride then return Uber.removeEntities(ride) end -- cancelled while spawning
    if not ok then return fail('Your driver could not make it. You were not charged.') end
    ride.busy = false
    ride.plate = GetVehicleNumberPlateText(veh)

    local bucket = GetPlayerRoutingBucket(src)
    for _, entity in ipairs({ veh, driver }) do
        SetEntityDistanceCullingRadius(entity, 1000.0) -- stays streamed, so the driver does not freeze
        SetEntityRoutingBucket(entity, bucket)
    end

    ride.pickup, ride.askedFrom, ride.askedAt = pickup, me, os.time()
    ride.lastPos, ride.movedAt = vector3(x, y, z), os.time()
    ride.best, ride.bestAt, ride.stuck = math.huge, os.time(), false
    ride.nearRider, ride.nearPickup, ride.nearDrop = nil, nil, nil
    ride.seatedAt, ride.autoTried, ride.outAt = nil, nil, nil
    Uber.setTask(ride, 'goto', pickup)
    Uber.setPhase(ride, 'coming')
    Uber.notify(src, 'Your %s is on the way', ride.car.name)
end)
