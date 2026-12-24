#!/bin/bash
# Signs an app bundle or binary:  scripts/sign.sh PATH [ENTITLEMENTS] [IDENTIFIER]
# Uses the identity from setup_codesign.sh, or an ad-hoc signature when there is none.
source "$(dirname "$0")/lib.sh"
target="${1:?usage: sign.sh PATH [ENTITLEMENTS] [IDENTIFIER]}"
entitlements="${2:-}"; identifier="${3:-}"
KEYCHAIN="$HOME/Library/Keychains/wingsuit-development.keychain-db"

options=(--force --options runtime --timestamp=none)
[[ -z "$entitlements" ]] || options+=(--entitlements "$entitlements")
[[ -z "$identifier" ]] || options+=(--identifier "$identifier")

password="$(security find-generic-password -s dev.wingsuit.codesign -w 2>/dev/null || true)"
if [[ -f "$KEYCHAIN" && -n "$password" ]]; then
  security -i <<<"unlock-keychain -p $password \"$KEYCHAIN\"" >/dev/null
  hash="$(security find-certificate -c "Wingsuit Local Development" -Z "$KEYCHAIN" \
    | awk '/SHA-1/ {print $3}')"
  codesign "${options[@]}" --keychain "$KEYCHAIN" --sign "$hash" "$target"
else
  say "No signing identity: using an ad-hoc signature. macOS will ask for permissions again after every rebuild. Run scripts/setup_codesign.sh to avoid that."
  codesign "${options[@]}" --sign - "$target"
fi
codesign --verify --strict "$target"
