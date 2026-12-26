#!/bin/bash
# Shared helpers. Source this file; don't run it.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# Where the maintainer's repository lies, iCloud takes old files off the Mac, and Git waits for them for ever. A copy of its objects helps.
objects="$HOME/Library/Application Support/Kaido Build/objects.git/objects"
[[ -n "${GIT_ALTERNATE_OBJECT_DIRECTORIES:-}" || ! -d "$objects" ]] || export GIT_ALTERNATE_OBJECT_DIRECTORIES="$objects"
# Build output lives outside the project. In a folder that iCloud syncs, such as the Desktop, it would be
# uploaded, and the markers iCloud adds make signing fail. Each checkout has its own folder.
CACHE_DIR="$HOME/Library/Caches/dev.wingsuit.build"
OUTPUT_DIR="${WINGSUIT_OUTPUT_DIR:-$CACHE_DIR/$(basename "$ROOT")-$(shasum <<<"$ROOT" | cut -c1-8)}"
# The one place the name is written down.
APP_NAME="$(sed -n 's/^ *public static let name = "\(.*\)"$/\1/p' "$ROOT/Sources/WingsuitCore/Environment.swift")"
APP_ID="$(sed -n 's/^ *public static let bundleID = "\(.*\)"$/\1/p' "$ROOT/Sources/WingsuitCore/Environment.swift")"
APP="$OUTPUT_DIR/$APP_NAME.app"
LOCK_DIR="${WINGSUIT_LOCK_DIR:-$HOME/Library/Caches/dev.wingsuit.build/locks}"
# Many agents build at once in separate worktrees. Three builds of four jobs each is what a 16 GB
# M1 Pro takes without swapping.
BUILD_SLOTS="${WINGSUIT_BUILD_SLOTS:-3}"
BUILD_JOBS="${WINGSUIT_BUILD_JOBS:-4}"
mkdir -p "$LOCK_DIR" "$OUTPUT_DIR"

say() { printf '\033[1m==> %s\033[0m\n' "$*" >&2; }
fail() { printf '\033[31merror: %s\033[0m\n' "$*" >&2; exit 1; }

# with_build_slot CMD…  Runs CMD while holding one of the machine-wide build slots. The kernel drops
# the lock when the process ends, so a killed build never leaves one behind. Don't nest.
with_build_slot() {
  local slot status
  while true; do
    for ((slot = 1; slot <= BUILD_SLOTS; slot++)); do
      status=0
      lockf -s -k -t 0 "$LOCK_DIR/build-$slot" "$@" || status=$?
      # 75 means the slot was taken.
      if [[ $status -ne 75 ]]; then return "$status"; fi
    done
    sleep 1
  done
}

# with_quiet_machine CMD…  Waits until no build and no other benchmark runs, then keeps it that way
# while CMD runs. Use it for every timing and for anything that loads a local model.
with_quiet_machine() {
  local wrapped=("$@") slot
  for ((slot = BUILD_SLOTS; slot >= 1; slot--)); do
    wrapped=(lockf -k "$LOCK_DIR/build-$slot" "${wrapped[@]}")
  done
  lockf -k "$LOCK_DIR/bench" "${wrapped[@]}"
}

# Flags Swift Testing needs with the Command Line Tools, where SwiftPM doesn't find it by itself.
testing_flags() {
  local tools=/Library/Developer/CommandLineTools
  [[ "$(xcode-select -p)" == "$tools" ]] || return 0
  local frameworks="$tools/Library/Developer/Frameworks" libraries="$tools/Library/Developer/usr/lib"
  printf '%s\n' -Xswiftc -F -Xswiftc "$frameworks" -Xlinker -F -Xlinker "$frameworks" \
    -Xlinker -rpath -Xlinker "$frameworks" -Xlinker -rpath -Xlinker "$libraries" \
    -Xswiftc -plugin-path -Xswiftc "$tools/usr/lib/swift/host/plugins/testing"
}

# Reads the options build.sh, test.sh and check.sh share. Sets MODULE, SCRATCH and REST.
parse_common() {
  MODULE=""; REST=()
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --module) MODULE="${2:?--module needs a name}"; shift 2 ;;
      *) REST+=("$1"); shift ;;
    esac
  done
  SCRATCH="$OUTPUT_DIR/swift"
  if [[ -n "$MODULE" ]]; then
    export WINGSUIT_MODULE="$MODULE"
    # Each selection gets its own build folder, so switching never rebuilds everything.
    SCRATCH="$OUTPUT_DIR/swift/modules/${MODULE//,/+}"
  else
    unset WINGSUIT_MODULE
  fi
}
