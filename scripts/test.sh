#!/bin/bash
# Builds and runs tests.
#   scripts/test.sh                                  every test
#   scripts/test.sh --module Perception              one module's tests
#   scripts/test.sh --module Core --filter Geometry  anything else goes to `swift test`
# WINGSUIT_LIVE_TESTS=1 adds tests that open windows, capture the screen or post real events.
source "$(dirname "$0")/lib.sh"
parse_common "$@"
cd "$ROOT"
flags=()
while IFS= read -r flag; do flags+=("$flag"); done < <(testing_flags)
# Tests never touch the user's own Wingsuit data.
if [[ -z "${WINGSUIT_HOME:-}" ]]; then
  WINGSUIT_HOME="$(mktemp -d "${TMPDIR:-/tmp}/wingsuit-tests.XXXXXX")"
  export WINGSUIT_HOME
  WINGSUIT_TEST_HOME="$WINGSUIT_HOME"
fi
# A test process that dies early can still exit with 0. Only the closing summary proves a full run.
output="$(mktemp "${TMPDIR:-/tmp}/wingsuit-test-output.XXXXXX")"
trap 'rm -rf "$output" "${WINGSUIT_TEST_HOME:-}"' EXIT
status=0
runner=with_build_slot
if [[ "${WINGSUIT_TIMING_TESTS:-0}" == 1 ]]; then runner=with_quiet_machine; fi
"$runner" swift test -j "$BUILD_JOBS" --scratch-path "$SCRATCH" --disable-xctest \
  --enable-swift-testing ${flags[@]+"${flags[@]}"} ${REST[@]+"${REST[@]}"} 2>&1 | tee "$output" || status=$?
grep -qE 'Test run with [0-9]+ tests?' "$output" || fail "the tests stopped before the end: no summary was printed"
exit "$status"
