#!/bin/bash
# Builds the app, tries it with its own data, then replaces the copy the user is running. Only the lead
# runs this. If the user is in Wingsuit right now, it changes nothing.
source "$(dirname "$0")/lib.sh"
cd "$ROOT"
current="$APP"
binary="$current/Contents/MacOS/Wingsuit"
export WINGSUIT_OUTPUT_DIR="$CACHE_DIR/next"
new="$WINGSUIT_OUTPUT_DIR/$APP_NAME.app"
scripts/build_app.sh
codesign --verify --strict "$new"

trial="$(mktemp -d "${TMPDIR:-/tmp}/wingsuit-trial.XXXXXX")"
WINGSUIT_HOME="$trial" "$new/Contents/MacOS/Wingsuit" >"$trial/run.log" 2>&1 &
pid=$!
sleep 6
if ! kill -0 "$pid" 2>/dev/null; then
  echo "The new build ended by itself:"
  tail -5 "$trial/run.log"
  exit 1
fi
kill -TERM "$pid"
wait "$pid" 2>/dev/null || true

if lsappinfo info -only name "$(lsappinfo front)" 2>/dev/null | grep -qE '"('"$APP_NAME"'|Wingsuit)"'; then
  echo "The user is in Wingsuit right now. Nothing was replaced."
  exit 0
fi
pkill -TERM -f "$binary" || true
for _ in $(seq 1 40); do pgrep -f "$binary" >/dev/null || break; sleep 0.2; done
rm -rf "$current"
ditto "$new" "$current"
open -g "$current"
sleep 2
echo "Running: $("$binary" --version), pid $(pgrep -f "$binary" | head -1)"
