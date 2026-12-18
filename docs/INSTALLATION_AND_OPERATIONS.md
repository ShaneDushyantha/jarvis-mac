# Installation and operations

## Install

1. Open `JARVIS-3.0.0.dmg`.
2. Drag JARVIS onto Applications. (Or double-click JARVIS in the window: it offers to move itself and ejects the disk.)
3. Open JARVIS from Applications. The welcome:
   1. Introduction
   2. **Can you hear me?** Play a sample, pick a style/voice, set volumes
   3. **Connect assistants**: Claude Code and Codex/ChatGPT Work, ticked when detected
   4. **Everyday preferences**: login, unlock greeting, battery, shortcuts, call awareness, how to address you; removes JARVIS 2 leftovers if found
   5. Done
4. Codex: trust the JARVIS hooks once (Review hooks in the app, or `/hooks` in the CLI).

No admin password, no permissions. If another Mac blocks the app: System Settings → Privacy & Security → Open Anyway.

## Daily use

- **Running in the background:** closing the JARVIS window, or clicking **Run in Background** (Settings window, app menu, menu-bar menu), hides JARVIS from the Dock. It keeps working from the menu-bar icon: greetings, shortcuts, battery warnings and assistant sounds all continue. Opening JARVIS again (menu-bar icon → Settings, or from Applications) brings the window back.
- **⌘Q** asks whether to run in the background or quit, with "Remember my choice". **Quit JARVIS** in the menu-bar menu always switches it off completely.
- Started at login, JARVIS starts straight in the background.
- Menu-bar icon (waveform): on/off, time, status report, greeting, mute (30 min, 1 hour, until 7 AM), Settings, Quit.
- Shortcuts: ⌃⌥⌘J time · ⌃⌥⌘D date · ⌃⌥⌘S status · ⌃⌥⌘B briefing.
- Links: `open jarvis://status` (also usable from Shortcuts' Open URL action, so Siri can run them).
- Settings tabs: General (incl. on-screen display), Voice, Assistants (incl. summaries), Briefing (weather city, calendar), Mac Events (incl. wellbeing), Developer (Terminal, GitHub), Quiet Times, Sounds (incl. your own phrases), Help (health check, Shortcuts links, updates, uninstall).
- Clicking the Dock icon opens Settings.

## Help tab

Health check (instant, file-based), Copy Report, Open Logs, Run Setup Again, Uninstall.

Command line equivalent: `/Applications/JARVIS.app/Contents/MacOS/JARVIS --diagnostics`

Logs: `~/Library/Logs/JARVIS/JARVIS.log`

## Uninstall

Settings → Help → **Uninstall JARVIS…** removes the Claude/Codex hook entries (other settings untouched), the login item and JARVIS's settings and cache, cleans up any 2.x leftovers, and moves the app to the Trash. Everything goes to the Trash, so it can be recovered.

## Upgrading from 2.x

The welcome detects `~/.jarvis-voice`, the JARVIS Hammerspoon config, the old launch agent and old Claude hooks. With the box ticked it imports your 2.x preferences, removes the old pieces to the Trash, tries to remove the old Codex plugin, and quits Hammerspoon. It doesn't delete Hammerspoon.app; delete it yourself if you don't use it.

## Troubleshooting

| Symptom | Check |
| --- | --- |
| No sounds from Claude/Codex | Is JARVIS running (menu-bar icon)? Settings → Assistants shows Connected? Codex: hooks trusted? Quiet right now? (Help shows the reason.) |
| Voice sounds like the standard Mac voice | Help → Voice line shows why; the log has `voice:` lines from the engine. |
| Nothing at unlock | Greeting is skipped during quiet hours, Focus, calls, media in front, mute. |
| Focus not respected | Help says whether this Mac allows reading Focus. Use Quiet Hours instead. |
| "Move to Applications" failed | Drag it from the DMG window manually. |
| App moved | JARVIS re-points hooks and the login item on its next launch. |
| No weather in the briefing | Set the city in Settings → Briefing. |
| No Terminal announcements | Turn them on in Settings → Developer, then open a new Terminal window. zsh only. |
| No GitHub alerts | Install `gh` and run `gh auth login`, then turn alerts on in Settings → Developer. |
| Ordinary ChatGPT chat is silent | Expected: only Codex / ChatGPT Work offer hooks. |
