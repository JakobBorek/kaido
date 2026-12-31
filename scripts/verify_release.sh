#!/bin/bash
# Checks what's online: the newest version by downloading it, as a new user and as the app would, the older ones by their checksums.
#   scripts/verify_release.sh          about 100 MB, a minute or two
#   scripts/verify_release.sh --all    downloads every version, for a fast line
source "$(dirname "$0")/lib.sh"
cd "$ROOT"
all=""; [[ "${1:-}" != --all ]] || all=1
site=https://kaido-assistant.vercel.app
repo="$(sed -n 's/^ *public static let source = URL(string: "https:\/\/github.com\/\(.*\)")!$/\1/p' Sources/WingsuitCore/Environment.swift)"
work="$(mktemp -d "${TMPDIR:-/tmp}/kaido-verify.XXXXXX")"
mount="$work/mount"
trap 'hdiutil detach -quiet "$mount" 2>/dev/null || true; rm -rf "$work"' EXIT
get() { curl -fsSL --retry 6 --retry-all-errors --retry-delay 2 "$@"; }
# A new website takes some seconds until it's there everywhere.
for _ in {1..30}; do
  get "$site/updates/releases.json" -o "$work/releases.json"
  get "$site/updates/releases.json.sig" -o "$work/releases.json.sig"
  cmp -s "$work/releases.json" site/updates/releases.json && cmp -s "$work/releases.json.sig" site/updates/releases.json.sig && break
  sleep 3
done
cmp "$work/releases.json" site/updates/releases.json || fail "The website has another list of versions."
cmp "$work/releases.json.sig" site/updates/releases.json.sig || fail "The website has another signature."

get "$site/download" -o "$work/Kaido.dmg" &
image=$!
# An old version never changes, and GitHub says what it has stored. Only what GitHub says nothing about, or something else, is
# downloaded, and so is the newest: 400 MB each time took ten minutes on a slow line.
get "https://api.github.com/repos/$repo/releases?per_page=100" -o "$work/stored.json"
python3 - "$work" <<'PY' >"$work/list"
import json, pathlib, sys
work = pathlib.Path(sys.argv[1])
stored = {asset["browser_download_url"]: asset.get("digest") for release in json.loads((work / "stored.json").read_text()) for asset in release["assets"]}
releases = sorted(json.loads((work / "releases.json").read_text())["releases"], key=lambda release: -release["build"])
for place, release in enumerate(releases):
    known = place > 0 and stored.get(release["url"]) == "sha256:" + release["sha256"]
    print(release["version"], release["build"], release["sha256"], release["size"], release["url"], "stored" if known else "download")
PY
while read -r version build hash size url how; do
  if [[ "$how" == stored && -z "$all" ]]; then
    there="$(curl -fsSLI --retry 6 --retry-all-errors --retry-delay 2 -o /dev/null -w '%header{content-length}' "$url")"
    [[ "$there" == "$size" ]] || fail "The download of $version has another size: $there, not $size."
  else
    get "$url" -o "$work/$version.zip"
    [[ "$(shasum -a 256 "$work/$version.zip" | cut -d' ' -f1)" == "$hash" ]] || fail "The download of $version isn't the one in the list."
    rm "$work/$version.zip"
  fi
  say "Version $version (build $build) is there and genuine"
done <"$work/list"
wait "$image" || fail "The disk image can't be downloaded."
mkdir "$mount"; hdiutil attach -quiet -nobrowse -readonly -mountpoint "$mount" "$work/Kaido.dmg"
[[ -L "$mount/Applications" ]] || fail "The disk image has no Applications folder."
codesign --verify --strict --deep "$mount/Kaido.app"
say "The disk image opens, and Kaido $(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$mount/Kaido.app/Contents/Info.plist") in it is intact"
