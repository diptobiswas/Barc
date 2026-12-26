"""Finder layout for the Barc developer preview, read by dmgbuild."""
import os

app = defines["app"]
format = "ULFO"
filesystem = "HFS+"
files = [app]
symlinks = {"Applications": "/Applications"}
icon = os.path.join(app, "Contents", "Resources", "Barc.icns")
background = defines["background"]
window_rect = ((160, 140), (680, 428))
icon_locations = {"Barc.app": (182, 217), "Applications": (498, 217)}
icon_size = 114
text_size = 15
default_view = "icon-view"
show_status_bar = False
show_toolbar = False
show_sidebar = False
