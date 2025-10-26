fx_version 'cerulean'
game 'gta5'

author 'NEVA'

lua54 'yes'

client_scripts {
    'config.lua',
    'client/main.lua'
}

ui_page 'html/index.html'

escrow_ignore {
    'config.lua'
}

files {
    'html/**'
}
dependency '/assetpacks'