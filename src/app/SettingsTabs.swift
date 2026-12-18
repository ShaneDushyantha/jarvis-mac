import AppKit
import EventKit

/// Settings tabs added in 3.1: Briefing, Mac Events, Developer, custom phrases, Shortcuts and updates.
extension SettingsWindowController {

    // MARK: Display (styles gallery)

    func displayTab() -> NSView {
        let current = HUDStyle.current
        var tiles: [NSView] = []
        for style in HUDStyle.allCases {
            let selected = style == current
            let tile = ClickView()
            tile.wantsLayer = true
            tile.layer?.cornerRadius = 14
            tile.layer?.backgroundColor = NSColor.black.withAlphaComponent(selected ? 0.35 : 0.2).cgColor
            tile.layer?.borderWidth = selected ? 2 : 1
            tile.layer?.borderColor = (selected ? Theme.tint : Theme.tint.withAlphaComponent(0.15)).cgColor
            let reactor = ReactorView(frame: NSRect(x: 0, y: 0, width: 112, height: 112))
            reactor.style = style
            reactor.tint = HUDTint.current
            reactor.autoAnimate = true
            let name = UI.label(style.rawValue, size: 12, weight: .semibold, color: selected ? .white : NSColor.white.withAlphaComponent(0.75))
            for v in [reactor, name] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; tile.addSubview(v) }
            tile.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                tile.widthAnchor.constraint(equalToConstant: 124), tile.heightAnchor.constraint(equalToConstant: 148),
                reactor.centerXAnchor.constraint(equalTo: tile.centerXAnchor), reactor.topAnchor.constraint(equalTo: tile.topAnchor, constant: 6),
                reactor.widthAnchor.constraint(equalToConstant: 112), reactor.heightAnchor.constraint(equalToConstant: 112),
                name.centerXAnchor.constraint(equalTo: tile.centerXAnchor), name.bottomAnchor.constraint(equalTo: tile.bottomAnchor, constant: -10),
            ])
            tile.toolTip = style.blurb
            tile.onClick = { [weak self] in
                Settings.shared.set("hudStyle", style.rawValue)
                self?.rebuild(keepTab: true)
                HUD.shared.preview()
            }
            tiles.append(tile)
        }
        var swatches: [NSView] = []
        for tint in HUDTint.allCases {
            let selected = tint == HUDTint.current
            let swatch = ClickView()
            swatch.wantsLayer = true
            swatch.layer?.cornerRadius = 13
            swatch.layer?.backgroundColor = tint.color.cgColor
            swatch.layer?.borderWidth = selected ? 3 : 0
            swatch.layer?.borderColor = NSColor.white.cgColor
            swatch.layer?.shadowColor = tint.color.cgColor
            swatch.layer?.shadowOpacity = selected ? 0.9 : 0.4
            swatch.layer?.shadowRadius = 8
            swatch.translatesAutoresizingMaskIntoConstraints = false
            swatch.widthAnchor.constraint(equalToConstant: 26).isActive = true
            swatch.heightAnchor.constraint(equalToConstant: 26).isActive = true
            swatch.toolTip = tint.rawValue
            swatch.onClick = { [weak self] in
                Settings.shared.set("hudTint", tint.rawValue)
                self?.window?.contentView?.needsDisplay = true
                self?.rebuild(keepTab: true)
                HUD.shared.preview()
            }
            let label = UI.label(tint.rawValue, size: 11, color: NSColor.white.withAlphaComponent(selected ? 0.95 : 0.55))
            swatches.append(UI.column([swatch, label], spacing: 6))
        }
        let gallery = UI.column([UI.row(Array(tiles.prefix(4)), spacing: 12), UI.row(Array(tiles.dropFirst(4)), spacing: 12)], spacing: 12)
        var imageRows: [NSView] = []
        if current == .image {
            imageRows = [
                UI.row([UI.button(HUDImage.shared.exists ? "Change Image…" : "Choose Image…") { [weak self] in
                            let open = NSOpenPanel()
                            open.allowedContentTypes = [.image]
                            open.message = "Choose a picture for JARVIS. A PNG with a transparent background looks best."
                            guard open.runModal() == .OK, let url = open.url else { return }
                            if HUDImage.shared.choose(from: url) { HUD.shared.preview() }
                            self?.rebuild(keepTab: true)
                        },
                        UI.button("Remove") { [weak self] in HUDImage.shared.remove(); self?.rebuild(keepTab: true) }]),
                UI.toggle("Crop the picture to a circle", "hudImageCircle"),
                UI.note(HUDImage.shared.exists
                        ? "Bright parts of your picture, like eyes, lights or a glowing core, light up as I speak."
                        : "No picture yet. Choose one and JARVIS will frame it with its rings."),
            ]
        }
        return UI.page([
            UI.heading("Display style"),
            UI.note("This appears in a corner while I speak and moves with my voice. Click a style to preview it on screen."),
            gallery,
            UI.label(current.blurb, size: 12, color: NSColor.white.withAlphaComponent(0.6)),
        ] + imageRows + [
            UI.heading("Colour"),
            UI.row(swatches, spacing: 18),
            UI.heading("Behaviour"),
            UI.toggle("Show the display while I speak", "hudEnabled"),
            UI.row([UI.label("Position").withWidth(190),
                    UI.popup(HUD.positions, selected: Settings.shared.string("hudPosition")) { _, value in
                        Settings.shared.set("hudPosition", value)
                        HUD.shared.preview()
                    },
                    UI.button("Preview") { HUD.shared.preview() }]),
            UI.toggle("Show captions of what I say", "hudCaptions"),
            UI.toggle("Boot sequence when you log in", "bootSequence"),
        ] + lockScreenSection())
    }

    // MARK: Lock screen and screen saver (Display tab)

    func lockScreenSection() -> [NSView] {
        let saverStatus = JarvisScreenSaver.isInstalled
        return [
            UI.heading("Lock screen"),
            UI.toggle("Use a JARVIS wallpaper on every display", "jarvisWallpaper") { on in
                if on { JarvisWallpaper.apply() } else { JarvisWallpaper.restore() }
            },
            UI.note("macOS shows your wallpaper behind the login box, so the lock screen becomes JARVIS too: your display style and colour, with the weather and your next meeting. It refreshes every 30 minutes. Turning it off puts your old wallpaper back."),
            UI.row([UI.button("Refresh Wallpaper Now") { JarvisWallpaper.apply() }]),
            UI.heading("Screen saver"),
            UI.statusLine(saverStatus && JarvisScreenSaver.isSelected,
                          !saverStatus ? "Not installed yet"
                          : JarvisScreenSaver.isSelected ? "JARVIS is your screen saver"
                          : "Installed, but not chosen yet: click Open Screen Saver Settings and pick JARVIS"),
            UI.row([UI.button(saverStatus ? "Reinstall" : "Install Screen Saver") { [weak self] in
                        if JarvisScreenSaver.install() { JarvisScreenSaver.openSettings() }
                        self?.rebuild(keepTab: true)
                    },
                    UI.button("Preview") { JarvisScreenSaver.preview() },
                    UI.button("Open Screen Saver Settings") { JarvisScreenSaver.openSettings() }]),
            UI.note("An animated reactor, clock, weather and battery while your Mac is idle. In System Settings pick JARVIS. Then in Lock Screen set “Require password after screen saver begins” to Immediately, and the screen saver becomes your live lock screen. Nothing shows while the display itself is asleep."),
        ]
    }

    // MARK: Voice pack (Voice tab)

    func soundPackSection() -> [NSView] {
        let voice = Settings.shared.string("voice")
        let recorded = VoicePack.recordedVoice
        let status = UI.note("")
        let bar = NSProgressIndicator()
        bar.isIndeterminate = false
        bar.minValue = 0
        bar.maxValue = 1
        bar.isHidden = true
        bar.widthAnchor.constraint(equalToConstant: 320).isActive = true

        var lines: [String] = []
        if let recorded {
            lines.append("Recorded pack: \(JARVIS.voiceLabel(recorded))\(VoicePack.isActive ? " (in use)" : "").")
        } else {
            lines.append("No recorded pack yet.")
        }
        if JARVIS.isFemale(voice) && !VoicePack.isActive {
            lines.append("Your chosen voice is female, but the original sound effects are a male voice. Record a matching pack so every line sounds like the same assistant.")
        }
        status.stringValue = lines.joined(separator: " ")

        let use = UI.popup(["Original JARVIS recordings", "My recorded pack"],
                           selected: VoicePack.isActive ? "My recorded pack" : "Original JARVIS recordings") { [weak self] index, _ in
            if index == 1 && !VoicePack.exists {
                let a = NSAlert(); a.messageText = "Record a pack first"
                a.informativeText = "Press Record Pack to create the sound effects in your chosen voice."
                a.runModal()
            } else {
                Settings.shared.set("soundPack", index == 1 ? "generated" : "original")
            }
            self?.rebuild(keepTab: true)
        }
        let record = UI.button(recorded == voice ? "Re-record Pack" : "Record Pack in This Voice") { [weak self] in
            bar.isHidden = false
            bar.doubleValue = 0
            status.stringValue = "Recording 72 lines in \(JARVIS.voiceLabel(voice))… about a minute."
            VoicePack.record(voice: voice, progress: { done, total in
                bar.doubleValue = Double(done) / Double(total)
                status.stringValue = "Recording \(done) of \(total)…"
            }, completion: { ok, error in
                bar.isHidden = true
                if ok {
                    status.stringValue = "Done. Your sound effects now use \(JARVIS.voiceLabel(voice))."
                    EventEngine.shared.handle(provider: "system", event: "session-start", force: true)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self?.rebuild(keepTab: true) }
                } else {
                    status.stringValue = "Recording stopped: \(error ?? "unknown error")."
                }
            })
        }
        var buttons: [NSView] = [record]
        if recorded != nil {
            buttons.append(UI.button("Delete Recorded Pack") { [weak self] in
                VoicePack.remove()
                self?.rebuild(keepTab: true)
            })
        }
        let actions = UI.row(buttons)
        let views: [NSView] = [UI.heading("Sound effects voice"),
                               UI.note("The prerecorded effects are the original male JARVIS pack. I can also record the whole set (72 lines) in the voice chosen above. The originals are never changed, and you can switch back any time."),
                               UI.row([UI.label("Play effects from").withWidth(190), use]),
                               actions, bar, status]
        return views
    }

    // MARK: Briefing

    func briefingTab() -> NSView {
        let city = NSTextField(string: Settings.shared.string("weatherCity"))
        city.placeholderString = "e.g. Colombo"
        city.widthAnchor.constraint(equalToConstant: 220).isActive = true
        (city.cell as? NSTextFieldCell)?.sendsActionOnEndEditing = true
        city.onAction { control in
            Settings.shared.set("weatherCity", (control as! NSTextField).stringValue.trimmingCharacters(in: .whitespaces))
        }
        let unit = UI.popup(["Celsius", "Fahrenheit"],
                            selected: Settings.shared.string("temperatureUnit") == "fahrenheit" ? "Fahrenheit" : "Celsius") { _, value in
            Settings.shared.set("temperatureUnit", value.lowercased())
        }
        let briefingStatus = UI.note("")
        let play = UI.button("Play Briefing Now") {
            Settings.shared.set("weatherCity", city.stringValue.trimmingCharacters(in: .whitespaces))
            briefingStatus.stringValue = "Preparing…"
            Briefing.compose { text in
                briefingStatus.stringValue = "“\(text)”"
                Speaker.shared.greet(clip: Speaker.greetingClip(), then: text)
            }
        }

        let authorized = CalendarWatcher.shared.isAuthorized
        let status = EKEventStore.authorizationStatus(for: .event)
        let calendarState = authorized ? "Calendar access allowed"
            : (status == .denied || status == .restricted ? "Calendar access is off. Turn it on in System Settings → Privacy & Security → Calendars."
                                                          : "JARVIS can read your calendar to mention meetings. Nothing leaves this Mac.")
        var calendarViews: [NSView] = [UI.statusLine(authorized, calendarState)]
        if !authorized {
            if status == .notDetermined {
                calendarViews.append(UI.button("Allow Calendar Access…") { [weak self] in
                    CalendarWatcher.shared.requestAccess { granted in
                        if granted { Settings.shared.set("calendarReminders", true) }
                        self?.rebuild(keepTab: true)
                    }
                })
            } else {
                calendarViews.append(UI.button("Open Privacy Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                        NSWorkspace.shared.open(url)
                    }
                })
            }
        }

        let loc = LocationService.shared
        let locationLine: String
        if loc.isAuthorized {
            locationLine = "Using this Mac's location" + (loc.placeName.map { ": \($0)" } ?? "")
        } else if loc.isDenied {
            locationLine = "Location is off for JARVIS. Turn it on in System Settings → Privacy & Security → Location Services."
        } else {
            locationLine = "Allow location so the weather follows your Mac. Only rough coordinates go to the weather service."
        }
        var locationViews: [NSView] = [UI.toggle("Use my Mac's location for the weather", "useMacLocation"),
                                       UI.statusLine(loc.isAuthorized, locationLine)]
        if !loc.isAuthorized {
            locationViews.append(UI.button(loc.isDenied ? "Open Location Settings" : "Allow Location Access…") {
                if loc.isDenied {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") {
                        NSWorkspace.shared.open(url)
                    }
                } else { loc.requestAccess() }
            })
        }

        var views: [NSView] = [
            UI.heading("Morning briefing"),
            UI.toggle("Give me a briefing on the first unlock of the day", "morningBriefing"),
            UI.note("Time and date, the weather, your next meeting, pull requests waiting for review, and battery. Press ⌃⌥⌘B any time to hear it."),
            UI.toggle("Include GitHub pull requests waiting for my review", "githubInBriefing"),
            UI.row([play]),
            briefingStatus,
            UI.heading("Weather"),
        ]
        views += locationViews
        views.append(UI.row([UI.label(loc.isAuthorized ? "Fallback city" : "City").withWidth(190), city, unit]))
        views.append(UI.note("Weather comes from Open-Meteo, a free service with no account."))
        views.append(UI.heading("Calendar"))
        views += calendarViews
        views += [
            UI.toggle("Remind me before meetings", "calendarReminders"),
            UI.slider("How long before", "reminderMinutes", min: 1, max: 15, step: 1) { "\(Int($0)) minute\(Int($0) == 1 ? "" : "s")" },
        ]
        return UI.page(views)
    }

    // MARK: Mac events

    func macEventsTab() -> NSView {
        UI.page([
            UI.heading("Tell me when…"),
            UI.toggle("Audio switches device (AirPods, speakers, headphones)", "eventAudioRoute"),
            UI.toggle("A display is connected or disconnected", "eventDisplays"),
            UI.toggle("Wi-Fi disconnects, reconnects or switches network (I say its name)", "eventNetwork"),
            UI.toggle("Power is connected or disconnected", "eventPower"),
            UI.toggle("Storage is running low", "eventDiskSpace"),
            UI.toggle("The Mac is running hot", "eventThermal"),
            UI.note("Free space right now: \(MacEvents.freeSpaceDescription()). Current audio output: \(MacEvents.defaultOutputName() ?? "unknown")."),
            UI.spacer(6),
            UI.heading("Wellbeing"),
            UI.toggle("Remind me to take a break", "wellbeingNudges"),
            UI.slider("After this long at the Mac", "wellbeingMinutes", min: 30, max: 180, step: 15) {
                let m = Int($0)
                return m >= 60 ? "\(m / 60) h\(m % 60 > 0 ? " \(m % 60) min" : "")" : "\(m) min"
            },
            UI.note("The timer resets whenever you lock the Mac or step away."),
        ])
    }

    // MARK: Developer

    func developerTab() -> NSView {
        let terminal = NSButton(checkboxWithTitle: "Announce Terminal commands that take a while", target: nil, action: nil)
        terminal.state = Settings.shared.bool("terminalAnnounce") && TerminalHook.isInstalled ? .on : .off
        terminal.onAction { [weak self] control in
            let on = (control as! NSButton).state == .on
            Settings.shared.set("terminalAnnounce", on)
            if on {
                do { try TerminalHook.install() } catch {
                    let a = NSAlert(); a.messageText = "Couldn't set up Terminal announcements"
                    a.informativeText = error.localizedDescription; a.runModal()
                }
            } else { TerminalHook.remove() }
            self?.rebuild(keepTab: true)
        }
        var views: [NSView] = [
            UI.heading("Terminal"),
            terminal,
            UI.slider("Announce commands longer than", "terminalMinSeconds", min: 15, max: 600, step: 15) {
                $0 >= 60 ? "\(Int($0) / 60) min\(Int($0) % 60 > 0 ? " \(Int($0) % 60) s" : "")" : "\(Int($0)) seconds"
            },
            UI.note("For example: “npm build finished in 3 minutes 12 seconds, sir” or “I'm afraid cargo failed after 2 minutes.” " +
                    "Editors, ssh, Claude and other interactive tools are ignored. Works in new zsh windows (Terminal, iTerm, VS Code). " +
                    "JARVIS adds two marked lines to ~/.zshrc and keeps a backup."),
            UI.statusLine(TerminalHook.isInstalled, TerminalHook.isInstalled ? "Installed in ~/.zshrc" : "Not installed"),
            UI.spacer(6),
            UI.heading("GitHub"),
        ]
        if GitHubWatcher.cli == nil {
            views += [
                UI.statusLine(false, "GitHub CLI not found"),
                UI.note("Install it once in Terminal with:  brew install gh   then:  gh auth login\nJARVIS uses its sign-in; no token is stored by JARVIS."),
            ]
        } else {
            views += [
                UI.toggle("Tell me about reviews, mentions, assignments and CI results", "githubAlerts") { on in
                    if on { GitHubWatcher.shared.poll() }
                },
                UI.statusLine(Settings.shared.bool("githubAlerts"), GitHubWatcher.shared.status),
                UI.row([UI.button("Check Now") { GitHubWatcher.shared.poll() }]),
                UI.note("Checks every 5 minutes using the GitHub CLI's existing sign-in."),
            ]
        }
        return UI.page(views)
    }

    // MARK: Custom phrases (added to the Sounds tab)

    func phrasesSection() -> [NSView] {
        let names: [String: String] = [
            "session-start": "Session start", "acknowledge": "Acknowledge", "spam": "Rapid-fire prompts",
            "complete": "Task complete", "error": "Error", "api-error": "Service problem",
            "input-required": "Needs your input", "resource-limit": "Memory getting full",
            "subagent": "Helper started", "session-end": "Session end",
        ]
        let text = NSTextField(string: "")
        text.placeholderString = "Type a line, e.g. “Deploying the Mark 42, sir.”"
        text.widthAnchor.constraint(equalToConstant: 380).isActive = true
        var chosen = JARVIS.events[0]
        let category = UI.popup(JARVIS.events.map { names[$0] ?? $0 }, selected: names[chosen] ?? chosen) { index, _ in
            chosen = JARVIS.events[index]
        }
        let status = UI.note("")
        let hear = UI.button("Hear It") {
            let line = text.stringValue.trimmingCharacters(in: .whitespaces)
            if !line.isEmpty { Speaker.shared.say(line) }
        }
        let save = UI.button("Add to Pack") { [weak self] in
            let line = text.stringValue.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { return }
            status.stringValue = "Recording in the JARVIS voice…"
            CustomPhrases.create(line, event: chosen) { ok in
                status.stringValue = ok ? "Added." : "Couldn't record that line (\(KokoroRenderer.shared.lastError ?? "voice unavailable"))."
                if ok { self?.rebuild(keepTab: true) }
            }
        }
        var views: [NSView] = [UI.spacer(8), UI.heading("Your own phrases"),
                               UI.note("Write new lines and I'll record them in the JARVIS voice. They join the pack alongside the originals, which are never changed."),
                               text, UI.row([category, hear, save]), status]
        for item in CustomPhrases.all() {
            let play = UI.button("Play") { Speaker.shared.playClip(item.url, interrupt: true) }
            let remove = UI.button("Remove") { [weak self] in CustomPhrases.delete(item); self?.rebuild(keepTab: true) }
            let label = UI.label("\(names[item.event] ?? item.event): “\(item.text)”")
            label.lineBreakMode = .byTruncatingTail
            label.widthAnchor.constraint(lessThanOrEqualToConstant: 460).isActive = true
            views.append(UI.row([label, play, remove]))
        }
        return views
    }

    // MARK: Shortcuts, Siri and updates (added to the Help tab)

    func shortcutsSection() -> [NSView] {
        var views: [NSView] = [UI.spacer(8), UI.heading("Siri and Shortcuts"),
                               UI.note("In the Shortcuts app, make a shortcut with an “Open URL” action using one of these links, and give it a name. " +
                                       "Then say “Hey Siri, <name>”. They also work from the Terminal with:  open jarvis://status")]
        for (link, title) in URLCommands.examples {
            let copy = UI.button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(link, forType: .string)
            }
            let field = UI.label(link)
            field.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            field.isSelectable = true
            views.append(UI.row([UI.label(title).withWidth(160), field.withWidth(280), copy]))
        }
        views.append(UI.row([UI.button("Open Shortcuts") {
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Shortcuts.app"))
        }, UI.button("Try jarvis://status") { URLCommands.handle(URL(string: "jarvis://status")!) }]))

        views += [UI.spacer(8), UI.heading("Updates")]
        if Updater.shared.feedURL == nil {
            views.append(UI.note("Automatic updates switch on once an update address is set in the build (JARVISUpdateFeedURL)."))
        } else {
            let status = UI.note(Updater.shared.status)
            views += [UI.toggle("Check for updates automatically", "updateChecks"),
                      UI.row([UI.button("Check Now") {
                          Updater.shared.check(userInitiated: true)
                          DispatchQueue.main.asyncAfter(deadline: .now() + 3) { status.stringValue = Updater.shared.status }
                      }]), status]
        }
        return views
    }
}
