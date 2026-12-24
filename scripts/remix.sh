#!/bin/bash
# Makes your own version of the app: your name, your own data, permissions and key, next to the original.
#   scripts/remix.sh "My Assistant"             renames it, builds it and puts it into Applications
#   scripts/remix.sh "My Assistant" --no-build  only renames it
# Then change whatever you like under Sources and run scripts/build_app.sh and scripts/install.sh.
source "$(dirname "$0")/lib.sh"
cd "$ROOT"
name="${1:?usage: scripts/remix.sh \"Name of your app\"}"
[[ "$name" =~ ^[A-Za-z0-9][A-Za-z0-9\ ]{0,29}$ ]] || fail "Use letters, digits and spaces for the name, 30 at most."
[[ "$name" != "$APP_NAME" && "$name" != Kaido ]] || fail "Choose another name than $name, so the two don't get in each other's way."
slug="$(tr '[:upper:]' '[:lower:]' <<<"$name" | tr -cd 'a-z0-9')"
[[ -n "$slug" ]] || fail "The name needs at least one letter or digit."

say "Naming it $name"
file=Sources/WingsuitCore/Environment.swift
sed -i '' \
  -e "s/^\( *public static let name = \)\".*\"$/\1\"$name\"/" \
  -e "s/^\( *public static let bundleID = \)\".*\"$/\1\"dev.remix.$slug\"/" \
  -e "s/^\( *public static let dataFolder = \)\".*\"$/\1\"$name\"/" "$file"
# Updates bring the original. A remix gets its new versions from you.
sed -i '' -e 's/^\( *public static let publicKey = \)".*"$/\1""/' Sources/WingsuitCore/Updates.swift
grep -q "name = \"$name\"" "$file" && grep -q "dev.remix.$slug" "$file" && grep -q 'publicKey = ""' Sources/WingsuitCore/Updates.swift \
  || fail "Couldn't change the name in the source."

[[ "${2:-}" != --no-build ]] || exit 0
xcode-select -p >/dev/null 2>&1 || fail "Install Apple's Command Line Tools first: xcode-select --install"
scripts/build_app.sh --release
exec scripts/install.sh
