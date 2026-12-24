#!/bin/bash
# What the built app hears: how loud each stage is, and the words. Speak while it runs, or pass a
# sentence to play through the speakers.   scripts/hear.sh [SECONDS] [SENTENCE]
source "$(dirname "$0")/lib.sh"
seconds="${1:-8}"
app="${WINGSUIT_APP:-$APP}"
[[ -d "$app" ]] || fail "no app at $app: run scripts/build_app.sh first"
out="$(mktemp "${TMPDIR:-/tmp}/wingsuit-hear.XXXXXX")"
trap 'rm -f "$out"' EXIT
# Through `open`, so the microphone permission is the app's own and not the terminal's.
open -n -g -W --stdout "$out" --stderr "$out" "$app" --args --hear "$seconds" &
waiting=$!
# Never longer than planned: a pending permission question would hang it forever.
end=$((SECONDS + 3 * ${seconds%.*} + 20))
while kill -0 "$waiting" 2>/dev/null && ((SECONDS < end)); do
  if [[ -n "${2:-}" ]]; then say -r 170 "$2"; fi
  sleep 0.8
done
if kill -0 "$waiting" 2>/dev/null; then
  pkill -f "$app/Contents/MacOS/Wingsuit --hear" || true
  echo "It hung. Is a permission question open on the screen?"
fi
cat "$out"
