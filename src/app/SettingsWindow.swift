import AppKit

final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    var diagnosticsView: NSTextView?
    private let content = NSView()
    private let sidebar = NSStackView()
    private var selectedPage = "General"
    private let headerReactor = ReactorView(frame: NSRect(x: 0, y: 0, width: 72, height: 72))
    private let headerStatus = NSTextField(labelWithString: "")
    private let masterSwitch = NSSwitch()

    private var pages: [(name: String, symbol: String, build: () -> NSView)] {
        [("General", "gearshape.fill", self.generalTab),
         ("Ask JARVIS", "text.bubble.fill", self.askTab),
         ("Display", "circle.hexagongrid.fill", self.displayTab),
         ("Voice", "waveform", self.voiceTab),
         ("Assistants", "sparkles", self.assistantsTab),
         ("Briefing", "sun.max.fill", self.briefingTab),
         ("Routines", "clock.arrow.circlepath", self.routinesTab),
         ("iPhone & Car", "iphone", self.phoneTab),
         ("Mac Events", "desktopcomputer", self.macEventsTab),
         ("Developer", "chevron.left.forwardslash.chevron.right", self.developerTab),
         ("Quiet Times", "moon.fill", self.quietTab),
         ("Sounds", "speaker.wave.2.fill", self.soundsTab),
         ("Help", "lifepreserver", self.helpTab)]
    }

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 740),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "JARVIS"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.appearance = Theme.dark
        window.minSize = NSSize(width: 900, height: 600)
        window.setFrameAutosaveName("JARVISSettings3")
        super.init(window: window)
        window.delegate = self
        buildFrame()
        rebuild()
        if window.frame.origin == .zero { window.center() }
        NotificationCenter.default.addObserver(forName: Settings.changed, object: nil, queue: .main) { [weak self] _ in
            self?.refreshHeader()
        }
        NotificationCenter.default.addObserver(forName: LocationService.changed, object: nil, queue: .main) { [weak self] _ in
            if self?.selectedPage == "Briefing" { self?.rebuild(keepTab: true) }
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func windowWillClose(_ notification: Notification) {
        (NSApp.delegate as? AppDelegate)?.enterBackgroundIfNoWindows()
    }

    override func showWindow(_ sender: Any?) {
        rebuild(keepTab: true)
        super.showWindow(sender)
    }

    // MARK: Frame: sidebar, header, page, bottom bar

    private func buildFrame() {
        guard let root = window?.contentView else { return }
        let background = GridBackgroundView()
        let side = NSView()
        side.wantsLayer = true
        side.layer?.backgroundColor = NSColor(calibratedRed: 0.015, green: 0.03, blue: 0.06, alpha: 0.92).cgColor
        let divider = NSView()
        divider.wantsLayer = true
        divider.layer?.backgroundColor = Theme.tint.withAlphaComponent(0.18).cgColor

        sidebar.orientation = .vertical
        sidebar.alignment = .leading
        sidebar.spacing = 4

        let brand = UI.label("J.A.R.V.I.S.", size: 15, weight: .heavy, color: .white)
        brand.attributedStringValue = NSAttributedString(string: "J.A.R.V.I.S.", attributes: [
            .font: NSFont.systemFont(ofSize: 15, weight: .heavy), .kern: 2.2, .foregroundColor: NSColor.white])
        let version = UI.label("v\(JARVIS.version)  ·  by \(JARVIS.developer)", size: 10.5, weight: .medium, color: NSColor.white.withAlphaComponent(0.4))

        headerReactor.style = HUDStyle.current
        headerReactor.tint = HUDTint.current
        headerReactor.showsBackdrop = false
        headerReactor.autoAnimate = true
        headerReactor.widthAnchor.constraint(equalToConstant: 72).isActive = true
        headerReactor.heightAnchor.constraint(equalToConstant: 72).isActive = true
        headerStatus.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        headerStatus.textColor = Theme.tint
        masterSwitch.state = Settings.shared.bool("masterEnabled") ? .on : .off
        masterSwitch.onAction { control in Settings.shared.set("masterEnabled", (control as! NSSwitch).state == .on) }
        let titleText = NSTextField(labelWithString: "")
        titleText.attributedStringValue = NSAttributedString(string: "JARVIS", attributes: [
            .font: NSFont.systemFont(ofSize: 26, weight: .heavy), .kern: 3, .foregroundColor: NSColor.white])
        let titles = UI.column([titleText, headerStatus], spacing: 2)
        let header = NSStackView()
        header.orientation = .horizontal
        header.alignment = .centerY
        header.setViews([headerReactor, titles], in: .leading)
        header.setViews([UI.label("Online", size: 12, weight: .semibold, color: .secondaryLabelColor), masterSwitch], in: .trailing)
        header.spacing = 14

        let hint = UI.row([UI.symbol("menubar.arrow.up.rectangle", size: 14, color: Theme.tint),
                           UI.label("Closing this window keeps JARVIS running from the menu bar.", size: 12,
                                    color: NSColor.white.withAlphaComponent(0.55))], spacing: 6)
        let backgroundButton = UI.primaryButton("Run in Background") { (NSApp.delegate as? AppDelegate)?.runInBackground() }
        backgroundButton.keyEquivalent = ""
        let bar = NSStackView()
        bar.orientation = .horizontal
        bar.setViews([hint], in: .leading)
        bar.setViews([backgroundButton], in: .trailing)

        for v in [background, side, divider, sidebar, brand, version, header, content, bar] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
        }
        root.addSubview(background)
        root.addSubview(side)
        root.addSubview(divider)
        side.addSubview(brand)
        side.addSubview(version)
        side.addSubview(sidebar)
        background.addSubview(header)
        background.addSubview(content)
        background.addSubview(bar)

        NSLayoutConstraint.activate([
            side.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            side.topAnchor.constraint(equalTo: root.topAnchor),
            side.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            side.widthAnchor.constraint(equalToConstant: 210),
            divider.leadingAnchor.constraint(equalTo: side.trailingAnchor),
            divider.topAnchor.constraint(equalTo: root.topAnchor),
            divider.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),
            brand.leadingAnchor.constraint(equalTo: side.leadingAnchor, constant: 22),
            brand.topAnchor.constraint(equalTo: side.topAnchor, constant: 44),
            version.leadingAnchor.constraint(equalTo: brand.leadingAnchor),
            version.topAnchor.constraint(equalTo: brand.bottomAnchor, constant: 2),
            sidebar.leadingAnchor.constraint(equalTo: side.leadingAnchor, constant: 12),
            sidebar.trailingAnchor.constraint(equalTo: side.trailingAnchor, constant: -12),
            sidebar.topAnchor.constraint(equalTo: version.bottomAnchor, constant: 22),

            background.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            background.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            background.topAnchor.constraint(equalTo: root.topAnchor),
            background.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            header.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 24),
            header.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -28),
            header.topAnchor.constraint(equalTo: background.topAnchor, constant: 34),
            content.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            content.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 8),
            content.bottomAnchor.constraint(equalTo: bar.topAnchor, constant: -8),
            bar.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 26),
            bar.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -26),
            bar.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -16),
        ])
        refreshHeader()
    }

    private func refreshHeader() {
        headerReactor.style = HUDStyle.current
        headerReactor.tint = HUDTint.current
        masterSwitch.state = Settings.shared.bool("masterEnabled") ? .on : .off
        var parts = [Settings.shared.bool("masterEnabled") ? (Settings.shared.isMuted ? "MUTED" : "ONLINE") : "OFFLINE"]
        parts.append(KokoroRenderer.shared.isInstalled ? "VOICE READY" : "VOICE MISSING")
        if ClaudeIntegration.isConnected { parts.append("CLAUDE LINKED") }
        if CodexIntegration.isConnected { parts.append("CODEX LINKED") }
        headerStatus.stringValue = parts.joined(separator: "  ·  ")
    }

    private func buildSidebar() {
        sidebar.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for page in pages {
            let selected = page.name == selectedPage
            let item = ClickView()
            item.wantsLayer = true
            item.layer?.cornerRadius = 8
            item.layer?.backgroundColor = selected ? Theme.tint.withAlphaComponent(0.16).cgColor : NSColor.clear.cgColor
            let icon = UI.symbol(page.symbol, size: 13, color: selected ? Theme.tint : NSColor.white.withAlphaComponent(0.55))
            icon.widthAnchor.constraint(equalToConstant: 20).isActive = true
            let label = UI.label(page.name, size: 13, weight: selected ? .semibold : .regular,
                                 color: selected ? .white : NSColor.white.withAlphaComponent(0.7))
            let row = UI.row([icon, label], spacing: 8)
            row.translatesAutoresizingMaskIntoConstraints = false
            item.addSubview(row)
            let accent = NSView()
            accent.wantsLayer = true
            accent.layer?.backgroundColor = (selected ? Theme.tint : .clear).cgColor
            accent.layer?.cornerRadius = 1.5
            accent.translatesAutoresizingMaskIntoConstraints = false
            item.addSubview(accent)
            item.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                item.heightAnchor.constraint(equalToConstant: 32),
                item.widthAnchor.constraint(equalToConstant: 186),
                row.leadingAnchor.constraint(equalTo: item.leadingAnchor, constant: 12),
                row.centerYAnchor.constraint(equalTo: item.centerYAnchor),
                accent.leadingAnchor.constraint(equalTo: item.leadingAnchor),
                accent.centerYAnchor.constraint(equalTo: item.centerYAnchor),
                accent.widthAnchor.constraint(equalToConstant: 3),
                accent.heightAnchor.constraint(equalToConstant: 16),
            ])
            let name = page.name
            item.onClick = { [weak self] in
                self?.selectedPage = name
                self?.rebuild(keepTab: true)
            }
            sidebar.addArrangedSubview(item)
        }
    }

    func rebuild(keepTab: Bool = false) {
        if !keepTab { selectedPage = "General" }
        buildSidebar()
        refreshHeader()
        content.subviews.forEach { $0.removeFromSuperview() }
        let page = (pages.first { $0.name == selectedPage } ?? pages[0]).build()
        page.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(page)
        NSLayoutConstraint.activate([
            page.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            page.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            page.topAnchor.constraint(equalTo: content.topAnchor),
            page.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
    }

    // MARK: Tabs

    private func generalTab() -> NSView {
        let titlePopup = UI.popup(["sir", "ma'am", "boss"], selected: Settings.shared.string("title")) { _, value in
            Settings.shared.set("title", value)
        }
        return UI.page([
            UI.heading("JARVIS"),
            UI.note("Closing this window keeps JARVIS running in the background. Use Quit JARVIS in the menu-bar menu to switch it off completely."),
            UI.toggle("Start JARVIS when I log in", "launchAtLogin") { _ in DispatchQueue.global().async { LoginItem.sync() } },
            UI.row([UI.label("Address me as"), titlePopup]),
            UI.spacer(4),
            UI.heading("What I say"),
            UI.toggle("Greet me when I unlock my Mac", "unlockGreetings"),
            UI.toggle("Time, date and status announcements", "dynamicStatus"),
            UI.toggle("Battery warnings at 20% and 10%", "batteryWarnings"),
            UI.toggle("Keyboard shortcuts", "hotkeysEnabled"),
            UI.note("⌃⌥⌘J — the time      ⌃⌥⌘D — the date      ⌃⌥⌘S — status report"),
            UI.spacer(4),
            UI.heading("Privacy"),
            UI.note("JARVIS never records or listens. Speech is generated on this Mac and nothing is sent anywhere."),
        ])
    }

    private func voiceTab() -> NSView {
        let profile = UI.popup(["Quiet", "Normal", "Cinematic"], selected: Settings.shared.string("profile")) { [weak self] _, name in
            Settings.shared.applyProfile(name)
            self?.rebuild(keepTab: true)
        }
        let voice = UI.popup(JARVIS.voices.map { $0.0 }, selected: JARVIS.voiceLabel(Settings.shared.string("voice"))) { [weak self] index, _ in
            Settings.shared.set("voice", JARVIS.voices[index].1)
            Speaker.shared.say("This is how I sound, \(Phrases.title).")
            self?.rebuild(keepTab: true)
        }
        let status = UI.note(Speaker.shared.lastVoiceResult)
        let preview = UI.button("Play Greeting") {
            Speaker.shared.greet(clip: Speaker.greetingClip(), then: Phrases.fullGreeting())
            DispatchQueue.main.asyncAfter(deadline: .now() + 9) { status.stringValue = Speaker.shared.lastVoiceResult }
        }
        let speak = UI.button("Say the Time") {
            Speaker.shared.say(Phrases.timeLine())
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { status.stringValue = Speaker.shared.lastVoiceResult }
        }
        var views: [NSView] = [
            UI.heading("Style"),
            UI.row([UI.label("Preset").withWidth(190), profile]),
            UI.note("Presets set the volumes and how often I acknowledge prompts. You can fine-tune below."),
            UI.row([UI.label("Voice").withWidth(190), voice]),
            UI.spacer(4),
            UI.heading("Volume and delivery"),
            UI.slider("Sound effects volume", "soundtrackVolume", min: 0, max: 1, step: 0.05) { "\(Int($0 * 100))%" },
            UI.slider("Spoken voice level", "dynamicVolumeDB", min: -20, max: 0, step: 1) { "\(Int($0)) dB" },
            UI.slider("Speaking speed", "dynamicSpeed", min: 0.65, max: 1.15, step: 0.05) { String(format: "%.2f×", $0) },
            UI.slider("Acknowledge my prompts", "acknowledgementFrequency", min: 0, max: 1, step: 0.05) {
                $0 <= 0 ? "Never" : ($0 >= 1 ? "Always" : "\(Int($0 * 100))% of the time")
            },
            UI.spacer(4),
            UI.row([preview, speak]),
            status,
        ]
        views += soundPackSection()
        return UI.page(views)
    }

    private func assistantsTab() -> NSView {
        func section(_ name: String, connected: Bool, detected: Bool, soundsKey: String,
                     connect: @escaping () throws -> Void, disconnect: @escaping () throws -> Void) -> [NSView] {
            let state = connected ? "Connected" : (detected ? "Found on this Mac, not connected" : "Not found on this Mac")
            let action = UI.button(connected ? "Disconnect" : "Connect") { [weak self] in
                DispatchQueue.global(qos: .userInitiated).async {
                    var failure: String?
                    do { try connected ? disconnect() : connect() } catch { failure = error.localizedDescription }
                    DispatchQueue.main.async {
                        if let failure { let a = NSAlert(); a.messageText = "Couldn't update \(name)"; a.informativeText = failure; a.runModal() }
                        self?.rebuild(keepTab: true)
                    }
                }
            }
            return [UI.heading(name), UI.row([UI.statusLine(connected, state), action], spacing: 16),
                    UI.toggle("Play sounds for \(name)", soundsKey)]
        }
        var views: [NSView] = []
        views += section("Claude Code", connected: ClaudeIntegration.isConnected, detected: ClaudeIntegration.detected,
                         soundsKey: "claudeEnabled", connect: ClaudeIntegration.connect, disconnect: ClaudeIntegration.disconnect)
        views.append(UI.spacer(6))
        views += section("Codex and ChatGPT Work", connected: CodexIntegration.isConnected, detected: CodexIntegration.detected,
                         soundsKey: "openAIEnabled", connect: CodexIntegration.connect, disconnect: CodexIntegration.disconnect)
        views.append(UI.note("After connecting, open Codex and trust the JARVIS hooks once (Review hooks, or type /hooks). " +
                             "JARVIS never skips that approval."))
        views.append(UI.spacer(6))
        views.append(UI.heading("Spoken summaries"))
        views.append(UI.toggle("Read out a short summary when Claude Code or Codex finishes", "speakSummaries"))
        views.append(UI.slider("Only for tasks longer than", "summaryMinSeconds", min: 0, max: 120, step: 5) {
            $0 <= 0 ? "Always" : "\(Int($0)) seconds"
        })
        views.append(UI.spacer(6))
        views.append(UI.heading("Claude and ChatGPT apps"))
        views.append(UI.toggle("Greet me when I open the Claude or ChatGPT app", "appLaunchGreetings"))
        views.append(UI.note("Ordinary chats in these apps don't offer hooks, so JARVIS can't react to each reply. " +
                             "It plays a start-up line when the app opens instead. Code sessions in the Claude app " +
                             "use Claude Code hooks and get the full set of sounds."))
        return UI.page(views)
    }

    private func quietTab() -> NSView {
        let hours = (0..<24).map { UI.hourName($0) }
        let start = UI.popup(hours, selected: UI.hourName(Settings.shared.int("quietStartHour"))) { index, _ in
            Settings.shared.set("quietStartHour", index)
        }
        let end = UI.popup(hours, selected: UI.hourName(Settings.shared.int("quietEndHour"))) { index, _ in
            Settings.shared.set("quietEndHour", index)
        }
        let focusNote = SystemState.focusDetectionAvailable
            ? "Works when you switch Focus on yourself. Scheduled Focus may not be detected; use Quiet Hours for those."
            : "This Mac doesn't let apps read Focus. Use Quiet Hours below instead."
        return UI.page([
            UI.heading("Stay quiet when…"),
            UI.toggle("I'm on a call or anything is using the microphone", "meetingAwareness"),
            UI.toggle("A music or video app is in front", "mediaAwareness"),
            UI.toggle("Focus / Do Not Disturb is on", "respectFocus"),
            UI.note(focusNote),
            UI.toggle("Replace an older sound instead of talking over it", "smartInterruptions"),
            UI.spacer(4),
            UI.heading("Quiet hours"),
            UI.toggle("Stay quiet every night", "quietHoursEnabled"),
            UI.row([UI.label("From"), start, UI.label("until"), end]),
            UI.spacer(4),
            UI.heading("Don't repeat myself"),
            UI.toggle("Notice rapid-fire prompts and react only once", "spamDetection"),
            UI.slider("Rapid-fire window", "spamThresholdSeconds", min: 3, max: 30, step: 1) { "\(Int($0)) seconds" },
            UI.slider("Wait between error sounds", "errorCooldownSeconds", min: 10, max: 180, step: 5) { "\(Int($0)) seconds" },
            UI.slider("Wait between helper sounds", "subagentCooldownSeconds", min: 10, max: 180, step: 5) { "\(Int($0)) seconds" },
        ])
    }

    private func soundsTab() -> NSView {
        let names: [String: String] = [
            "session-start": "Session start", "acknowledge": "Acknowledge", "spam": "Rapid-fire prompts",
            "complete": "Task complete", "error": "Error", "api-error": "Service problem",
            "input-required": "Needs your input", "resource-limit": "Memory getting full",
            "subagent": "Helper started", "session-end": "Session end",
        ]
        var views: [NSView] = [UI.heading("JARVIS sound pack"),
                               UI.note("Preview any category. The original recordings are never changed; volume is applied as they play.")]
        for event in JARVIS.events {
            let count = ((try? Paths.fm.contentsOfDirectory(atPath: Paths.sounds.appendingPathComponent(event).path)) ?? [])
                .filter { $0.hasSuffix(".wav") }.count
            let play = UI.button("Play") { EventEngine.shared.handle(provider: "system", event: event, force: true) }
            views.append(UI.row([UI.label(names[event] ?? event).withWidth(200),
                                 UI.label("\(count) clips", color: .secondaryLabelColor).withWidth(70), play]))
        }
        views.append(UI.spacer(6))
        views.append(UI.note("J.A.R.V.I.S.-inspired sound pack by FlynnCruse, CC BY-NC 4.0. A personal, noncommercial fan project, " +
                             "not affiliated with Marvel, Disney or Paul Bettany. Voice: Kokoro (Apache 2.0)."))
        views += phrasesSection()
        return UI.page(views)
    }

    private func helpTab() -> NSView {
        let text = NSTextView()
        text.isEditable = false
        text.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        text.string = Diagnostics.report()
        text.textContainerInset = NSSize(width: 8, height: 8)
        diagnosticsView = text
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.documentView = text
        scroll.heightAnchor.constraint(equalToConstant: 250).isActive = true
        scroll.widthAnchor.constraint(equalToConstant: 600).isActive = true
        text.autoresizingMask = [.width]
        text.minSize = NSSize(width: 0, height: 250)
        text.isVerticallyResizable = true

        let buttons = UI.row([
            UI.button("Refresh") { [weak self] in self?.diagnosticsView?.string = Diagnostics.report() },
            UI.button("Copy Report") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(Diagnostics.report(), forType: .string)
            },
            UI.button("Open Logs") { NSWorkspace.shared.open(Paths.logs) },
            UI.button("Run Setup Again") { [weak self] in
                self?.close()
                (NSApp.delegate as? AppDelegate)?.showWelcome()
            },
        ])
        let uninstall = UI.button("Uninstall JARVIS…") { [weak self] in self?.confirmUninstall() }
        let about = NSTextField(labelWithString: "")
        about.attributedStringValue = NSAttributedString(string: "J.A.R.V.I.S.  for Mac  ·  v\(JARVIS.version)", attributes: [
            .font: NSFont.systemFont(ofSize: 15, weight: .heavy), .kern: 1.5, .foregroundColor: NSColor.white])
        var views: [NSView] = [UI.heading("About"), about,
                               UI.label(JARVIS.credit, size: 13, weight: .semibold, color: Theme.tint),
                               UI.note(JARVIS.fanNotice + " Free, never sold. Voice: Kokoro (Apache 2.0). Sound pack by FlynnCruse (CC BY-NC 4.0)."),
                               UI.heading("Health check"), scroll, buttons]
        views += shortcutsSection()
        views += [UI.spacer(10), UI.heading("Remove JARVIS"),
                  UI.note("Removes the Claude Code and Codex hooks, the Terminal announcements, the login item and JARVIS's settings, then moves the app to the Trash."),
                  uninstall]
        return UI.page(views)
    }

    private func confirmUninstall() {
        let alert = NSAlert()
        alert.messageText = "Uninstall JARVIS?"
        alert.informativeText = "Your Claude Code and Codex settings stay as they were before JARVIS. Everything JARVIS added goes to the Trash."
        alert.addButton(withTitle: "Uninstall")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let progress = ProgressPanel(title: "Removing JARVIS…")
        progress.show()
        Uninstaller.run { notes in
            progress.close()
            let done = NSAlert()
            done.messageText = "JARVIS has been removed"
            done.informativeText = notes.isEmpty ? "Goodbye, \(Phrases.title)." : notes.joined(separator: "\n")
            done.runModal()
            NSApp.terminate(nil)
        }
    }
}
