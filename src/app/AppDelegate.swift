import AppKit
import Foundation

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private var settingsWindow: SettingsWindowController?
    private var welcomeWindow: WelcomeWindowController?
    private let launchedAtLogin = CommandLine.arguments.contains("--login")
    private let justMoved = CommandLine.arguments.contains("--moved")
    private var iconTimer: Timer?
    private var iconFrame = 0

    func applicationWillFinishLaunching(_ notification: Notification) {
        // jarvis:// links (Shortcuts, Siri, scripts).
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(handleURLEvent(_:withReply:)),
                                                     forEventClass: AEEventClass(kInternetEventClass),
                                                     andEventID: AEEventID(kAEGetURL))
    }

    @objc private func handleURLEvent(_ event: NSAppleEventDescriptor, withReply reply: NSAppleEventDescriptor) {
        guard let text = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
              let url = URL(string: text) else { return }
        DispatchQueue.main.async { URLCommands.handle(url) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.write("JARVIS \(JARVIS.version) launching from \(Paths.bundle.path)\(launchedAtLogin ? " (login)" : "")")
        Paths.prepare()
        NSApp.setActivationPolicy(launchedAtLogin ? .accessory : .regular)
        buildMainMenu()

        if handOffToRunningCopy() { return }

        if !Paths.isInApplicationsFolder {
            askToMoveToApplications()
            return
        }

        startServices()

        let setUp = (try? String(contentsOf: Paths.setupMarker, encoding: .utf8)) != nil
        if !setUp {
            showWelcome()
        } else {
            refreshIntegrationsIfMoved()
            if launchedAtLogin {
                KokoroRenderer.shared.warmUp()
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    guard QuietRules.reason(feature: "dynamicStatus") == nil else { return }
                    if Settings.shared.bool("bootSequence") {
                        HUD.shared.boot()
                        Speaker.shared.greet(clip: EventEngine.shared.pickClip("session-start"), then: Phrases.bootLine())
                    } else {
                        Speaker.shared.say(Phrases.bootLine())
                    }
                }
            } else {
                showSettings()
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if welcomeWindow?.window?.isVisible == true {
            NSApp.setActivationPolicy(.regular)
            welcomeWindow?.showWindow(nil)
        } else { showSettings() }
        return true
    }

    // MARK: Background mode
    //
    // Closing the window (or "Run in Background") hides JARVIS from the Dock
    // and keeps it working from the menu-bar icon. Only "Quit JARVIS"
    // switches it off completely.

    func runInBackground() {
        settingsWindow?.window?.orderOut(nil)
        welcomeWindow?.window?.orderOut(nil)
        enterBackgroundIfNoWindows()
    }

    /// Called after a JARVIS window closes.
    func enterBackgroundIfNoWindows() {
        DispatchQueue.main.async {
            let open = NSApp.windows.contains { $0.isVisible && $0.styleMask.contains(.titled) && !($0 is NSPanel) }
            guard !open else { return }
            self.showBackgroundHintOnce()
            NSApp.setActivationPolicy(.accessory)
            Log.write("running in background")
        }
    }

    private func showBackgroundHintOnce() {
        guard !Settings.shared.bool("backgroundHintShown") else { return }
        Settings.shared.set("backgroundHintShown", true)
        let alert = NSAlert()
        alert.icon = NSApp.applicationIconImage
        alert.messageText = "JARVIS is still running"
        alert.informativeText = "I'll keep greeting you and playing sounds in the background. To open me again, click the "
            + "waveform icon in the menu bar at the top of the screen, or open JARVIS from Applications.\n\n"
            + "To switch me off completely, choose Quit JARVIS from that menu."
        alert.addButton(withTitle: "Got It")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    /// ⌘Q from the app menu: offer the background instead of switching off.
    @objc private func quitFromAppMenu() {
        if Settings.shared.string("quitChoice") == "background" { runInBackground(); return }
        if Settings.shared.string("quitChoice") == "quit" { quitCompletely(); return }
        let alert = NSAlert()
        alert.icon = NSApp.applicationIconImage
        alert.messageText = "Keep JARVIS running in the background?"
        alert.informativeText = "In the background I still greet you, answer the shortcuts and play sounds for Claude Code and Codex. "
            + "Quitting switches all of that off until you open JARVIS again."
        alert.addButton(withTitle: "Run in Background")
        alert.addButton(withTitle: "Quit JARVIS")
        alert.addButton(withTitle: "Cancel")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Remember my choice"
        let response = alert.runModal()
        let remember = alert.suppressionButton?.state == .on
        switch response {
        case .alertFirstButtonReturn:
            if remember { Settings.shared.set("quitChoice", "background") }
            runInBackground()
        case .alertSecondButtonReturn:
            if remember { Settings.shared.set("quitChoice", "quit") }
            quitCompletely()
        default: break
        }
    }

    func quitCompletely() {
        Log.write("quit by user")
        NSApp.terminate(nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        KokoroRenderer.shared.stop()
    }

    // MARK: Start-up helpers

    /// Only one JARVIS runs at a time. A copy at the same location gets the
    /// focus; an older copy elsewhere is asked to quit so this one takes over.
    private func handOffToRunningCopy() -> Bool {
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: JARVIS.bundleID)
            .filter { $0.processIdentifier != getpid() }
        guard !others.isEmpty, !justMoved else { return false }
        if let same = others.first(where: { $0.bundleURL?.standardizedFileURL == Paths.bundle.standardizedFileURL }) {
            DistributedNotificationCenter.default().postNotificationName(JARVIS.commandNotification, object: nil,
                                                                         userInfo: ["action": "show"], deliverImmediately: true)
            same.activate()
            NSApp.terminate(nil)
            return true
        }
        others.forEach { $0.terminate() }
        return false
    }

    private func startServices() {
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(handleCommand(_:)),
                                                            name: JARVIS.commandNotification, object: nil)
        NotificationCenter.default.addObserver(forName: Settings.changed, object: nil, queue: .main) { [weak self] _ in
            self?.updateStatusIcon()
            TerminalHook.refresh()
        }
        buildStatusItem()
        Monitors.shared.start()
        HUD.shared.start()
        CalendarWatcher.shared.start()
        MacEvents.shared.start()
        Wellbeing.shared.start()
        GitHubWatcher.shared.start()
        Updater.shared.start()
        Debrief.start()
        PhoneBridge.start()
        JarvisWallpaper.start()
        JarvisScreenSaver.start()
        TerminalHook.refresh()
        NotificationCenter.default.addObserver(forName: .jarvisActivity, object: nil, queue: .main) { [weak self] _ in
            self?.animateStatusIcon()
        }
    }

    /// The menu-bar icon pulses while JARVIS is speaking.
    private func animateStatusIcon() {
        guard iconTimer == nil else { return }
        let frames = ["waveform.circle.fill", "waveform.circle", "waveform", "waveform.circle"]
        iconTimer = Timer.scheduledTimer(withTimeInterval: 0.18, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            if !Speaker.shared.isActive {
                timer.invalidate()
                self.iconTimer = nil
                self.updateStatusIcon()
                return
            }
            self.iconFrame = (self.iconFrame + 1) % frames.count
            self.statusItem?.button?.image = NSImage(systemSymbolName: frames[self.iconFrame], accessibilityDescription: "JARVIS speaking")
        }
    }

    /// If JARVIS was moved, point the hooks and login item at the new place.
    private func refreshIntegrationsIfMoved() {
        DispatchQueue.global(qos: .utility).async {
            if ClaudeIntegration.isConnected && !ClaudeIntegration.isCurrent { try? ClaudeIntegration.connect() }
            if CodexIntegration.isConnected && !CodexIntegration.isCurrent { try? CodexIntegration.connect() }
            LoginItem.sync()
        }
    }

    @objc private func handleCommand(_ note: Notification) {
        let info = note.userInfo as? [String: String] ?? [:]
        switch info["action"] ?? "" {
        case "event": EventEngine.shared.handle(provider: info["provider"] ?? "system", event: info["event"] ?? "",
                                                summary: info["summary"])
        case "commandDone":
            TerminalHook.announce(code: Int(info["code"] ?? "0") ?? 0, seconds: Int(info["seconds"] ?? "0") ?? 0,
                                  command: info["command"] ?? "")
        case "briefing": Briefing.deliver()
        case "preview": EventEngine.shared.handle(provider: "system", event: info["event"] ?? "session-start", force: true)
        case "speak": if let text = info["text"], !text.isEmpty { Monitors.speakIfAllowed(text) }
        case "status": Monitors.speakIfAllowed(Phrases.statusReport())
        case "show": showSettings()
        default: break
        }
    }

    // MARK: Windows

    func showSettings() {
        NSApp.setActivationPolicy(.regular)
        if settingsWindow == nil { settingsWindow = SettingsWindowController() }
        settingsWindow?.showWindow(nil)
        settingsWindow?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func showWelcome() {
        NSApp.setActivationPolicy(.regular)
        welcomeWindow = WelcomeWindowController { [weak self] in
            self?.welcomeWindow = nil
            self?.enterBackgroundIfNoWindows()
        }
        welcomeWindow?.showWindow(nil)
        welcomeWindow?.window?.center()
        welcomeWindow?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func askToMoveToApplications() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.icon = NSApp.applicationIconImage
        alert.messageText = "Move JARVIS to your Applications folder?"
        alert.informativeText = Paths.isOnDiskImage
            ? "JARVIS is running from the installer disk. It needs to live in Applications to work properly. This takes a few seconds."
            : "JARVIS works best from the Applications folder, so it can start when you log in."
        alert.addButton(withTitle: "Move to Applications")
        alert.addButton(withTitle: "Quit")
        guard alert.runModal() == .alertFirstButtonReturn else { NSApp.terminate(nil); return }

        let progress = ProgressPanel(title: "Moving JARVIS to Applications…")
        progress.show()
        AppMover.move { result in
            progress.close()
            switch result {
            case .success(let destination):
                Log.write("moved to \(destination.path)")
                let config = NSWorkspace.OpenConfiguration()
                config.createsNewApplicationInstance = true
                config.arguments = ["--moved"]
                NSWorkspace.shared.openApplication(at: destination, configuration: config) { _, error in
                    if let error { Log.write("relaunch failed: \(error)") }
                    DispatchQueue.main.async {
                        if Paths.isOnDiskImage { Self.ejectDiskImage(containing: Paths.bundle) }
                        NSApp.terminate(nil)
                    }
                }
            case .failure(let error):
                let fail = NSAlert()
                fail.messageText = "JARVIS couldn't move itself"
                fail.informativeText = "Please drag JARVIS onto the Applications folder in the installer window, then open it from Applications.\n\n(\(error.localizedDescription))"
                fail.runModal()
                NSApp.terminate(nil)
            }
        }
    }

    private static func ejectDiskImage(containing url: URL) {
        let parts = url.pathComponents
        guard parts.count > 2, parts[1] == "Volumes" else { return }
        let volume = URL(fileURLWithPath: "/Volumes/\(parts[2])")
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) {
            try? NSWorkspace.shared.unmountAndEjectDevice(at: volume)
        }
    }

    // MARK: Menus

    private func buildMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About JARVIS", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let settings = appMenu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(.separator())
        let background = appMenu.addItem(withTitle: "Run in Background", action: #selector(backgroundFromMenu), keyEquivalent: "")
        background.target = self
        appMenu.addItem(withTitle: "Hide JARVIS", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        let quitItem = appMenu.addItem(withTitle: "Quit JARVIS…", action: #selector(quitFromAppMenu), keyEquivalent: "q")
        quitItem.target = self
        appItem.submenu = appMenu
        main.addItem(appItem)
        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)
        NSApp.mainMenu = main
    }

    private func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
        updateStatusIcon()
    }

    private func updateStatusIcon() {
        let on = Settings.shared.bool("masterEnabled") && !Settings.shared.isMuted
        statusItem?.button?.image = NSImage(systemSymbolName: on ? "waveform.circle.fill" : "waveform.circle",
                                            accessibilityDescription: "JARVIS")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let s = Settings.shared
        let online = NSMenuItem(title: "JARVIS Online", action: #selector(toggleMaster), keyEquivalent: "")
        online.target = self
        online.state = s.bool("masterEnabled") ? .on : .off
        menu.addItem(online)
        if s.isMuted {
            let until = Date(timeIntervalSince1970: s.double("mutedUntil"))
            let f = DateFormatter(); f.timeStyle = .short; f.dateStyle = .none
            menu.addItem(withTitle: "Muted until \(f.string(from: until))", action: nil, keyEquivalent: "")
        }
        menu.addItem(.separator())
        add(menu, "What's the time?", #selector(sayTime))
        add(menu, "Ask JARVIS…  ⌃⌥⌘Space", #selector(openAsk))
        add(menu, "Dashboard  ⌃⌥⌘H", #selector(openDashboard))
        menu.addItem(.separator())
        add(menu, "Status report", #selector(sayStatus))
        add(menu, "Morning briefing", #selector(playBriefing))
        add(menu, "Evening debrief", #selector(playDebrief))
        if FocusSession.shared.isActive {
            add(menu, "End focus session (\(FocusSession.shared.remaining))", #selector(endFocus))
        } else {
            add(menu, "Start focus session (\(Settings.shared.int("focusMinutes")) min)", #selector(startFocus))
        }
        add(menu, "Play greeting", #selector(playGreeting))

        let muteItem = NSMenuItem(title: "Mute", action: nil, keyEquivalent: "")
        let mute = NSMenu()
        for (title, tag) in [("For 30 minutes", 30), ("For 1 hour", 60), ("Until tomorrow morning", -1), ("Unmute", 0)] {
            let entry = NSMenuItem(title: title, action: #selector(muteSelected(_:)), keyEquivalent: "")
            entry.target = self
            entry.tag = tag
            mute.addItem(entry)
        }
        muteItem.submenu = mute
        menu.addItem(muteItem)
        menu.addItem(.separator())
        add(menu, "Settings…", #selector(openSettings))
        add(menu, "About JARVIS", #selector(showAbout))
        if NSApp.activationPolicy() == .regular { add(menu, "Run in Background", #selector(backgroundFromMenu)) }
        menu.addItem(.separator())
        add(menu, "Quit JARVIS", #selector(quit))
    }

    @objc private func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        let credits = NSAttributedString(string: "\(JARVIS.credit)\n\n\(JARVIS.fanNotice)\nFree, never sold.", attributes: [
            .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.labelColor,
            .paragraphStyle: { let p = NSMutableParagraphStyle(); p.alignment = .center; return p }()])
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits, .applicationName: "J.A.R.V.I.S."])
    }

    private func add(_ menu: NSMenu, _ title: String, _ action: Selector) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
    }

    @objc private func toggleMaster() { Settings.shared.set("masterEnabled", !Settings.shared.bool("masterEnabled")) }
    @objc private func sayTime() { Monitors.speakIfAllowed(Phrases.timeLine()) }
    @objc private func sayStatus() { Monitors.speakIfAllowed(Phrases.statusReport()) }
    @objc private func playBriefing() { Briefing.deliver() }
    @objc private func playDebrief() { Debrief.deliver() }
    @objc private func openAsk() { CommandBar.shared.show() }
    @objc private func openDashboard() { Dashboard.shared.show() }
    @objc private func startFocus() { FocusSession.shared.start() }
    @objc private func endFocus() { FocusSession.shared.stop(completed: false) }
    @objc private func playGreeting() { Speaker.shared.greet(clip: Speaker.greetingClip(), then: Phrases.fullGreeting()) }
    @objc func openSettings() { showSettings() }
    @objc private func quit() { quitCompletely() }
    @objc private func backgroundFromMenu() { runInBackground() }

    @objc private func muteSelected(_ sender: NSMenuItem) {
        var until: Double = 0
        switch sender.tag {
        case 0: until = 0
        case -1:
            // Until 7 AM tomorrow.
            let cal = Calendar.current
            let tomorrow = cal.date(byAdding: .day, value: 1, to: Date())!
            until = cal.date(bySettingHour: 7, minute: 0, second: 0, of: tomorrow)!.timeIntervalSince1970
        default: until = Date().addingTimeInterval(Double(sender.tag) * 60).timeIntervalSince1970
        }
        Settings.shared.set("mutedUntil", until)
        if until > 0 { Speaker.shared.stopAll() }
    }
}

/// A small floating "please wait" panel with a spinner.
final class ProgressPanel {
    private let panel: NSPanel
    init(title: String) {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 90), styleMask: [.titled], backing: .buffered, defer: false)
        panel.title = "JARVIS"
        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .regular
        spinner.startAnimation(nil)
        let row = UI.row([spinner, UI.label(title)], spacing: 12)
        row.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView?.addSubview(row)
        NSLayoutConstraint.activate([row.centerXAnchor.constraint(equalTo: panel.contentView!.centerXAnchor),
                                     row.centerYAnchor.constraint(equalTo: panel.contentView!.centerYAnchor)])
    }
    func show() { panel.center(); panel.makeKeyAndOrderFront(nil) }
    func close() { panel.orderOut(nil) }
}
