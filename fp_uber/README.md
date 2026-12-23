# fp_uber 2.0.0 - Uber and Taxi for FruityPhone

## Install
1. Delete the old `fp_uber` folder, then put this one in your resources (the file layout changed).
2. In server.cfg, after `ensure FruityPhone`, add `ensure fp_uber`. OneSync must be on.

## Use
1. Open Uber or Taxi on the phone. The ride app opens in the bottom right.
2. Pick a place, your GTA waypoint, or tap the map to drop a pin.
3. Pick a car, "Drive me there" or "Fast travel", then "Book now".
4. Watch your driver on the map. Press F next to the car to get in as a passenger. Friends do the same.
5. Tap "Start ride" (it starts by itself after 45 seconds). MobilPay is charged now, not before.

You can walk around and press F while the app is open. Esc or X closes it; the ride carries on.
Scroll to zoom the map and drag to move it. The target button goes back to following the ride.

## Theme
Dark by default (`Config.Theme`). The half-circle button switches dark/light and is remembered.
FruityPhone has no documented way to read the phone's own dark mode. If you have one, return
`'dark'` or `'light'` from `Config.PhoneTheme` and the app follows it.

## Settings
Services, cars, prices, places, driver names and timings are in `shared/config.lua`.
An anticheat may flag the fast travel teleport, so allow it there.
Map pictures are in `web/img/`; another picture needs its own numbers in `Config.Map`.

## Files
- `server/state.lua` shared state and checks, `rides.lua` ordering, `drive.lua` the ride, `app.lua` the app
- `client/roads.lua` road searches, `driver.lua` the NPC, `rider.lua` players, `ui.lua` the app window
- `web/` the interface
