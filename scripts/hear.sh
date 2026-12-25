#!/bin/bash
# What the built app hears: how loud each stage is, and the words. Speak while it runs, or pass a
# sentence to play through the speakers.   scripts/hear.sh [SECONDS] [SENTENCE]
#   scripts/hear.sh --call [SOUND FILE]   how loud it is while another copy makes a pretend call
source "$(dirname "$0")/lib.sh"
seconds="${1:-8}"
[[ "$seconds" != --call ]] || seconds=18
app="${WINGSUIT_APP:-$APP}"
[[ -d "$app" ]] || fail "no app at $app: run scripts/build_app.sh first"
out="$(mktemp "${TMPDIR:-/tmp}/wingsuit-hear.XXXXXX")"
trap 'rm -f "$out"' EXIT
if [[ "${1:-}" == --call ]]; then
  open -n -g -W --stdout "$out" --stderr "$out" "$app" --args --hear-call &
  waiting=$!
  sleep 3
  [[ -z "${2:-}" ]] || afplay "$2"
  open -n -g "$app" --args --hear-call other
  sleep 4
  # The call turns other sound down, so this makes up for it.
  [[ -z "${2:-}" ]] || afplay -v 2.5 "$2"
  end=$((SECONDS + 20))
  while kill -0 "$waiting" 2>/dev/null && ((SECONDS < end)); do sleep 0.5; done
  if kill -0 "$waiting" 2>/dev/null; then pkill -f "$app/Contents/MacOS/Wingsuit --hear-call" || true; fi
  cat "$out"
  exit 0
fi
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
