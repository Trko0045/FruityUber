fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'fp_uber'
description 'Uber and Taxi apps for FruityPhone'
version '1.10.0'

shared_script 'config.lua'
server_script 'server.lua'
client_script 'client.lua'
ui_page 'web/index.html'
files { 'web/index.html', 'web/map.png', 'web/map_north.png' }

dependencies { '/onesync', 'FruityPhone' }
