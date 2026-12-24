#!/bin/bash
# WINGSUIT_LIVE_TESTS=1 scripts/test_fixture.sh [path/to/the app]
# Checks the signed app's own event loop. Never posts through the system event tap.
source "$(dirname "$0")/lib.sh"
[[ "${WINGSUIT_LIVE_TESTS:-}" == 1 ]] || fail "Set WINGSUIT_LIVE_TESTS=1 to run window tests."
[[ $# -le 1 ]] || fail "Expected at most one path to $APP_NAME.app."
if [[ $# == 0 ]]; then
  # Don't replace a running preview or the bundle used by install.sh.
  export WINGSUIT_OUTPUT_DIR="$OUTPUT_DIR/fixture-release"
  "$ROOT/scripts/build_app.sh" --release
  app="$WINGSUIT_OUTPUT_DIR/$APP_NAME.app"
else
  app="$1"
fi
codesign --verify --strict "$app"
python3 - "$app/Contents/MacOS/Wingsuit" <<'PY'
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

exe = Path(sys.argv[1]).resolve(strict=True)
for run in range(1, 4):
    with tempfile.TemporaryDirectory(prefix="wingsuit-fixture-") as home:
        env = dict(os.environ, WINGSUIT_HOME=home)
        result = subprocess.run([exe, "--self-test"], env=env, timeout=100, text=True,
                                stdout=subprocess.PIPE)
        if result.returncode:
            sys.stdout.write(result.stdout)
            sys.exit(f"Practice run {run} exited with {result.returncode}")
        report = json.loads((Path(home) / "logs/fixture-results.json").read_text())
        passed = report["passed"]
        if (report["mode"] != "in-process" or report["systemInputTested"] is not False
                or report["failures"] or len(set(passed)) != len(passed) or len(passed) < 32):
            sys.exit(f"Incomplete or invalid practice run {run}: {report}")
        # Keep transitions from an active editor to a fresh task under test.
        pairs = set(zip(passed, passed[1:]))
        if not {("form", "select"), ("draft", "send")} <= pairs:
            sys.exit("Missing editor reset cases")
        print(f"Signed practice run {run}/3 passed all {len(passed)} tasks", flush=True)
PY
