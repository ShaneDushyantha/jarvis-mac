# Project handoff

## State as of 2026-12-03 (3.5.0)

- 3.5.0 is built and installed on Shane's Mac; screen saver installed to `~/Library/Screen Savers`. Checked on screen: dashboard on both monitors (built-in + VX3219-QHD), Display gallery with eight styles, sample wallpaper (`--render-wallpaper`), screen saver rendered through a ScreenSaverView test harness.
- Not yet observed live: the wallpaper applied to the real lock screen, the screen saver running inside Apple's host (sandbox may stop it reading `JARVIS-saver.json`; it then shows cyan with no weather), Your Image with a real picture, spoken summaries, evening debrief, iPhone briefing file.
- Original visuals only: Marvel helmets, the triangular arc reactor and Stark logos are not drawn or bundled. "Your Image" lets the owner load their own picture locally.

## Earlier state

- 3.0.0 is a ground-up rewrite (by Claude) of the ChatGPT-built 2.0.2, aimed at an easy install for non-technical users.
- 2.0.2 sources are preserved in `archive/2.0.2-source` and `archive/2.0.2-replaced`. The 2.0.2 build bundle under `build/JARVIS.bundle-build-disabled` was the source for `assets/`.
- Voice engine verified on the real model files (Linux test): loads in about 1 s, renders all four voices, reports bad voices cleanly.
- Swift written without a compiler available to the author. The first builds on the Mac are the compile check; fix from `build/build.log`.

## Decisions

1. No microphone, ever. Call awareness reads a CoreAudio flag only.
2. Original clips never modified.
3. Everything in the app bundle; no Homebrew, Hammerspoon or admin prompts.
4. Shortcuts moved to ⌃⌥⌘ (⌘⌥D hides the Dock system-wide).
5. Codex integration through user `~/.codex/hooks.json` with a stable command, so trust survives app updates.
6. Dock icon while a window is open; closing it or "Run in Background" switches to menu-bar only (activation policy .accessory). ⌘Q offers background vs quit. Login launches start in the background. (3.0.1, at Shane's request)
7. Uninstall and cleanup go to the Trash, never hard-delete.

## Known limitations

- Signed with a local self-made identity (3.4+), not notarized.
- Focus detection is best effort (reads `~/Library/DoNotDisturb/DB/Assertions.json`; manual Focus only).
- Media awareness = known media app in front, not "audio playing".
- App size about 500 MB, mostly the Kokoro fp32 model (kept for voice quality).
- Battery polled every 60 s.

## Next steps

1. Confirm the lock-screen wallpaper and screen saver on the real lock screen.
2. Hold-to-talk needs the microphone and Shane's explicit yes. The updater needs a feed URL. Native Siri needs an Xcode build.
3. Optional: Now Playing-based media detection, int8 model option for a smaller download.
