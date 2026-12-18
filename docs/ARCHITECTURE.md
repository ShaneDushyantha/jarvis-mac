# Architecture (3.0)

## One app, two roles

`JARVIS.app/Contents/MacOS/JARVIS` is both:

- **The app** (menu-bar icon, Dock icon, Settings, Welcome). It owns all logic and audio.
- **A tiny command line** used by hooks: `JARVIS --event <claude|openai|system> <event>`. It drains the hook's stdin, posts a distributed notification (`local.shanedushyantha.jarvis.command`) and exits immediately. If the app isn't running, nothing plays. Other commands: `--preview`, `--speak`, `--status`, `--diagnostics`, `--version`.

```text
Claude Code hooks ─┐
Codex hooks ───────┼─► JARVIS --event … ──(distributed notification)──► JARVIS app
Menu / hotkeys ────┘                                                     │
Screen unlock (com.apple.screenIsUnlocked) ─────────────────────────────►│
Battery (IOKit, polled every 60 s) ─────────────────────────────────────►│
                                                                          ├─ EventEngine → AVAudioPlayer (original clip, volume only)
                                                                          └─ Speaker → KokoroRenderer (bundled Python) → AVAudioEngine
                                                                                        (pitch −20 cents, low/high shelf +2 dB, peak −1 dBFS + user gain)
                                                                                        fallback: AVSpeechSynthesizer (Daniel)
```

## Source files (`src/app`)

| File | Contents |
| --- | --- |
| `main.swift` | Entry point: CLI or explicit `NSApplication` + retained delegate (2.0.x fix kept) |
| `Core.swift` | Version, paths, log, settings store and profiles, spoken phrases |
| `System.swift` | Battery, mic-in-use, Focus, frontmost media app, quiet rules, unlock/battery monitors, Carbon hotkeys |
| `Audio.swift` | Event rules (spam, probability, cooldowns), clip playback, speech pipeline, Kokoro process manager |
| `HUD.swift` | Display styles (Core, Holo Ring, Orb, Spectrum, Pulse, Sentinel, Hologlobe, Your Image), tints, floating HUD, `ReactorView` |
| `Display35.swift` | Your Image loader and glow extraction, shared HUD decoration, ring gauges, lock-screen wallpaper, screen saver installer |
| `Dashboard.swift` | Full-screen dashboard on the main display plus auxiliary panels on other displays |
| `Assistant.swift` | Ask JARVIS command bar, local intents, headless Claude Code |
| `Routines.swift` | Stats, system stats, Shortcuts, meeting links, focus sessions, debrief, iPhone briefing |
| `../saver/JARVISSaver.swift` | Self-contained screen saver (runs in Apple's screen saver host) |
| `Integrations.swift` | Claude/Codex hook editing, login item, 2.x cleanup, move-to-Applications, diagnostics, uninstall |
| `CLI.swift` | Command-line role |
| `AppDelegate.swift` | Launch flow, single instance, menus, mute |
| `Welcome.swift` | Five-step first-run setup |
| `SettingsWindow.swift` | Settings tabs: General, Voice, Assistants, Quiet Times, Sounds, Help |
| `Views.swift` | Small AppKit helpers |
| `HUD.swift` | Arc-reactor overlay panel (click-through, all Spaces), audio-reactive, captions, boot animation |
| `Features.swift` | Weather, calendar, GitHub, morning briefing, Mac events, wellbeing, zsh hook, custom phrases, jarvis:// links, updater |
| `SettingsTabs.swift` | Briefing, Mac Events, Developer tabs; phrases, Shortcuts and update sections |

## Launch flow

1. Another copy at the same path is running → bring it forward, quit. A copy elsewhere → ask it to quit, continue.
2. Not in `/Applications` or `~/Applications` → offer **Move to Applications**: copies itself, relaunches with `--moved`, ejects the DMG.
3. Start the notification listener, menu-bar item, unlock/battery monitors and hotkeys.
4. No `setup-complete` marker → Welcome. Otherwise re-point hooks and login item if the app moved, then show Settings, or with `--login` warm the voice and say the boot line.

## Files JARVIS writes

```text
~/Library/Application Support/JARVIS/settings.json     preferences
~/Library/Application Support/JARVIS/setup-complete    version that completed setup
~/Library/Caches/local.shanedushyantha.jarvis/         temporary speech WAVs
~/Library/Logs/JARVIS/JARVIS.log                       log (resets past 2 MB)
~/Library/LaunchAgents/local.shanedushyantha.jarvis.login.plist   only while "Start at login" is on
~/.claude/settings.json      JARVIS hook entries merged in (+ settings.json.jarvis-backup)
~/.codex/hooks.json          JARVIS hook entries merged in (+ hooks.json.jarvis-backup)
```

Hook command (stable, so Codex trust survives updates):
`[ -x '/Applications/JARVIS.app/Contents/MacOS/JARVIS' ] && '/Applications/JARVIS.app/Contents/MacOS/JARVIS' --event claude complete || true`

## Event mapping

| JARVIS sound | Claude Code event | Codex event |
| --- | --- | --- |
| session-start | SessionStart | SessionStart |
| acknowledge (→ spam on rapid prompts) | UserPromptSubmit | UserPromptSubmit |
| complete | Stop | Stop |
| error | PostToolUseFailure | none |
| api-error | StopFailure | none |
| input-required | Notification (permission/idle/needs-input/elicitation) | PermissionRequest |
| resource-limit | PreCompact | PreCompact |
| subagent | SubagentStart | SubagentStart |
| session-end | SessionEnd | SessionEnd (synchronous, 2 s timeout) |

Claude hooks run with `"async": true`. Event names were checked against the Claude Code and Codex hook docs in December 2026.

## Quiet rules (`QuietRules.reason`)

Master switch → feature switch → mute → quiet hours → Focus (best effort) → microphone in use → media app in front. Previews bypass rules. Hotkeys and menu commands obey only the master switch and mute.

## Voice engine

`Resources/python` is python-build-standalone 3.12 with pinned wheels (`src/voice/requirements.txt`). `kokoro_server.py` loads the model once, prints `{"ready":true}`, then answers JSON-line requests. The app starts it on demand, keeps it warm, and stops it after 5 minutes idle. Python runs with `-I -B` and `PYTHONDONTWRITEBYTECODE=1`, so it never writes into the signed bundle. Voices are trimmed at build time to `bm_daniel`, `bm_george`, `bm_lewis`, `bm_fable`.

## 3.1 additions

- **Activity signal**: `Speaker` posts `.jarvisActivity` (with an optional caption) whenever sound starts. `HUD` and the menu-bar icon animate off `Speaker.isActive` / `Speaker.level` (AVAudioPlayer metering and an engine tap).
- **Summaries**: the CLI reads the hook's stdin JSON; for `complete` it forwards `last_assistant_message` (both Claude Code and Codex send it). `Summary.spoken` strips markdown and code and keeps about 18–30 words. It's only spoken if the turn took longer than `summaryMinSeconds` since the prompt.
- **Terminal**: `~/.zshrc` gets a marked two-line block sourcing `~/Library/Application Support/JARVIS/jarvis.zsh` (backup `.zshrc.jarvis-backup`). The hook calls `JARVIS --command-done <code> <secs> <cmd>`. Interactive tools are skipped.
- **Network use** (all optional): Open-Meteo for weather (city name only); `gh` for GitHub; the update feed when configured. Everything else stays offline.
- **Permissions**: Calendar only, and only if the user enables it. Still no microphone.
- **Custom phrases**: `~/Library/Application Support/JARVIS/custom-sounds/<event>/custom-*.wav` + `.txt`, played through the voice chain. Bundle clips are never touched.
- **Updater feed**: `{"version": "x.y.z", "url": "…dmg", "notes": "…"}`. It downloads, mounts, verifies the signature, swaps the bundle (old one to Trash) and relaunches.

## 3.2 additions

- `HUD.swift`: `HUDStyle` (core, holo, orb, spectrum, pulse) and `HUDTint`. `ReactorView` draws every style with CoreGraphics, either driven by `HUD` or self-animating (`autoAnimate`) in the header, gallery and welcome screens, and follows `Speaker.level` while JARVIS talks.
- `Views.swift`: `Theme`, `GridBackgroundView`, `CardView`, `ClickView`. `UI.page` turns each `UI.heading` into a card.
- `SettingsWindow.swift`: sidebar navigation instead of tabs; pages are built by the same tab functions.
- `Features.swift`: `LocationService` (CoreLocation, one-shot fix, reverse-geocoded place name, cached in settings); `Weather` prefers coordinates.
- Info.plist: `NSLocationUsageDescription`, `NSLocationWhenInUseUsageDescription`.
