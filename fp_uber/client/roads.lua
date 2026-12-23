-- Everything that needs the game's road data.

-- road point near c. Main roads are preferred, but side streets count when they are clearly closer.
function Client.roadNear(c, zWeight)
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
    local point = Client.roadNear(near)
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
    local point = Client.roadNear(pos)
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
            Client.roadNear(pos), Client.roadNear(dest))
    else
        TriggerServerEvent('fp_uber:spawn', token)
    end
end)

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
