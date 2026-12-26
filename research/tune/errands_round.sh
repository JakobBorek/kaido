#!/bin/bash
# errands_round.sh FROM: what's new in 1.8 (errands.py: files, texts, the calendar, software) on top of the trained moves. New lessons, then it practises and
# learns from what it got wrong. The same command goes on where it was. errands.log says how it's going.
cd "$(dirname "$0")/.." || exit 1
from="$1"; project="$HOME/Developer/wingsuit-integration"; models="$HOME/Library/Application Support/Wingsuit/models-research"; port=18796
export GERMAN=0.42 SUMS=0.08 LOCKED=0.02 EVERYDAY=0.3 PYTHONDONTWRITEBYTECODE=1 ERRANDS=0.62
server=""; trap '[[ -z "$server" ]] || kill "$server" 2>/dev/null' EXIT
gguf() { PYTHONPATH="$HOME/Developer/wingsuit-local/research/llama/vendor/gguf-py" venv/bin/python work/to_gguf.py holo-4b-4bit "$1" "out/$1.lora.gguf" >/dev/null; }
learn() {  # FROM OUT LESSONS RATE
  echo "== $2 learns from $1 ($(date +%H:%M)), $(wc -l < "work/$3/train.jsonl") lessons"
  FROM="$1" LAYERS=16 SPACE=800 ROUNDS=1 RATE="$4" SHOW=100 CHECK=60 work/when_powered.sh venv/bin/python -W ignore work/train.py holo-4b-4bit "work/$3" "$2" >"$2.log" 2>&1
  grep "whole\|Error" "$2.log" | tail -3; gguf "$2" || exit 1
}
practise() {  # STATE OUT MINUTES SEED
  "$project/build/runtime/llama-server" -m "$models/Holo-Kaido-slim.gguf" --lora "out/$1.lora.gguf" --host 127.0.0.1 --port $port -c 14336 -np 4 --flash-attn on --no-webui --offline --jinja \
    --no-context-shift --cache-ram 0 --checkpoint-min-step 192 --ctx-checkpoints 4 >out/practise4.log 2>&1 & server=$!
  for _ in {1..240}; do curl -s http://127.0.0.1:$port/health | grep -q ok && break; sleep 0.5; done
  echo "== $1 practises ($(date +%H:%M))"
  MOVES=0.75 work/when_powered.sh venv/bin/python work/practise.py http://127.0.0.1:$port "work/$2.jsonl" "$3" "$4" 4 </dev/null
  kill "$server"; wait "$server" 2>/dev/null; server=""
}
[[ -f work/moves-d/train.jsonl ]] || MOVES=0.8 venv/bin/python work/make_examples.py work/moves-d 950 504 | cut -c1-400
grep -q "whole answers right at the end" moves4.log 2>/dev/null || learn "$from" moves4 moves-d 8e-5
[[ "$2" == "once" ]] && { echo "== first part done ($(date +%H:%M))"; exit; }
[[ -f work/hard-e.jsonl ]] || practise moves4 hard-e 8 604
if [[ ! -f work/moves-e/train.jsonl ]]; then
  MOVES=0.6 venv/bin/python work/make_examples.py work/moves-e-new 520 505 | cut -c1-200
  mkdir -p work/moves-e; cat work/hard-e.jsonl work/moves-e-new/train.jsonl | venv/bin/python -c "import sys,random; l=sys.stdin.readlines(); random.Random(1).shuffle(l); sys.stdout.writelines(l)" > work/moves-e/train.jsonl; head -60 work/moves-e-new/valid.jsonl > work/moves-e/valid.jsonl
fi
grep -q "whole answers right at the end" moves5.log 2>/dev/null || learn moves4 moves5 moves-e 5e-5
venv/bin/python work/average.py mean-errands moves4 moves5 && gguf mean-errands
echo "== errands done ($(date +%H:%M))"
