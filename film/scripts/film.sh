#!/bin/bash
# Puts pictures, words and sound together, about a minute: film/out/film.mp4 (for posting) and the website's film.mp4, poster and share picture.
set -euo pipefail
cd "$(dirname "$0")/.."
python=~/Library/Caches/kaido-film/kokoro/venv/bin/python
"$python" scripts/sound.py public/sfx/film.wav
browser=$(find node_modules/.remotion ~/Library/Caches/ms-playwright -name 'chrome-headless-shell' -type f 2>/dev/null | head -1 || true)
# The bundle keeps its own copy of the pictures.
npx remotion bundle src/index.ts --out-dir out/bundle > out/logs/film.log 2>&1
npx remotion render out/bundle Film out/film.mp4 --codec h264 --crf 15 --concurrency 6 --image-format jpeg --jpeg-quality 96 --audio-bitrate 256k --overwrite \
  ${browser:+--browser-executable "$browser"} >> out/logs/film.log 2>&1 || { tail -5 out/logs/film.log; exit 1; }
assets=../site/assets
ffmpeg -v error -y -i out/film.mp4 -c:v libx264 -preset slow -crf 21 -pix_fmt yuv420p -colorspace bt709 -color_primaries bt709 -color_trc bt709 \
  -c:a aac -b:a 192k -movflags +faststart $assets/film.mp4
# The whole laptop, before anything is said, for the player and for links.
ffmpeg -v error -y -i public/mac/launch/0036.jpg -q:v 3 $assets/poster.jpg
ffmpeg -v error -y -i public/mac/launch/0036.jpg -vf "scale=1200:-1,crop=1200:630:0:20" -q:v 3 $assets/share.jpg
# The same sky without words, for the end of the page.
ffmpeg -v error -y -i public/mac/launch/0960.jpg -vf "scale=1920:-1" -q:v 4 $assets/sky.jpg
echo "film finished $(date +%T) $(ffprobe -v error -show_entries format=duration,size -of csv=p=0 $assets/film.mp4)"
