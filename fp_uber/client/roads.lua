-- Everything that needs the game's road data.

-- eVehicleNodeProperties bits
local NODE_OFF_ROAD, NODE_SWITCHED_OFF, NODE_TUNNEL, NODE_HIGHWAY, NODE_WATER = 1, 8, 16, 64, 1024
-- switched off nodes are alleys, yards and private roads: only used when nothing better is near
local SWITCHED_OFF_PENALTY = 30.0
local NODE_JUNCTION, NODE_TRAFFIC_LIGHT = 128, 256
-- a safe drop-off stays out of crossings unless there is nothing else close
local CROSSING_PENALTY = 25.0
local CURB_INSET = 1.3 -- metres in from the road edge, so the car does not drive onto the pavement

local function onRoad(node)
    return { x = node.x, y = node.y, z = node.z }
end

-- the spot at the curb beside a road node; curb = true tells the driver to pull right up to it
local function atCurb(node)
    local ok, side = GetPointOnRoadSide(node.x, node.y, node.z, -1)
    if ok then
        local width = #(side - node)
        if width > CURB_INSET and width < 12.0 then
            local spot = side + (node - side) * (CURB_INSET / width)
            if IsPointOnRoad(spot.x, spot.y, spot.z, 0) then
                return { x = spot.x, y = spot.y, z = spot.z, curb = true }
            end
        end
    end
    return onRoad(node)
end

-- is this node usable under the rules, and how much worse than an ordinary street is it?
local function judge(node, rules)
    if rules.noTunnels and GetInteriorAtCoords(node.x, node.y, node.z) ~= 0 then return false end
    local ok, _, flags = GetVehicleNodeProperties(node.x, node.y, node.z)
    if not ok then return true, 0.0 end -- not loaded here yet, checked again when closer
    if flags & (NODE_OFF_ROAD | NODE_WATER) ~= 0
        or (rules.noTunnels and flags & NODE_TUNNEL ~= 0)
        or (rules.noHighways and flags & NODE_HIGHWAY ~= 0) then
        return false
    end
    local penalty = flags & NODE_SWITCHED_OFF ~= 0 and SWITCHED_OFF_PENALTY or 0.0
    if rules.noCrossings and flags & (NODE_JUNCTION | NODE_TRAFFIC_LIGHT) ~= 0 then
        penalty = penalty + CROSSING_PENALTY
    end
    return true, penalty
end

-- the best road node around c: close, a real street, and allowed by the rules
local function bestNode(c, rules, zWeight)
    local best, bestScore = nil, math.huge
    for n = 1, 150 do
        local found, node = GetNthClosestVehicleNodeWithHeading(c.x, c.y, c.z, n, 1, zWeight, 0)
        if not found then break end
        local dx, dy, dz = node.x - c.x, node.y - c.y, (node.z - c.z) * zWeight
        local away = math.sqrt(dx * dx + dy * dy + dz * dz)
        -- nodes come closest first, so nothing further on can beat the best one
        if away >= bestScore or math.sqrt(dx * dx + dy * dy) > 280.0 then break end
        local usable, penalty = judge(node, rules)
        if usable and away + penalty < bestScore then best, bestScore = node, away + penalty end
    end
    return best
end

--- Road point near c. zWeight 0.0 ignores height, for points picked on a flat map.
function Client.roadNear(c, zWeight)
    local node = bestNode(c, {}, zWeight or 3.0)
    if node then return onRoad(node) end
end

--- Where the car should wait for the rider.
function Client.pickupPoint(c)
    local node = bestNode(c, {}, 3.0)
    if node then return (Client.enabled('curb') and atCurb or onRoad)(node) end
end

--- The closest road point to c where a ride is allowed to end, or nil.
--- The server's rules always apply; the player's safe drop-off setting can only add to them.
function Client.dropOff(c, rules)
    local safe = Client.enabled('safe')
    if safe then rules = { noTunnels = true, noHighways = true, noCrossings = true } end
    local node = bestNode(c, rules, 3.0)
    if node then return (safe and atCurb or onRoad)(node) end
end

RegisterNetEvent('fp_uber:findRoad', function(token, kind, near, rules)
    local point
    if kind == 'dest' then point = Client.dropOff(near, rules) else point = Client.pickupPoint(near) end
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
                local node = Client.roadNear(vector3(c.x, c.y, 0.0), 0.0)
                if node then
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

RegisterNetEvent('fp_uber:findSpawn', function(token, dest, rules)
    local pos = GetEntityCoords(PlayerPedId())
    local point = Client.roadNear(pos)
    local target = point and vector3(point.x, point.y, point.z) or pos
    local ideal = 60.0 -- metres away we would like the car to start
    local best, bestHeading, backup, backupHeading
    local checks = 0
    for _, flags in ipairs({ 0, 1 }) do -- main roads first, then any road
        for n = 1, 200, 3 do
            local found, node, heading = GetNthClosestVehicleNodeWithHeading(pos.x, pos.y, pos.z, n, flags, 3.0, 0)
            if found then
                local away = #(node - pos)
                local usable, penalty = judge(node, { noTunnels = true, noHighways = true })
                local free = not IsPositionOccupied(node.x, node.y, node.z, 4.0, false, true, false, false, false, 0, false)
                if away >= 20.0 and away <= 180.0 then
                    backup, backupHeading = backup or node, backupHeading or heading
                end
                if away >= 20.0 and away <= 180.0 and usable and penalty == 0.0 and free then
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
            Client.pickupPoint(pos), Client.dropOff(dest, rules))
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
