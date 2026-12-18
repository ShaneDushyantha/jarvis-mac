# Build and release

## Requirements (builder's Mac only)

- Apple-silicon Mac, macOS 14+
- Xcode command-line tools (`xcode-select --install`; the build script triggers it if missing)
- Internet on the first build (downloads python-build-standalone 3.12 from GitHub and wheels from PyPI into `.cache/`)

People installing JARVIS need none of this.

## One-click build

Double-click `Build JARVIS.command`. Steps:

1. Checks the architecture and Swift toolchain.
2. Fetches and caches the standalone Python, then installs `src/voice/requirements.txt` (wheels only). The cache is rebuilt when the requirements change.
3. `swiftc -O -swift-version 5 -target arm64-apple-macos14.0 src/app/*.swift`, then the screen saver: `src/saver/JARVISSaver.swift` as a loadable library inside `JARVIS.saver` (Info.plist in `src/saver/`, principal class `JARVISSaverView`).
4. Assembles `build/stage/JARVIS.app`: binary, Info.plist, `AppIcon.icns` (from `packaging/AppIcon.iconset`), 72 clips + licence, Kokoro model, trimmed voices, `kokoro_server.py`, slimmed Python with precompiled bytecode.
5. Checks: Info.plist lint, 72 clips, no whisper/listener files, `--version`, and a **voice self-test** that renders `build/selftest.wav`.
6. Signs every Mach-O in the Python runtime, the bundled `JARVIS.saver`, then the app; `codesign --verify --deep --strict`.
7. Creates the DMG: app, `Applications` link, background (`packaging/dmg-background*.png`), Finder layout via AppleScript. On first run, allow Terminal to control Finder; if it's denied, layout is skipped and the image still works.
8. Verifies the DMG (checksum, signature inside the image, link, clip count), writes `dist/JARVIS-<version>.dmg.sha256`, renames the staged app to `JARVIS.app-built`.

Everything goes to `build/build.log`. The last line is `BUILD SUCCEEDED` on success.

## Releasing a new version

Change the version in **both** `src/Info.plist` (`CFBundleShortVersionString`, bump `CFBundleVersion`) and `JARVIS.version` in `src/app/Core.swift`, build, then update the checksum in `README.md`.

## Signing

Since 3.4 the build creates (once) a self-signed code-signing identity, "JARVIS Local Signing", in `~/Library/Keychains/jarvis-signing.keychain-db` (password `jarvis-local-signing`) and signs with it. The designated requirement is identifier + certificate leaf, so macOS keeps Location, Calendar and Automation permissions across rebuilds. If the identity can't be created the build falls back to ad-hoc signing (permissions then reset on each build). Bump `CFBundleVersion` in `src/saver/Info.plist` too when the screen saver changes, so installed copies update. For distribution beyond personal use: Developer ID certificate, hardened runtime (with an entitlement allowing the bundled Python's unsigned-memory needs if required), notarization and stapling.
