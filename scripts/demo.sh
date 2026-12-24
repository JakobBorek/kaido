#!/bin/bash
# Shows Wingsuit working on its practice window: real bar, task loop and approval card, with a stand-in
# for the model. It can't touch anything outside that window. Close the practice window to end.
source "$(dirname "$0")/lib.sh"
cd "$ROOT"
parse_common --module wingsuit-bench
scripts/build.sh --module wingsuit-bench -c release --product wingsuit-bench
products="$(swift build -c release --scratch-path "$SCRATCH" --show-bin-path)"
WINGSUIT_HOME="${WINGSUIT_HOME:-$(mktemp -d "${TMPDIR:-/tmp}/wingsuit-demo.XXXXXX")}"
export WINGSUIT_HOME
# The log says how the approval was given. It holds no screen contents.
"$products/wingsuit-bench" demo | tee "$OUTPUT_DIR/demo.log"
