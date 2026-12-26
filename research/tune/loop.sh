#!/bin/bash
# loop.sh FROM: rounds of practising, learning and exams, one after the other. Each goes on from the one before. loop.log says how it's going.
cd "$(dirname "$0")/.." || exit 1
from="$1"; n=0
while read -r minutes rate; do
  n=$((n + 1)); echo "######## round $n, from $from, $(date +%H:%M)"
  work/round.sh "$n" "$from" "$minutes" "$rate" </dev/null || { echo "round $n broke off"; exit 1; }
  [[ -f "round$n/progress.json" ]] || { echo "round $n has learned nothing"; exit 1; }
  from="round$n"
done <<PLAN
16 1.2e-4
14 1e-4
12 8e-5
12 6e-5
PLAN
echo "######## all rounds done, $(date +%H:%M)"
