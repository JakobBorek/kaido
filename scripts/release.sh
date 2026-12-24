#!/bin/bash
# Publishes a new version: app, source on GitHub, website, and the list the app looks for updates in.
#   scripts/release.sh 1.1.0 "What's new" "And another thing"
#   scripts/release.sh --local 1.1.0 "…"   does everything up to publishing, to look at it in build/release
# Run scripts/check.sh first. Only the maintainer can: the key that signs updates is on their Mac and nowhere else.
source "$(dirname "$0")/lib.sh"
cd "$ROOT"
local=""; [[ "${1:-}" != --local ]] || { local=1; shift; }
version="${1:?usage: scripts/release.sh [--local] VERSION NOTE…}"; shift
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "A version looks like 1.2.0."
[[ $# -gt 0 ]] || fail "Say what's new, in one sentence per argument."
secrets="$HOME/Library/Application Support/Kaido Release"
[[ -f "$secrets/update-key" ]] || fail "The key for signing updates isn't on this Mac."
[[ -z "$(git status --porcelain)" ]] || fail "Commit your changes first."
[[ "$(swift scripts/feed_key.swift public "$secrets/update-key")" == "$(sed -n 's/^ *public static let publicKey = "\(.*\)"$/\1/p' Sources/WingsuitCore/Updates.swift)" ]] \
  || fail "This key doesn't belong to the app."
repo="$(sed -n 's/^ *public static let source = URL(string: "https:\/\/github.com\/\(.*\)")!$/\1/p' Sources/WingsuitCore/Environment.swift)"
[[ -n "$local" ]] || ! gh release view "v$version" --repo "$repo" >/dev/null 2>&1 || fail "Version $version is out already."

# Nothing personal and no key may go out. The words to look for are kept outside the project.
scan() {
  local found
  found="$(grep -rnIE 'sk-ant-[A-Za-z0-9_-]{12,}|sk-(proj|or)-[A-Za-z0-9_-]{16,}|gh[pousr]_[A-Za-z0-9]{20,}|AIza[0-9A-Za-z_-]{30,}|BEGIN [A-Z ]*PRIVATE KEY-----$' "$1" | grep -v 'sk-ant-test' | cut -c1-160 || true)"
  [[ -z "$found" ]] || fail "possible key in:"$'\n'"$found"
  found="$(grep -rnIiFf "$secrets/private-words" "$1" | grep -v "github.com/$repo" | cut -c1-160 || true)"
  [[ -z "$found" ]] || fail "personal data in:"$'\n'"$found"
}
[[ -s "$secrets/private-words" ]] || fail "$secrets/private-words is missing: one word per line that must never be published."

if [[ "$(cat VERSION)" != "$version" ]]; then
  echo "$version" >VERSION
  git commit -qam "Kaido $version"
fi
git tag -f "v$version" >/dev/null
scripts/build_app.sh --release
build="$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$APP/Contents/Info.plist")"
if strings -a "$APP/Contents/MacOS/Wingsuit" | grep -iFf "$secrets/private-words" | grep -v "github.com/$repo" | grep -q .; then
  fail "personal data in the app"
fi

say "Packing"
out=build/release; rm -rf "$out"; mkdir -p "$out"
ditto -c -k --keepParent "$APP" "$out/Kaido-$version.zip"
tools="$CACHE_DIR/dmg"
[[ -x "$tools/bin/dmgbuild" ]] || { python3 -m venv "$tools" && "$tools/bin/pip" install -q dmgbuild==1.6.5; }
"$tools/bin/dmgbuild" -s scripts/dmg_settings.py -D app="$APP" -D background=assets/dmg-background.tiff Kaido "$out/Kaido.dmg" >/dev/null
hdiutil verify -quiet "$out/Kaido.dmg"
inside="$out/inside"; mkdir "$inside"
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$inside" "$out/Kaido.dmg"
codesign --verify --strict --deep "$inside/$APP_NAME.app" || { hdiutil detach -quiet "$inside"; fail "the app in the disk image is damaged"; }
hdiutil detach -quiet "$inside"; rmdir "$inside"

say "Signing the list of versions"
python3 - "$version" "$build" "$repo" "$out" "$@" <<'PY'
import datetime, hashlib, json, os, pathlib, sys
version, build, repo, out, *notes = sys.argv[1:]
archive = pathlib.Path(out, f"Kaido-{version}.zip")
path = pathlib.Path("site/updates/releases.json")
path.parent.mkdir(exist_ok=True)
releases = json.loads(path.read_text())["releases"] if path.exists() else []
releases = [release for release in releases if release["version"] != version]
assert all(release["build"] < int(build) for release in releases), "an older version has a higher build number"
releases.append({
    "version": version, "build": int(build), "date": datetime.date.today().isoformat(), "notes": notes,
    "url": f"https://github.com/{repo}/releases/download/v{version}/{archive.name}", "size": archive.stat().st_size,
    "sha256": hashlib.sha256(archive.read_bytes()).hexdigest(), "minimumSystem": "26.0",
    "dmgSize": os.path.getsize(f"{out}/Kaido.dmg"),
})
path.write_text(json.dumps({"releases": sorted(releases, key=lambda r: -r["build"])}, indent=2, ensure_ascii=False) + "\n")
PY
swift scripts/feed_key.swift sign "$secrets/update-key" site/updates/releases.json >site/updates/releases.json.sig
scripts/site.sh
scan build/site
source_copy="$(mktemp -d "${TMPDIR:-/tmp}/kaido-source.XXXXXX")"
trap 'rm -rf "$source_copy"' EXIT
if [[ -n "$local" ]]; then
  git archive --worktree-attributes HEAD | tar -x -C "$source_copy"
  scan "$source_copy"
  # The list with a version nobody can download must not stay.
  git clean -fdq site/updates; git checkout -q HEAD -- site/updates 2>/dev/null || true
  say "Ready in $out and build/site. Nothing was published."
  exit 0
fi

# A connection that drops in the middle would leave half a version behind. Three good answers in a row, or nothing goes out.
say "Waiting for a steady connection"
good=0
for _ in {1..90}; do
  if curl -sfo /dev/null --max-time 5 https://api.github.com/zen && curl -sfo /dev/null --max-time 5 https://vercel.com; then
    good=$((good + 1)); [[ $good -lt 3 ]] || break
  else good=0; fi
  sleep 2
done
[[ $good -ge 3 ]] || { git clean -fdq site/updates; git checkout -q HEAD -- site/updates; fail "The internet connection isn't steady. Nothing was published."; }
again() { local n; for n in 1 2 3 4; do "$@" && return 0; say "Once more ($n)"; sleep $((n * 5)); done; return 1; }

git add site/updates && git commit -qm "Publish Kaido $version"
git archive --worktree-attributes HEAD | tar -x -C "$source_copy"
scan "$source_copy"

say "Pushing the source to $repo"
public="$CACHE_DIR/public"
[[ -d "$public/.git" ]] || git clone -q "https://github.com/$repo.git" "$public"
git -C "$public" pull -q --ff-only 2>/dev/null || true
rsync -a --delete --exclude .git "$source_copy/" "$public/"
who="$(gh api user --jq '"\(.id)+\(.login)@users.noreply.github.com"')"
git -C "$public" add -A
git -C "$public" diff --cached --quiet || git -C "$public" -c user.name="Kaido" -c user.email="$who" commit -qm "Kaido $version" -m "$(printf -- '- %s\n' "$@")"
git -C "$public" tag -f "v$version" >/dev/null
again git -C "$public" -c http.postBuffer=200000000 push -q origin HEAD:main "v$version"
again gh release create "v$version" "$out/Kaido.dmg" "$out/Kaido-$version.zip" --repo "$repo" --title "Kaido $version" \
  --notes "$(printf -- '- %s\n' "$@")" >/dev/null

# Last, so no app ever hears of a version that isn't there yet.
say "Updating the website"
npx --yes vercel@latest link --yes --project kaido-assistant --cwd build/site >/dev/null 2>&1
again npx --yes vercel@latest deploy --prod --yes --cwd build/site >/dev/null
scripts/verify_release.sh
git push -q origin HEAD "v$version" 2>/dev/null || say "The working repository wasn't pushed."
