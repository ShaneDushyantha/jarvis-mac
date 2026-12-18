# Contributing to JARVIS for Mac

Thanks for wanting to help. JARVIS is a free, offline, voice-first companion for macOS, built by Shane D. and its community. Every contribution counts, including code, bug reports, testing on your Mac, docs, design and ideas.

## Ways to help

- **Report a bug:** [open an issue](../../issues/new/choose) and fill in the bug form.
- **Suggest a feature:** start in [Discussions → Ideas](../../discussions/categories/ideas) so others can weigh in, then it becomes an issue.
- **Ask a question:** [Discussions → Q&A](../../discussions/categories/q-a).
- **Show off your setup:** [Discussions → Show and tell](../../discussions/categories/show-and-tell).
- **Write code:** look for issues labelled [`good first issue`](../../labels/good%20first%20issue) or [`help wanted`](../../labels/help%20wanted). Comment on the issue first so two people don't build the same thing.

## The rules JARVIS never breaks

These come from [`AGENTS.md`](AGENTS.md). A pull request that breaks one won't be merged, however good it is.

1. **No microphone.** Never record, listen or request Microphone permission.
2. **The original clips in `assets/sounds/` are read-only.** Add new clips if needed, but never edit, re-render or replace existing ones. Adjust loudness at playback.
3. **Installing stays easy.** No Terminal, Homebrew, admin password or Accessibility permission for the person installing. Everything ships inside the app.
4. **Never block the main thread** with process waits, network or heavy file work.
5. **Respect other people's settings.** Only JARVIS entries are added to or removed from `~/.claude/settings.json` and `~/.codex/hooks.json`, with a `.jarvis-backup` copy first.
6. **Free and offline.** No paid services, accounts or cloud APIs.
7. **Original visuals only.** No Marvel or Disney artwork, logos or helmets.

## Setting up

You need an Apple-silicon Mac with macOS 14 or newer and the Xcode command-line tools (`xcode-select --install`).

```bash
git clone https://github.com/ShaneDushyantha/jarvis-mac.git
cd jarvis-mac
bash scripts/get-voice-model.sh   # downloads the Kokoro voice model (about 340 MB) into assets/voices/
```

Then double-click **`Build JARVIS.command`** in Finder, or run `./"Build JARVIS.command" </dev/null` in Terminal. The first build downloads a standalone Python runtime and takes a few minutes. The app appears in `build/stage/JARVIS.app-built` and the installer in `dist/`. The full log is in `build/build.log`, ending in `BUILD SUCCEEDED`.

Read [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) before larger changes. [`docs/BUILD_AND_RELEASE.md`](docs/BUILD_AND_RELEASE.md) covers the build in detail.

## Making a change

1. Fork the repo and create a branch from `main` (for example `fix-battery-warning`).
2. Make your change. Keep pull requests small and focused: one fix or feature each.
3. Build it and try it on your Mac. Describe what you tested in the pull request.
4. Open a pull request against `main` and fill in the checklist.
5. An automatic check compiles the app. Shane reviews every pull request, and may ask for changes before merging.

Editable sources are `src/`, `assets/` (add only), `packaging/`, `Build JARVIS.command`, `docs/`, `site/` and `scripts/`. Don't commit `build/`, `dist/`, `.cache/` or the model files.

## Licence of contributions

JARVIS's code is licensed under [GPL-3.0](LICENSE). By opening a pull request you agree that your contribution is licensed under GPL-3.0 too. The sound clips are by FlynnCruse under CC BY-NC 4.0 and can't be used commercially.

## Be kind

Everyone taking part follows the [Code of Conduct](CODE_OF_CONDUCT.md). Security problems go through the [security policy](SECURITY.md), not public issues.
