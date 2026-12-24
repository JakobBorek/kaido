#!/bin/bash
# Runs a command while nothing else builds or benchmarks: scripts/quiet.sh CMD…
# For timings and for anything that loads a model. Works from any shell, unlike sourcing lib.sh.
source "$(dirname "$0")/lib.sh"
[[ $# -gt 0 ]] || fail "usage: scripts/quiet.sh CMD…"
with_quiet_machine "$@"
