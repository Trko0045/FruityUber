-- The NPC driver: tasks, honking, leaving, and the map blip.

local WRONG_WAY, REVERSING = 512, 1024 -- driving style bits
local applied = {} -- driver netId -> { seq, seen, movedAt }
local blip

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

--- Hand the NPC driver a task. Only for the machine that owns him.
function Client.drive(driver, veh, task, style)
    style = style or task.style or Config.DrivingStyle
    if task.rightSide then style = style & ~(WRONG_WAY | REVERSING) end
    StopBringVehicleToHalt(veh)
    SetDriveTaskDrivingStyle(driver, style)
    if task.kind == 'goto' and task.curb
        and #(GetEntityCoords(veh) - vector3(task.x, task.y, task.z)) < 45.0 then
        -- the long range task stops metres short, so the last stretch is driven precisely
        TaskVehicleDriveToCoord(driver, veh, task.x, task.y, task.z, task.speed, 1.0,
            GetEntityModel(veh), style, 1.5, 4.0)
    elseif task.kind == 'goto' then
        TaskVehicleDriveToCoordLongrange(driver, veh, task.x, task.y, task.z,
            task.speed, style, 4.0)
    else
        TaskVehicleDriveWander(driver, veh, 14.0, Config.DrivingStyle)
    end
end

RegisterNetEvent('fp_uber:place', function(vehNet, point, heading, task)
    local veh = Client.entityFrom(vehNet)
    if veh == 0 or not NetworkHasControlOfEntity(veh) then return end
    Client.cancelPark(veh)
    SetEntityCoords(veh, point.x, point.y, point.z, false, false, false, false)
    SetEntityHeading(veh, heading)
    SetVehicleOnGroundProperly(veh)
    local driver = GetPedInVehicleSeat(veh, -1)
    if driver ~= 0 and not IsPedAPlayer(driver) then
        applied[NetworkGetNetworkIdFromEntity(driver)] = nil -- a fresh start from the new place
        Client.drive(driver, veh, task)
    end
end)

RegisterNetEvent('fp_uber:task', function(vehNet, driverNet, seq, task)
    local veh, driver = Client.entityFrom(vehNet), Client.entityFrom(driverNet)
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
    if Client.isParking(veh) then return end -- being eased to the curb: leave the wheel alone

    if task.kind == 'stop' then
        if GetEntitySpeed(veh) > 0.5 then BringVehicleToHalt(veh, 4.0, 1, false) end
        TaskVehicleTempAction(driver, veh, 27, 1500)
        applied[driverNet] = nil
        return
    end

    local state, now = applied[driverNet], GetGameTimer()
    if not state or state.seq ~= seq or now - state.seen > 3000 then -- new task, or we just took him over
        state = { seq = seq, seen = now, movedAt = now, spot = state and state.spot, noPark = state and state.noPark }
        applied[driverNet] = state
        -- a car already pulling in must not be sent back to the middle of the lane
        if not (state.spot and Client.pullOver(driver, veh, task, state)) then
            Client.beginDrive(driver, veh, task, state, now)
        end
        return
    end
    state.seen = now

    if task.kind == 'goto' then Client.watchDrive(driver, veh, task, state, now) end
end)

-- two short honks, run by whoever controls the car so everyone nearby hears it
RegisterNetEvent('fp_uber:honk', function(vehNet)
    local veh = Client.entityFrom(vehNet)
    if veh == 0 or not NetworkHasControlOfEntity(veh) then return end
    for _ = 1, 2 do
        StartVehicleHorn(veh, 400, `HELDDOWN`, false)
        Wait(700)
        if not DoesEntityExist(veh) then return end
    end
end)

-- ride over: the driver becomes an ordinary ped again and drives on
RegisterNetEvent('fp_uber:release', function(vehNet, driverNet)
    local veh, driver = Client.entityFrom(vehNet), Client.entityFrom(driverNet)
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

AddEventHandler('onResourceStop', function(resource)
    if resource == GetCurrentResourceName() and blip then RemoveBlip(blip) end
end)
