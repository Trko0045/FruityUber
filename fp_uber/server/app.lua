-- The app: what the player sees (view) and what they may do (actions).
-- The interface is only reachable after FruityPhone ran our handler, so App rules still apply.

local VERSION = GetResourceMetadata(GetCurrentResourceName(), 'version', 0) or '?'
local lastAction = {}

local STATUS = {
    spawning = 'Finding your driver',
    coming = 'Your driver is on the way',
    waiting = 'Your driver is here',
    riding = 'On your way',
    arrived = 'You have arrived',
    gone = 'You have arrived',
    stranded = 'Your car was lost',
}

local function destination(src, index)
    if index == 0 then return Uber.waypoints[src] end
    return Config.Places[index]
end

local function rideButtons(ride)
    local buttons = {}
    local function add(action, label, style) buttons[#buttons + 1] = { action = action, label = label, style = style } end

    if ride.phase == 'waiting' then add('start', 'Start ride', 'primary') end
    if Uber.isDriving(ride) and ride.stuck then add('fix', 'Fix stuck car', 'primary') end
    if Uber.isDriving(ride) and not ride.rush then add('expedite', 'Expedite') end
    if ride.phase == 'riding' and ride.mode == 'drive' then add('skip', 'Fast travel now') end
    if ride.phase == 'stranded' then
        add('replace', 'Send a new car', 'primary')
        add('skip', 'Fast travel instead')
        add('refund', 'Cancel and refund', 'danger')
    end
    if not ride.paid and (ride.phase == 'spawning' or ride.phase == 'coming' or ride.phase == 'waiting') then
        add('cancel', 'Cancel ride', 'danger')
    end
    return buttons
end

local function rideView(ride)
    local view = {
        status = STATUS[ride.phase], phase = ride.phase, paid = ride.paid or false,
        car = ride.car.name, info = ride.car.info, price = ride.price,
        driverName = ride.driverName, rating = ride.rating, plate = ride.plate,
        dest = { name = ride.dest.name, x = ride.dest.x, y = ride.dest.y },
        buttons = rideButtons(ride),
    }
    if ride.phase == 'waiting' then view.hint = 'Press F by the car to get in' end
    if ride.veh and DoesEntityExist(ride.veh) then
        local pos = GetEntityCoords(ride.veh)
        view.driver = { x = pos.x, y = pos.y, h = GetEntityHeading(ride.veh) }
        local target = ride.phase == 'riding' and ride.road or ride.pickup
        if target and (ride.phase == 'coming' or ride.phase == 'riding') then
            view.target = { x = target.x, y = target.y }
            view.metres = math.floor(Uber.dist2d(pos, target))
            view.minutes = math.max(1, math.floor(view.metres * 1.3 / Config.DriveSpeed / 60 + 0.5))
        end
    end
    return view
end

local function buildView(src, session, toast)
    local ride = Uber.orders[src]
    local service = ride and ride.service or session.service
    local balance = exports.FruityPhone:GetBalance(src)
    local view = {
        version = VERSION, currency = Config.Currency, map = Config.Map, toast = toast,
        service = { name = service.name, colour = service.colour },
        balance = balance and math.floor(balance),
    }
    session.shownRide = ride ~= nil
    if Uber.isAdmin(src) then view.admin = Uber.dropOff end

    if ride then
        view.screen, view.ride = 'ride', rideView(ride)
    elseif session.dest then
        view.screen = 'offer'
        view.dest = { name = session.dest.name, x = session.dest.x, y = session.dest.y }
        view.cars = {}
        for i, car in ipairs(service.cars) do
            view.cars[i] = { id = i, name = car.name, info = car.info,
                price = Uber.price(src, session.dest, service, car) }
        end
    else
        view.screen, view.places = 'home', {}
        local function place(id, dest)
            view.places[#view.places + 1] = { id = id, name = dest.name, x = dest.x, y = dest.y,
                price = Uber.price(src, dest, service, service.cars[1]) }
        end
        if Uber.waypoints[src] then place(0, Uber.waypoints[src]) end
        for i, dest in ipairs(Config.Places) do place(i, dest) end
    end
    return view
end

local function send(src, toast)
    local session = Uber.sessions[src]
    if session then TriggerClientEvent('fp_uber:view', src, buildView(src, session, toast)) end
end

--- Called every second: keeps the driver moving on open apps.
function Uber.pushViews()
    for src, session in pairs(Uber.sessions) do
        if Uber.orders[src] or session.shownRide then send(src) end
    end
end

-- every action returns ok, message
local actions = {}

function actions.dest(src, session, index)
    if Uber.orders[src] or math.type(index) ~= 'integer' then return false end
    local dest = destination(src, index)
    if not dest then return false, 'Set a waypoint on your map first' end
    session.dest = dest
    return true
end

function actions.spot(src, session, point)
    if Uber.orders[src] or type(point) ~= 'table' or not Uber.isCoord(point.x, point.y, point.z) then
        return false
    end
    session.dest = { name = 'Spot on map', x = point.x, y = point.y, z = point.z }
    return true
end

function actions.back(_, session)
    session.dest = nil
    return true
end

function actions.order(src, session, data)
    if type(data) ~= 'table' or math.type(data.car) ~= 'integer' then return false end
    if data.mode ~= 'drive' and data.mode ~= 'fast' then return false end
    local car = session.service.cars[data.car]
    if not car or not session.dest then return false, 'Pick a destination again' end
    local ok, why = Uber.order(src, session.service, car, session.dest, data.mode)
    if ok then session.dest = nil end
    return ok, why
end

-- admins only; checked here, whatever the app shows
function actions.setting(src, _, data)
    if not Uber.isAdmin(src) then return false, 'Admins only' end
    if type(data) ~= 'table' or type(data.value) ~= 'boolean' or Config.DropOff[data.key] == nil then return false end
    Uber.dropOff[data.key] = data.value
    SetResourceKvp('dropoff_' .. data.key, data.value and '1' or '0')
    return true, 'Saved'
end

function actions.start(src) return Uber.start(src) end
function actions.replace(src) return Uber.replace(src) end
function actions.expedite(src) return Uber.expedite(src) end
function actions.fix(src) return Uber.fix(src) end

function actions.skip(src)
    local ride = Uber.orders[src]
    local inCar = ride and ride.phase == 'riding' and GetVehiclePedIsIn(GetPlayerPed(src), false) == ride.veh
    if not inCar and not (ride and ride.phase == 'stranded') then return false, 'You need to be in the car' end
    Uber.fastTravel(src, ride)
    return true
end

function actions.refund(src)
    local ride = Uber.orders[src]
    if not ride or ride.phase ~= 'stranded' or not Uber.refund(src, ride) then return false, 'Nothing to refund' end
    Uber.finish(src)
    return true, 'Money refunded'
end

function actions.cancel(src)
    local ride = Uber.orders[src]
    if not ride or ride.paid or not (ride.phase == 'spawning' or ride.phase == 'coming' or ride.phase == 'waiting') then
        return false, 'Nothing to cancel'
    end
    Uber.finish(src)
    return true, 'Ride cancelled'
end

RegisterNetEvent('fp_uber:action', function(name, data)
    local src = source
    local session, action = Uber.sessions[src], type(name) == 'string' and actions[name]
    if not session or not action then return end
    local now = GetGameTimer()
    if now - (lastAction[src] or -1000) < 200 then return end -- rate limit
    lastAction[src] = now
    local _, message = action(src, session, data)
    send(src, message)
end)

RegisterNetEvent('fp_uber:lang', function(code)
    if type(code) == 'string' and (code == 'en' or Locales[code]) then Uber.lang[source] = code end
end)

RegisterNetEvent('fp_uber:drivePrefs', function(avoidUturn, rightSide)
    local src = source
    if type(avoidUturn) ~= 'boolean' or type(rightSide) ~= 'boolean' then return end
    Uber.drivePrefs[src] = { avoidUturn = avoidUturn, rightSide = rightSide }
    local ride = Uber.orders[src]
    if ride then -- used from the driver's next task
        ride.avoidUturn, ride.rightSide = avoidUturn, rightSide
    end
end)

RegisterNetEvent('fp_uber:closed', function()
    Uber.sessions[source] = nil
end)

-- the client reports its map waypoint, already moved onto a road
local lastWaypoint = {}
RegisterNetEvent('fp_uber:waypoint', function(x, y, z)
    local src = source
    if x == nil then
        Uber.waypoints[src] = nil
        return
    end
    local now = GetGameTimer()
    if now - (lastWaypoint[src] or -1000) < 1000 then return end
    lastWaypoint[src] = now
    if Uber.isCoord(x, y, z) then Uber.waypoints[src] = { name = 'My waypoint', x = x, y = y, z = z } end
end)

local function open(src, service)
    Uber.sessions[src] = { service = service }
    TriggerClientEvent('fp_uber:open', src, buildView(src, Uber.sessions[src]))
end

local function register()
    for _, service in ipairs(Config.Services) do
        local ok = exports.FruityPhone:RegisterApp(
            { id = service.id, name = service.name, icon = 'map', colour = service.colour,
              about = Translate(Config.Language, service.about), category = 'Services' },
            function(src) -- FruityPhone handler: must not Wait
                open(src, service)
                -- the app's own screen covers this page, and closing it sends the phone home
                return { title = service.name, items = {} }
            end)
        if not ok then print(('[fp_uber] FruityPhone did not accept the app "%s"'):format(service.id)) end
    end
end

AddEventHandler('FruityPhone:ready', register)
CreateThread(function()
    if GetResourceState('FruityPhone') == 'started' then register() end
end)

AddEventHandler('playerDropped', function()
    local src = source
    local ride = Uber.orders[src]
    if ride then Uber.removeEntities(ride) end
    Uber.orders[src], Uber.sessions[src], Uber.waypoints[src] = nil, nil, nil
    Uber.lastOrder[src], Uber.drivePrefs[src], Uber.serviceName[src], Uber.lang[src], lastAction[src], lastWaypoint[src] = nil, nil, nil, nil
end)

AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    for _, car in ipairs(Uber.released) do Uber.removeEntities(car) end
    for src, ride in pairs(Uber.orders) do
        Uber.removeEntities(ride)
        -- give the fare back for rides cut off before arriving
        if ride.phase ~= 'arrived' and ride.phase ~= 'gone' then pcall(Uber.refund, src, ride) end
    end
end)
