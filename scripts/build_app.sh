#!/bin/bash
# Builds the app in the output folder (see lib.sh) and prints where it is.  scripts/build_app.sh [--release|--debug]
source "$(dirname "$0")/lib.sh"
configuration=release
case "${1:---release}" in
  --release) ;;
  --debug) configuration=debug ;;
  *) fail "unknown option $1" ;;
esac
cd "$ROOT"

say "Building Wingsuit ($configuration)"
scripts/build.sh --module Wingsuit -c "$configuration" --product Wingsuit
products="$(WINGSUIT_MODULE=Wingsuit swift build -c "$configuration" --scratch-path "$OUTPUT_DIR/swift/modules/Wingsuit" --show-bin-path)"

say "Assembling the bundle"
app="$APP"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Helpers"
cp "$products/Wingsuit" "$app/Contents/MacOS/Wingsuit"
# A third smaller without the names of private functions. The app doesn't need them.
strip -x "$app/Contents/MacOS/Wingsuit" 2>/dev/null
# A library notes where it was built, and with it whose Mac that was. Same length, so nothing moves.
/usr/bin/perl -pi -e 'BEGIN { $home = "$ENV{HOME}/"; $none = "/Users/" . "x" x (length($home) - 8) . "/" } s/\Q$home\E/$none/g' \
  "$app/Contents/MacOS/Wingsuit"
version="$(git describe --tags --always 2>/dev/null || echo dev)"
build="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
sed -e "s/@NAME@/$APP_NAME/" -e "s/@ID@/$APP_ID/" -e "s/@VERSION@/$(cat VERSION)/" -e "s/@BUILD@/$build/" -e "s/@REVISION@/$version/" Support/Info.plist >"$app/Contents/Info.plist"
plutil -lint -s "$app/Contents/Info.plist"
for bundle in "$products"/*.bundle; do
  [[ -e "$bundle" ]] && cp -R "$bundle" "$app/Contents/Resources/"
done
cp assets/AppIcon.icns assets/MenuBarIcon.png assets/MenuBarIcon@2x.png "$app/Contents/Resources/"
# Without it, earlier tasks are found by their words only. Made by research/meaning/build_meaning.py.
if [[ -f build/meaning/meaning.bin ]]; then cp build/meaning/meaning.bin "$app/Contents/Resources/"; fi
# Hears whether somebody is through or only thinking. Without it, the words alone decide.
cp -R Support/SmartTurn/smart_turn.mlmodelc "$app/Contents/Resources/"
[[ -f config/models.lock ]] && cp config/models.lock "$app/Contents/Resources/"
[[ -d Support/Trainer ]] && cp -R Support/Trainer "$app/Contents/Resources/Trainer"
cp -R Support/Licenses "$app/Contents/Resources/Licenses"
# Local model runtimes, staged by the LocalProvider scripts.
if [[ -d build/runtime ]]; then
  cp -R build/runtime/. "$app/Contents/Helpers/"
fi

# Holds the keys. It's signed already and must stay as it is, down to the last byte.
mkdir -p "$app/Contents/XPCServices"
ditto "$(scripts/keeper.sh)" "$app/Contents/XPCServices/Keeper.xpc"

say "Signing"
while IFS= read -r binary; do
  file "$binary" | grep -q 'Mach-O' && scripts/sign.sh "$binary" Support/Helper.entitlements
done < <(find "$app/Contents/Helpers" -type f)
scripts/sign.sh "$app" Support/Wingsuit.entitlements
say "Built $app"
