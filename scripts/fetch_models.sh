#!/bin/bash
# Downloads the models in config/models.lock, resuming and verifying them.
#   scripts/fetch_models.sh           the default action model
#   scripts/fetch_models.sh ID…       those models
#   scripts/fetch_models.sh --list    what's in the lock file
source "$(dirname "$0")/lib.sh"
lock="$ROOT/config/models.lock"
target="${WINGSUIT_HOME:-$HOME/Library/Application Support/Wingsuit}/models"
[[ -f "$lock" ]] || fail "config/models.lock is missing"
if [[ "${1:-}" == --list ]]; then
  jq -r '.models[] | "\(.id)\t\(.displayName)\t\([.files[].bytes] | add / 1e9 * 10 | round / 10) GB\(if .isDefault then "\t(default)" else "" end)"' "$lock"
  exit 0
fi
ids=("$@")
if [[ ${#ids[@]} -eq 0 ]]; then
  while IFS= read -r id; do ids+=("$id"); done < <(jq -r '.models[] | select(.isDefault and .role == "action") | .id' "$lock")
fi
for id in "${ids[@]}"; do
  needed="$(jq -r --arg id "$id" '[.models[] | select(.id == $id) | .files[].bytes] | add // 0' "$lock")"
  [[ "$needed" -gt 0 ]] || fail "no model \"$id\" in the lock file"
  mkdir -p "$target/$id"
  free="$(( $(df -k "$target" | awk 'NR==2 {print $4}') * 1024 ))"
  [[ "$free" -gt $((needed + 5000000000)) ]] || fail "not enough free disk space for $id"
  while IFS=$'\t' read -r path url sha bytes; do
    file="$target/$id/$path"
    mkdir -p "$(dirname "$file")"
    if [[ -f "$file" ]] && [[ "$(shasum -a 256 "$file" | cut -d' ' -f1)" == "$sha" ]]; then
      say "$id/$path is already here"; continue
    fi
    say "Downloading $id/$path ($((bytes / 1000000)) MB)"
    curl --fail --location --continue-at - --retry 5 --output "$file.partial" "$url"
    actual="$(shasum -a 256 "$file.partial" | cut -d' ' -f1)"
    [[ "$actual" == "$sha" ]] || { rm -f "$file.partial"; fail "$path has the wrong checksum"; }
    mv "$file.partial" "$file"
  done < <(jq -r --arg id "$id" '.models[] | select(.id == $id) | .files[] | [.path, .url, .sha256, .bytes] | @tsv' "$lock")
done
say "Models are in $target"
