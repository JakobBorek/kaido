#!/bin/bash
# Renders the whole film, about half an hour: film/scripts/render.sh [SHOT…]
# Two scenes at a time. Without power from the wall it waits, because it would empty the battery. Scenes that are named are made anew, the
# others stay as they are. Pictures → edges → joined → Remotion → film/out/film.mp4 and web.mp4.
set -euo pipefail
cd "$(dirname "$0")/../.."
blender=/Applications/Blender.app/Contents/MacOS/Blender
python=~/Library/Caches/kaido-film/kokoro/venv/bin/python
logs=film/out/logs; mkdir -p $logs
shots=("$@"); [[ $# -gt 0 ]] || shots=(dinner rocket maths export end close keys)
until pmset -g batt | grep -q "AC Power"; do sleep 15; done
echo "begins $(date +%T)"
one() {
  while pmset -g batt | grep -q "Battery Power"; do sleep 15; done
  "$blender" -b -P film/scripts/macbook.py -- "$1" film/out/clean --samples 8 > "$logs/$1.log" 2>&1
  "$blender" -b -P film/scripts/macbook.py -- "$1" film/out/edges --samples 8 --edges > "$logs/$1-edges.log" 2>&1
  "$blender" -b -P film/scripts/macbook.py -- "$1" film/out/corners --corners > "$logs/$1-corners.log" 2>&1
  echo "$1 $(ls "film/out/clean/$1" | wc -l) $(ls "film/out/edges/$1" | wc -l) $(date +%T)"
}
export -f one; export blender logs
for shot in "${shots[@]}"; do rm -rf "film/out/clean/$shot" "film/out/edges/$shot" "film/public/mac/$shot"; done
printf '%s\n' "${shots[@]}" | xargs -P 2 -I{} bash -c 'one {}'
"$python" - <<'PY'
import json, pathlib
shots = json.loads(pathlib.Path("film/src/shots.json").read_text()); names = list(shots)
for kind in ("clean", "edges"):
    for name, shot in shots.items():
        wanted = shot["length"] + (0 if name == names[-1] else 8); there = len(list(pathlib.Path(f"film/out/{kind}/{name}").glob("*.jpg")))
        assert there >= wanted, f"{kind} {name}: only {there} of {wanted} pictures"
PY
python3 film/scripts/edges.py film/out/clean film/out/edges film/out/corners film/public/mac
film/scripts/film.sh
