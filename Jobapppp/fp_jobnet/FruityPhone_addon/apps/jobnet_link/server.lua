-- Lets fp_jobnet show a player their own phone number. Goes in FruityPhone/apps/jobnet_link/.
-- It only adds one read-only export; no phone file is changed.
if not (Store and Store.profile and Phone and Phone.pidOf) then
    return print('^1[jobnet_link] this FruityPhone version does not give apps the number^7')
end

exports('GetPlayerNumber', function(src)
    if GetInvokingResource() ~= 'fp_jobnet' then return nil end
    src = math.tointeger(tonumber(src))
    -- 0 or less is no player, and GetPlayerName(0) raises an error on FiveM
    if not src or src <= 0 or not GetPlayerName(src) then return nil end
    return Store.profile(Phone.pidOf(src)).number
end)

print('[jobnet_link] loaded')
