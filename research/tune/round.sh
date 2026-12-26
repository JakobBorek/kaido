#!/bin/bash
# round.sh N FROM PRACTICE_MINUTES RATE: one round of the loop. FROM practises, learns from what it got wrong, and takes both exams as roundN.
cd "$(dirname "$0")/.." || exit 1
n="$1"; from="$2"; minutes="$3"; rate="$4"; project="$HOME/Developer/wingsuit-integration"; models="$HOME/Library/Application Support/Wingsuit/models-research"; port=18794
export GERMAN=0.42 SUMS=0.1 LOCKED=0.03 EVERYDAY=0.3
mkdir -p out; server=""
trap '[[ -z "$server" ]] || kill "$server" 2>/dev/null' EXIT
PYTHONPATH="$HOME/Developer/wingsuit-local/research/llama/vendor/gguf-py" venv/bin/python work/to_gguf.py holo-4b-4bit "$from" "out/$from.lora.gguf" >/dev/null || exit 1
"$project/build/runtime/llama-server" -m "$models/Holo-Kaido-slim.gguf" --lora "out/$from.lora.gguf" --host 127.0.0.1 --port $port -c 14336 -np 4 --flash-attn on --no-webui --offline --jinja \
  --no-context-shift --cache-ram 0 --checkpoint-min-step 192 --ctx-checkpoints 4 >out/practise.log 2>&1 & server=$!
for _ in {1..240}; do curl -s http://127.0.0.1:$port/health | grep -q ok && break; sleep 0.5; done
echo "== $from practises ($(date +%H:%M))"
work/when_powered.sh venv/bin/python work/practise.py http://127.0.0.1:$port "work/hard$n.jsonl" "$minutes" "$((n * 7 + 1))" 4 </dev/null
kill "$server"; wait "$server" 2>/dev/null; server=""
venv/bin/python - "$n" <<'PY'
import json, os, random, subprocess, sys
n = int(sys.argv[1]); r = random.Random(n); lines = lambda p: open(p).read().splitlines() if os.path.exists(p) else []
hard = lines(f"work/hard{n}.jsonl"); before = [l for k in range(1, n) for l in lines(f"work/hard{k}.jsonl")]; before = r.sample(before, min(len(before), len(hard) // 2))
count = max(500, int(1.1 * len(hard)))
subprocess.run([sys.executable, "work/make_examples.py", f"work/regular{n}", str(count), str(100 + n)], check=True, stdout=subprocess.DEVNULL)
out = f"work/lessons{n}"; os.makedirs(out, exist_ok=True); all = hard + before + lines(f"work/regular{n}/train.jsonl"); r.shuffle(all)
open(f"{out}/train.jsonl", "w").write("\n".join(all) + "\n"); open(f"{out}/valid.jsonl", "w").write("\n".join(lines(f"work/regular{n}/valid.jsonl")[:60]) + "\n")
print(f"{len(hard)} new mistakes, {len(before)} old ones, {len(all) - len(hard) - len(before)} others: {len(all)} lessons")
PY
rm -rf "round$n"; echo "== learns ($(date +%H:%M))"
FROM="$from" LAYERS=16 SPACE=800 ROUNDS=1 RATE="$rate" SHOW=100 CHECK=60 work/when_powered.sh venv/bin/python -W ignore work/train.py holo-4b-4bit "work/lessons$n" "round$n" >"round$n.log" 2>&1
grep "whole\|Error" "round$n.log" | tail -4; echo "== exams ($(date +%H:%M))"
work/when_powered.sh work/after.sh "round$n" 2>&1 | grep -v "^OK" ; cp out/holo-kaido-4b-1.lora.gguf "out/round$n.lora.gguf"; date +%H:%M
