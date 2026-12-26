#!/bin/bash
# Publishes what the models on the Mac have learned (research/tune), so the app can download it: a release of its own beside the versions.
#   scripts/release_models.sh FOLDER
# FOLDER has the add-ons that config/models.lock names, e.g. holo-kaido-4b-1.lora.gguf. Run research/make_lock.py FOLDER first, and publish the
# app that lists them afterwards. A file that's out never changes: what's learned later gets the next number in its name.
source "$(dirname "$0")/lib.sh"
cd "$ROOT"
folder="${1:?usage: scripts/release_models.sh FOLDER}"
secrets="$HOME/Library/Application Support/Kaido Release"
[[ -s "$secrets/private-words" ]] || fail "$secrets/private-words is missing: one word per line that must never be published."
repo="$(sed -n 's/^ *public static let source = URL(string: "https:\/\/github.com\/\(.*\)")!$/\1/p' Sources/WingsuitCore/Environment.swift)"

# Name, checksum and tag of every add-on in the list.
wanted="$(python3 - "$repo" <<'PY'
import json, sys
for model in json.load(open("config/models.lock"))["models"]:
    for file in model["files"]:
        if file["path"].endswith(".lora.gguf"):
            start = f"https://github.com/{sys.argv[1]}/releases/download/"
            assert file["url"].startswith(start), file["url"]
            print(file["path"], file["sha256"], file["url"][len(start):].split("/")[0])
PY
)"
[[ -n "$wanted" ]] || fail "config/models.lock names no add-on."
work="$(mktemp -d "${TMPDIR:-/tmp}/kaido-models.XXXXXX")"
trap 'rm -rf "$work"' EXIT
{
  echo "Holo for Kaido is an add-on (LoRA) for Holo 3.1 by H Company, https://huggingface.co/Hcompany, which is under the Apache License 2.0."
  echo "It changes the model: it was trained further with invented screens and tasks for the app Kaido (research/tune in the app's source)."
  echo "The add-on is under the same licence:"
  echo
  sed -n '/Apache License/,$p' Support/Licenses/granite-embedding.txt
} >"$work/LICENSE.txt"

while read -r name sum tag; do
  file="$folder/$name"
  [[ -f "$file" ]] || fail "$file is missing."
  [[ "$(shasum -a 256 "$file" | cut -d' ' -f1)" == "$sum" ]] || fail "$name isn't the file in config/models.lock."
  if strings -a "$file" | grep -iFf "$secrets/private-words" | grep -q .; then fail "personal data in $name"; fi
  if ! gh release view "$tag" --repo "$repo" >/dev/null 2>&1; then
    # Never the latest: the website's download button follows that one.
    gh release create "$tag" "$work/LICENSE.txt" --repo "$repo" --latest=false --title "Models for Kaido" \
      --notes "What the models on your Mac have learned for Kaido. The app downloads these files itself: Settings, AI Models, On this Mac." >/dev/null
  fi
  if gh release view "$tag" --repo "$repo" --json assets --jq '.assets[].name' | grep -qx "$name"; then
    say "$name is there already"
  else
    say "Uploading $name"
    gh release upload "$tag" "$file" --repo "$repo"
  fi
  curl -fsSL --retry 4 -o "$work/$name" "https://github.com/$repo/releases/download/$tag/$name"
  [[ "$(shasum -a 256 "$work/$name" | cut -d' ' -f1)" == "$sum" ]] || fail "What can be downloaded as $name is another file."
  say "$name can be downloaded, byte for byte"
done <<<"$wanted"
latest="$(gh release view --repo "$repo" --json tagName --jq .tagName)"
[[ "$latest" == v* ]] || fail "The latest release is $latest now, so the website's download button leads nowhere."
say "The latest version of the app is still $latest"
