# AI contributor instructions

Read `README.md` and every file in `docs/` before changing architecture, integrations, packaging or releases.

## Project intent

A personal, noncommercial JARVIS-style companion for one Mac, installable by a non-technical person. Free to run: no paid services or accounts.

## Non-negotiables

1. **No microphone.** Never record, listen, or request Microphone permission. Reading CoreAudio's "device is running somewhere" flag (to stay quiet during calls) is allowed: it opens nothing.
2. **Original clips are read-only.** Never rewrite, re-render, normalise or replace files in `assets/sounds/`. Adjust loudness at playback.
3. **Install must stay easy.** No Terminal, Homebrew, admin password or Accessibility permission for the user. Everything the app needs is inside the bundle.
4. **Never block the main thread** with process waits, network or heavy file work.
5. **Never bypass Codex hook trust.** The user approves hooks in Codex.
6. **Preserve users' other settings** in `~/.claude/settings.json` and `~/.codex/hooks.json`; only JARVIS entries are added or removed, with a `.jarvis-backup` copy first.
7. Don't claim ordinary ChatGPT chats or ChatGPT Voice support hooks. Don't replace ChatGPT's voice.

## Source vs generated

- Edit `src/`, `assets/` (only to add, never modify clips), `packaging/`, `Build JARVIS.command`, `docs/`.
- `build/`, `dist/`, `.cache/` are generated. `archive/` is reference only.
- The build renames the staged app to `JARVIS.app-built` so LaunchServices doesn't list a second JARVIS.

## Release checklist (the build script enforces most of it)

1. `Build JARVIS.command` finishes with `BUILD SUCCEEDED` in `build/build.log`.
2. 72 WAVs in the bundle; no `whisper` or `jarvis_listen` files.
3. Voice self-test renders audio.
4. `codesign --verify --deep --strict` passes, before and after mounting the DMG.
5. DMG has the app, an `Applications` link and the background.
6. Version matches in `src/Info.plist` and `JARVIS.version` (`src/app/Core.swift`).
7. Manual: fresh install → welcome → sample plays → Claude/Codex connect → menu-bar icon → ⌃⌥⌘J speaks → uninstall restores settings files.
8. Checksum recorded in `dist/*.sha256` and `README.md`.

## Packaging caveat

Ad-hoc signed, not notarized (no paid Apple Developer account). On the owner's Mac a locally built DMG opens normally. On other Macs, the first launch needs Privacy & Security → Open Anyway.
