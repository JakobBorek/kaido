#!/bin/bash
# Builds assets/AppIcon.icns and the menu bar pictures from the SVG files in assets/.
source "$(dirname "$0")/lib.sh"
cd "$ROOT"
work="$(mktemp -d "${TMPDIR:-/tmp}/wingsuit-icon.XXXXXX")"
trap 'rm -rf "$work"' EXIT
mkdir "$work/AppIcon.iconset"
swiftc -O scripts/icon/render.swift -o "$work/render"
"$work/render" assets "$work/AppIcon.iconset"
iconutil -c icns "$work/AppIcon.iconset" -o assets/AppIcon.icns
if [[ -n "${1:-}" ]]; then cp "$work/AppIcon.iconset/"*.png "$1/"; fi
echo "assets/AppIcon.icns, $(du -k assets/AppIcon.icns | cut -f1) KB"
