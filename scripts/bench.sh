#!/bin/bash
# Runs wingsuit-bench in release mode on a quiet machine. Arguments go to the bench.
source "$(dirname "$0")/lib.sh"
cd "$ROOT"
parse_common --module wingsuit-bench
scripts/build.sh --module wingsuit-bench -c release --product wingsuit-bench
products="$(swift build -c release --scratch-path "$SCRATCH" --show-bin-path)"
export WINGSUIT_BENCH_REVISION="$(git describe --always --dirty 2>/dev/null || echo unversioned)"
with_quiet_machine "$products/wingsuit-bench" "$@"
