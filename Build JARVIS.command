#!/bin/bash
# Double-click to build JARVIS.app and the installer disk image.
# Output: dist/JARVIS-<version>.dmg   Log: build/build.log
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' src/Info.plist)"
BUILD="$ROOT/build"
CACHE="$ROOT/.cache"
APP="$BUILD/stage/JARVIS.app"
DIST="$ROOT/dist"
DMG="$DIST/JARVIS-$VERSION.dmg"
VOLUME="Install JARVIS"

mkdir -p "$BUILD" "$CACHE" "$DIST"
: > "$BUILD/build.log"
exec > >(tee -a "$BUILD/build.log") 2>&1

step() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
fail() { printf '\n\033[1;31mBUILD FAILED: %s\033[0m\n' "$*"; echo "BUILD FAILED: $*" >> "$BUILD/build.log"; exit 1; }
trap 'status=$?; if [[ $status -ne 0 ]]; then echo; echo "BUILD FAILED (line $LINENO, exit $status). See build/build.log"; fi; echo; read -r -p "Press Return to close this window." _ || true' EXIT

step "JARVIS $VERSION build — $(date)"
sw_vers | tr '\n' ' '; echo
[[ "$(uname -m)" == "arm64" ]] || fail "This build needs an Apple-silicon Mac."

# --- 1. Tools ---------------------------------------------------------------
step "Checking Xcode command-line tools"
if ! xcode-select -p >/dev/null 2>&1 || ! xcrun --find swiftc >/dev/null 2>&1; then
  xcode-select --install >/dev/null 2>&1 || true
  fail "Xcode command-line tools are missing. A macOS installer window should have opened: install them, then double-click this file again."
fi
xcrun swiftc --version | head -1

# --- 2. Bundled Python voice runtime (cached between builds) ----------------
REQ_HASH="$(shasum -a 256 src/voice/requirements.txt | cut -c1-16)"
PY="$CACHE/python"
if [[ ! -x "$PY/bin/python3" || "$(cat "$PY/.jarvis-req" 2>/dev/null || true)" != "$REQ_HASH" ]]; then
  step "Downloading the self-contained Python runtime (first build only)"
  rm -rf "$PY" "$CACHE/python.tar.gz"
  API="$(curl -fsSL https://api.github.com/repos/astral-sh/python-build-standalone/releases/latest)" \
    || fail "Couldn't reach GitHub to download Python. Check the internet connection."
  URL="$(printf '%s' "$API" | grep -oE 'https://[^"]*cpython-3\.12\.[0-9]+(\+|%2B)[0-9]+-aarch64-apple-darwin-install_only_stripped\.tar\.gz' | head -1 || true)"
  [[ -n "$URL" ]] || fail "Couldn't find a Python 3.12 download in the latest python-build-standalone release."
  echo "$URL"
  curl -fL --progress-bar -o "$CACHE/python.tar.gz" "$URL" || fail "Python download failed."
  tar -xzf "$CACHE/python.tar.gz" -C "$CACHE"
  step "Installing the voice engine packages"
  "$PY/bin/python3" -m pip install --disable-pip-version-check --no-warn-script-location \
      --only-binary=:all: --no-compile -r src/voice/requirements.txt || fail "Installing voice packages failed."
  echo "$REQ_HASH" > "$PY/.jarvis-req"
else
  step "Using cached Python runtime ($("$PY/bin/python3" --version))"
fi

# --- 3. Compile -------------------------------------------------------------
step "Compiling the app"
SDK="$(xcrun --show-sdk-path --sdk macosx)"
xcrun swiftc -O -swift-version 5 -target arm64-apple-macos14.0 -sdk "$SDK" \
  -module-cache-path "$BUILD/module-cache" -o "$BUILD/JARVIS" src/app/*.swift \
  || fail "Swift compile failed (errors above)."
SAVER="$BUILD/JARVIS.saver"
rm -rf "$SAVER"; mkdir -p "$SAVER/Contents/MacOS"
xcrun swiftc -O -swift-version 5 -target arm64-apple-macos14.0 -sdk "$SDK" \
  -module-cache-path "$BUILD/module-cache" -module-name JARVISSaver -emit-library \
  -o "$SAVER/Contents/MacOS/JARVISSaver" src/saver/JARVISSaver.swift -framework ScreenSaver -framework IOKit \
  || fail "Screen saver compile failed (errors above)."
cp src/saver/Info.plist "$SAVER/Contents/Info.plist"

# --- 4. Assemble ------------------------------------------------------------
step "Assembling JARVIS.app"
rm -rf "$BUILD/stage"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/voices" "$APP/Contents/Resources/voice" "$APP/Contents/Resources/Licenses"
cp "$BUILD/JARVIS" "$APP/Contents/MacOS/JARVIS"
cp src/Info.plist "$APP/Contents/Info.plist"
iconutil -c icns packaging/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
ditto assets/sounds "$APP/Contents/Resources/sounds"
cp assets/sounds/.openpeon-jarvis/LICENSE "$APP/Contents/Resources/Licenses/Sound-pack-CC-BY-NC-4.0.txt" 2>/dev/null || true
cp assets/voices/kokoro-v1.0.onnx "$APP/Contents/Resources/voices/"
"$PY/bin/python3" -I -B src/voice/trim_voices.py assets/voices/voices-v1.0.bin "$APP/Contents/Resources/voices/voices-v1.0.bin"
cp src/voice/kokoro_server.py "$APP/Contents/Resources/voice/"
ditto "$SAVER" "$APP/Contents/Resources/JARVIS.saver"
cp src/voice/lines.json "$APP/Contents/Resources/voice/"
ditto "$PY" "$APP/Contents/Resources/python"
P="$APP/Contents/Resources/python"
rm -rf "$P/.jarvis-req" "$P/include" "$P/share" "$P/lib/tcl"* "$P/lib/tk"* "$P/lib/itcl"* "$P/lib/thread"*
for d in test idlelib tkinter turtledemo ensurepip lib2to3 pydoc_data; do rm -rf "$P/lib/python3.12/$d"; done
rm -rf "$P/lib/python3.12/site-packages/pip" "$P/lib/python3.12/site-packages/pip-"*
# onnxruntime ships offline model-conversion tools (incl. Whisper exporters) that JARVIS never uses.
rm -rf "$P/lib/python3.12/site-packages/onnxruntime/transformers" "$P/lib/python3.12/site-packages/onnxruntime/tools"
find "$P" -name '__pycache__' -type d -prune -exec rm -rf {} +
"$P/bin/python3" -I -m compileall -q -j 0 "$P/lib/python3.12" >/dev/null || true
chmod -R u+w,go-w "$APP"

# --- 5. Checks before signing -----------------------------------------------
step "Checking the bundle"
plutil -lint "$APP/Contents/Info.plist"
CLIPS="$(find "$APP/Contents/Resources/sounds" -name '*.wav' | wc -l | tr -d ' ')"
[[ "$CLIPS" == "72" ]] || fail "Expected 72 sound clips, found $CLIPS."
echo "✓ 72 sound clips"
# Anything that could listen: the 2.x listener, Whisper packages/models, microphone libraries.
LISTEN="$(find "$APP" \( -iname 'jarvis_listen*' -o -ipath '*site-packages/whisper*' -o -ipath '*site-packages/faster_whisper*' -o -ipath '*site-packages/openai_whisper*' -o -iname 'ggml-*.bin' \
  -o -iname 'whisper*.pt' -o -ipath '*site-packages/sounddevice*' -o -ipath '*site-packages/pyaudio*' \
  -o -ipath '*site-packages/speech_recognition*' \) | head -5)"
[[ -z "$LISTEN" ]] || fail "Listening/speech-recognition files found in the bundle: $LISTEN"
echo "✓ No microphone listener or speech-recognition files"
"$APP/Contents/MacOS/JARVIS" --version
step "Voice self-test (renders one line with the bundled engine)"
rm -f "$BUILD/selftest.wav"
env -i HOME="$HOME" PATH=/usr/bin:/bin PYTHONDONTWRITEBYTECODE=1 \
  "$P/bin/python3" -I -B "$APP/Contents/Resources/voice/kokoro_server.py" \
  "$APP/Contents/Resources/voices/kokoro-v1.0.onnx" "$APP/Contents/Resources/voices/voices-v1.0.bin" \
  --once "Systems online, sir. All checks complete." "$BUILD/selftest.wav" || fail "Voice self-test failed."
afinfo "$BUILD/selftest.wav" | grep -E "Data format|estimated duration" || fail "Voice self-test produced no audio."
echo "✓ Voice engine works (listen: build/selftest.wav)"
if find "$APP" -name '__pycache__' -newer "$BUILD/JARVIS" -path '*site-packages*' | grep -q .; then echo "! note: bytecode written during self-test"; fi

# --- 6. Sign ----------------------------------------------------------------
step "Signing"
# A stable local signing identity keeps JARVIS's identity the same across builds,
# so macOS keeps its Location and Calendar permissions after every update.
# It lives in its own keychain with a fixed password, so signing never prompts.
KC="$HOME/Library/Keychains/jarvis-signing.keychain-db"
KCPW="jarvis-local-signing"
SIGN_ID="JARVIS Local Signing"
SIGN=(--sign -)
if [[ ! -f "$KC" ]]; then
  echo "Creating the local signing identity (one time)"
  T="$(mktemp -d)"
  cat > "$T/cfg" <<'CFG'
[ req ]
distinguished_name = dn
x509_extensions = ext
prompt = no
[ dn ]
CN = JARVIS Local Signing
[ ext ]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CFG
  if security create-keychain -p "$KCPW" "$KC" \
     && /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -keyout "$T/key.pem" -out "$T/cert.pem" -config "$T/cfg" 2>/dev/null \
     && /usr/bin/openssl pkcs12 -export -inkey "$T/key.pem" -in "$T/cert.pem" -name "$SIGN_ID" -out "$T/id.p12" -passout pass:jarvis 2>/dev/null \
     && security unlock-keychain -p "$KCPW" "$KC" \
     && security import "$T/id.p12" -k "$KC" -P jarvis -T /usr/bin/codesign >/dev/null \
     && security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KCPW" "$KC" >/dev/null; then
    security set-keychain-settings "$KC"
    echo "✓ Signing identity created"
  else
    echo "! Couldn't create the signing identity; falling back to ad-hoc signing"
    rm -f "$KC"
  fi
  rm -rf "$T"
fi
if [[ -f "$KC" ]] && security unlock-keychain -p "$KCPW" "$KC" 2>/dev/null; then
  SIGN=(--keychain "$KC" --sign "$SIGN_ID")
  echo "Using signing identity: $SIGN_ID"
fi
count=0
while IFS= read -r -d '' f; do
  if [[ "$(file -b "$f")" == *Mach-O* ]]; then codesign --force "${SIGN[@]}" --timestamp=none "$f" >/dev/null 2>&1 || fail "Couldn't sign $f"; count=$((count+1)); fi
done < <(find "$P" -type f \( -name '*.so' -o -name '*.dylib' -o -perm -u+x \) -print0)
echo "signed $count runtime binaries"
codesign --force "${SIGN[@]}" --timestamp=none "$APP/Contents/Resources/JARVIS.saver" || fail "Couldn't sign the screen saver"
codesign --force "${SIGN[@]}" --timestamp=none "$APP"
codesign -dr - "$APP" 2>&1 | tail -1
codesign --verify --deep --strict --verbose=2 "$APP" || fail "Signature check failed."

# --- 7. Disk image ----------------------------------------------------------
step "Creating the installer disk image"
hdiutil detach "/Volumes/$VOLUME" -force >/dev/null 2>&1 || true
STAGE="$BUILD/dmg"
rm -rf "$STAGE" "$BUILD/jarvis-rw.dmg" "$DMG"
mkdir -p "$STAGE/.background"
ditto "$APP" "$STAGE/JARVIS.app"
ln -s /Applications "$STAGE/Applications"
tiffutil -cathidpicheck packaging/dmg-background.png packaging/dmg-background@2x.png -out "$STAGE/.background/background.tiff" >/dev/null
SIZE_MB=$(( $(du -sm "$STAGE" | cut -f1) + 120 ))
hdiutil create -srcfolder "$STAGE" -volname "$VOLUME" -fs HFS+ -format UDRW -size "${SIZE_MB}m" "$BUILD/jarvis-rw.dmg" >/dev/null
DEVICE="$(hdiutil attach -readwrite -noverify -noautoopen "$BUILD/jarvis-rw.dmg" | grep -E '^/dev/' | head -1 | awk '{print $1}')"
sleep 2
echo "Arranging the installer window (macOS may ask to let Terminal control Finder: choose OK)"
if ! osascript <<APPLESCRIPT
tell application "Finder"
  tell disk "$VOLUME"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 120, 860, 568}
    set opts to the icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 112
    set text size of opts to 13
    set background picture of opts to file ".background:background.tiff"
    set position of item "JARVIS.app" of container window to {170, 205}
    set position of item "Applications" of container window to {490, 205}
    update without registering applications
    delay 1
    close
  end tell
end tell
APPLESCRIPT
then echo "! Window layout skipped (Finder automation not allowed). The disk image still works."; fi
chflags hidden "/Volumes/$VOLUME/.background" 2>/dev/null || true
sync
hdiutil detach "$DEVICE" >/dev/null 2>&1 || { sleep 3; hdiutil detach "$DEVICE" -force >/dev/null; }
hdiutil convert "$BUILD/jarvis-rw.dmg" -format UDZO -imagekey zlib-level=9 -o "$DMG" >/dev/null
rm -f "$BUILD/jarvis-rw.dmg"

# --- 8. Verify the disk image -----------------------------------------------
step "Verifying the disk image"
hdiutil verify "$DMG" >/dev/null && echo "✓ Image checksum OK"
MNT="$(mktemp -d /tmp/jarvis-verify.XXXX)"
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$MNT" "$DMG" >/dev/null
codesign --verify --deep --strict "$MNT/JARVIS.app" && echo "✓ App signature valid inside the image"
[[ -L "$MNT/Applications" ]] && echo "✓ Applications shortcut present"
[[ "$(find "$MNT/JARVIS.app/Contents/Resources/sounds" -name '*.wav' | wc -l | tr -d ' ')" == "72" ]] && echo "✓ 72 clips in the image"
hdiutil detach "$MNT" >/dev/null; rmdir "$MNT" 2>/dev/null || true

# Keep the built app from being registered as a second JARVIS in Launchpad/Spotlight.
mv "$APP" "$BUILD/stage/JARVIS.app-built"
rm -rf "$STAGE"

SUM="$(shasum -a 256 "$DMG" | awk '{print $1}')"
echo "$SUM  $(basename "$DMG")" > "$DMG.sha256"
step "Done"
echo "Installer: $DMG"
echo "Size:      $(du -h "$DMG" | cut -f1)"
echo "SHA-256:   $SUM"
echo "BUILD SUCCEEDED" >> "$BUILD/build.log"
open -R "$DMG"
