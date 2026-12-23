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
        base = 40, perKm = 25,
        drivers = { male = 'a_m_y_business_01', female = 'a_f_y_business_01' },
        cars = {
            { name = 'UberX',   model = 'stanier',     multi = 1.0, info = '3 seats' },
            { name = 'Comfort', model = 'oracle2',     multi = 1.4, info = '3 seats' },
            { name = 'XL',      model = 'granger',     multi = 1.8, info = 'Room for the group' },
            { name = 'Black',   model = 'cognoscenti', multi = 2.5, info = 'Luxury' },
        },
    },
    {
        id = 'taxi', name = 'Taxi', colour = '#f5c518', about = 'Call a taxi',
        base = 30, perKm = 30,
        drivers = { male = 'a_m_m_socenlat_01', female = 'a_f_m_business_02' },
        cars = {
            { name = 'Taxi', model = 'taxi', multi = 1.0, info = '3 seats' },
        },
    },
}

-- Who sees the settings (gear) button in the app: anyone with one of these ACE permissions.
-- 'command' covers the usual txAdmin / group.admin setup. Add the one your phone admins have.
Config.AdminAces = { 'fp_uber.admin', 'command' }

-- Where rides may not end. These are the starting values; admins change them in the app.
Config.DropOff = { noTunnels = true, noHighways = true }

-- Shown on the ride screen. A name from 'female' always gets the service's female driver ped.
Config.DriverNames = {
    male = { 'Mikkel', 'Jonas', 'Lucas', 'Omar' },
    female = { 'Sofie', 'Amira', 'Freja', 'Ida' },
}

Config.Places = { -- max 39. Coordinates are approximate, check them in game
    { name = 'Legion Square', x = 215.8,   y = -920.4,  z = 30.7 },
    { name = 'Airport',       x = -1037.6, y = -2737.8, z = 20.2 },
    { name = 'Sandy Shores',  x = 1853.0,  y = 3689.6,  z = 34.3 },
    { name = 'Paleto Bay',    x = -276.0,  y = 6226.0,  z = 31.5 },
}

Config.DriveSpeed = 18.0       -- metres per second (about 65 km/h)
Config.DrivingStyle = 524459   -- stops at lights, stays on roads (no dirt shortcuts)
Config.Honk = true               -- driver honks twice when he arrives for you

-- The app sits on the FruityPhone screen, at the size set in /phonefit, and follows the phone's
-- dark or light setting (FruityPhone 1.35.0 or newer). This is only used when the phone cannot say.
Config.Theme = 'dark'
-- 'en' or 'da'. The app follows the phone's language and players can change it in the app's settings;
-- this is only used when the phone cannot say.
Config.Language = 'en'

-- map pictures in web/img/, the pixel in them where x=0, y=0 is, and metres per pixel
Config.Map = { dark = 'map_dark.png', light = 'map_light.png', originX = 494.4, originY = 1269.6, metres = 5.857 }
-- has the area north of Paleto, but is less sharp:
-- Config.Map = { dark = 'map_north.png', light = 'map_north.png', originX = 227.3, originY = 495.3, metres = 15.96 }

Config.MaxActiveRides = 8
Config.Cooldown = 60           -- seconds between orders
Config.PickupTimeout = 600     -- seconds before a driver who never arrives is given up on
Config.StuckAfter = 30         -- not moving this long = the Fix button appears
Config.RushStyle = 524331      -- Expedite: as DrivingStyle, but does not stop at red lights
Config.WaitTimeout = 120       -- driver gives up waiting for you to get in
Config.Debug = true            -- prints in F8 what the driver does when parking
Config.AutoStart = 5           -- ride starts by itself this long after you sit down
Config.FastDelay = 7           -- fast travel: seconds of driving before the fade
