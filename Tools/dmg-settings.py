# dmgbuild reads these settings and supplies the command-line defines.
app = defines["app"]
files = [app]
symlinks = {"Applications": "/Applications"}
icon = app + "/Contents/Resources/AppIcon.icns"
background = defines["work"] + "/install.png"
window_rect = ((180, 160), (560, 320))
icon_locations = {"Volume Control.app": (128, 158), "Applications": (432, 158)}
icon_size = 108
text_size = 13
