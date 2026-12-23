fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'fp_jobnet'
author 'EESFivePD'
description 'JobNet for FruityPhone: admins make jobs, players pick one, scripts unlock.'
version '1.3.0'

dependency 'FruityPhone'

shared_script 'config.lua'
server_script 'server.lua'
client_script 'client.lua'

ui_page 'html/index.html'
files { 'html/index.html', 'html/style.css', 'html/app.js' }

escrow_ignore { 'config.lua' }
