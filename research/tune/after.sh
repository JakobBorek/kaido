#!/bin/bash
# after.sh TRAINED [normal]: turns what was learned into the file the app downloads, and lets it take both exams in the app's own engine.
# With "normal", Holo as it is takes the same exams afterwards, with the instructions and tools the app gives it.
cd "$(dirname "$0")/.." || exit 1
project="$HOME/Developer/wingsuit-integration"; models="$HOME/Library/Application Support/Wingsuit/models-research"; port=18792
mkdir -p out; server=""
trap '[[ -z "$server" ]] || kill "$server" 2>/dev/null; pkill -P $$ 2>/dev/null' EXIT
trap 'exit 143' TERM
PYTHONPATH="$HOME/Developer/wingsuit-local/research/llama/vendor/gguf-py" venv/bin/python work/to_gguf.py holo-4b-4bit "$1" out/holo-kaido-4b-1.lora.gguf || exit 1
ls -la out/holo-kaido-4b-1.lora.gguf | awk '{print $5, "bytes"}'
"$project/build/runtime/llama-server" -m "$models/Holo-Kaido-slim.gguf" --lora out/holo-kaido-4b-1.lora.gguf --host 127.0.0.1 --port $port -c 8192 -np 1 \
  --flash-attn on --no-webui --offline --jinja --no-context-shift --cache-ram 0 --checkpoint-min-step 256 --ctx-checkpoints 6 >out/server.log 2>&1 & server=$!
for _ in {1..240}; do curl -s http://127.0.0.1:$port/health | grep -q ok && break; sleep 0.5; done
for exam in 1 2; do echo "== trained, exam $exam"; EXAM=$exam LIMIT=420 SERVER=http://127.0.0.1:$port venv/bin/python "$project/research/tune/exam.py" | cut -c1-300; done
caches="$HOME/Library/Caches/dev.wingsuit.build/wingsuit-integration-452246df/swift"
kaido="$(ls -t "$caches"/debug/Wingsuit "$caches"/arm64-apple-macosx/debug/Wingsuit 2>/dev/null | head -1)"
for exam in 1 2 mixed mail chat; do echo "== the whole app with it, exam $exam"; EXAM=$exam LIMIT=600 python3 "$project/research/tune/whole.py" "$kaido" http://127.0.0.1:$port/v1 trained-holo | cut -c1-420; done
echo "== the whole app with it, 40 random tasks"; EXAM=random COUNT=40 SEED="${SEED:-1}" LIMIT=700 python3 "$project/research/tune/whole.py" "$kaido" http://127.0.0.1:$port/v1 trained-holo | cut -c1-420
[[ "$1" == round4 ]] || { echo "== big apps, everything twice"; EXAM=random COUNT=25 SEED=9 WIDE=3 PASSES=2 LIMIT=420 python3 "$project/research/tune/whole.py" "$kaido" http://127.0.0.1:$port/v1 trained-holo | grep "##"; }
SERVER=http://127.0.0.1:$port python3 "$project/research/tune/general.py" | cut -c1-260
kill "$server"; wait "$server" 2>/dev/null; server=""
if [[ "${2:-}" == normal ]]; then
  for exam in 1 2; do echo "== normal, exam $exam"; EXAM=$exam LIMIT=600 PORT=18793 venv/bin/python "$project/research/tune/exam_original.py" normal "$models/Holo-Kaido-slim.gguf" | cut -c1-260; done
fi
date +%H:%M
