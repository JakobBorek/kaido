#!/bin/bash
# compare.sh STATE STATE …: the same tasks for several trained states, each alone on the graphics chip. TASKS=40 for each of four pupils.
cd "$(dirname "$0")/.." || exit 1
project="$HOME/Developer/wingsuit-integration"; models="$HOME/Library/Application Support/Wingsuit/models-research"; port=18797
export GERMAN=0.42 SUMS=0.08 LOCKED=0.02 EVERYDAY=0.3 TASKS="${TASKS:-40}"
for state in "$@"; do
  PYTHONPATH="$HOME/Developer/wingsuit-local/research/llama/vendor/gguf-py" venv/bin/python work/to_gguf.py holo-4b-4bit "$state" "out/$state.lora.gguf" >/dev/null || exit 1
  "$project/build/runtime/llama-server" -m "$models/Holo-Kaido-slim.gguf" --lora "out/$state.lora.gguf" --host 127.0.0.1 --port $port -c 14336 -np 4 --flash-attn on --no-webui --offline --jinja \
    --no-context-shift --cache-ram 0 --checkpoint-min-step 192 --ctx-checkpoints 4 >out/compare.log 2>&1 & server=$!
  for _ in {1..240}; do curl -s http://127.0.0.1:$port/health | grep -q ok && break; sleep 0.5; done
  echo "== $state ($(date +%H:%M))"
  venv/bin/python work/practise.py http://127.0.0.1:$port "out/compare-$state.jsonl" 1 4711 4 </dev/null | grep -v "^   -"
  kill "$server"; wait "$server" 2>/dev/null
done
date +%H:%M
