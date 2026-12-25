#!/bin/bash
# The comparison in docs/progress/local.md. Each block holds the quiet machine for under three minutes.
#   research/llama/compare.sh SIZE WIDTH SCENES [server options]      SIZE is 2B, 4B or 8B
cd "$(dirname "$0")/../.."
size="$1"; width="$2"; scenes="$3"; shift 3
models="$HOME/Library/Application Support/Wingsuit/models-research"
scripts/quiet.sh research/llama/.venv/bin/python -u research/llama/measure.py --name "$size" \
  --weights "$models/GUI-Owl-1.5-$size-Instruct.Q4_K_M.gguf" \
  --mmproj "$models/GUI-Owl-1.5-$size-Instruct.mmproj-f16.gguf" --width "$width" --scenes "$scenes" \
  --out "build/results/$size-$width-$scenes${TAG:+-$TAG}.json" -- "$@"
