#!/bin/bash
# Prints where the program is that keeps the app's keys (Support/Keeper), signed like the app:  scripts/keeper.sh
# It has to stay the same forever, or macOS asks for the Mac's password again. So the one in Support/Keeper is taken as it is. Whoever builds with another
# certificate gets one of their own, which is made once and kept beside the build.
source "$(dirname "$0")/lib.sh"
cd "$ROOT"
leaf() { local d; d="$(mktemp -d)"; (cd "$d" && codesign -d --extract-certificates "$1" 2>/dev/null && [[ -s codesign0 ]] && shasum codesign0 | cut -c1-40); }
make() {
  local place="$1" work; work="$(mktemp -d "${TMPDIR:-/tmp}/keeper.XXXXXX")"
  mkdir -p "$place/Contents/MacOS"
  cp Support/Keeper/Keeper.swift "$work/main.swift"
  # From a folder with a neutral name, so that nobody's name gets into it.
  (cd "$work" && xcrun swiftc -swift-version 5 -Osize -target arm64-apple-macosx26.0 -module-name Keeper main.swift -o Keeper 2>/dev/null)
  strip -x "$work/Keeper"
  cp "$work/Keeper" "$place/Contents/MacOS/Keeper"
  cat >"$place/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$APP_ID.keeper</string>
<key>CFBundleName</key><string>Keeper</string>
<key>CFBundleExecutable</key><string>Keeper</string>
<key>CFBundlePackageType</key><string>XPC!</string>
<key>CFBundleShortVersionString</key><string>1</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>XPCService</key><dict><key>ServiceType</key><string>Application</string><key>JoinExistingSession</key><true/></dict>
</dict></plist>
P
  scripts/sign.sh "$place" "" "$APP_ID.keeper" >/dev/null 2>&1
}
known=Support/Keeper/Keeper.xpc
# Signed by whoever signs this build?
probe="$CACHE_DIR/keeper-probe"
mkdir -p "$CACHE_DIR"; cp /usr/bin/true "$probe" 2>/dev/null; scripts/sign.sh "$probe" >/dev/null 2>&1
mine="$(leaf "$probe")"
if [[ -d "$known" ]]; then
  if [[ -n "$mine" && "$(leaf "$known")" == "$mine" ]] && grep -q "<string>$APP_ID.keeper</string>" "$known/Contents/Info.plist"; then echo "$ROOT/$known"; exit 0; fi
fi
own="$CACHE_DIR/keepers/$APP_ID-${mine:-none}/Keeper.xpc"
[[ -d "$own" ]] || make "$own"
echo "$own"
