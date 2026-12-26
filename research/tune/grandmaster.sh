#!/bin/bash
# grandmaster.sh FROM: teaches the moves that need nothing on the screen (moves.py). First new lessons, then twice: it practises, and learns from what it got
# wrong. Every step waits for the charger, saves itself, and the same command goes on where it was. grand.log says how it's going.
cd "$(dirname "$0")/.." || exit 1
from="$1"; project="$HOME/Developer/wingsuit-integration"; models="$HOME/Library/Application Support/Wingsuit/models-research"; port=18795
export GERMAN=0.42 SUMS=0.08 LOCKED=0.02 EVERYDAY=0.3 PYTHONDONTWRITEBYTECODE=1
server=""; trap '[[ -z "$server" ]] || kill "$server" 2>/dev/null' EXIT
gguf() { PYTHONPATH="$HOME/Developer/wingsuit-local/research/llama/vendor/gguf-py" venv/bin/python work/to_gguf.py holo-4b-4bit "$1" "out/$1.lora.gguf" >/dev/null; }
learn() {  # FROM OUT LESSONS RATE
  echo "== $2 learns from $1 ($(date +%H:%M)), $(wc -l < "work/$3/train.jsonl") lessons"
  FROM="$1" LAYERS=16 SPACE=800 ROUNDS=1 RATE="$4" SHOW=100 CHECK=60 work/when_powered.sh venv/bin/python -W ignore work/train.py holo-4b-4bit "work/$3" "$2" >"$2.log" 2>&1
  grep "whole\|Error" "$2.log" | tail -3; gguf "$2" || exit 1
}
practise() {  # STATE OUT MINUTES SEED
  "$project/build/runtime/llama-server" -m "$models/Holo-Kaido-slim.gguf" --lora "out/$1.lora.gguf" --host 127.0.0.1 --port $port -c 14336 -np 4 --flash-attn on --no-webui --offline --jinja \
    --no-context-shift --cache-ram 0 --checkpoint-min-step 192 --ctx-checkpoints 4 >out/practise.log 2>&1 & server=$!
  for _ in {1..240}; do curl -s http://127.0.0.1:$port/health | grep -q ok && break; sleep 0.5; done
  echo "== $1 practises ($(date +%H:%M))"
  MOVES=0.5 work/when_powered.sh venv/bin/python work/practise.py http://127.0.0.1:$port "work/$2.jsonl" "$3" "$4" 4 </dev/null
  kill "$server"; wait "$server" 2>/dev/null; server=""
}
mixed() {  # HARD OUT SEED: the mistakes together with new lessons
  MOVES=0.45 venv/bin/python work/make_examples.py "work/$2-new" 700 "$3" | cut -c1-200
  mkdir -p "work/$2"; cat "work/$1.jsonl" "work/$2-new/train.jsonl" | venv/bin/python -c "import sys,random; l=sys.stdin.readlines(); random.Random(1).shuffle(l); sys.stdout.writelines(l)" > "work/$2/train.jsonl"; head -60 "work/$2-new/valid.jsonl" > "work/$2/valid.jsonl"
}
if [[ ! -f moves1/progress.json ]] || ! grep -q "whole" moves1.log 2>/dev/null; then
  [[ -f work/moves-a/train.jsonl ]] || MOVES=0.62 venv/bin/python work/make_examples.py work/moves-a 1700 501 | cut -c1-400
  learn "$from" moves1 moves-a 1.1e-4
fi
[[ -f work/hard-b.jsonl ]] || { practise moves1 hard-b 8 601; mixed hard-b moves-b 502; }
grep -q "whole" moves2.log 2>/dev/null || learn moves1 moves2 moves-b 8e-5
[[ -f work/hard-c.jsonl ]] || { practise moves2 hard-c 8 602; mixed hard-c moves-c 503; }
grep -q "whole" moves3.log 2>/dev/null || learn moves2 moves3 moves-c 6e-5
venv/bin/python work/average.py mean-moves moves2 moves3 && gguf mean-moves
echo "== all done ($(date +%H:%M))"
