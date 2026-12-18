#!/bin/bash
# Downloads the Kokoro voice model into assets/voices/ (too large for git) and checks it.
set -euo pipefail
cd "$(dirname "$0")/.."
BASE=https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0
mkdir -p assets/voices
fetch() {
  local name=$1 sha=$2 dest="assets/voices/$1"
  if [[ -f "$dest" ]] && [[ "$(shasum -a 256 "$dest" | cut -d' ' -f1)" == "$sha" ]]; then
    echo "✓ $name already present"; return
  fi
  echo "Downloading $name…"
  curl -fL --progress-bar -o "$dest.part" "$BASE/$name"
  if [[ "$(shasum -a 256 "$dest.part" | cut -d' ' -f1)" != "$sha" ]]; then
    rm -f "$dest.part"; echo "✗ $name failed its checksum. Try again." >&2; exit 1
  fi
  mv "$dest.part" "$dest"; echo "✓ $name"
}
fetch kokoro-v1.0.onnx 7d5df8ecf7d4b1878015a32686053fd0eebe2bc377234608764cc0ef3636a6c5
fetch voices-v1.0.bin  bca610b8308e8d99f32e6fe4197e7ec01679264efed0cac9140fe9c29f1fbf7d
echo "Voice model ready. Now run Build JARVIS.command."
