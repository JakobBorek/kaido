#!/bin/bash
# Shows every screen of the app in front of everything, for the user to judge.
#   scripts/design_review.sh [--scene PREFIX]      the answers go to build/design-review.md
source "$(dirname "$0")/lib.sh"
cd "$ROOT"
export WINGSUIT_MODULE=ShellUI,SetupUI,OverlayA
SCRATCH="$OUTPUT_DIR/swift/modules/ShellUI+SetupUI+OverlayA"
scripts/build.sh --module "$WINGSUIT_MODULE" --product wingsuit-gallery
products="$(swift build --scratch-path "$SCRATCH" --show-bin-path)"
[[ "${1:-}" == --build-only ]] && { say "Ready: $products/wingsuit-gallery --review"; exit 0; }
"$products/wingsuit-gallery" --review "$@"
say "Answers: $ROOT/build/design-review.md"
