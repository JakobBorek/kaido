#!/bin/bash
# Installs "$APP" into /Applications and opens it. Builds it first when it's missing or older than the last commit.
source "$(dirname "$0")/lib.sh"
cd "$ROOT"
built="$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$APP/Contents/Info.plist" 2>/dev/null || echo 0)"
[[ "$built" == "$(git rev-list --count HEAD)" ]] || scripts/build_app.sh --release
target=/Applications/$APP_NAME.app
if pgrep -f "$target/Contents/MacOS/Wingsuit" >/dev/null; then
  say "Quitting the running copy"
  pkill -f "$target/Contents/MacOS/Wingsuit" || true
  for _ in {1..50}; do
    pgrep -f "$target/Contents/MacOS/Wingsuit" >/dev/null || break
    sleep 0.1
  done
fi
if [[ -e "$target" ]]; then
  found="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$target/Contents/Info.plist" 2>/dev/null || true)"
  [[ "$found" == "$APP_ID" ]] || fail "$target is a different app ($found). Move it away first."
  rm -rf "$target"
fi
ditto "$APP" "$target"
codesign --verify --strict "$target"
say "Installed $target"
[[ "${1:-}" == --no-open ]] || open "$target"
