# fp_uber 2.6.0 - Uber and Taxi for FruityPhone

## Install
1. Delete the old `fp_uber` folder, then put this one in your resources (the file layout changed).
2. In server.cfg, after `ensure FruityPhone`, add `ensure fp_uber`. OneSync must be on.

Needs FruityPhone 1.35.0 or newer. On 1.35.0 the language cannot follow the phone: pick it in the app's
settings or set `Config.Language`.

## Use
1. Open Uber or Taxi on the phone. The ride app fills the phone screen.
2. Pick a place, your GTA waypoint, or tap the map to drop a pin.
3. Pick a car, "Drive me there" or "Fast travel", then "Book now".
4. Watch your driver on the map. Press F next to the car to get in as a passenger. Friends do the same.
5. Tap "Start ride" (it starts by itself after 45 seconds). MobilPay is charged now, not before.

The app has the size and position you chose in /phonefit, and follows the phone's language and dark or light setting.
You can walk and press F while it is open. Esc or X goes back to the phone's home screen; the ride carries on.
An incoming call closes the app so you see it. With Config.Style = 'gta' the window has a fixed size.

## Roads and traffic
The car starts, picks up and drops off on ordinary streets where it can, not alleys, yards or dirt.
The driver queues like normal traffic and waits at red lights. He or she only steers around a vehicle
that is not going to move: an empty one after 4 seconds, one with a driver after 25.

## Settings in the app
The gear button has Language (Phone, English, Dansk) and Theme (Phone, Dark, Light). Translations are in
`shared/locale.lua`.

Every player has two switches of their own, on by default and saved on their computer:

- **Safe drop-off**: ends at the curb of the closest safe road to the destination, avoiding tunnels,
  highways and, where possible, crossings. Off: ends on the road closest to the pin. The admin rules
  below apply either way.
- **Pick up at the curb**: the car pulls in to the side of the road. Off: it stops in the lane.

Admins also get: "No drop-off in tunnels" and "No drop-off on highways".
Both are on by default, apply to Uber and Taxi, and are saved on the server.
An admin is anyone with one of the ACE permissions in `Config.AdminAces`.
If your FruityPhone admins use another permission, add it there.

## Settings
Services, cars, prices, places, driver names and timings are in `shared/config.lua`.
An anticheat may flag the fast travel teleport, so allow it there.
Map pictures are in `web/img/`; another picture needs its own numbers in `Config.Map`.

## Files
- `server/state.lua` shared state and checks, `rides.lua` ordering, `drive.lua` the ride, `app.lua` the app
- `client/roads.lua` road searches, `driver.lua` the NPC, `rider.lua` players, `ui.lua` the app window
- `web/` the interface
