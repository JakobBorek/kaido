#!/bin/bash
# Shows a 3D car in the middle of the screen for a few seconds and changes it in place: turn, repaint,
# move, enlarge, spin. Clicks go through it. Prints what the spinning costs.
source "$(dirname "$0")/lib.sh"
cd "$ROOT"
app="$OUTPUT_DIR/$APP_NAME.app"
[ -d "$app" ] || scripts/build_app.sh
"$app/Contents/MacOS/Wingsuit" --show-3d
