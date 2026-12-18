# JARVIS for macOS

**Developed by Shane D.** An unofficial, non-commercial fan project, not affiliated with or endorsed by Marvel, Disney or Paul Bettany. Free, never sold.

A personal JARVIS-style companion for one Mac. It greets you when you unlock, tells you the time, date and battery on request, warns about low battery, and plays curated J.A.R.V.I.S. clips while Claude Code or Codex work for you. Everything runs offline. It never uses the microphone.

**JARVIS is a community project and contributions are welcome.** See [Contributing](#contributing). Working with an AI assistant? Have it read `AGENTS.md` first.

## Current release

- Version: **3.5.1** (fixes the app quitting in the background after the Mac sleeps; 3.5.0 added Hologlobe and Your Image styles, dashboard on every monitor, lock-screen wallpaper, screen saver)
- Target: Apple-silicon Mac, macOS 14 or newer
- Installer: `dist/JARVIS-3.5.1.dmg` (371 MB)
- DMG SHA-256: `10c8a759248bc77c6c7edda05f96358f84ffeabe95b7ea8936163867c28c8d21`
- Bundle identifier: `local.shanedushyantha.jarvis`
- Voice: Kokoro `bm_daniel` at speed 0.85, offline, bundled
- No Homebrew, Python, SoX, Hammerspoon, Terminal, admin password or Accessibility permission needed to install

## Public website and download

- Website: **https://jarvis-shaned.pages.dev** (Cloudflare Pages project `jarvis-shaned`, production branch `main`)
- GitHub: **https://github.com/ShaneDushyantha/jarvis-mac**
- Release: **https://github.com/ShaneDushyantha/jarvis-mac/releases/tag/v3.5.1**
- Direct installer: **https://github.com/ShaneDushyantha/jarvis-mac/releases/latest/download/JARVIS-3.5.1.dmg**
- Website source: `site/`; generated deployment: `build/site/dist/`
- Rebuild the website with `bash site/build.sh` from this directory.

## Building from a fresh clone

The Kokoro voice model is too large for git (GitHub's limit is 100 MB per file), so `assets/voices/` is not in the repository. Run `bash scripts/get-voice-model.sh` once to download and checksum it, then build with `Build JARVIS.command`. See [CONTRIBUTING.md](CONTRIBUTING.md) for the full setup.

`build/`, `dist/`, `.cache/` and `archive/` are not in git either. Installers are attached to GitHub Releases.

The site is an original cinematic HUD experience: animated boot sequence and reactor, live page telemetry, interactive JARVIS directive console, voice demo ("At your service, sir. All systems are online."), real product renders, installation guide, privacy explanation and legal credits. It is responsive and honours `prefers-reduced-motion`.

## Installing (for anyone)

1. Open the DMG and drag **JARVIS** onto **Applications**. Double-clicking JARVIS in the DMG also works: it offers to move itself.
2. Open JARVIS from Applications. A five-step welcome plays a voice sample, connects Claude Code / Codex, and sets preferences.
3. Codex only: open Codex and trust the JARVIS hooks once (**Review hooks** or `/hooks`).

On another Mac, a locally signed app may be blocked the first time: System Settings → Privacy & Security → **Open Anyway**.

## Building

Double-click **`Build JARVIS.command`**. It downloads a self-contained Python on the first run, compiles the app, bundles the voice and clips, runs a voice self-test, signs, and produces the DMG. Log: `build/build.log`. Details: `docs/BUILD_AND_RELEASE.md`.

## New in 3.5

- **Hologlobe display style**: a particle globe (choose Amber for gold) with meridians, two tilted orbit rings and data streaks that fire as JARVIS speaks.
- **Your Image style**: pick any picture (Settings → Display). JARVIS frames it with its tick rings and arcs, adds a scan line, and the picture's brightest parts (eyes, lights, a glowing core) light up with the voice. The picture is copied to `~/Library/Application Support/JARVIS/hud-image.png`; nothing is bundled with the app.
- **Dashboard on every monitor** (⌃⌥⌘H): the main screen gets the full dashboard with animated HUD rings and corner brackets; every other screen gets an auxiliary panel (reactor, clock, four ring gauges). Follows monitors being plugged in or out; Esc or a click closes all of them.
- **Lock-screen wallpaper** (Settings → Display → Lock screen): renders a JARVIS picture per display in your style and colour, with weather and next meeting, and sets it as the desktop picture, which macOS also shows on the lock screen. Refreshes every 30 minutes and on wake. Turning it off restores the previous wallpaper.
- **JARVIS screen saver**: `JARVIS.saver` (bundled in the app) installs to `~/Library/Screen Savers`. Animated reactor or globe, clock, weather, battery. With "Require password after screen saver begins: Immediately" it works as a live lock screen. JARVIS writes `~/Library/Screen Savers/JARVIS-saver.json` (colour, style, status lines) for it.
- **Preview** in Settings plays the JARVIS screen saver itself, full screen on every display (key or click to end), whichever saver macOS has selected. The status line says whether macOS has JARVIS chosen.
- **Credit**: "Developed by Shane D" and the fan-project notice appear under the logo in Settings, in Help → About, in the menu's About JARVIS, on the welcome screen, the dashboard, the wallpaper and the screen saver (`JARVIS.credit` / `JARVIS.fanNotice` in `Core.swift`).
- Dev check: `JARVIS --render-wallpaper out.png` writes a sample wallpaper.

## New in 3.4

- **Ask JARVIS** (⌃⌥⌘Space): command bar. Local intents (time, date, weather, battery, status, focus, mute, open app, run Shortcut, join meeting, debrief, briefing); anything else goes to headless Claude Code (`claude -p`, tools disallowed, `JARVIS_INTERNAL=1`) with calendar, PR, weather and system context.
- **Dashboard** (⌃⌥⌘H): system, power, storage, connections, weather, calendar, GitHub and assistant stats.
- **Routines**: evening debrief, focus sessions (optional Shortcuts on start/end), join next meeting (⌃⌥⌘M).
- **iPhone & Car**: tomorrow's briefing is saved to iCloud Drive/JARVIS/Briefing.wav when the Mac locks after 17:00; an iPhone Shortcuts automation can play it in the car.
- **Stable signing**: the build signs with a local identity, "JARVIS Local Signing" (`~/Library/Keychains/jarvis-signing.keychain-db`), so Location, Calendar and other permissions survive rebuilds. Falls back to ad-hoc if the identity can't be made.

## New in 3.3

- **Sentinel display style**: an original armoured helmet whose visor glows, scans and brightens with the voice, with a grille that lights like a level meter. It isn't a reproduction of any film helmet.
- **Ten voices**: four British male (Daniel is the classic) plus four British female (Emma, Isabella, Alice, Lily) and two American female (Heart, Nova). These are Kokoro voices; no real person's voice is imitated.
- **Recorded sound packs**: Settings → Voice → *Record Pack in This Voice* records all 72 effect lines (`src/voice/lines.json`) in the chosen voice into `~/Library/Application Support/JARVIS/voice-pack/`, so the effects match a female voice too. The original clips are untouched and you can switch back any time.

## New in 3.2

- **Holographic interface**: Settings has a sidebar, a live reactor header with status and an on/off switch, and glowing cards on a gridded navy background. The welcome window matches.
- **Five original display styles**: Core, Holo Ring, Orb, Spectrum, Pulse. Each comes in five colours (Cyan, Ice White, Emerald, Amber, Crimson), animates with the voice, and can be picked from a live gallery (Settings → Display). They're original designs, not reproductions of film props.
- **Weather from the Mac's location** (Location Services, asked once, cached hourly). A typed city is the fallback.

## New in 3.1

- **On-screen display**: a see-through arc reactor pulses with the voice, with captions; boot sequence at login; menu-bar icon animates while speaking.
- **Spoken summaries**: when Claude Code or Codex finishes a longer task, JARVIS reads a short version of the final reply (`last_assistant_message`).
- **Morning briefing** on the first unlock of the day (⌃⌥⌘B any time): weather (Open-Meteo, city only), next meeting, PRs awaiting review, battery.
- **Calendar reminders** before meetings (one-time Calendar permission).
- **Mac events**: audio device changes, displays, network drop/restore, power, low storage, thermal pressure.
- **Developer**: long Terminal commands announced via a zsh hook; GitHub reviews/mentions/CI through the `gh` CLI's sign-in.
- **Wellbeing** break reminders.
- **Your own phrases**, recorded in the JARVIS voice into a separate folder.
- **jarvis:// links** for Shortcuts, Siri and scripts (`jarvis://status`, `time`, `briefing`, `speak?text=`, `mute?minutes=`).
- **Updater** that switches on when `JARVISUpdateFeedURL` is set in `src/Info.plist`.
- Claude and ChatGPT apps: a greeting when they open.
- Background mode: closing the window keeps JARVIS running from the menu bar.

## What changed in 3.0

| 2.x problem | 3.0 |
| --- | --- |
| Needed Homebrew Python 3.14 and SoX | Self-contained Python + voice inside the app; audio effects done natively (AVAudioEngine) |
| Hammerspoon + admin prompt + Accessibility permission | Unlock, battery and hotkeys handled by the app itself; no permissions |
| Install script copied 530 MB into `~/.jarvis-voice`, backups duplicated it | Nothing copied; app reads its own resources. Settings are a small JSON file |
| Source tree couldn't rebuild the app | `src/`, `assets/`, `packaging/` + one build script rebuild everything |
| `render_pack.py` could overwrite the original clips | Removed. Clips are read-only bundle resources |
| Diagnostics froze the UI | Diagnostics are file checks only |
| "Launch at login" couldn't be switched off | The login item file is deleted when you switch it off |
| Focus detection used a dead key | Reads the current Focus store when macOS allows; says so when it can't |
| Meeting detection = "Zoom is open" | Quiet whenever the microphone is in use (read-only CoreAudio flag) |
| Media check triggered Automation prompts | Uses the frontmost app, no prompts |
| Codex plugin needed CLI install and re-trust on each update | Stable user hooks in `~/.codex/hooks.json`; trusted once |
| Silent when the voice failed | Falls back to the built-in Daniel voice |

## Sound categories (72 clips)

Session start 8 · Acknowledge 10 · Spam 7 · Complete 10 · Error 8 · API error 5 · Input required 8 · Resource limit 6 · Subagent 5 · Session end 5.

## Map

- `AGENTS.md`: rules for AI contributors
- `src/app/*.swift`: the app (one executable: GUI and hook command line)
- `src/voice/`: Kokoro server script, pinned requirements, voice-trim build step
- `src/Info.plist`: bundle metadata
- `assets/sounds/`: the 72 original clips + licence (never modified)
- `assets/voices/`: Kokoro model and voices (not in git; `scripts/get-voice-model.sh` downloads them)
- `packaging/`: app icon set, DMG background
- `Build JARVIS.command`: one-click build
- `docs/`: architecture, build, operations, handoff
- `scripts/`: helper scripts
- `.github/`: issue forms, pull request checklist, build check
- `site/`: editable website HTML, CSS, JavaScript and build script
- `build/site/dist/`: Cloudflare Pages deployment output (generated)
- `archive/`: the 2.0.2 sources, kept for reference
- `build/`, `dist/`, `.cache/`: generated

Sound pack: J.A.R.V.I.S.-inspired fan pack by FlynnCruse, CC BY-NC 4.0. Not affiliated with Marvel, Disney or Paul Bettany. Voice model: Kokoro (Apache 2.0).

## Community

- **Questions, ideas and setups:** [GitHub Discussions](https://github.com/ShaneDushyantha/jarvis-mac/discussions)
- **Bugs and feature requests:** [Issues](https://github.com/ShaneDushyantha/jarvis-mac/issues/new/choose)
- **Security problems:** report privately, see [SECURITY.md](SECURITY.md)

Everyone taking part follows the [Code of Conduct](CODE_OF_CONDUCT.md).

## Contributing

Code, testing, docs, design and ideas are all welcome. [CONTRIBUTING.md](CONTRIBUTING.md) explains how to set up, the rules JARVIS never breaks, and how to open a pull request. Good places to start are issues labelled [`good first issue`](https://github.com/ShaneDushyantha/jarvis-mac/labels/good%20first%20issue).

## Licence

- **Code:** GPL-3.0, see [LICENSE](LICENSE). Copyright © 2026 Shane D. and contributors.
- **Sound clips** (`assets/sounds/`): by FlynnCruse, CC BY-NC 4.0, non-commercial only.
- **Voice model:** Kokoro, Apache 2.0.

JARVIS for Mac is an unofficial fan project, not affiliated with or endorsed by Marvel, Disney or Paul Bettany.
