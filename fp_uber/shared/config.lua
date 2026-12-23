Config = {}

Config.Currency = 'kr'

-- Each service is its own app on the phone. Add, remove or rename them here.
-- id: a-z, 0-9 and _ (2 to 24 characters). name: max 16. about: max 50.
-- price = (base + perKm * distance) * car multi
-- cars: name, model, multi, info. Addon cars work too. A service with one car skips the car menu.
-- Add type = 'bike' (or 'heli' etc.) only if a model is not a normal car.
Config.Services = {
    {
        id = 'uber', name = 'Uber', colour = '#000000', about = 'Order a car to anywhere',
        base = 40, perKm = 25, driver = 'a_m_y_business_01',
        cars = {
            { name = 'UberX',   model = 'stanier',     multi = 1.0, info = '3 seats' },
            { name = 'Comfort', model = 'oracle2',     multi = 1.4, info = '3 seats' },
            { name = 'XL',      model = 'granger',     multi = 1.8, info = 'Room for the group' },
            { name = 'Black',   model = 'cognoscenti', multi = 2.5, info = 'Luxury' },
        },
    },
    {
        id = 'taxi', name = 'Taxi', colour = '#f5c518', about = 'Call a taxi',
        base = 30, perKm = 30, driver = 'a_m_m_socenlat_01',
        cars = {
            { name = 'Taxi', model = 'taxi', multi = 1.0, info = '3 seats' },
        },
    },
}

-- shown on the ride screen
Config.DriverNames = { 'Mikkel', 'Sofie', 'Jonas', 'Amira', 'Lucas', 'Freja', 'Omar', 'Ida' }

Config.Places = { -- max 39. Coordinates are approximate, check them in game
    { name = 'Legion Square', x = 215.8,   y = -920.4,  z = 30.7 },
    { name = 'Airport',       x = -1037.6, y = -2737.8, z = 20.2 },
    { name = 'Sandy Shores',  x = 1853.0,  y = 3689.6,  z = 34.3 },
    { name = 'Paleto Bay',    x = -276.0,  y = 6226.0,  z = 31.5 },
}

Config.DriveSpeed = 18.0       -- metres per second (about 65 km/h)
Config.DrivingStyle = 524459   -- stops at lights, stays on roads (no dirt shortcuts)
Config.Honk = true               -- driver honks twice when he arrives for you

-- The app's look. 'dark' or 'light'; players can switch with the button in the app, and it is remembered.
Config.Theme = 'dark'
-- FruityPhone has no documented way for another resource to read the player's dark mode.
-- If yours does, return 'dark' or 'light' here and the app follows the phone instead.
Config.PhoneTheme = function() return nil end

-- map pictures in web/img/, the pixel in them where x=0, y=0 is, and metres per pixel
Config.Map = { dark = 'map_dark.png', light = 'map_light.png', originX = 494.5, originY = 1299.8, metres = 5.69 }
-- has the area north of Paleto, but is less sharp:
-- Config.Map = { dark = 'map_north.png', light = 'map_north.png', originX = 227, originY = 515, metres = 15.3 }

Config.MaxActiveRides = 8
Config.Cooldown = 60           -- seconds between orders
Config.PickupTimeout = 600     -- seconds before a driver who never arrives is given up on
Config.StuckAfter = 30         -- not moving this long = the Fix button appears
Config.RushStyle = 524331      -- Expedite: as DrivingStyle, but does not stop at red lights
Config.WaitTimeout = 120       -- driver gives up waiting for you to get in
Config.AutoStart = 45          -- ride starts by itself this long after you sit down
Config.FastDelay = 7           -- fast travel: seconds of driving before the fade
