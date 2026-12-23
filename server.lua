local orders, selection, waypoints = {}, {}, {}
local released = {} -- cars that finished their ride and now drive around as traffic
local lastOrder, lastWaypoint = {}, {}
local picks, picking = {}, {} -- spots clicked on our own map
local token = 0

---------------------------------------------------------------- helpers
local function isCoord(x, y, z)
    if type(x) ~= 'number' or type(y) ~= 'number' or type(z) ~= 'number' then return false end
    if x ~= x or y ~= y or z ~= z then return false end -- NaN
    return math.abs(x) <= 10000.0 and math.abs(y) <= 10000.0 and z >= -200.0 and z <= 2000.0
end

local function dist2d(a, b)
    local dx, dy = a.x - b.x, a.y - b.y
    return math.sqrt(dx * dx + dy * dy)
end

local function notify(src, message)
    TriggerClientEvent('fp_uber:notify', src, message)
end

local function priceFor(src, dest, service, car)
    local from = GetEntityCoords(GetPlayerPed(src))
    -- MobilPay only takes whole amounts above 0
    return math.max(1, math.floor((service.base + service.perKm * dist2d(from, dest) / 1000.0) * car.multi))
end

local function destination(src, index)
    if index == 0 then return waypoints[src] end
    if index == -1 then return picks[src] end
    return Config.Places[index]
end

local function activeRides()
    local n = 0
    for _ in pairs(orders) do n = n + 1 end
    return n
end

local function seatedPlayers(veh)
    local list = {}
    for _, id in ipairs(GetPlayers()) do
        local src = tonumber(id)
        local ped = GetPlayerPed(src)
        if ped ~= 0 and GetVehiclePedIsIn(ped, false) == veh then list[#list + 1] = src end
    end
    return list
end

local function removeEntities(order)
    if order.driver and DoesEntityExist(order.driver) then DeleteEntity(order.driver) end
    if order.veh and DoesEntityExist(order.veh) then DeleteEntity(order.veh) end
end

local function finish(src, message)
    local order = orders[src]
    if not order then return end
    orders[src] = nil
    removeEntities(order)
    if GetPlayerPed(src) ~= 0 then
        TriggerClientEvent('fp_uber:blip', src, nil)
        TriggerClientEvent('fp_uber:map', src, nil)
        if message then notify(src, message) end
    end
end

local function setTask(order, kind, target)
    order.seq = order.seq + 1
    order.task = {
        kind = kind, speed = Config.DriveSpeed,
        style = order.rush and Config.RushStyle or Config.DrivingStyle,
        x = target and target.x, y = target and target.y, z = target and target.z,
    }
end

local function setPhase(order, phase)
    order.phase, order.phaseAt = phase, os.time()
    if order.veh and DoesEntityExist(order.veh) then
        Entity(order.veh).state:set('fp_uber', { riding = phase ~= 'coming' and phase ~= 'waiting' }, true)
    end
end

-- end the ride but leave the car in the world, driving like normal traffic
local function release(src, message)
    local ride = orders[src]
    if not ride then return end
    local veh, driver = ride.veh, ride.driver
    if not veh or not driver or not DoesEntityExist(veh) or not DoesEntityExist(driver) then
        return finish(src, message)
    end
    orders[src] = nil
    Entity(veh).state:set('fp_uber', nil, true)
    SetEntityDistanceCullingRadius(veh, 0.0)
    SetEntityDistanceCullingRadius(driver, 0.0)
    released[#released + 1] = { veh = veh, driver = driver, at = os.time() }
    if GetPlayerPed(src) ~= 0 then
        TriggerClientEvent('fp_uber:blip', src, nil)
        TriggerClientEvent('fp_uber:map', src, nil)
        if message then notify(src, message) end
    end
end

local function fastTravel(src, order)
    local list = order.veh and DoesEntityExist(order.veh) and seatedPlayers(order.veh) or {}
    local hasRider = false
    for _, id in ipairs(list) do hasRider = hasRider or id == src end
    if not hasRider then table.insert(list, 1, src) end -- the rider paid, they always arrive

    for i, id in ipairs(list) do
        TriggerClientEvent('fp_uber:travel', id, order.road.x, order.road.y, order.road.z, i - 1)
    end
    setPhase(order, 'gone')
    SetTimeout(1500, function()
        if orders[src] == order then release(src) end
    end)
end

local function refund(src, ride)
    if not ride.paid then return false end
    if not exports.FruityPhone:AddMoney(src, ride.price, 'Refund: ride to ' .. ride.dest.name) then
        print(('[fp_uber] could not refund %d to player %d'):format(ride.price, src))
        return false
    end
    ride.paid = false
    return true
end

local function playerNear(pos, range)
    for _, id in ipairs(GetPlayers()) do
        local ped = GetPlayerPed(tonumber(id))
        if ped ~= 0 and #(GetEntityCoords(ped) - pos) < range then return true end
    end
    return false
end

local function tickReleased()
    for i = #released, 1, -1 do
        local car = released[i]
        if not DoesEntityExist(car.veh) then
            removeEntities(car)
            table.remove(released, i)
        elseif os.time() - car.at >= 15 and not playerNear(GetEntityCoords(car.veh), 200.0) then
            removeEntities(car) -- nobody can see it any more
            table.remove(released, i)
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

---------------------------------------------------------------- ordering
local function order(src, mode)
    local pick = selection[src]
    if not pick or (mode ~= 'drive' and mode ~= 'fast') then return false, 'Pick a destination again' end
    local service = pick.service
    local car, dest = service.cars[pick.car], destination(src, pick.dest)
    if not car or not dest then return false, 'Pick a destination again' end
    if orders[src] then return false, 'You already have a ride' end

    local ped = GetPlayerPed(src)
    if ped == 0 or GetEntityHealth(ped) <= 101 then return false, 'You cannot order right now' end
    if GetVehiclePedIsIn(ped, false) ~= 0 then return false, 'Get out of your vehicle first' end
    if activeRides() >= Config.MaxActiveRides then return false, 'No driver free yet' end
    if os.time() - (lastOrder[src] or 0) < Config.Cooldown then return false, 'No driver free yet' end

    token = token + 1
    lastOrder[src] = os.time()
    local new = {
        token = token, service = service, car = car, mode = mode, seq = 0, phase = 'spawning', phaseAt = os.time(),
        dest = { name = dest.name, x = dest.x, y = dest.y, z = dest.z },
    }
    new.road = new.dest -- replaced by the nearest road point once the client answers
    new.price = priceFor(src, new.dest, service, car)
    orders[src] = new
    TriggerClientEvent('fp_uber:findSpawn', src, token, new.road)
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

-- the client can only move a point onto a road close to where the server expects it
local function roadPoint(value, near, range)
    if type(value) ~= 'table' or not isCoord(value.x, value.y, value.z) then return end
    if dist2d(value, near) > range then return end
    return { x = value.x, y = value.y, z = value.z }
end

local function newToken(ride)
    token = token + 1
    ride.token = token
    return token
end

local function askPickup(src, ride)
    ride.askedFrom, ride.askedAt = GetEntityCoords(GetPlayerPed(src)), os.time()
    TriggerClientEvent('fp_uber:findRoad', src, newToken(ride), 'pickup', ride.askedFrom)
end

RegisterNetEvent('fp_uber:road', function(reply, kind, point)
    local src = source
    local ride = orders[src]
    if not ride or ride.token ~= reply then return end
    ride.token = nil -- one answer per question
    if kind == 'pickup' and ride.phase == 'coming' then
        local road = roadPoint(point, GetEntityCoords(GetPlayerPed(src)), 200.0)
        if road then
            ride.pickup = road
            setTask(ride, 'goto', road)
        end
    elseif kind == 'dest' and ride.phase == 'riding' then
        local road = roadPoint(point, ride.dest, 300.0)
        if road then
            ride.road = road
            setTask(ride, 'goto', road)
        end
    end
end)

RegisterNetEvent('fp_uber:spawn', function(reply, x, y, z, heading, pickupPoint, destPoint)
    local src = source
    local ride = orders[src]
    if not ride or ride.phase ~= 'spawning' or ride.token ~= reply or ride.busy then return end

    local function fail(message)
        if ride.paid then -- never throw away a ride that was paid for
            ride.busy = false
            removeEntities(ride)
            setPhase(ride, 'stranded')
            return notify(src, 'No car could get to you. Try again in the app.')
        end
        finish(src, message)
    end

    local me = GetEntityCoords(GetPlayerPed(src))
    local noRoad = 'No road nearby. Walk to a street and try again.'
    local function reject(why)
        print(('[fp_uber] no car for player %d: %s'):format(src, why))
        return fail(noRoad)
    end
    if not isCoord(x, y, z) or type(heading) ~= 'number' or heading ~= heading then
        return reject('the game found no place to spawn the car')
    end
    local away = #(me - vector3(x, y, z))
    if away < 15.0 or away > 300.0 then return reject(('spawn point was %.0f m away'):format(away)) end
    local pickup = roadPoint(pickupPoint, me, 200.0)
    if not pickup then return reject('no pickup point on a road within 200 m') end
    ride.road = roadPoint(destPoint, ride.dest, 300.0) or ride.road

    ride.busy = true
    local veh = CreateVehicleServerSetter(joaat(ride.car.model), ride.car.type or 'automobile', x, y, z + 0.5, heading % 360.0)
    ride.veh = veh
    local ok = waitFor(veh)
    local driver
    if ok and orders[src] == ride then
        driver = CreatePed(4, joaat(ride.service.driver), x, y, z + 1.5, heading % 360.0, true, true)
        ride.driver = driver
        ok = waitFor(driver)
    end
    if orders[src] ~= ride then return removeEntities(ride) end -- cancelled while spawning
    if not ok then return fail('Your driver could not make it. You were not charged.') end
    ride.busy = false

    -- keep car and driver streamed for players further away, so he does not freeze
    SetEntityDistanceCullingRadius(veh, 1000.0)
    SetEntityDistanceCullingRadius(driver, 1000.0)

    local bucket = GetPlayerRoutingBucket(src)
    SetEntityRoutingBucket(veh, bucket)
    SetEntityRoutingBucket(driver, bucket)

    ride.pickup, ride.askedFrom, ride.askedAt = pickup, me, os.time()
    ride.lastPos, ride.movedAt = vector3(x, y, z), os.time()
    ride.best, ride.bestAt, ride.stuck = math.huge, os.time(), false
    ride.seatedAt, ride.autoTried, ride.outAt = nil, nil, nil
    setTask(ride, 'goto', pickup)
    setPhase(ride, 'coming')
    notify(src, ('Your %s is on the way'):format(ride.car.name))
end)

RegisterNetEvent('fp_uber:waypoint', function(x, y, z)
    local src = source
    if x == nil then
        waypoints[src] = nil
        return
    end
    local now = GetGameTimer()
    if now - (lastWaypoint[src] or -1000) < 1000 then return end
    lastWaypoint[src] = now
    if not isCoord(x, y, z) then return end
    waypoints[src] = { name = 'My waypoint', x = x, y = y, z = z }
end)

RegisterNetEvent('fp_uber:picked', function(x, y, z)
    local src = source
    if not picking[src] then return end -- only after the app opened the map
    picking[src] = nil
    if isCoord(x, y, z) then picks[src] = { name = 'Picked spot', x = x, y = y, z = z } end
end)

---------------------------------------------------------------- the ride
local function drive(src, ride)
    setPhase(ride, 'riding')
    setTask(ride, 'goto', ride.road)
    ride.refined, ride.slowed, ride.outAt = false, false, nil
    ride.lastPos, ride.movedAt = GetEntityCoords(ride.veh), os.time()
end

local function start(src)
    local ride = orders[src]
    if not ride or ride.phase ~= 'waiting' then return false, 'Your car is not waiting' end
    if GetVehiclePedIsIn(GetPlayerPed(src), false) ~= ride.veh then return false, 'Get in the car first' end
    if not ride.paid then
        if not exports.FruityPhone:RemoveMoney(src, ride.price, 'Ride to ' .. ride.dest.name) then
            return false, 'Not enough money'
        end
        ride.paid = true
    end
    drive(src, ride)
    return true
end

-- free replacement after a paid car was lost
local function replace(src)
    local ride = orders[src]
    if not ride or ride.phase ~= 'stranded' then return false, 'You do not need a new car' end
    if GetVehiclePedIsIn(GetPlayerPed(src), false) ~= 0 then return false, 'Get out of your vehicle first' end
    removeEntities(ride)
    ride.veh, ride.driver, ride.busy = nil, nil, false
    setPhase(ride, 'spawning')
    TriggerClientEvent('fp_uber:findSpawn', src, newToken(ride), ride.road)
    return true
end

local function setStuck(src, ride, stuck)
    if stuck and not ride.stuck then
        notify(src, 'Your driver looks stuck. Open the app and tap Fix.')
    end
    ride.stuck = stuck
end

local function tick(src, ride)
    local now = os.time()
    if ride.phase == 'spawning' then
        if now - ride.phaseAt > 15 then
            if not ride.paid then return finish(src, 'No driver found. You were not charged.') end
            ride.token = nil
            setPhase(ride, 'stranded')
        end
        return
    end
    if ride.phase == 'gone' or ride.phase == 'stranded' then return end

    if not DoesEntityExist(ride.veh) or not DoesEntityExist(ride.driver) then
        if ride.phase == 'arrived' then return finish(src) end
        if ride.paid then
            if ride.mode == 'fast' then return fastTravel(src, ride) end
            removeEntities(ride)
            setPhase(ride, 'stranded')
            TriggerClientEvent('fp_uber:blip', src, nil)
            return notify(src, 'Your car was lost. Open the app for a free new one.')
        end
        return finish(src, 'Your driver could not make it. You were not charged.')
    end

    local ped = GetPlayerPed(src)
    local carPos = GetEntityCoords(ride.veh)
    local seated = GetVehiclePedIsIn(ped, false) == ride.veh
    local owner = NetworkGetEntityOwner(ride.driver)
    if #(carPos - ride.lastPos) > 3.0 then ride.lastPos, ride.movedAt = carPos, now end

    if ride.phase == 'coming' then
        local left = dist2d(carPos, ride.pickup)
        local close = #(carPos - GetEntityCoords(ped)) < 12.0
        setStuck(src, ride, left >= 25.0 and (now - ride.movedAt >= Config.StuckAfter or now - ride.bestAt >= 45))
        if left < ride.best - 15.0 then ride.best, ride.bestAt = left, now end
        if close or left < 8.0 or (left < 25.0 and now - ride.movedAt >= 6) then
            setTask(ride, 'stop')
            setPhase(ride, 'waiting')
            notify(src, 'Your car is here. Press F to get in.')
            if Config.Honk and owner and owner > 0 then
                TriggerClientEvent('fp_uber:honk', owner, NetworkGetNetworkIdFromEntity(ride.veh))
            end
        elseif now - ride.phaseAt > Config.PickupTimeout then
            if not ride.paid then
                return finish(src, 'Your driver could not reach you. You were not charged.')
            end
            removeEntities(ride)
            setPhase(ride, 'stranded')
            return notify(src, 'Your driver could not reach you. Try again in the app.')
        elseif now - ride.askedAt >= 5 and dist2d(GetEntityCoords(ped), ride.askedFrom) > 25.0 then
            askPickup(src, ride) -- follow a rider who walked off
        elseif left < 40.0 and ride.task.speed > 8.0 then
            setTask(ride, 'goto', ride.pickup)
            ride.task.speed = 8.0
        end
    elseif ride.phase == 'waiting' then
        ride.stuck = false
        if seated then
            if not ride.seatedAt then
                ride.seatedAt = now
                notify(src, 'Open the app and tap Start ride when everyone is in.')
            elseif now - ride.seatedAt >= Config.AutoStart and not ride.autoTried then
                ride.autoTried = true
                local ok, why = start(src)
                if not ok then notify(src, why) end
            end
        else
            ride.seatedAt, ride.autoTried = nil, nil
        end
        if ride.phase == 'waiting' and not ride.paid and now - ride.phaseAt > Config.WaitTimeout then
            return finish(src, 'Your driver left. You were not charged.')
        end
    elseif ride.phase == 'riding' then
        if not seated then
            ride.outAt = ride.outAt or now
            if now - ride.outAt > 20 then return finish(src, 'Ride ended.') end
        else
            ride.outAt = nil
        end

        local left = dist2d(carPos, ride.road)
        setStuck(src, ride, ride.mode == 'drive' and seated and left >= 25.0 and now - ride.movedAt >= Config.StuckAfter)
        if ride.mode == 'fast' then
            if seated and now - ride.phaseAt >= Config.FastDelay then return fastTravel(src, ride) end
        elseif left < 10.0 or (left < 25.0 and now - ride.movedAt >= 10) then
            setTask(ride, 'stop')
            setPhase(ride, 'arrived')
        elseif left < 40.0 and not ride.slowed then
            ride.slowed = true
            setTask(ride, 'goto', ride.road)
            ride.task.speed = 8.0
        elseif left < 250.0 and not ride.refined then
            -- road data is only detailed nearby, so look for the exact spot again
            ride.refined = true
            TriggerClientEvent('fp_uber:findRoad', src, newToken(ride), 'dest', ride.dest)
        end
    elseif ride.phase == 'arrived' then
        if now - ride.phaseAt >= 4 then
            for _, id in ipairs(seatedPlayers(ride.veh)) do
                TriggerClientEvent('fp_uber:leave', id, NetworkGetNetworkIdFromEntity(ride.veh))
            end
        end
        if (now - ride.phaseAt >= 7 and #seatedPlayers(ride.veh) == 0) or now - ride.phaseAt >= 30 then
            return release(src, 'You have arrived. Thanks for riding.')
        end
    end

    -- whoever owns the driver right now has to give him his task
    if owner and owner > 0 then
        TriggerClientEvent('fp_uber:task', owner, NetworkGetNetworkIdFromEntity(ride.veh),
            NetworkGetNetworkIdFromEntity(ride.driver), ride.seq, ride.task)
    end
    if Config.ShowMap and ride.phase ~= 'arrived' then
        local target = ride.phase == 'riding' and ride.road or ride.pickup
        TriggerClientEvent('fp_uber:map', src, {
            x = carPos.x, y = carPos.y, h = GetEntityHeading(ride.veh), tx = target.x, ty = target.y,
            name = ride.service.name, speed = Config.DriveSpeed, map = Config.Map,
            status = ride.phase == 'riding' and 'On the way' or ride.phase == 'waiting' and 'Waiting' or 'Coming',
        })
    elseif ride.phase == 'arrived' then
        TriggerClientEvent('fp_uber:map', src, nil)
    end
    TriggerClientEvent('fp_uber:blip', src, carPos.x, carPos.y, carPos.z, ride.service.name)
end

CreateThread(function()
    while true do
        Wait(1000)
        for src, ride in pairs(orders) do tick(src, ride) end
        tickReleased()
    end
end)

local function driving(ride)
    return ride and (ride.phase == 'coming' or (ride.phase == 'riding' and ride.mode == 'drive'))
end

-- hurry: run red lights from now on, still stop behind traffic. Nothing is moved.
local function expedite(src)
    local ride = orders[src]
    if not driving(ride) then return false, 'Nothing to expedite' end
    if ride.rush then return false, 'Already expediting' end
    ride.rush = true
    local speed = ride.task.speed
    setTask(ride, 'goto', ride.task)
    ride.task.speed = speed
    return true
end

-- only for a stuck car, and only when the rider taps Fix
local function fix(src)
    local ride = orders[src]
    if not driving(ride) or not ride.stuck then return false, 'The car is not stuck' end
    if ride.phase == 'riding' and GetVehiclePedIsIn(GetPlayerPed(src), false) ~= ride.veh then
        return false, 'You need to be in the car'
    end
    if os.time() - (ride.fixAt or 0) < 10 then return false, 'Give it a moment' end
    ride.fixAt, token = os.time(), token + 1
    ride.fixToken = token
    TriggerClientEvent('fp_uber:findAhead', src, token, GetEntityCoords(ride.veh), ride.task,
        ride.phase == 'riding')
    return true
end

RegisterNetEvent('fp_uber:ahead', function(reply, point, heading)
    local src = source
    local ride = orders[src]
    if not driving(ride) or not ride.stuck or ride.fixToken ~= reply then return end
    ride.fixToken = nil
    if type(point) ~= 'table' or not isCoord(point.x, point.y, point.z)
        or type(heading) ~= 'number' or heading ~= heading then
        return notify(src, 'No free road further along. Try again shortly.')
    end
    if not DoesEntityExist(ride.veh) then return end
    local away = dist2d(GetEntityCoords(ride.veh), point)
    local owner = NetworkGetEntityOwner(ride.driver)
    if away < 8.0 or away > 120.0 or not owner or owner <= 0 then return end
    ride.stuck, ride.movedAt, ride.bestAt = false, os.time(), os.time()
    TriggerClientEvent('fp_uber:place', owner, NetworkGetNetworkIdFromEntity(ride.veh),
        { x = point.x, y = point.y, z = point.z }, heading % 360.0, ride.task)
end)

---------------------------------------------------------------- the app (no Wait in here)
local function money(amount) return ('%d %s'):format(amount, Config.Currency) end

local STATUS = {
    spawning = 'Finding a driver...',
    coming = 'Your driver is on the way.',
    waiting = 'Your car is waiting. Press F to get in.',
    riding = 'Enjoy the ride.',
    arrived = 'You have arrived.',
    gone = 'You have arrived.',
    stranded = 'Your car was lost. Your fare is still valid.',
}

local function statusScreen(ride, toast)
    local items = { { label = 'Refresh', action = 'refresh' } }
    if ride.phase == 'waiting' then
        items[#items + 1] = {
            label = 'Start ride', sub = ride.paid and 'Already paid' or money(ride.price),
            action = 'start', style = 'good',
        }
    end
    if driving(ride) and ride.stuck then
        items[#items + 1] = { label = 'Fix', sub = 'Move the car further along', action = 'fix', style = 'good' }
    end
    if driving(ride) and not ride.rush then
        items[#items + 1] = { label = 'Expedite', sub = 'Run red lights', action = 'expedite' }
    end
    if ride.phase == 'riding' and ride.mode == 'drive' then
        items[#items + 1] = { label = 'Skip to destination', sub = 'Fast travel now', action = 'skip' }
    end
    if ride.phase == 'stranded' then
        items[#items + 1] = { label = 'Send a new car', sub = 'Free', action = 'replace', style = 'good' }
        items[#items + 1] = { label = 'Fast travel instead', action = 'skip' }
        items[#items + 1] = { label = 'Cancel and refund', sub = money(ride.price), action = 'refund', style = 'danger' }
    end
    if Config.ShowMap then items[#items + 1] = { label = 'Map on / off', action = 'map' } end
    if not ride.paid and (ride.phase == 'spawning' or ride.phase == 'coming' or ride.phase == 'waiting') then
        items[#items + 1] = { label = 'Cancel ride', sub = 'Free', action = 'cancel', style = 'danger' }
    end
    local text = ('%s\n%s to %s, %s'):format(STATUS[ride.phase], ride.car.name, ride.dest.name, money(ride.price))
    -- progress in words, straight line distance (tap Refresh to update)
    if (ride.phase == 'coming' or ride.phase == 'riding') and ride.veh and DoesEntityExist(ride.veh) then
        local left = dist2d(GetEntityCoords(ride.veh), ride.phase == 'riding' and ride.road or ride.pickup)
        local distance = left >= 1000 and ('%.1f km'):format(left / 1000) or ('%d m'):format(math.floor(left))
        local minutes = math.max(1, math.floor(left * 1.3 / Config.DriveSpeed / 60 + 0.5))
        text = ('%s\n%s away, about %d min'):format(text, distance, minutes)
    end
    return { title = ride.service.name, text = text, items = items, toast = toast }
end

local function homeScreen(src, service, toast)
    if orders[src] then return statusScreen(orders[src], toast) end
    local wp, car = waypoints[src], service.cars[1]
    local items = { {
        label = 'My waypoint',
        sub = wp and ('from ' .. money(priceFor(src, wp, service, car))) or 'Set one on your map first',
        action = 'dest', data = 0,
    } }
    if Config.MapPicker then
        items[#items + 1] = { label = 'Pick on map', sub = 'Click where you want to go', action = 'pick' }
    end
    for i, place in ipairs(Config.Places) do
        if #items >= 40 then break end
        items[#items + 1] = {
            label = place.name, sub = 'from ' .. money(priceFor(src, place, service, car)),
            action = 'dest', data = i,
        }
    end
    local balance = exports.FruityPhone:GetBalance(src)
    local text = balance and ('Where to?\nBalance: ' .. money(math.floor(balance))) or 'Where to?'
    return { title = service.name, text = text, items = items, toast = toast }
end

local function modeScreen(src, service, index)
    local pick = selection[src]
    if not pick or pick.service ~= service or type(index) ~= 'number' or not service.cars[index] then
        return homeScreen(src, service)
    end
    pick.car = index
    local dest = destination(src, pick.dest)
    if not dest then return homeScreen(src, service, 'Set a waypoint on your map first') end
    local car = service.cars[index]
    return {
        title = car.name,
        text = ('%s, %s\nHow do you want to get there?'):format(dest.name, money(priceFor(src, dest, service, car))),
        items = {
            { label = 'Drive me there', sub = 'Sit back and watch the city', action = 'order', data = 'drive' },
            { label = 'Fast travel', sub = 'Drive off, then arrive', action = 'order', data = 'fast' },
            #service.cars > 1 and { label = 'Back', action = 'dest', data = pick.dest }
                or { label = 'Back', action = 'refresh' },
        },
    }
end

local function carScreen(src, service, index)
    local dest = type(index) == 'number' and destination(src, index)
    if not dest then
        return homeScreen(src, service, index == -1 and 'No spot picked' or 'Set a waypoint on your map first')
    end
    selection[src] = { service = service, dest = index }
    if #service.cars == 1 then return modeScreen(src, service, 1) end
    local items = {}
    for i, car in ipairs(service.cars) do
        if i > 39 then break end
        items[i] = {
            label = car.name, sub = money(priceFor(src, dest, service, car)) .. ' - ' .. car.info,
            action = 'car', data = i,
        }
    end
    items[#items + 1] = { label = 'Back', action = 'refresh' }
    return { title = dest.name, text = 'Choose your car', items = items }
end

local function route(service, src, action, data)
    local function home(toast) return homeScreen(src, service, toast) end
    local function result(ok, why, good) return home(not ok and why or good) end

    if orders[src] and (action == 'dest' or action == 'car' or action == 'pick') then
        return home()
    elseif action == 'pick' and Config.MapPicker then
        picks[src], picking[src] = nil, true
        TriggerClientEvent('fp_uber:openPicker', src, Config.Map)
        return {
            title = service.name, text = 'Click a spot on the map, then tap Continue.',
            items = {
                { label = 'Continue', action = 'dest', data = -1, style = 'good' },
                { label = 'Open map again', action = 'pick' },
                { label = 'Back', action = 'refresh' },
            },
        }
    elseif action == 'dest' then
        return carScreen(src, service, data)
    elseif action == 'car' then
        return modeScreen(src, service, data)
    elseif action == 'order' then
        if selection[src] and selection[src].service ~= service then return home('Pick a destination again') end
        local ok, why = order(src, data)
        return result(ok, why, 'Ride ordered')
    elseif action == 'start' then
        local ok, why = start(src)
        return result(ok, why, 'Off we go')
    elseif action == 'replace' then
        local ok, why = replace(src)
        return result(ok, why, 'A new car is coming')
    elseif action == 'skip' then
        local ride = orders[src]
        local inCar = ride and ride.phase == 'riding' and GetVehiclePedIsIn(GetPlayerPed(src), false) == ride.veh
        if inCar or (ride and ride.phase == 'stranded') then
            fastTravel(src, ride)
            return home('Fast travelling')
        end
        return home('You need to be in the car')
    elseif action == 'expedite' then
        local ok, why = expedite(src)
        return result(ok, why, 'Expediting')
    elseif action == 'fix' then
        local ok, why = fix(src)
        return result(ok, why, 'Fixing')
    elseif action == 'map' then
        TriggerClientEvent('fp_uber:mapToggle', src)
        return home()
    elseif action == 'refund' then
        local ride = orders[src]
        if ride and ride.phase == 'stranded' and refund(src, ride) then
            finish(src)
            return home('Money refunded')
        end
        return home('Nothing to refund')
    elseif action == 'cancel' then
        local ride = orders[src]
        if ride and not ride.paid and (ride.phase == 'spawning' or ride.phase == 'coming' or ride.phase == 'waiting') then
            finish(src)
            return home('Ride cancelled')
        end
        return home('Nothing to cancel')
    end
    return home()
end

local function app(service, src, action, data)
    local screen = route(service, src, action, data)
    screen.replace = action ~= 'home' -- only opening the app adds a page
    return screen
end

local function register()
    for _, service in ipairs(Config.Services) do
        local ok = exports.FruityPhone:RegisterApp(
            { id = service.id, name = service.name, icon = 'map', colour = service.colour,
              about = service.about, category = 'Services' },
            function(src, action, data) return app(service, src, action, data) end)
        if not ok then print(('[fp_uber] FruityPhone did not accept the app "%s"'):format(service.id)) end
    end
end

AddEventHandler('FruityPhone:ready', register)
CreateThread(function()
    if GetResourceState('FruityPhone') == 'started' then register() end
end)

AddEventHandler('playerDropped', function()
    local src = source
    local ride = orders[src]
    orders[src] = nil
    if ride then removeEntities(ride) end
    selection[src], waypoints[src], lastOrder[src], lastWaypoint[src] = nil, nil, nil, nil
    picks[src], picking[src] = nil, nil
end)

AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    for _, car in ipairs(released) do removeEntities(car) end
    for src, ride in pairs(orders) do
        removeEntities(ride)
        -- give the fare back for rides cut off before arriving
        if ride.phase ~= 'arrived' and ride.phase ~= 'gone' then
            pcall(refund, src, ride)
        end
    end
end)
