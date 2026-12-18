import AppKit

/// First-run setup: five friendly steps, no Terminal, no admin password.
final class WelcomeWindowController: NSWindowController, NSWindowDelegate {
    private let onFinish: () -> Void
    private var step = 0
    private let content = NSView()
    private let backButton = NSButton(title: "Back", target: nil, action: nil)
    private let nextButton = NSButton(title: "Continue", target: nil, action: nil)
    private let dots = NSStackView()
    private var claudeBox: NSButton?
    private var codexBox: NSButton?
    private var cleanupBox: NSButton?
    private var voiceStatus: NSTextField?
    private var cityField: NSTextField?
    private var finished = false
    private let stepCount = 5

    init(onFinish: @escaping () -> Void) {
        self.onFinish = onFinish
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: 660),
                              styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.title = "Welcome to JARVIS"
        super.init(window: window)
        window.delegate = self
        buildFrame()
        show(step: 0)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func windowWillClose(_ notification: Notification) {
        // Closing early still leaves JARVIS usable; setup can be re-run from Settings → Help.
        if !finished { Log.write("welcome closed before finishing") }
        (NSApp.delegate as? AppDelegate)?.enterBackgroundIfNoWindows()
    }

    // MARK: Layout

    private func buildFrame() {
        guard let root = window?.contentView else { return }
        window?.appearance = Theme.dark
        let background = GridBackgroundView()
        background.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(background)

        content.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(content)

        backButton.bezelStyle = .rounded
        backButton.onAction { [weak self] _ in self?.back() }
        nextButton.bezelStyle = .rounded
        nextButton.keyEquivalent = "\r"
        nextButton.bezelColor = UI.accent
        nextButton.onAction { [weak self] _ in self?.next() }
        dots.orientation = .horizontal
        dots.spacing = 8

        let bar = NSView()
        bar.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(bar)
        for v in [backButton, nextButton, dots] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; bar.addSubview(v) }

        NSLayoutConstraint.activate([
            background.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            background.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            background.topAnchor.constraint(equalTo: root.topAnchor),
            background.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 48),
            content.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -48),
            content.topAnchor.constraint(equalTo: root.topAnchor, constant: 48),
            content.bottomAnchor.constraint(equalTo: bar.topAnchor, constant: -12),
            bar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 32),
            bar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -32),
            bar.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -24),
            bar.heightAnchor.constraint(equalToConstant: 32),
            dots.centerXAnchor.constraint(equalTo: bar.centerXAnchor),
            dots.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            nextButton.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            nextButton.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            nextButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 110),
            backButton.trailingAnchor.constraint(equalTo: nextButton.leadingAnchor, constant: -10),
            backButton.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
        ])
    }

    private func show(step newStep: Int) {
        step = newStep
        content.subviews.forEach { $0.removeFromSuperview() }
        let page: NSView
        switch step {
        case 0: page = welcomePage()
        case 1: page = voicePage()
        case 2: page = assistantsPage()
        case 3: page = everydayPage()
        default: page = finishingPage()
        }
        page.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(page)
        NSLayoutConstraint.activate([
            page.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            page.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor),
            page.topAnchor.constraint(equalTo: content.topAnchor),
        ])
        backButton.isHidden = step == 0 || step == stepCount - 1
        nextButton.title = step == 0 ? "Get Started" : (step == stepCount - 2 ? "Set Up JARVIS" : "Continue")
        nextButton.isHidden = step == stepCount - 1
        dots.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for i in 0..<stepCount {
            dots.addArrangedSubview(UI.symbol("circle.fill", size: 7, color: i == step ? UI.accent : .tertiaryLabelColor))
        }
    }

    private func next() {
        if step == 3 { show(step: 4); runSetup(); return }
        show(step: min(step + 1, stepCount - 1))
    }

    private func back() { show(step: max(step - 1, 0)) }

    private func title(_ text: String, _ subtitle: String) -> [NSView] {
        [UI.label(text, size: 26, weight: .bold), UI.note(subtitle, width: 540), UI.spacer(8)]
    }

    // MARK: Pages

    private func welcomePage() -> NSView {
        let icon = ReactorView(frame: NSRect(x: 0, y: 0, width: 170, height: 170))
        icon.style = .holo
        icon.tint = HUDTint.current
        icon.autoAnimate = true
        icon.widthAnchor.constraint(equalToConstant: 170).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 170).isActive = true
        return UI.column([
            icon,
            UI.spacer(4),
            UI.label("Good day. I'm JARVIS.", size: 30, weight: .bold),
            UI.note("""
            I greet you when you unlock your Mac, tell you the time and battery when you ask, and play \
            sounds while Claude Code or Codex work for you.

            Everything runs privately on this Mac. I never use the microphone, and there's no account to create. \
            Setup takes about a minute.
            """, width: 540),
            UI.label("\(JARVIS.credit)  ·  fan project, free and non-commercial", size: 11.5, weight: .medium, color: Theme.tint),
        ], spacing: 12)
    }

    private func voicePage() -> NSView {
        let status = UI.note("Press Play to hear me. The first time can take a few seconds while my voice warms up.")
        voiceStatus = status
        let play = UI.primaryButton("▶  Play a Sample") { [weak self] in self?.playSample() }
        play.keyEquivalent = ""
        let profile = UI.popup(["Quiet", "Normal", "Cinematic"], selected: Settings.shared.string("profile")) { [weak self] _, name in
            Settings.shared.applyProfile(name)
            self?.show(step: 1)
        }
        let voice = UI.popup(Self.voices.map { $0.0 }, selected: Self.voiceName(Settings.shared.string("voice"))) { index, _ in
            Settings.shared.set("voice", Self.voices[index].1)
        }
        return UI.column(title("Can you hear me?", "Turn your volume up, then play a sample. Adjust until it sounds right.") + [
            UI.row([play, status], spacing: 14),
            UI.spacer(6),
            UI.row([UI.label("Style").withWidth(190), profile]),
            UI.row([UI.label("Voice").withWidth(190), voice]),
            UI.slider("Sound effects volume", "soundtrackVolume", min: 0, max: 1, step: 0.05) { "\(Int($0 * 100))%" },
            UI.slider("Spoken voice level", "dynamicVolumeDB", min: -20, max: 0, step: 1) { "\(Int($0)) dB" },
        ])
    }

    static var voices: [(String, String)] { JARVIS.voices.map { ($0.0, $0.1) } }
    static func voiceName(_ id: String) -> String { JARVIS.voiceLabel(id) }

    private func playSample() {
        voiceStatus?.stringValue = "Playing…"
        Speaker.shared.greet(clip: Speaker.greetingClip(), then: Phrases.fullGreeting())
        DispatchQueue.main.asyncAfter(deadline: .now() + 9) { [weak self] in
            self?.voiceStatus?.stringValue = Speaker.shared.lastVoiceResult == "Not tested yet"
                ? "Still warming up. Press Play again in a moment." : Speaker.shared.lastVoiceResult
        }
    }

    private func assistantsPage() -> NSView {
        func box(_ name: String, detected: Bool) -> NSButton {
            let b = NSButton(checkboxWithTitle: "\(name)   —   \(detected ? "found on this Mac" : "not found (you can still connect it)")",
                             target: nil, action: nil)
            b.state = detected ? .on : .off
            return b
        }
        let claude = box("Claude Code", detected: ClaudeIntegration.detected)
        let codex = box("Codex and ChatGPT Work", detected: CodexIntegration.detected)
        claudeBox = claude; codexBox = codex
        return UI.column(title("Connect your AI assistants",
                               "I'll play a sound when they start, finish, need your input, or hit a problem. " +
                               "Your other settings in those apps are kept as they are.") + [
            claude, codex,
            UI.spacer(6),
            UI.note("Codex asks you to approve new hooks once. After setup, open Codex and choose Review hooks " +
                    "(or type /hooks), then trust the JARVIS entries. Ordinary ChatGPT chats and ChatGPT Voice " +
                    "don't support sounds like this."),
        ])
    }

    private func everydayPage() -> NSView {
        var views = title("Everyday preferences", "You can change any of these later from the menu bar icon → Settings.")
        views += [
            UI.toggle("Start JARVIS when I log in", "launchAtLogin"),
            UI.toggle("Greet me when I unlock my Mac", "unlockGreetings"),
            UI.toggle("Warn me when the battery is low", "batteryWarnings"),
            UI.toggle("Keyboard shortcuts: ⌃⌥⌘J time · ⌃⌥⌘D date · ⌃⌥⌘S status", "hotkeysEnabled"),
            UI.toggle("Stay quiet while I'm on a call or using the microphone", "meetingAwareness"),
        ]
        let titlePopup = UI.popup(["sir", "ma'am", "boss"], selected: Settings.shared.string("title")) { _, value in
            Settings.shared.set("title", value)
        }
        views.append(UI.row([UI.label("How should I address you?"), titlePopup]))
        let city = NSTextField(string: Settings.shared.string("weatherCity"))
        city.placeholderString = "Your city, for the weather"
        city.widthAnchor.constraint(equalToConstant: 200).isActive = true
        (city.cell as? NSTextFieldCell)?.sendsActionOnEndEditing = true
        city.onAction { control in
            Settings.shared.set("weatherCity", (control as! NSTextField).stringValue.trimmingCharacters(in: .whitespaces))
        }
        cityField = city
        views.append(UI.toggle("Morning briefing on my first unlock of the day", "morningBriefing"))
        let locate = UI.button(LocationService.shared.isAuthorized ? "Location allowed ✓" : "Use My Mac's Location…") {
            LocationService.shared.requestAccess()
        }
        locate.isEnabled = !LocationService.shared.isAuthorized
        views.append(UI.row([UI.label("Weather"), locate, UI.label("or city"), city]))
        views.append(UI.toggle("Show the arc-reactor display while I speak", "hudEnabled"))
        if Legacy.found {
            let b = NSButton(checkboxWithTitle: "Remove the older JARVIS 2 setup (moved to the Trash; your preferences are kept)",
                             target: nil, action: nil)
            b.state = .on
            cleanupBox = b
            views += [UI.spacer(6), b]
        }
        return UI.column(views)
    }

    private func finishingPage() -> NSView {
        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.startAnimation(nil)
        return UI.column([UI.spacer(40), UI.row([spinner, UI.label("Setting things up…", size: 18, weight: .medium)], spacing: 14)])
    }

    // MARK: Setup

    private func runSetup() {
        if let city = cityField?.stringValue.trimmingCharacters(in: .whitespaces) { Settings.shared.set("weatherCity", city) }
        let wantClaude = claudeBox?.state == .on
        let wantCodex = codexBox?.state == .on
        let cleanUp = cleanupBox?.state == .on
        DispatchQueue.global(qos: .userInitiated).async {
            var notes: [String] = []
            if cleanUp { notes += Legacy.cleanUp() }
            do { if wantClaude { try ClaudeIntegration.connect() } else { try ClaudeIntegration.disconnect() } }
            catch { notes.append(error.localizedDescription) }
            do { if wantCodex { try CodexIntegration.connect() } else { try CodexIntegration.disconnect() } }
            catch { notes.append(error.localizedDescription) }
            LoginItem.sync()
            try? "\(JARVIS.version)\n".write(to: Paths.setupMarker, atomically: true, encoding: .utf8)
            Log.write("setup complete (claude: \(wantClaude), codex: \(wantCodex), cleanup: \(cleanUp))")
            DispatchQueue.main.async { self.showDone(notes: notes, codex: wantCodex) }
        }
    }

    private func showDone(notes: [String], codex: Bool) {
        finished = true
        content.subviews.forEach { $0.removeFromSuperview() }
        var views = title("You're all set.", "I'll keep running quietly in the background. Find me any time from the waveform icon " +
                          "in the menu bar at the top of your screen, and press ⌃⌥⌘J to hear the time.")
        views.insert(UI.symbol("checkmark.seal.fill", size: 54, color: .systemGreen), at: 0)
        if codex {
            views.append(UI.statusLine(false, "One last step for Codex: open it and trust the JARVIS hooks (Review hooks or /hooks)."))
        }
        for note in notes { views.append(UI.note("• " + note)) }
        let done = UI.primaryButton("Finish and Run in Background") { [weak self] in
            self?.close()
            self?.onFinish()
            if QuietRules.reason() == nil { Speaker.shared.say("Setup complete. \(Phrases.partOfDay()).") }
        }
        views += [UI.spacer(10), done]
        let page = UI.column(views, spacing: 12)
        page.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(page)
        NSLayoutConstraint.activate([page.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                                     page.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor),
                                     page.topAnchor.constraint(equalTo: content.topAnchor)])
        backButton.isHidden = true
        nextButton.isHidden = true
        nextButton.keyEquivalent = ""
    }
}

extension NSView {
    func withWidth(_ width: CGFloat) -> Self {
        widthAnchor.constraint(equalToConstant: width).isActive = true
        return self
    }
}
