#!/bin/bash
# Talks to the real model on the practice window, one sentence after the other. Uses the app's own Claude key and
# costs a few cents. Nothing outside the practice window can be touched.
#   scripts/talk.sh "Write to Anna that I'm late" "click send"
#   scripts/talk.sh "Write a long letter to Anna" "@2 Kaido, press Count instead"   said two seconds into the first one
source "$(dirname "$0")/lib.sh"
app="${WINGSUIT_APP:-$APP}"
[[ -d "$app" ]] || fail "no app at $app: run scripts/build_app.sh first"
out="$(mktemp "${TMPDIR:-/tmp}/wingsuit-talk.XXXXXX")"
trap 'rm -f "$out"' EXIT
# Through `open`, so the app is its own and may read its key.
open -n -g -W --stdout "$out" --stderr "$out" "$app" --args --talk "$@" &
waiting=$!
end=$((SECONDS + 100 * $# + 10))
# Shown as it happens: if something hangs, the last line says where.
tail -n +1 -f "$out" &
showing=$!
while kill -0 "$waiting" 2>/dev/null && ((SECONDS < end)); do sleep 0.5; done
if kill -0 "$waiting" 2>/dev/null; then
  pkill -f "$app/Contents/MacOS/Wingsuit --talk" || true
  echo "It took too long and was ended."
fi
sleep 0.3
kill "$showing" 2>/dev/null || true
