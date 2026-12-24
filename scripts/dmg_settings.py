# How the disk image looks when it opens. Read by dmgbuild, see scripts/release.sh.
import os

app = defines["app"]  # noqa: F821
name = os.path.basename(app)
files = [app]
symlinks = {"Applications": "/Applications"}
icon = os.path.join(app, "Contents/Resources/AppIcon.icns")
icon_locations = {name: (150, 205), "Applications": (510, 205)}
background = defines["background"]  # noqa: F821
window_rect = ((240, 180), (660, 440))
icon_size = 112
text_size = 14
format = "ULMO"
filesystem = "APFS"
# Nothing that marks the app itself, such as a hidden extension: macOS would call the copy damaged.
