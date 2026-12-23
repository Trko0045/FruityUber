-- Where a car starts, and where a stuck car can be put further along its way.

local NODE_DEAD_END = 32
local NEAREST, IDEAL, FURTHEST = 18.0, 60.0, 290.0 -- metres between the rider and a new car

-- Road searches are expensive: they look at a limited number of nodes and share the work over frames.
local NODES_SCANNED = 120
local NODES_PER_FRAME = 10
local PATH_CHECKS = 6 -- path finding is the slowest call by far, one per frame

local function isFree(node, radius)
    return not IsPositionOccupied(node.x, node.y, node.z, radius, false, true, false, false, false, 0, false)
end

-- a spot can be close in a straight line but a long drive away (other side of a highway)
local function easyToReach(from, to)
    local road = CalculateTravelDistanceBetweenPoints(from.x, from.y, from.z, to.x, to.y, to.z)
    return road < #(from - to) * 2.0 + 60.0
end

-- a car that starts in a dead end often cannot get out of it
local function isDeadEnd(node)
    local ok, _, flags = GetVehicleNodeProperties(node.x, node.y, node.z)
    return ok and flags & NODE_DEAD_END ~= 0
end

-- Road nodes around the rider: a few good starts, and one of last resort so a car still comes
-- where there are only yards, private roads or dead ends.
local function scanStarts(pos)
    local good, fallback, fallbackRank = {}, nil, 0
    local seen = 0
    for n = 1, NODES_SCANNED do
        local found, node, heading = GetNthClosestVehicleNodeWithHeading(pos.x, pos.y, pos.z, n, 1, 3.0, 0)
        if not found then break end
        seen = n
        if n % NODES_PER_FRAME == 0 then Wait(0) end

        local away = #(node - pos)
        if away > FURTHEST then break end
        if away >= NEAREST then
            local usable, penalty = Client.judgeNode(node, { noTunnels = true, noHighways = true })
            local free = isFree(node, 4.0)
            local start = { node = node, heading = heading, away = away }
            if usable and free and penalty == 0.0 and not isDeadEnd(node) then
                good[#good + 1] = start
                if #good >= PATH_CHECKS and away >= IDEAL then break end
            end
            local rank = (usable and 2 or 0) + (free and 1 or 0) + 1
            if rank > fallbackRank then fallback, fallbackRank = start, rank end
        end
    end
    return good, fallback, seen
end

local function findStart(pos, target)
    local good, fallback, seen = scanStarts(pos)
    table.sort(good, function(a, b) return math.abs(a.away - IDEAL) < math.abs(b.away - IDEAL) end)

    for i = 1, math.min(#good, PATH_CHECKS) do
        Wait(0)
        if easyToReach(good[i].node, target) then return good[i] end
    end
    local start = good[1] or fallback
    if not start then
        print(('[fp_uber] no start spot: %d road nodes checked around you'):format(seen))
    end
    return start
end

RegisterNetEvent('fp_uber:findSpawn', function(token, dest, rules)
    local pos = GetEntityCoords(PlayerPedId())
    local point = Client.roadNear(pos)
    local target = point and vector3(point.x, point.y, point.z) or pos

    local start = findStart(pos, target)
    if not start then return TriggerServerEvent('fp_uber:spawn', token) end
    local node, heading = start.node, start.heading

    -- face the lane that leads to the rider
    local found, _, facing = GetNthClosestVehicleNodeFavourDirection(
        node.x, node.y, node.z, target.x, target.y, target.z, 1, 1, 3.0, 0)
    if found then heading = facing end
    local spot = Client.enabled('lane') and Client.laneSpot(node, heading) or node

    TriggerServerEvent('fp_uber:spawn', token, spot.x, spot.y, spot.z, heading,
        Client.pickupPoint(pos, node), Client.dropOff(dest, rules))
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
        if not found or #(node - from) < 10.0 or not isFree(node, 3.0) then
            return
        end
        -- the heading is used as the road gives it: turning it round could face a one-way street
        return Client.enabled('lane') and Client.laneSpot(node, heading) or node, heading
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
    if not node then -- nothing closer to the target: any free street nearby gets the car moving again
        for n = 1, 60 do
            local found, p = GetNthClosestVehicleNodeWithHeading(from.x, from.y, from.z, n, 1, 3.0, 0)
            if found and #(p - from) > 15.0 and #(p - from) < 90.0 then
                node, heading = spot(p, vector3(target.x, target.y, target.z) - p)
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
