fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'fp_uber'
description 'Ride and taxi apps for FruityPhone'
version '2.14.2'

shared_scripts {
    'shared/config.lua',
    'shared/locale.lua',
}

server_scripts {
    'server/state.lua',
    'server/rides.lua',
    'server/drive.lua', 'server/assist.lua',
    'server/app.lua',
}

client_scripts {
    'client/util.lua',
    'client/roads.lua', 'client/spawn.lua',
    'client/driver.lua', 'client/traffic.lua',
    'client/rider.lua',
    'client/ui.lua',
}

ui_page 'web/index.html'

files {
    'web/index.html',
    'web/style.css',
    'web/app.js',
    'web/img/*.png',
}

dependencies { '/onesync', 'FruityPhone' }
