# dmgbuild settings for the release disk image.
# Called by scripts/package-release.sh with -D app=<.app>, -D assets=<Assets/dmg>
# and -D volume_icon=<.icns>.
# Icon positions must match appX, appsX and iconY in render-background.swift.

import os.path

app = defines["app"]  # noqa: F821 (provided by dmgbuild)
assets = defines["assets"]  # noqa: F821
app_name = os.path.basename(app)

format = "UDZO"
filesystem = "HFS+"
size = None

files = [app]
symlinks = {"Applications": "/Applications"}
icon = defines["volume_icon"]  # noqa: F821

background = os.path.join(assets, "background.png")
# Finder counts the title bar in the window height: 380 of background + a 28pt
# title bar. macOS 26's title bar is 32pt, which clips 4pt of empty margin.
window_rect = ((200, 140), (560, 408))
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
sidebar_width = 180

default_view = "icon-view"
show_icon_preview = False
include_icon_view_settings = True
include_list_view_settings = False

arrange_by = None
grid_offset = (0, 0)
grid_spacing = 100
scroll_position = (0, 0)
label_pos = "bottom"
text_size = 13
icon_size = 96

icon_locations = {
    app_name: (140, 154),
    "Applications": (420, 154),
}
