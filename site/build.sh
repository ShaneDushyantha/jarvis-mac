#!/bin/bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT="$ROOT/build/site/dist"
mkdir -p "$OUT/assets"
cp "$ROOT/site/index.html" "$OUT/index.html"
cp "$ROOT/site/styles.css" "$OUT/styles.css"
cp "$ROOT/site/app.js" "$OUT/app.js"
cp "$ROOT/build/site/wall.png" "$OUT/assets/wallpaper.png"
cp "$ROOT/build/site/saver.png" "$OUT/assets/screen-saver.png"
cp "$ROOT/build/site/voice.m4a" "$OUT/assets/voice.m4a"
printf '%s\n' '/* /index.html 200' > "$OUT/_redirects"
echo "Site built at $OUT"
