#!/bin/bash
# Runs CMD, but ends the local model when the Mac loses its charger or the battery gets low.
#   research/llama/guarded.sh CMD…
( while sleep 4; do
    level="$(pmset -g batt | grep -oE '[0-9]+%' | tr -d %)"
    if ! ioreg -rn AppleSmartBattery | grep -q '"ExternalConnected" = Yes' && [[ "$level" -lt 30 ]] ||
      [[ "$level" -lt 5 ]]; then
      echo "stopped for lack of power at $level %"
      pkill -f "$(cd "$(dirname "$0")/../.." && pwd)/.*/llama-server"
      exit
    fi
  done ) &
guard=$!
trap 'kill $guard 2>/dev/null' EXIT
"$@"
