Config = {}

Config.Locale = 'en'                -- 'en' or 'da'. Players can switch inside the app.

-- Who sees the Admin tab. ACE permissions and/or Discord role ids (roles need Badger_Discord_API).
Config.AdminAces  = { 'jobnet.admin', 'fruityphone.admin' }
Config.AdminRoles = {}

Config.SwitchCooldown = 30          -- seconds between job changes for one player (0 = none)

-- What a job can unlock. Admins tick these in the app. They can only pick from THIS list,
-- so nobody can hand out a group you did not put here.
--   id     = used by HasUnlock() in scripts (a-z, 0-9, _)
--   groups = ACE groups the player gets while holding the job (must start with 'group.')
-- The group names below are EXAMPLES. Use the ones your own scripts check.
Config.Unlocks = {
    { id = 'police',     label = 'Police tools',        groups = { 'group.police' } },
    { id = 'ems',        label = 'EMS tablet and medic', groups = { 'group.ems' } },
    { id = 'security',   label = 'Security pad',        groups = { 'group.security' } },
    { id = 'securityadm', label = 'Security supervisor', groups = { 'group.securitysupervisor' } },
    { id = 'towing',     label = 'Towing / mechanic',   groups = { 'group.towing' } },
}

-- Created the very first time only. After that, jobs are managed in the app.
Config.DefaultJobs = {
    { name = 'Security guard', about = 'Patrols, alarms and door checks.', colour = '#2f6f4f', unlocks = { 'security' } },
    { name = 'Tow driver',     about = 'Pick up and repair vehicles.',     colour = '#b7791f', unlocks = { 'towing' } },
}
