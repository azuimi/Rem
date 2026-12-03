# dmgbuild settings for Rem's drag-to-Applications installer (see scripts/package-release.sh).
# Values passed with -D: app (path to Rem.app), background (path to the background TIFF).
import os.path

app = defines.get("app", "build/Rem.app")  # noqa: F821 — provided by dmgbuild
appname = os.path.basename(app)

format = "ULFO"                 # LZFSE compression (macOS 10.11+)
files = [app]
symlinks = {"Applications": "/Applications"}
icon_locations = {appname: (170, 190), "Applications": (490, 190)}
background = defines.get("background")  # noqa: F821
window_rect = ((200, 140), (660, 400))
default_view = "icon-view"
icon_size = 112
text_size = 13
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
include_icon_view_settings = True
