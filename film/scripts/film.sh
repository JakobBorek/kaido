#!/bin/bash
# Puts pictures, words and sound together, about a minute: film/out/film.mp4, and web.mp4 for the website.
set -euo pipefail
cd "$(dirname "$0")/.."
browser=$(find node_modules/.remotion ~/Library/Caches/ms-playwright -name 'chrome-headless-shell' -type f 2>/dev/null | head -1)
# The bundle keeps its own copy of the pictures.
npx remotion bundle src/index.ts --out-dir out/bundle > out/logs/film.log 2>&1
npx remotion render out/bundle Film out/film.mp4 --codec h264 --crf 16 --concurrency 6 --image-format jpeg --jpeg-quality 95 --overwrite \
  ${browser:+--browser-executable "$browser"} >> out/logs/film.log 2>&1 || { tail -5 out/logs/film.log; exit 1; }
ffmpeg -v error -y -i out/film.mp4 -c:v libx264 -preset slow -crf 22 -pix_fmt yuv420p -colorspace bt709 -color_primaries bt709 -color_trc bt709 \
  -c:a aac -b:a 192k -movflags +faststart out/web.mp4
echo "film finished $(date +%T) $(ffprobe -v error -show_entries format=duration,size -of csv=p=0 out/web.mp4)"
