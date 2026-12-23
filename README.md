# fp_uber 1.10.0 - Uber and Taxi apps for FruityPhone

## Install
1. Put the `fp_uber` folder in your resources.
2. In server.cfg, after `ensure FruityPhone`, add `ensure fp_uber`. OneSync must be on.

## Use
1. Open Uber or Taxi, pick a destination (or set a map waypoint and pick "My waypoint").
2. Pick a car, then "Drive me there" or "Fast travel".
3. Press F next to the car to get in as a passenger. Friends do the same.
4. Tap "Start ride" (it starts by itself after 45 seconds). MobilPay is charged now, not before. A paid ride that loses its car can be refunded in the app.

A small ride map shows in the top right. Turn it off with "Map on / off" in the app, or for everyone with `Config.ShowMap`.

"Drive me there" never fast travels by itself. Services, cars, prices, places and timings are in `config.lua`. An anticheat may flag the fast travel teleport, so allow it there.

The map picture is set in `Config.Map`. `map.png` is the sharp one; `map_north.png` has the extra area north of Paleto. Another picture needs its own three numbers. After arriving, the car drives off as traffic and is removed once nobody is near it.

Expedite: the driver stops waiting at red lights but still queues behind traffic. The car is never moved on its own. If it has been stuck for a while, a Fix button appears that places it further along the route.

Pick on map: opens the map full screen. Scroll to zoom, drag to move, click to choose, Esc to close. Then tap Continue in the app.

Since 1.10.0 everything stays in the phone: the ride map and Pick on map pop-ups are off. Config.ShowMap and Config.MapPicker turn them back on.
