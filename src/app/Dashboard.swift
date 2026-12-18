import AppKit

/// Rounded level bar in the current tint.
final class MeterView: NSView {
    var value: CGFloat = 0 { didSet { needsDisplay = true } }
    var warnAbove: CGFloat = 2
    override var intrinsicContentSize: NSSize { NSSize(width: 290, height: 7) }
    override func draw(_ dirtyRect: NSRect) {
        let track = NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        NSColor.white.withAlphaComponent(0.08).setFill()
        track.fill()
        let w = max(bounds.height, bounds.width * max(0, min(1, value)))
        let fill = NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: w, height: bounds.height), xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        let color = value > warnAbove ? NSColor.systemOrange : Theme.tint
        NSGradient(starting: color.withAlphaComponent(0.55), ending: color)?.draw(in: fill, angle: 0)
    }
}

/// Full-screen holographic overview (⌃⌥⌘H). Esc, a click or the hotkey closes it.
final class Dashboard: NSObject, NSWindowDelegate {
    static let shared = Dashboard()

    private var panel: KeyPanel?
    private var timer: Timer?
    private let reactor = ReactorView(frame: NSRect(x: 0, y: 0, width: 320, height: 320))
    private let clock = NSTextField(labelWithString: "")
    private let dateLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private var values: [String: NSTextField] = [:]
    private var meters: [String: MeterView] = [:]

    /// Extra monitors get their own panel: reactor, clock and gauges.
    private struct Satellite {
        let panel: KeyPanel
        let reactor: ReactorView
        let clock: NSTextField
        let date: NSTextField
        let gauges: [String: RingGauge]
    }
    private var satellites: [Satellite] = []
    private var screenObserver: NSObjectProtocol?

    func toggle() { if panel?.isVisible == true { close() } else { show() } }

    func show() {
        guard let screen = NSScreen.main else { return }
        CommandBar.shared.close()
        build(on: screen)
        buildSatellites(except: screen)
        if screenObserver == nil {
            screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                    object: nil, queue: .main) { [weak self] _ in
                guard let self, self.panel?.isVisible == true, let main = NSScreen.main else { return }
                self.panel?.setFrame(main.frame, display: true)
                self.buildSatellites(except: main)
                for s in self.satellites { s.panel.alphaValue = 1; s.panel.orderFrontRegardless() }
            }
        }
        for s in satellites {
            s.reactor.bootStart = Date()
            s.panel.alphaValue = 0
            s.panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.35
                s.panel.animator().alphaValue = 1
            }
        }
        guard let panel else { return }
        reactor.style = HUDStyle.current
        reactor.tint = HUDTint.current
        reactor.bootStart = Date()
        refreshFast()
        refreshSlow()
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.35
            panel.animator().alphaValue = 1
        }
        timer?.invalidate()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.refreshFast() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        _ = SystemStats.cpuUsage()
    }

    func close() {
        timer?.invalidate(); timer = nil
        let leaving = satellites
        satellites = []
        for s in leaving {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.25
                s.panel.animator().alphaValue = 0
            }, completionHandler: { s.panel.orderOut(nil) })
        }
        guard let panel, panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.25
            panel.animator().alphaValue = 0
        }, completionHandler: { panel.orderOut(nil) })
    }

    // MARK: Layout

    private func build(on screen: NSScreen) {
        values.removeAll(); meters.removeAll()
        let p = panel ?? KeyPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.setFrame(screen.frame, display: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.appearance = Theme.dark
        p.hidesOnDeactivate = false
        p.onCancel = { [weak self] in self?.close() }
        p.delegate = self

        let blur = NSVisualEffectView()
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        let grid = GridBackgroundView()
        grid.alphaValue = 0.88
        let catcher = ClickView()
        catcher.onClick = { [weak self] in self?.close() }
        let decor = HoloDecorView()
        decor.ringRadius = 250
        decor.ringCenterOffset = -41

        clock.font = .monospacedDigitSystemFont(ofSize: 72, weight: .ultraLight)
        clock.textColor = .white
        dateLabel.font = .systemFont(ofSize: 17, weight: .regular)
        dateLabel.textColor = NSColor.white.withAlphaComponent(0.6)
        statusLabel.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
        statusLabel.textColor = Theme.tint
        reactor.autoAnimate = true
        reactor.widthAnchor.constraint(equalToConstant: 320).isActive = true
        reactor.heightAnchor.constraint(equalToConstant: 320).isActive = true
        let centre = UI.column([clock, dateLabel, reactor, statusLabel], spacing: 10)
        centre.alignment = .centerX

        let left = UI.column([
            tile("System", [metric("cpu", "Processor", meter: true), metric("mem", "Memory", meter: true), metric("uptime", "Uptime")]),
            tile("Power", [metric("battery", "Battery", meter: true), metric("source", "Source")]),
            tile("Storage", [metric("disk", "Free space", meter: true)]),
            tile("Connections", [metric("net", "Network"), metric("audio", "Audio output")]),
        ], spacing: 16)
        let right = UI.column([
            tile("Weather", [metric("weather", "Now"), metric("weather2", "Today")]),
            tile("Calendar", [block("calendar")]),
            tile("GitHub", [metric("reviews", "Waiting for review"), metric("unread", "Notifications")]),
            tile("Assistants", [metric("claude", "Claude tasks today"), metric("codex", "Codex tasks today"),
                                metric("asks", "Questions asked"), metric("focus", "Focus session")]),
        ], spacing: 16)
        let hint = UI.label("esc or click to close  ·  ⌃⌥⌘Space to ask JARVIS  ·  ⌃⌥⌘H dashboard  ·  \(JARVIS.credit)", size: 12,
                            color: NSColor.white.withAlphaComponent(0.35))

        let root = NSView()
        for v in [blur, grid, decor, catcher, centre, left, right, hint] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(v)
        }
        NSLayoutConstraint.activate([
            blur.leadingAnchor.constraint(equalTo: root.leadingAnchor), blur.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            blur.topAnchor.constraint(equalTo: root.topAnchor), blur.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            grid.leadingAnchor.constraint(equalTo: root.leadingAnchor), grid.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            grid.topAnchor.constraint(equalTo: root.topAnchor), grid.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            decor.leadingAnchor.constraint(equalTo: root.leadingAnchor), decor.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            decor.topAnchor.constraint(equalTo: root.topAnchor), decor.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            catcher.leadingAnchor.constraint(equalTo: root.leadingAnchor), catcher.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            catcher.topAnchor.constraint(equalTo: root.topAnchor), catcher.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            centre.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            centre.centerYAnchor.constraint(equalTo: root.centerYAnchor, constant: -10),
            left.trailingAnchor.constraint(equalTo: centre.leadingAnchor, constant: -60),
            left.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            right.leadingAnchor.constraint(equalTo: centre.trailingAnchor, constant: 60),
            right.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            hint.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            hint.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -28),
        ])
        p.contentView = root
        panel = p
    }

    private func buildSatellites(except main: NSScreen) {
        for s in satellites { s.panel.orderOut(nil) }
        satellites = NSScreen.screens.filter { $0 != main }.map(makeSatellite)
        refreshFast()
    }

    private func makeSatellite(on screen: NSScreen) -> Satellite {
        let p = KeyPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.setFrame(screen.frame, display: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.appearance = Theme.dark
        p.hidesOnDeactivate = false
        p.onCancel = { [weak self] in self?.close() }
        p.isReleasedWhenClosed = false

        let blur = NSVisualEffectView()
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        let grid = GridBackgroundView()
        grid.alphaValue = 0.9
        let side = min(520, screen.frame.height * 0.42)
        let decor = HoloDecorView()
        decor.ringRadius = side * 0.62
        decor.ringCenterOffset = 153
        let catcher = ClickView()
        catcher.onClick = { [weak self] in self?.close() }

        let reactor = ReactorView(frame: NSRect(x: 0, y: 0, width: side, height: side))
        reactor.style = HUDStyle.current
        reactor.tint = HUDTint.current
        reactor.autoAnimate = true
        reactor.widthAnchor.constraint(equalToConstant: side).isActive = true
        reactor.heightAnchor.constraint(equalToConstant: side).isActive = true
        let clock = NSTextField(labelWithString: "")
        clock.font = .monospacedDigitSystemFont(ofSize: 64, weight: .ultraLight)
        clock.textColor = .white
        let date = NSTextField(labelWithString: "")
        date.font = .systemFont(ofSize: 15, weight: .medium)
        date.textColor = NSColor.white.withAlphaComponent(0.6)
        var gauges: [String: RingGauge] = [:]
        var row: [NSView] = []
        for (key, title) in [("cpu", "Processor"), ("mem", "Memory"), ("battery", "Power"), ("disk", "Storage")] {
            let g = RingGauge()
            g.title = title
            g.widthAnchor.constraint(equalToConstant: 150).isActive = true
            g.heightAnchor.constraint(equalToConstant: 170).isActive = true
            gauges[key] = g
            row.append(g)
        }
        let header = UI.label("J.A.R.V.I.S.  ·  AUXILIARY DISPLAY  ·  \(screen.localizedName.uppercased())", size: 12, weight: .semibold, color: Theme.tint)
        let column = UI.column([reactor, clock, date, UI.row(row, spacing: 36)], spacing: 14)
        column.alignment = .centerX

        let root = NSView()
        for v in [blur, grid, decor, catcher, header, column] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(v)
        }
        var constraints: [NSLayoutConstraint] = []
        for v in [blur, grid, decor, catcher] as [NSView] {
            constraints += [v.leadingAnchor.constraint(equalTo: root.leadingAnchor), v.trailingAnchor.constraint(equalTo: root.trailingAnchor),
                            v.topAnchor.constraint(equalTo: root.topAnchor), v.bottomAnchor.constraint(equalTo: root.bottomAnchor)]
        }
        constraints += [
            column.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            column.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            header.topAnchor.constraint(equalTo: root.topAnchor, constant: 44),
            header.centerXAnchor.constraint(equalTo: root.centerXAnchor),
        ]
        NSLayoutConstraint.activate(constraints)
        p.contentView = root
        return Satellite(panel: p, reactor: reactor, clock: clock, date: date, gauges: gauges)
    }

    private func tile(_ title: String, _ rows: [NSView]) -> NSView {
        let card = CardView(content: UI.column([UI.heading(title) as NSView] + rows, spacing: 9))
        card.widthAnchor.constraint(equalToConstant: 330).isActive = true
        return card
    }

    private func metric(_ key: String, _ name: String, meter: Bool = false) -> NSView {
        let label = UI.label(name, size: 12.5, color: NSColor.white.withAlphaComponent(0.6))
        let value = UI.label("…", size: 13, weight: .semibold, color: .white)
        value.alignment = .right
        values[key] = value
        let line = NSStackView()
        line.orientation = .horizontal
        line.setViews([label], in: .leading)
        line.setViews([value], in: .trailing)
        line.widthAnchor.constraint(equalToConstant: 294).isActive = true
        guard meter else { return line }
        let bar = MeterView()
        bar.widthAnchor.constraint(equalToConstant: 294).isActive = true
        bar.heightAnchor.constraint(equalToConstant: 7).isActive = true
        meters[key] = bar
        return UI.column([line, bar], spacing: 5)
    }

    private func block(_ key: String) -> NSView {
        let text = NSTextField(wrappingLabelWithString: "…")
        text.font = .systemFont(ofSize: 12.5)
        text.textColor = .white
        text.preferredMaxLayoutWidth = 294
        text.widthAnchor.constraint(equalToConstant: 294).isActive = true
        values[key] = text
        return text
    }

    private func set(_ key: String, _ text: String, meter: CGFloat? = nil, warnAbove: CGFloat = 2) {
        values[key]?.stringValue = text
        if let meter { meters[key]?.warnAbove = warnAbove; meters[key]?.value = meter }
    }

    // MARK: Data

    private func refreshFast() {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        clock.stringValue = f.string(from: Date())
        dateLabel.stringValue = Phrases.date().uppercased()
        let s = Settings.shared
        statusLabel.stringValue = [s.bool("masterEnabled") ? (s.isMuted ? "MUTED" : "ALL SYSTEMS ONLINE") : "OFFLINE",
                                   KokoroRenderer.shared.isInstalled ? "VOICE READY" : "VOICE MISSING",
                                   QuietRules.reason().map { "QUIET: \($0.uppercased())" } ?? "LISTENING FOR EVENTS"].joined(separator: "  ·  ")

        let cpu = SystemStats.cpuUsage()
        set("cpu", "\(Int(cpu * 100))%", meter: CGFloat(cpu), warnAbove: 0.85)
        let mem = SystemStats.memory()
        set("mem", String(format: "%.1f of %.0f GB", mem.used, mem.total), meter: CGFloat(mem.used / max(mem.total, 1)), warnAbove: 0.9)
        set("uptime", SystemStats.uptime)
        if let b = SystemState.battery() {
            set("battery", "\(b.percent)%", meter: CGFloat(b.percent) / 100)
            set("source", b.charging ? "Charging" : (b.onAC ? "Power adapter" : "Battery"))
        } else {
            set("battery", "No battery", meter: 1)
            set("source", "Power adapter")
        }
        let disk = SystemStats.storage()
        set("disk", String(format: "%.0f GB of %.0f GB", disk.free, disk.total), meter: CGFloat(1 - disk.free / max(disk.total, 1)), warnAbove: 0.92)
        set("net", MacEvents.shared.isOnline ? (MacEvents.wifiName().map { "Wi-Fi · \($0)" } ?? "Online") : "Offline")
        set("audio", MacEvents.defaultOutputName() ?? "Unknown")
        let st = Stats.shared
        set("claude", "\(st.count("claude-complete"))")
        set("codex", "\(st.count("openai-complete"))")
        set("asks", "\(st.count("asks"))")
        set("focus", FocusSession.shared.remaining)

        for sat in satellites {
            sat.clock.stringValue = clock.stringValue
            sat.date.stringValue = dateLabel.stringValue
            sat.gauges["cpu"]?.value = CGFloat(cpu); sat.gauges["cpu"]?.text = "\(Int(cpu * 100))%"; sat.gauges["cpu"]?.warnAbove = 0.85
            sat.gauges["mem"]?.value = CGFloat(mem.used / max(mem.total, 1)); sat.gauges["mem"]?.text = String(format: "%.1f GB", mem.used)
            sat.gauges["mem"]?.warnAbove = 0.9
            if let b = SystemState.battery() {
                sat.gauges["battery"]?.value = CGFloat(b.percent) / 100; sat.gauges["battery"]?.text = "\(b.percent)%"
            } else {
                sat.gauges["battery"]?.value = 1; sat.gauges["battery"]?.text = "AC"
            }
            sat.gauges["disk"]?.value = CGFloat(1 - disk.free / max(disk.total, 1)); sat.gauges["disk"]?.text = String(format: "%.0f GB", disk.free)
            sat.gauges["disk"]?.warnAbove = 0.92
        }
    }

    private func refreshSlow() {
        Weather.fetch { [weak self] w in
            guard let w else { self?.set("weather", "Unavailable"); self?.set("weather2", "Set a location in Briefing"); return }
            self?.set("weather", "\(w.temperature)° \(w.condition), \(w.place)")
            self?.set("weather2", "High \(w.high)° · rain \(w.rainChance)%")
        }
        if CalendarWatcher.shared.isAuthorized {
            let now = Date()
            let end = Calendar.current.date(bySettingHour: 23, minute: 59, second: 59, of: now) ?? now
            let events = CalendarWatcher.shared.events(from: now, to: end).prefix(4)
            set("calendar", events.isEmpty ? "Nothing else today." :
                events.map { "\(Phrases.time($0.startDate))   \($0.title ?? "Untitled")" }.joined(separator: "\n"))
        } else {
            set("calendar", "Calendar access not allowed (Settings → Briefing).")
        }
        if GitHubWatcher.cli != nil {
            GitHubWatcher.shared.reviewCount { [weak self] n in self?.set("reviews", n.map(String.init) ?? "—") }
            set("unread", GitHubWatcher.shared.unreadCount.map(String.init) ?? (Settings.shared.bool("githubAlerts") ? "…" : "Alerts off"))
        } else {
            set("reviews", "GitHub CLI not installed")
            set("unread", "—")
        }
    }
}
