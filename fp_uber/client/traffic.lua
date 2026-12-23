-- How the driver behaves on the way: no turning around, past parked cars, and out of corners.

-- Parking: the game's driver will not reliably leave the middle of the road, so for the last metres
-- the car is eased over by the script, in a smooth S-curve from where it is to the spot.

local MAX_SPEED, MIN_SPEED = 6.0, 1.5 -- m/s
local TIME_LIMIT = 12000              -- ms
local BLOCKED_LIMIT = 4000            -- ms waiting for someone in the way before stopping where we are
local BRAKE = 27                      -- TaskVehicleTempAction
local parking = {}                    -- vehicle -> marker of the manoeuvre now running

function Client.isParking(veh)
    return parking[veh] ~= nil
end

--- Stop easing a car over, for when the Fix button moves it.
function Client.cancelPark(veh)
    parking[veh] = nil
end

local function inTheWay(veh, entity, from, forward)
    if entity == veh then return false end
    local offset = GetEntityCoords(entity) - from
    local along = offset.x * forward.x + offset.y * forward.y
    local aside = math.abs(offset.x * forward.y - offset.y * forward.x)
    return along > 0.0 and along < 5.0 and aside < 1.8 and math.abs(offset.z) < 2.0
end

local function blocked(veh)
    local from, forward = GetEntityCoords(veh), GetEntityForwardVector(veh)
    for _, other in ipairs(GetGamePool('CVehicle')) do
        if inTheWay(veh, other, from, forward) then return true end
    end
    for _, ped in ipairs(GetGamePool('CPed')) do
        if not IsPedInAnyVehicle(ped, false) and inTheWay(veh, ped, from, forward) then return true end
    end
    return false
end

local function halt(driver, veh)
    SetVehicleForwardSpeed(veh, 0.0)
    TaskVehicleTempAction(driver, veh, BRAKE, 3000)
end

--- Ease the car to 'spot'. Only for the machine that owns the driver and the car.
function Client.park(driver, veh, spot)
    if parking[veh] then return end
    local start, ahead = GetEntityCoords(veh), GetEntityForwardVector(veh)
    local length = math.sqrt(ahead.x * ahead.x + ahead.y * ahead.y)
    local fx, fy = ahead.x / length, ahead.y / length
    local dx, dy = spot.x - start.x, spot.y - start.y
    local distance, shift = dx * fx + dy * fy, dx * fy - dy * fx -- metres ahead, metres to the right
    if distance < 1.0 then return halt(driver, veh) end
    distance = math.max(distance, math.abs(shift) * 2.0) -- never turn sharply

    local token = {}
    parking[veh] = token
    local heading = GetEntityHeading(veh)
    local speed = math.min(math.max(GetEntitySpeed(veh), 3.0), MAX_SPEED)
    ClearPedTasks(driver)

    CreateThread(function()
        local deadline, blockedAt = GetGameTimer() + TIME_LIMIT, nil
        while parking[veh] == token and DoesEntityExist(veh) and NetworkHasControlOfEntity(veh)
            and GetGameTimer() < deadline do
            local at = GetEntityCoords(veh)
            local x, y = at.x - start.x, at.y - start.y
            local done = x * fx + y * fy
            if done >= distance - 0.1 then break end

            if blocked(veh) then
                blockedAt = blockedAt or GetGameTimer()
                if GetGameTimer() - blockedAt > BLOCKED_LIMIT then break end
                SetVehicleForwardSpeed(veh, 0.0)
            else
                blockedAt = nil
                local t = math.max(0.0, math.min(done / distance, 1.0))
                local wanted = shift * t * t * (3.0 - 2.0 * t)
                local off = wanted - (x * fy - y * fx) -- how far the car is from the curve
                local slope = shift * 6.0 * t * (1.0 - t) / distance + math.max(-0.3, math.min(off * 0.3, 0.3))
                -- headings grow anticlockwise, so steering right lowers it
                SetEntityHeading(veh, heading - math.deg(math.atan(slope)))
                SetVehicleForwardSpeed(veh, math.max(MIN_SPEED, math.min(speed, (distance - done) * 0.8)))
            end
            Wait(0)
        end
        if parking[veh] ~= token then return end
        if DoesEntityExist(veh) then
            halt(driver, veh)
        end
        parking[veh] = nil
    end)
end

-- Driving

local SWERVE = 4           -- driving style bit: steer around vehicles instead of only stopping for them
local REVERSE = 3          -- TaskVehicleTempAction: brake and reverse
local NODE_SWITCHED_OFF = 8
local PULL_FROM = 22.0
local CURB_INSET = 1.3  -- metres in from the road edge
local CURB_REACH = 12.0 -- road wider than this to the right is a crossing: no curb to stop at
local NUDGES = { 2.5, 1.5 } -- metres right of its own line when no edge can be measured
local SAME_STOP = 25.0  -- a new task this close to the chosen spot keeps it
local STUCK_AFTER = 10000  -- ms standing still with nothing in the way before backing out

-- the closest vehicle standing in our lane just in front of us
local function vehicleAhead(veh)
    local from, forward = GetEntityCoords(veh), GetEntityForwardVector(veh)
    local nearest, nearestAlong = nil, 12.0
    for _, other in ipairs(GetGamePool('CVehicle')) do
        if other ~= veh then
            local offset = GetEntityCoords(other) - from
            local along = offset.x * forward.x + offset.y * forward.y
            local aside = math.abs(offset.x * forward.y - offset.y * forward.x)
            if along > 0.0 and along < nearestAlong and aside < 2.5 and math.abs(offset.z) < 3.0 then
                nearest, nearestAlong = other, along
            end
        end
    end
    return nearest
end

local function isBehind(veh, task)
    local from, forward = GetEntityCoords(veh), GetEntityForwardVector(veh)
    local dx, dy = task.x - from.x, task.y - from.y
    local away = math.sqrt(dx * dx + dy * dy)
    return away > 60.0 and (dx * forward.x + dy * forward.y) / away < -0.2
end

-- a street further along the way the car is facing
local function streetAhead(veh)
    local from, forward = GetEntityCoords(veh), GetEntityForwardVector(veh)
    for _, distance in ipairs({ 60.0, 45.0 }) do
        local found, node = GetNthClosestVehicleNodeWithHeading(
            from.x + forward.x * distance, from.y + forward.y * distance, from.z, 1, 1, 3.0, 0)
        if found then
            local dx, dy = node.x - from.x, node.y - from.y
            local away = math.sqrt(dx * dx + dy * dy)
            local ok, _, flags = GetVehicleNodeProperties(node.x, node.y, node.z)
            if away > 25.0 and (dx * forward.x + dy * forward.y) / away > 0.8
                and math.abs(node.z - from.z) < 6.0 and not (ok and flags & NODE_SWITCHED_OFF ~= 0) then
                return node
            end
        end
    end
end

--- A new task. With "Avoid U-turns" a target behind the car is reached by driving on first.
function Client.beginDrive(driver, veh, task, state, now)
    local via = task.kind == 'goto' and task.avoidUturn and isBehind(veh, task) and streetAhead(veh)
    if not via then return Client.drive(driver, veh, task) end

    state.via, state.viaUntil = via, now + 15000
    Client.drive(driver, veh, { kind = 'goto', x = via.x, y = via.y, z = via.z,
        speed = task.speed, style = task.style, rightSide = task.rightSide })
end

-- Queuing is normal. Only drive around when what is ahead is not going to move:
-- an empty car after 4 seconds, a car with a driver after 25. Never a queue at a red light.
local function passParked(driver, veh, task, state, now, ahead)
    if GetEntitySpeed(ahead) > 0.5 or IsVehicleStoppedAtTrafficLights(ahead) then
        state.blockedAt = nil
        return
    end
    local empty = IsVehicleSeatFree(ahead, -1)
    -- "Never the wrong way": only a parked car is worth leaving the lane for, traffic is waited for
    if task.rightSide and not empty then return end

    state.blockedAt = state.blockedAt or now
    if now - state.blockedAt < (empty and 4000 or 25000) then return end

    state.blockedAt, state.passUntil = nil, now + 8000
    Client.drive(driver, veh, task, (task.style or Config.DrivingStyle) | SWERVE)
end

local function onRoad(x, y, z)
    return IsPointOnRoad(x, y, z, 0)
end

-- The curb to the car's right, 'along' metres further on. Measured from the car itself, so it is
-- always on the side it is driving on, whatever road point the ride was aimed at.
local function curbAhead(from, forward, along, z)
    local x, y = from.x + forward.x * along, from.y + forward.y * along
    local edge
    for step = 0, math.floor(CURB_REACH * 2) do
        local metres = step * 0.5
        if not onRoad(x + forward.y * metres, y - forward.x * metres, z) then break end
        edge = metres
    end
    if not edge or edge >= CURB_REACH then return end
    local shift = math.max(edge - CURB_INSET, 0.0)
    return { x = x + forward.y * shift, y = y - forward.x * shift, z = z }
end

local function log(message, ...)
    if Config.Debug then print(('[fp_uber] ' .. message):format(...)) end
end

local function parkAt(driver, veh, spot, state)
    local from, forward = GetEntityCoords(veh), GetEntityForwardVector(veh)
    local dx, dy = spot.x - from.x, spot.y - from.y
    log('parking: %.1f m ahead, %.1f m to the right', dx * forward.x + dy * forward.y,
        dx * forward.y - dy * forward.x)
    state.pulling = true
    Client.park(driver, veh, spot)
end

-- no edge to measure: still leave the middle of the road, a little to the right
local function nudgeRight(from, forward, along, z)
    local x, y = from.x + forward.x * along, from.y + forward.y * along
    if not onRoad(x, y, z) then return end
    for _, shift in ipairs(NUDGES) do
        local spot = { x = x + forward.y * shift, y = y - forward.x * shift, z = z }
        if onRoad(spot.x, spot.y, z) then return spot end
    end
end

--- The last metres of a leg that ends at a curb. Returns true once it has taken over the steering.
function Client.pullOver(driver, veh, task, state)
    if task.kind ~= 'goto' or not task.curb or state.noPark then return false end
    if state.pulling then return true end

    local spot = state.spot
    if spot and (spot.x - task.x) ^ 2 + (spot.y - task.y) ^ 2 < SAME_STOP ^ 2 then
        parkAt(driver, veh, spot, state)
        return true
    end

    local from, forward = GetEntityCoords(veh), GetEntityForwardVector(veh)
    local dx, dy = task.x - from.x, task.y - from.y
    local away = math.sqrt(dx * dx + dy * dy)
    local along = dx * forward.x + dy * forward.y
    if away > PULL_FROM or math.abs(task.z - from.z) > 3.0 or along < -3.0
        or (away > 8.0 and along / away < 0.5) or IsVehicleStoppedAtTrafficLights(veh) then
        return false
    end

    local first = math.max(along, 10.0) -- room to move over without a sharp turn
    spot = curbAhead(from, forward, first, task.z) or curbAhead(from, forward, first + 8.0, task.z)
    if not spot then
        log('no curb edge measured, moving a little to the right')
        spot = nudgeRight(from, forward, first, task.z)
    end
    if not spot then
        -- the road point, but only if it is clearly to the right: never steer towards the middle
        if along / math.max(away, 1.0) < 0.7 or dx * forward.y - dy * forward.x < 1.5 then
            log('nothing to measure here, driving on')
            return false
        end
        spot = { x = task.x, y = task.y, z = task.z }
    end

    -- tell the server, so it waits for the car to get here before ending the leg
    state.spot = spot
    TriggerServerEvent('fp_uber:curb', NetworkGetNetworkIdFromEntity(driver), spot)
    parkAt(driver, veh, spot, state)
    return true
end

--- Called every second while driving. Never moves the car itself: the Fix button does that.
function Client.watchDrive(driver, veh, task, state, now)
    if state.via then
        if #(GetEntityCoords(veh) - state.via) > 15.0 and now < state.viaUntil then return end
        state.via, state.movedAt = nil, now
        return Client.drive(driver, veh, task)
    end

    if state.pulling then
        local spot = state.spot
        local short = spot and (GetEntityCoords(veh) - vector3(spot.x, spot.y, spot.z))
        if not short or short.x * short.x + short.y * short.y < 9.0 then return end
        -- the parking gave up short of the curb: hand the car back to the driver
        state.pulling, state.spot, state.noPark, state.movedAt = false, nil, true, now
        return Client.drive(driver, veh, task)
    end
    if Client.pullOver(driver, veh, task, state) then return end

    if state.passUntil or state.reverseUntil then
        if now < (state.passUntil or state.reverseUntil) then return end
        state.passUntil, state.reverseUntil, state.movedAt = nil, nil, now
        return Client.drive(driver, veh, task)
    end

    if GetEntitySpeed(veh) > 0.5 or IsVehicleStoppedAtTrafficLights(veh) then
        state.movedAt, state.blockedAt = now, nil
        return
    end

    local ahead = vehicleAhead(veh)
    if ahead then
        passParked(driver, veh, task, state, now, ahead)
        if now - state.movedAt > 30000 then -- a long wait: ask for a new route
            state.movedAt = now
            Client.drive(driver, veh, task)
        end
    elseif now - state.movedAt >= STUCK_AFTER then -- against a wall or a post: back out, then go on
        state.reverseUntil = now + 2500
        TaskVehicleTempAction(driver, veh, REVERSE, 2500)
    end
end
