#!/bin/bash
# Builds everything, or just one module and what it needs.
#   scripts/build.sh                      whole package, debug
#   scripts/build.sh --module Perception  one module (comma-separate several)
#   scripts/build.sh -c release …         anything else goes to `swift build`
source "$(dirname "$0")/lib.sh"
parse_common "$@"
cd "$ROOT"
with_build_slot swift build -j "$BUILD_JOBS" --scratch-path "$SCRATCH" ${REST[@]+"${REST[@]}"}
