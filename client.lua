local applied = {} -- driver netId -> { seq, seen, movedAt }
local blip

local function notify(message)
    BeginTextCommandThefeedPost('STRING')
    AddTextComponentSubstringPlayerName(message)
    EndTextCommandThefeedPostTicker(false, true)
end

RegisterNetEvent('fp_uber:notify', notify)

RegisterNetEvent('fp_uber:blip', function(x, y, z, label)
    if not x then
        if blip then RemoveBlip(blip) end
        blip = nil
        return
    end
    if not blip then
        blip = AddBlipForCoord(x, y, z)
        SetBlipSprite(blip, 198)
        SetBlipColour(blip, 5)
        BeginTextCommandSetBlipName('STRING')
        AddTextComponentSubstringPlayerName(label)
        EndTextCommandSetBlipName(blip)
    end
    SetBlipCoords(blip, x, y, z)
end)

-- road point near c. Main roads are preferred, but side streets count when they are clearly closer.
local function roadNear(c, zWeight)
    zWeight = zWeight or 3.0 -- 0.0 ignores height, for points picked on a flat map
    local mainFound, main = GetClosestVehicleNodeWithHeading(c.x, c.y, c.z, 0, zWeight, 0)
    local anyFound, any = GetClosestVehicleNodeWithHeading(c.x, c.y, c.z, 1, zWeight, 0)
    local here = vector3(c.x, c.y, c.z)
    local node = mainFound and main or nil
    if anyFound and (not node or #(node - here) > #(any - here) + 15.0) then node = any end
    if not node then return end
    local ok, side = GetPointOnRoadSide(node.x, node.y, node.z, -1)
    if ok and #(side - node) < 8.0 and IsPointOnRoad(side.x, side.y, side.z, 0) then node = side end
    return { x = node.x, y = node.y, z = node.z }
end

RegisterNetEvent('fp_uber:findRoad', function(token, kind, near)
    local point = roadNear(near)
    if point then TriggerServerEvent('fp_uber:road', token, kind, point) end
end)

-- send the server our waypoint (moved onto the nearest road) when it changes
CreateThread(function()
    local sent
    while true do
        Wait(2000)
        if IsWaypointActive() then
            local c = GetBlipInfoIdCoord(GetFirstBlipInfoId(8))
            if not sent or #(vector2(c.x, c.y) - sent) > 2.0 then
                local found, node = GetClosestVehicleNodeWithHeading(c.x, c.y, 0.0, 0, 0.0, 0)
                if found then
                    sent = vector2(c.x, c.y)
                    TriggerServerEvent('fp_uber:waypoint', node.x, node.y, node.z)
                end
            end
        elseif sent then
            sent = nil
            TriggerServerEvent('fp_uber:waypoint')
        end
    end
end)

-- a spot can be close in a straight line but a long drive away (other side of a highway)
local function easyToReach(from, to)
    local road = CalculateTravelDistanceBetweenPoints(from.x, from.y, from.z, to.x, to.y, to.z)
    return road < #(from - to) * 2.0 + 60.0
end

RegisterNetEvent('fp_uber:findSpawn', function(token, dest, retry)
    local pos = GetEntityCoords(PlayerPedId())
    local point = roadNear(pos)
    local target = point and vector3(point.x, point.y, point.z) or pos
    local ideal = retry and 35.0 or 60.0 -- replacements start closer
    local best, bestHeading, backup, backupHeading
    local checks = 0
    for _, flags in ipairs({ 0, 1 }) do -- main roads first, then any road
        for n = 1, 200, 3 do
            local found, node, heading = GetNthClosestVehicleNodeWithHeading(pos.x, pos.y, pos.z, n, flags, 3.0, 0)
            if found then
                local away = #(node - pos)
                if away >= 20.0 and away <= 180.0 then
                    backup, backupHeading = backup or node, backupHeading or heading
                    checks = checks + 1
                    if checks % 4 == 0 then Wait(0) end -- no frame hitch
                    if checks > 24 then break end
                    if easyToReach(node, target) then
                        best, bestHeading = node, heading
                        if away >= ideal then break end
                    end
                end
            end
        end
        if best then break end
        checks = 0
    end
    best, bestHeading = best or backup, bestHeading or backupHeading
    if best then -- face the lane that leads to the rider
        local found, _, heading = GetNthClosestVehicleNodeFavourDirection(
            best.x, best.y, best.z, target.x, target.y, target.z, 1, 1, 3.0, 0)
        if found then bestHeading = heading end
    end
    if best then
        TriggerServerEvent('fp_uber:spawn', token, best.x, best.y, best.z, bestHeading,
            roadNear(pos), roadNear(dest))
    else
        TriggerServerEvent('fp_uber:spawn', token)
    end
end)

local function entityFrom(netId)
    if not NetworkDoesNetworkIdExist(netId) then return 0 end
    return NetworkGetEntityFromNetworkId(netId)
end

local function giveDriveTask(driver, veh, task)
    StopBringVehicleToHalt(veh)
    SetDriveTaskDrivingStyle(driver, task.style or Config.DrivingStyle)
    if task.kind == 'goto' then
        TaskVehicleDriveToCoordLongrange(driver, veh, task.x, task.y, task.z,
            task.speed, task.style, 4.0)
    else
        TaskVehicleDriveWander(driver, veh, 14.0, Config.DrivingStyle)
    end
end

-- a free road spot further along the way from 'from' to 'target', facing the direction of travel
local function pointAhead(from, target, useRoute)
    local blip
    if useRoute then -- the rider sits in the car, so a GPS route from here is the car's route
        blip = AddBlipForCoord(target.x, target.y, target.z)
        SetBlipAlpha(blip, 0)
        SetBlipRoute(blip, true)
        Wait(600)
    end

    local function spot(point, dir)
        local found, node, heading = GetNthClosestVehicleNodeFavourDirection(point.x, point.y, point.z,
            point.x + dir.x, point.y + dir.y, point.z + dir.z, 1, 1, 3.0, 0)
        if not found or #(node - from) < 10.0
            or IsPositionOccupied(node.x, node.y, node.z, 3.0, false, true, false, false, false, 0, false) then
            return
        end
        local rad = math.rad(heading)
        if -math.sin(rad) * dir.x + math.cos(rad) * dir.y < 0.0 then heading = (heading + 180.0) % 360.0 end
        return node, heading
    end

    local node, heading
    if blip then
        for _, d in ipairs({ 40.0, 55.0, 70.0 }) do
            local ok, a = GetPosAlongGpsTypeRoute(true, d, 1)
            local ok2, b = GetPosAlongGpsTypeRoute(true, d + 10.0, 1)
            if ok and ok2 and #(a - from) > 15.0 and #(a - from) < 100.0 then
                node, heading = spot(a, b - a)
                if node then break end
            end
        end
        RemoveBlip(blip)
    end

    if not node then -- no GPS route: take a road node that is closer to the target
        local goal = vector3(target.x, target.y, target.z)
        for n = 1, 40 do
            local found, p = GetNthClosestVehicleNodeFavourDirection(
                from.x, from.y, from.z, goal.x, goal.y, goal.z, n, 0, 3.0, 0)
            if found and #(p - from) > 20.0 and #(p - from) < 70.0 and #(p - goal) < #(from - goal) then
                node, heading = spot(p, goal - p)
                if node then break end
            end
        end
    end
    return node, heading
end

RegisterNetEvent('fp_uber:findAhead', function(token, from, task, useRoute)
    local node, heading = pointAhead(from, task, useRoute)
    if node then
        TriggerServerEvent('fp_uber:ahead', token, { x = node.x, y = node.y, z = node.z }, heading)
    else
        TriggerServerEvent('fp_uber:ahead', token)
    end
end)

RegisterNetEvent('fp_uber:place', function(vehNet, point, heading, task)
    local veh = entityFrom(vehNet)
    if veh == 0 or not NetworkHasControlOfEntity(veh) then return end
    SetEntityCoords(veh, point.x, point.y, point.z, false, false, false, false)
    SetEntityHeading(veh, heading)
    SetVehicleOnGroundProperly(veh)
    local driver = GetPedInVehicleSeat(veh, -1)
    if driver ~= 0 and not IsPedAPlayer(driver) then giveDriveTask(driver, veh, task) end
end)

RegisterNetEvent('fp_uber:task', function(vehNet, driverNet, seq, task)
    local veh, driver = entityFrom(vehNet), entityFrom(driverNet)
    if veh == 0 or driver == 0 or not NetworkHasControlOfEntity(driver) then
        applied[driverNet] = nil -- give the task again if we get him back
        return
    end

    SetEntityInvincible(driver, true)
    SetBlockingOfNonTemporaryEvents(driver, true)
    SetPedCanBeDraggedOut(driver, false)
    SetPedKeepTask(driver, true)
    -- without collision loaded around it a far away car just sits there
    SetEntityLoadCollisionFlag(veh, true)
    SetEntityLoadCollisionFlag(driver, true)
    if not NetworkHasControlOfEntity(veh) then NetworkRequestControlOfEntity(veh) end
    if not IsPedInVehicle(driver, veh, false) then
        SetPedIntoVehicle(driver, veh, -1)
        applied[driverNet] = nil
        return
    end
    SetVehicleEngineOn(veh, true, true, false)

    if task.kind == 'stop' then
        if GetEntitySpeed(veh) > 0.5 then BringVehicleToHalt(veh, 4.0, 1, false) end
        TaskVehicleTempAction(driver, veh, 27, 1500)
        applied[driverNet] = nil
        return
    end

    local state, now = applied[driverNet], GetGameTimer()
    if not state or state.seq ~= seq or now - state.seen > 3000 then -- new task, or we just took him over
        state = { seq = seq, seen = now, movedAt = now }
        applied[driverNet] = state
        giveDriveTask(driver, veh, task)
        return
    end
    state.seen = now

    -- never move the car from here: a new route is all a waiting driver gets
    if GetEntitySpeed(veh) > 1.5 or IsVehicleStoppedAtTrafficLights(veh) or task.kind ~= 'goto' then
        state.movedAt = now
    elseif now - state.movedAt > 30000 then
        state.movedAt = now
        giveDriveTask(driver, veh, task)
    end
end)

-- ride over: give the driver back the manners of an ordinary ped and let him drive on
-- two short honks, run by whoever controls the car so everyone nearby hears it
RegisterNetEvent('fp_uber:honk', function(vehNet)
    local veh = entityFrom(vehNet)
    if veh == 0 or not NetworkHasControlOfEntity(veh) then return end
    for _ = 1, 2 do
        StartVehicleHorn(veh, 400, `HELDDOWN`, false)
        Wait(700)
        if not DoesEntityExist(veh) then return end
    end
end)

RegisterNetEvent('fp_uber:release', function(vehNet, driverNet)
    local veh, driver = entityFrom(vehNet), entityFrom(driverNet)
    applied[driverNet] = nil
    if veh == 0 or driver == 0 or not NetworkHasControlOfEntity(driver) then return end
    SetEntityInvincible(driver, false)
    SetBlockingOfNonTemporaryEvents(driver, false)
    SetPedCanBeDraggedOut(driver, true)
    SetPedKeepTask(driver, true)
    SetVehicleDoorsLocked(veh, 1)
    StopBringVehicleToHalt(veh)
    ClearPedTasks(driver)
    TaskVehicleDriveWander(driver, veh, 14.0, 786603)
end)

RegisterNetEvent('fp_uber:leave', function(vehNet)
    local veh, ped = entityFrom(vehNet), PlayerPedId()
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
        local ped, sleep = PlayerPedId(), 500
        if not IsPedInAnyVehicle(ped, false) then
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
                        notify('This ride has already started.')
                    elseif not seat then
                        notify('The car is full.')
                    else
                        TaskEnterVehicle(ped, veh, 10000, seat, 1.0, 1, 0)
                    end
                end
            end
        end
        Wait(sleep)
    end
end)

RegisterNetEvent('fp_uber:travel', function(x, y, z, index)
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

    -- step onto the pavement, spread out so passengers do not stack
    local found, safe = GetSafeCoordForPed(x, y, z, true, 16)
    local tx, ty, tz = x, y, z
    if found then tx, ty, tz = safe.x, safe.y, safe.z end
    SetEntityCoords(ped, tx + index * 0.8, ty, tz, false, false, false, false)

    FreezeEntityPosition(ped, false)
    DoScreenFadeIn(500)
    notify('You have arrived.')
end)

---------------------------------------------------------------- own ride map
local mapHidden, mapCar = false, nil

RegisterNetEvent('fp_uber:map', function(data)
    if not data then
        mapCar = nil
        SendNUIMessage({ type = 'hide' })
        return
    end
    mapCar = data
    if mapHidden then return end
    local me = GetEntityCoords(PlayerPedId())
    if not IsPedInAnyVehicle(PlayerPedId(), false) then data.me = { me.x, me.y } end
    data.type = 'update'
    SendNUIMessage(data)
end)

RegisterNetEvent('fp_uber:mapToggle', function()
    mapHidden = not mapHidden
    if mapHidden then SendNUIMessage({ type = 'hide' }) end
end)

---------------------------------------------------------------- pick a destination on our map
local picker -- map calibration while the picker is open

local function closePicker()
    picker = nil
    SetNuiFocus(false, false)
    SendNUIMessage({ type = 'pickerClose' })
end

RegisterNetEvent('fp_uber:openPicker', function(map)
    picker = map
    SetNuiFocus(true, true)
    SendNUIMessage({ type = 'picker', map = map })
end)

RegisterNUICallback('pick', function(data, cb)
    cb({})
    local map = picker
    if not map then return end
    closePicker()
    if type(data.x) ~= 'number' or type(data.y) ~= 'number' then return end
    -- picture pixel to game coordinates
    local x, y = (data.x - map.originX) * map.metres, (map.originY - data.y) * map.metres
    local point = roadNear(vector3(x, y, 0.0), 0.0)
    if not point then return notify('No road near that spot.') end
    TriggerServerEvent('fp_uber:picked', point.x, point.y, point.z)
    notify('Spot picked. Tap Continue in the app.')
end)

RegisterNUICallback('closePicker', function(_, cb)
    cb({})
    closePicker()
end)

AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    if picker then SetNuiFocus(false, false) end
    if blip then RemoveBlip(blip) end
end)
