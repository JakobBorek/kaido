#!/bin/bash
# Renders the film's pictures, about fifteen minutes: film/scripts/render.sh [FROM TO]
# In pieces of 55 pictures, two at a time; pieces that are there already are left out. On battery it waits, because it would empty it.
# Each piece twice: clean, and quickly once more for the edges (D-102). Then both are joined into film/public/mac.
set -euo pipefail
cd "$(dirname "$0")/../.."
export blender=/Applications/Blender.app/Contents/MacOS/Blender logs=film/out/logs; mkdir -p "$logs"
from="${1:-1}"; to="${2:-$(python3 -c 'import json; print(json.load(open("film/src/film.json"))["length"])')}"
until pmset -g batt | grep -q "AC Power"; do sleep 10; done
one() {
  read -r a b <<<"$1"; blur=(); ((b < 640 || a > 850)) || blur=(--blur)
  "$blender" -b -P film/scripts/macbook.py -- launch film/out/clean --samples 8 --frames "$a" "$b" ${blur[@]+"${blur[@]}"} > "$logs/clean-$a.log" 2>&1
  "$blender" -b -P film/scripts/macbook.py -- launch film/out/edges --samples 8 --edges --frames "$a" "$b" ${blur[@]+"${blur[@]}"} > "$logs/edges-$a.log" 2>&1
  echo "$a–$b $(date +%T)"
}
export -f one
for ((a = from; a <= to; a += 55)); do
  b=$((a + 54 < to ? a + 54 : to)); there=1
  for ((n = a; n <= b; n++)); do [[ -s "film/out/edges/launch/$(printf %04d $n).jpg" ]] || { there=""; break; }; done
  [[ -n "$there" ]] || echo "$a $b"
done | xargs -P 2 -I{} bash -c 'one "{}"'
"$blender" -b -P film/scripts/macbook.py -- launch film/out/corners --corners > "$logs/corners.log" 2>&1
python3 film/scripts/edges.py film/out/clean film/out/edges film/out/corners film/public/mac
