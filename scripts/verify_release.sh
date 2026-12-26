#!/bin/bash
# Downloads what's online, as a new user and as the app would, and checks it.
source "$(dirname "$0")/lib.sh"
cd "$ROOT"
site=https://kaido-assistant.vercel.app
work="$(mktemp -d "${TMPDIR:-/tmp}/kaido-verify.XXXXXX")"
mount="$work/mount"
trap 'hdiutil detach -quiet "$mount" 2>/dev/null; rm -rf "$work"' EXIT
# A new website takes some seconds until it's there everywhere.
for _ in {1..30}; do
  curl -fsS --retry 6 --retry-all-errors --retry-delay 2 "$site/updates/releases.json" -o "$work/releases.json"
  curl -fsS --retry 6 --retry-all-errors --retry-delay 2 "$site/updates/releases.json.sig" -o "$work/releases.json.sig"
  cmp -s "$work/releases.json" site/updates/releases.json && cmp -s "$work/releases.json.sig" site/updates/releases.json.sig && break
  sleep 3
done
cmp "$work/releases.json" site/updates/releases.json || fail "The website has another list of versions."
cmp "$work/releases.json.sig" site/updates/releases.json.sig || fail "The website has another signature."
python3 -c 'import json, sys; [print(r["version"], r["build"], r["sha256"], r["url"]) for r in json.load(open(sys.argv[1]))["releases"]]' "$work/releases.json" |
  while read -r version build hash url; do
    curl -fsSL --retry 6 --retry-all-errors --retry-delay 2 "$url" -o "$work/$version.zip"
    [[ "$(shasum -a 256 "$work/$version.zip" | cut -d' ' -f1)" == "$hash" ]] || fail "The download of $version isn't the one in the list."
    say "Version $version (build $build) is there and genuine"
  done
curl -fsSL --retry 6 --retry-all-errors --retry-delay 2 "$site/download" -o "$work/Kaido.dmg"
mkdir "$mount"; hdiutil attach -quiet -nobrowse -readonly -mountpoint "$mount" "$work/Kaido.dmg"
[[ -L "$mount/Applications" ]] || fail "The disk image has no Applications folder."
codesign --verify --strict --deep "$mount/Kaido.app"
say "The disk image opens, and Kaido $(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$mount/Kaido.app/Contents/Info.plist") in it is intact"
