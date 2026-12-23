-- Turning places into road points: pickup, drop-off and the map waypoint.

-- eVehicleNodeProperties bits
local NODE_OFF_ROAD, NODE_SWITCHED_OFF, NODE_TUNNEL, NODE_HIGHWAY, NODE_WATER = 1, 8, 16, 64, 1024
-- switched off nodes are alleys, yards and private roads: only used when nothing better is near
local SWITCHED_OFF_PENALTY = 30.0
local NODE_JUNCTION, NODE_TRAFFIC_LIGHT = 128, 256
-- a safe drop-off stays out of crossings unless there is nothing else close
local CROSSING_PENALTY = 25.0
local CURB_INSET = 1.3 -- metres in from the road edge, so the car does not drive onto the pavement
local PROBE_REACH = 14 -- metres: tarmac wider than this from the middle is a crossing or a yard
local MEDIAN_MAX = 5.0 -- widest strip between the two sides of a road
local CANDIDATES = 5   -- nearby nodes tried for a curb
local CANDIDATE_SPREAD = 40.0 -- how much further than the best node a curb may be

local function onRoad(node)
    return { x = node.x, y = node.y, z = node.z }
end

local function roadDistance(from, to)
    return CalculateTravelDistanceBetweenPoints(from.x, from.y, from.z, to.x, to.y, to.z)
end

local function headingTowards(node, x, y)
    local found, _, heading = GetNthClosestVehicleNodeFavourDirection(node.x, node.y, node.z,
        x, y, node.z, 1, 1, 3.0, 0)
    if found then return heading end
end

-- The direction the car drives past a node when it comes from 'from'. The straight line can point the
-- wrong way (the route may arrive from the other end of the street), so compare the drive to both ends.
local function travelHeading(node, from)
    local heading = headingTowards(node, node.x * 2.0 - from.x, node.y * 2.0 - from.y)
    if not heading then return end

    local rad = math.rad(heading)
    local dx, dy = -math.sin(rad) * 20.0, math.cos(rad) * 20.0
    local before = roadDistance(from, vector3(node.x - dx, node.y - dy, node.z))
    Wait(0) -- path finding is slow
    local after = roadDistance(from, vector3(node.x + dx, node.y + dy, node.z))
    if after < before - 10.0 then
        return headingTowards(node, node.x - dx, node.y - dy) or heading
    end
    return heading
end

-- the point 'metres' to the right of a node, seen along a heading (traffic drives on the right)
local function rightOf(node, heading, metres)
    local rad = math.rad(heading)
    return vector3(node.x + math.cos(rad) * metres, node.y + math.sin(rad) * metres, node.z)
end

--- Road nodes sit in the middle of the road: move into the lane for this heading, if there is room.
function Client.laneSpot(node, heading)
    local ok, side = GetPointOnRoadSide(node.x, node.y, node.z, -1)
    if not ok then return node end
    local width = #(side - node)
    if width < 3.0 or width >= 12.0 then return node end
    local spot = rightOf(node, heading, math.min(width / 2.0, 3.0))
    if not IsPointOnRoad(spot.x, spot.y, spot.z, 0) then return node end
    return spot
end

local function curbSpot(spot)
    if IsPointOnRoad(spot.x, spot.y, spot.z, 0) then
        return { x = spot.x, y = spot.y, z = spot.z, curb = true }
    end
end

-- Walks sideways from a node until the tarmac ends. Returns the metres to that edge, or nil when there
-- is none to find (a crossing or an open yard). A median strip in the middle is stepped over first.
local function edgeDistance(node, heading)
    local edge
    for step = 0, PROBE_REACH * 2 do
        local metres = step * 0.5
        local point = rightOf(node, heading, metres)
        if IsPointOnRoad(point.x, point.y, point.z, 0) then
            edge = metres
        elseif edge then
            return edge
        elseif metres >= MEDIAN_MAX then
            return
        end
    end
end

local function measuredCurb(node, heading)
    local edge = edgeDistance(node, heading)
    if edge and edge > CURB_INSET then return curbSpot(rightOf(node, heading, edge - CURB_INSET)) end
end

-- the edge as the game reports it, then a bit further in if that turns out not to be road
local function reportedCurb(node, heading)
    local ok, side = GetPointOnRoadSide(node.x, node.y, node.z, -1)
    local width = ok and #(side - node) or 0.0
    if width <= CURB_INSET or width >= 12.0 then return end
    if heading then side = rightOf(node, heading, width) end
    for _, inset in ipairs({ CURB_INSET, CURB_INSET + 1.0 }) do
        local spot = width > inset and curbSpot(side + (node - side) * (inset / width))
        if spot then return spot end
    end
end

-- a real road edge on either side of this candidate, or nil; cheap, no path finding
local function anyCurb(candidate)
    local node, heading = candidate.node, candidate.heading
    local spot = reportedCurb(node)
    if spot or not heading then return spot end
    return measuredCurb(node, heading) or measuredCurb(node, heading + 180.0)
end

-- the car's own side matters for both "Never the wrong way" and "Avoid U-turns"
local function approach(from)
    if Client.enabled('lane') or Client.enabled('uturn') then return from end
end

--- Is this node usable under the rules, and how much worse than an ordinary street is it?
function Client.judgeNode(node, rules)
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

-- usable road nodes around c, best first: close, a real street, and allowed by the rules
local function rankNodes(c, rules, zWeight)
    local found, bestScore = {}, math.huge
    for n = 1, 150 do
        local ok, node, heading = GetNthClosestVehicleNodeWithHeading(c.x, c.y, c.z, n, 1, zWeight, 0)
        if not ok then break end
        local dx, dy, dz = node.x - c.x, node.y - c.y, (node.z - c.z) * zWeight
        local away = math.sqrt(dx * dx + dy * dy + dz * dz)
        -- nodes come closest first, so nothing much further on is worth trying
        if away >= bestScore + CANDIDATE_SPREAD or math.sqrt(dx * dx + dy * dy) > 280.0 then break end
        if n % 15 == 0 then Wait(0) end -- never search a whole area in one frame
        local usable, penalty = Client.judgeNode(node, rules)
        if usable then
            local score = away + penalty
            bestScore = math.min(bestScore, score)
            found[#found + 1] = { node = node, heading = heading, score = score }
        end
    end
    table.sort(found, function(a, b) return a.score < b.score end)
    return found
end

-- The closest node with a curb to pull in to. A road node is in the middle of the road, so try
-- several nearby ones (crossings have no curb) before settling for anything less.
local function curbNear(c, rules, from)
    local list = rankNodes(c, {
        noTunnels = rules.noTunnels, noHighways = rules.noHighways, noCrossings = true,
    }, 3.0)
    local first = list[1]
    if not first then return end

    for i = 1, math.min(#list, CANDIDATES) do
        local candidate = list[i]
        if candidate.score > first.score + CANDIDATE_SPREAD then break end
        local spot = anyCurb(candidate)
        if spot then
            -- path finding is slow: the car's own side is only worked out for the node that was chosen
            local heading = from and travelHeading(candidate.node, from)
            if not heading then return spot end
            return measuredCurb(candidate.node, heading) or reportedCurb(candidate.node, heading) or spot
        end
        Wait(0)
    end

    -- no edge anywhere: feel for the right hand side of the nearest road
    local heading = from and travelHeading(first.node, from)
    if heading then
        for _, metres in ipairs({ 4.0, 3.0, 2.0 }) do
            local spot = curbSpot(rightOf(first.node, heading, metres))
            if spot then return spot end
        end
    end
    local point = onRoad(first.node)
    point.curb = true -- none seen from here: the car measures it again when it arrives
    return point
end

--- Road point near c. zWeight 0.0 ignores height, for points picked on a flat map.
function Client.roadNear(c, zWeight)
    local best = rankNodes(c, {}, zWeight or 3.0)[1]
    if best then return onRoad(best.node) end
end

--- Where the car should wait for the rider. from: where the car is now.
function Client.pickupPoint(c, from)
    if not Client.enabled('curb') then return Client.roadNear(c) end
    return curbNear(c, {}, approach(from))
end

--- The closest road point to c where a ride is allowed to end, or nil.
--- The server's rules always apply; the player's safe drop-off setting can only add to them.
function Client.dropOff(c, rules, from)
    local safe = Client.enabled('safe')
    if safe then rules = { noTunnels = true, noHighways = true, noCrossings = true } end
    if safe or Client.enabled('curb') then return curbNear(c, rules, approach(from)) end

    local best = rankNodes(c, rules, 3.0)[1]
    if best then return onRoad(best.node) end
end

RegisterNetEvent('fp_uber:findRoad', function(token, kind, near, rules, from)
    local point
    if kind == 'dest' then
        point = Client.dropOff(near, rules, from)
    else
        point = Client.pickupPoint(near, from)
    end
    if point then TriggerServerEvent('fp_uber:road', token, kind, point) end
end)

-- send the server our waypoint (moved onto the nearest road) when it changes
CreateThread(function()
    local sent, triedAt = nil, 0
    while true do
        Wait(2000)
        if IsWaypointActive() then
            local c = GetBlipInfoIdCoord(GetFirstBlipInfoId(8))
            local changed = not sent or #(vector2(c.x, c.y) - sent) > 2.0
            -- one search per waypoint; a failed one is only repeated after half a minute
            if changed or (triedAt > 0 and GetGameTimer() - triedAt > 30000) then
                sent, triedAt = vector2(c.x, c.y), 0
                local node = Client.roadNear(vector3(c.x, c.y, 0.0), 0.0)
                if node then
                    TriggerServerEvent('fp_uber:waypoint', node.x, node.y, node.z)
                else
                    triedAt = GetGameTimer()
                end
            end
        elseif sent then
            sent = nil
            TriggerServerEvent('fp_uber:waypoint')
        end
    end
end)
