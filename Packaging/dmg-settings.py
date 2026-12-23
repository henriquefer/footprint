# Settings for dmgbuild. make-dmg.sh passes the paths with -D.
# dmgbuild runs this file and reads the variables. It provides `defines`.
import os.path

app = defines["app"]  # noqa: F821
app_name = os.path.basename(app)

# LZFSE: smaller and faster to open than zlib. Every supported macOS reads it.
format = "ULFO"
filesystem = "HFS+"

files = [app]
symlinks = {"Applications": "/Applications"}

# dmgbuild also picks up the @2x file next to this one.
background = defines["background"]  # noqa: F821

# The height includes the title bar, so that the whole 640x400 picture is visible.
window_rect = ((200, 160), (640, 428))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False

icon_size = 112
text_size = 13
# Centres of the icons. They leave room for the arrow in the picture.
icon_locations = {app_name: (170, 208), "Applications": (470, 208)}
