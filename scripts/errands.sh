#!/bin/bash
# Ordinary errands with the real model on a Mac that only exists in scripts/errands.py. Whether they're done, whether the app asks instead,
# and how fast. Costs about a cent with the app's own Claude key.
#   scripts/errands.sh            all of them, two at a time
#   ONLY=0,3 scripts/errands.sh   some of them
source "$(dirname "$0")/lib.sh"
app="${WINGSUIT_APP:-$APP}"
[[ -d "$app" ]] || fail "no app at $app: run scripts/build_app.sh --debug first"
if [[ -n "${ONLY:-}" ]]; then exec python3 "$ROOT/scripts/errands.py" "$app"; fi
ONLY=0,2,4,6,8,10 python3 "$ROOT/scripts/errands.py" "$app" &
ONLY=1,3,5,7,9 python3 "$ROOT/scripts/errands.py" "$app" &
wait
