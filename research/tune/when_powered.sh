#!/bin/bash
# when_powered.sh COMMAND…: runs it only while a charger of 30 W or more is connected. On battery it's asked to stop, and started again once
# there's power. train.py saves itself then and goes on where it was.
powered() {
  pmset -g batt | grep -q "AC Power" || return 1
  local watts; watts="$(pmset -g ac | awk '/Wattage/ {gsub(/[^0-9]/, "", $3); print $3}')"
  ((${watts:-0} >= 30))
}
while :; do
  powered || echo "$(date +%H:%M) waiting for the charger"
  until powered; do sleep 15; done
  "$@" & pid=$!
  caffeinate -i -w "$pid" &
  stopped=""
  while kill -0 "$pid" 2>/dev/null; do
    if [[ -z "$stopped" ]] && ! powered; then echo "$(date +%H:%M) on battery"; stopped=1; kill -TERM "$pid"; fi
    sleep 5
  done
  wait "$pid"; code=$?
  [[ -n "$stopped" ]] || exit "$code"
done
