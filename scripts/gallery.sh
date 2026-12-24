#!/bin/bash
# Photographs interface states into build/gallery, in light and dark.
#   scripts/gallery.sh --module ShellUI               every state of one module
#   scripts/gallery.sh --module ShellUI --scene bar   states whose name starts with "bar"
#   scripts/gallery.sh --out docs/screens             every module, into the docs
# Needs Screen Recording permission for the terminal. Only Wingsuit's own windows are captured.
source "$(dirname "$0")/lib.sh"
parse_common "$@"
cd "$ROOT"
scripts/build.sh ${MODULE:+--module "$MODULE"} --product wingsuit-gallery
products="$(swift build --scratch-path "$SCRATCH" --show-bin-path)"
# One at a time: two stages on the same screen would show through each other's glass.
lockf -k "$LOCK_DIR/screen" "$products/wingsuit-gallery" ${REST[@]+"${REST[@]}"}
