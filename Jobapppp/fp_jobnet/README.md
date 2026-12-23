# fp_jobnet 1.3.0

JobNet app for FruityPhone 1.35.0 or newer, including 1.36. The phone itself is not changed.

## Install
1. Put the `fp_jobnet` folder in `resources`.
2. In server.cfg, after `ensure FruityPhone`:
```
add_ace resource.fp_jobnet command.add_principal allow
add_ace resource.fp_jobnet command.remove_principal allow
add_ace group.admin jobnet.admin allow
ensure fp_jobnet
```
3. Copy `FruityPhone_addon/apps/jobnet_link` into `FruityPhone/apps/`, then `refresh` and `ensure FruityPhone`.
   Without it everything works, but the profile cannot show the phone number.
   The server console should show `[jobnet_link] loaded` and `[fp_jobnet] phone numbers: OK`.
4. Edit `Config.Unlocks` in `config.lua` so the group names match what your scripts check.
5. In game: /phone > App Store > Services > JobNet > Get.

## How unlocking works
While a player holds a job they are in `group.jobnet_<job id>`, which inherits the groups of every
unlock ticked on that job. Pick whichever fits each script:

**1. ACE (no code change, if the script already checks ACE)**
```
# whatever permission your script checks, given to the unlock group
add_ace group.security yourscript.use allow
# or straight to one job (the id is shown when you edit the job)
add_ace group.jobnet_security_guard yourscript.use allow
```
**2. Server export**
```lua
if GetResourceState('fp_jobnet') ~= 'started' or not exports.fp_jobnet:HasUnlock(src, 'security') then return end
exports.fp_jobnet:HasJob(src, 'security_guard')   -- id or a list of ids
exports.fp_jobnet:GetJob(src)                     -- id or nil
exports.fp_jobnet:GetJobPlayers('security_guard') -- { src, ... }
exports.fp_jobnet:ClearJob(src)
AddEventHandler('fp_jobnet:jobChanged', function(src, newId, oldId) end)
```
**3. Client (for menus and prompts only)**
```lua
exports.fp_jobnet:HasUnlock('security')
AddEventHandler('fp_jobnet:jobChanged', function(newId, oldId, unlocks) end)
```
Client checks only hide things. Always check again on the server.

A script that only checks Discord roles or its own list needs one of these lines added.

## Pay
Set everything in the app under **Admin**.
- **Dagpenge:** paid to every online player without a job. Off until you switch it on.
- **Salary:** set an amount and interval on each job. A job with 0 pays nothing, and no dagpenge either.
- Only time online counts. Changing job starts the clock again.
- Money goes into MobilPay as play money, shown in the history as `Dagpenge` or `Løn: <job>`.
- Standing still (AFK) still counts as time online.

## Profile
Every player sees their own player ID, phone number, job, MobilPay balance, total earned and the last 15
JobNet payments. Earnings are kept by license, so they survive restarts and a new phone number.

## Notifications
If an admin removes a player's job, the player gets a phone notification (FruityPhone 1.41.0+), or the game's
popup on older versions. Pay is announced by MobilPay itself, so JobNet does not send a second one.

## Behaviour
- One job per player. Kept through reconnects and `restart fp_jobnet`, cleared when the server restarts.
- Jobs made by admins are saved and survive restarts.
- "Max players" counts players online. Someone who reconnects keeps their job even if it filled up meanwhile.
- Locking JobNet under the phone's App rules applies here too.
