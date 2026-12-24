#!/bin/bash
# Installs "$APP" into /Applications and opens it. Builds it first when it's missing or older than the last commit.
# --published: installs the last release instead. --no-open: doesn't open it.
source "$(dirname "$0")/lib.sh"
cd "$ROOT"
if [[ "${1:-}" == --published ]]; then
  # Exactly the file everybody gets: unpacked from the last release, nothing is built.
  shift
  zip="$(ls -t build/release/*.zip | head -1)"
  work="$(mktemp -d "${TMPDIR:-/tmp}/kaido-install.XXXXXX")"
  trap 'rm -rf "$work"' EXIT
  ditto -x -k "$zip" "$work"
  APP="$work/$APP_NAME.app"
  codesign --verify --strict --deep "$APP"
else
  built="$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$APP/Contents/Info.plist" 2>/dev/null || echo 0)"
  [[ "$built" == "$(git rev-list --count HEAD)" ]] || scripts/build_app.sh --release
fi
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
