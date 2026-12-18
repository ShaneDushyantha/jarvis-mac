import AppKit
import Carbon
import Foundation

// MARK: - The brain: local commands first, Claude Code for everything else

enum Brain {
    static var claudeCLI: String? {
        [Paths.home.appendingPathComponent(".local/bin/claude").path, "/opt/homebrew/bin/claude", "/usr/local/bin/claude",
         Paths.home.appendingPathComponent(".claude/local/claude").path].first { Paths.fm.isExecutableFile(atPath: $0) }
    }

    static let examples = ["Briefing", "Status", "Weather", "Dashboard", "Focus 25", "Debrief", "Join meeting"]

    static let help = """
    Try: “briefing”, “debrief”, “status”, “weather”, “what time is it”, “dashboard”, “focus 25”, “stop focus”, \
    “mute 30”, “unmute”, “join meeting”, “run <shortcut name>”, “open <app>”, “say <text>”. \
    Anything else goes to Claude Code, for example “what's on my calendar this afternoon?” or “summarise my open pull requests”.
    """

    private static func speak(_ text: String) {
        guard Settings.shared.bool("askSpeakAnswers") else { return }
        if let line = Summary.speakable(text) { Speaker.shared.say(line) }
    }

    /// Handles one request. `reply` gets the text to show (on the main thread).
    static func ask(_ raw: String, reply: @escaping (String) -> Void) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        Stats.shared.record("asks")
        let q = text.lowercased()
        func has(_ list: [String]) -> Bool { list.contains { q.contains($0) } }
        func say(_ line: String) { reply(line); speak(line) }
        func after(_ prefixes: [String]) -> String? {
            for p in prefixes where q.hasPrefix(p) { return String(text.dropFirst(p.count)).trimmingCharacters(in: .whitespaces) }
            return nil
        }
        let number = q.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap { Int($0) }.first

        if q == "help" || q == "?" || q.hasPrefix("what can you do") {
            reply(help); speak("I can brief you, report status, run your shortcuts, start focus sessions and answer questions with Claude.")
            return
        }
        if let line = after(["say "]), !line.isEmpty { reply(line); Speaker.shared.say(line); return }
        if let name = after(["run shortcut ", "run ", "shortcut "]), !name.isEmpty {
            reply("Running \(name)…")
            ShortcutsRunner.run(name) { match in
                say(match.map { "Done. \($0) has run, \(Phrases.title)." } ?? "I couldn't find a shortcut called \(name).")
            }
            return
        }
        if let app = after(["open ", "launch "]), !app.isEmpty {
            DispatchQueue.global(qos: .userInitiated).async {
                let status = runTool("/usr/bin/open", ["-a", app], timeout: 10)
                DispatchQueue.main.async { say(status == 0 ? "Opening \(app), \(Phrases.title)." : "I couldn't find an app called \(app).") }
            }
            return
        }
        if has(["dashboard", "overview"]) { Dashboard.shared.show(); reply("Dashboard online."); return }
        if has(["stop focus", "end focus", "cancel focus"]) { FocusSession.shared.stop(completed: false); reply("Focus session ended."); return }
        if q.hasPrefix("focus") || has(["focus session", "start focus", "focus mode"]) {
            FocusSession.shared.start(minutes: number)
            reply("Focus protocol engaged for \(number ?? Settings.shared.int("focusMinutes")) minutes.")
            return
        }
        if has(["unmute"]) { Settings.shared.set("mutedUntil", 0.0); say("I'm back, \(Phrases.title)."); return }
        if q.hasPrefix("mute") || has(["be quiet", "silence"]) {
            let minutes = (number ?? 60) * (q.contains("hour") ? 60 : 1)
            Settings.shared.set("mutedUntil", Date().addingTimeInterval(Double(minutes) * 60).timeIntervalSince1970)
            Speaker.shared.stopAll()
            reply("Muted for \(minutes) minutes.")
            return
        }
        if has(["join meeting", "join the meeting", "join call", "join the call"]) || q == "join" {
            reply("Looking for your meeting link…"); MeetingLinks.joinNext(); return
        }
        if has(["debrief"]) {
            Debrief.compose { line in reply(line); Speaker.shared.greet(clip: EventEngine.shared.pickClip("session-end"), then: line) }
            return
        }
        if has(["briefing", "brief me", "good morning"]) {
            Briefing.compose { line in reply(line); Speaker.shared.greet(clip: Speaker.greetingClip(), then: line) }
            return
        }
        if has(["what time", "time is it", "the time"]) || q == "time" { say(Phrases.timeLine()); return }
        if has(["what day", "today's date", "the date"]) || q == "date" { say(Phrases.dateLine()); return }
        if q == "status" || has(["status report", "system status", "systems check"]) { say(Phrases.statusReport()); return }
        if has(["battery", "power level"]), let b = SystemState.battery() {
            say("Power is at \(b.percent) percent\(b.charging ? " and charging" : (b.onAC ? " on mains power" : " on battery")), \(Phrases.title).")
            return
        }
        if has(["weather", "temperature", "rain"]) && !has(["tomorrow", "week"]) {
            Weather.fetch { w in
                guard let w else { say("I couldn't reach the weather service, \(Phrases.title)."); return }
                say("In \(w.place) it's \(w.temperature) degrees and \(w.condition), with a high of \(w.high) and a \(w.rainChance) percent chance of rain.")
            }
            return
        }

        // Open question: Claude Code.
        guard Settings.shared.bool("askUseClaude"), let cli = claudeCLI else {
            say("I can brief you, report status and run your shortcuts. For open questions I need Claude Code, which I can't find on this Mac.")
            return
        }
        reply("Thinking…")
        context(for: q) { block in
            runClaude(cli, question: text, context: block) { answer in
                reply(answer)
                speak(answer)
            }
        }
    }

    /// Facts JARVIS already knows, so Claude can answer without running tools.
    private static func context(for q: String, completion: @escaping (String) -> Void) {
        final class Lines: @unchecked Sendable { var items: [String] = [] }
        let box = Lines()
        box.items.append("Now: \(Phrases.time()) on \(Phrases.date()).")
        if let place = LocationService.shared.placeName { box.items.append("Location: \(place).") }
        if let b = SystemState.battery() { box.items.append("Battery: \(b.percent)%\(b.charging ? ", charging" : "").") }
        let group = DispatchGroup()
        let wantsCalendar = ["calendar", "meeting", "schedule", "today", "tomorrow", "afternoon", "morning", "busy", "free", "event"].contains { q.contains($0) }
        if wantsCalendar && CalendarWatcher.shared.isAuthorized {
            let cal = Calendar.current
            let start = cal.startOfDay(for: Date())
            let end = cal.date(byAdding: .day, value: 2, to: start)!
            let f = DateFormatter(); f.dateFormat = "EEE h:mm a"
            let events = CalendarWatcher.shared.events(from: start, to: end).prefix(20)
            box.items.append("Calendar (today and tomorrow): " + (events.isEmpty ? "no events." :
                events.map { "\(f.string(from: $0.startDate)) \($0.title ?? "Untitled")" }.joined(separator: "; ") + "."))
        }
        if ["pull request", "pr ", "prs", "github", "review", "repo"].contains(where: { q.contains($0) }), let gh = GitHubWatcher.cli {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                let waiting = captureTool(gh, ["search", "prs", "--review-requested=@me", "--state=open", "--json", "title,repository,url", "--limit", "15"], timeout: 10)
                let mine = captureTool(gh, ["search", "prs", "--author=@me", "--state=open", "--json", "title,repository,url", "--limit", "15"], timeout: 10)
                DispatchQueue.main.async {
                    box.items.append("Open PRs waiting for my review (JSON): \(waiting.output.prefix(3000))")
                    box.items.append("My open PRs (JSON): \(mine.output.prefix(3000))")
                    group.leave()
                }
            }
        }
        if ["weather", "rain", "temperature", "umbrella", "hot", "cold"].contains(where: { q.contains($0) }) {
            group.enter()
            Weather.fetch { now in
                if let now { box.items.append("Weather now in \(now.place): \(now.temperature)°, \(now.condition), high \(now.high)°, rain \(now.rainChance)%.") }
                Weather.tomorrow { t in
                    if let t { box.items.append("Tomorrow: high \(t.high)°, \(t.condition), rain \(t.rainChance)%.") }
                    group.leave()
                }
            }
        }
        if ["cpu", "memory", "ram", "storage", "disk", "space", "slow"].contains(where: { q.contains($0) }) {
            let mem = SystemStats.memory(), disk = SystemStats.storage()
            box.items.append(String(format: "Memory: %.1f of %.0f GB used. Storage: %.0f GB free of %.0f GB. Uptime %@.",
                                mem.used, mem.total, disk.free, disk.total, SystemStats.uptime))
        }
        group.notify(queue: .main) { completion(box.items.joined(separator: "\n")) }
    }

    private static func runClaude(_ cli: String, question: String, context: String, completion: @escaping (String) -> Void) {
        let persona = """
        You are J.A.R.V.I.S., a calm, dryly witty British AI assistant running on the user's Mac. Address the user as "\(Phrases.title)". \
        Reply in at most three short sentences that sound natural spoken aloud: no markdown, no bullet points, no code unless asked. \
        Use the context block when it is relevant. If you can't know something, say so briefly.
        """
        let prompt = "Context:\n\(context)\n\nRequest: \(question)"
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: cli)
            p.arguments = ["-p", "--no-session-persistence", "--output-format", "text", "--append-system-prompt", persona,
                           "--disallowedTools", "Bash", "Edit", "Write", "NotebookEdit"]
            var env = ProcessInfo.processInfo.environment
            env["PATH"] = "\(Paths.home.path)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
            env["JARVIS_INTERNAL"] = "1"
            p.environment = env
            Paths.prepare()
            p.currentDirectoryURL = Paths.support
            let input = Pipe(), output = Pipe()
            p.standardInput = input
            p.standardOutput = output
            p.standardError = FileHandle.nullDevice
            final class Box: @unchecked Sendable { var data = Data() }
            let box = Box()
            let done = DispatchSemaphore(value: 0)
            var answer: String
            do {
                try p.run()
                let reader = output.fileHandleForReading
                DispatchQueue.global(qos: .utility).async { box.data = reader.readDataToEndOfFile(); done.signal() }
                try? input.fileHandleForWriting.write(contentsOf: Data(prompt.utf8))
                try? input.fileHandleForWriting.close()
                if done.wait(timeout: .now() + 120) == .timedOut {
                    p.terminate()
                    answer = "That took too long, \(Phrases.title). Claude Code didn't answer in time."
                } else {
                    p.waitUntilExit()
                    let text = String(data: box.data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if p.terminationStatus == 0 && !text.isEmpty {
                        answer = text
                    } else {
                        answer = "Claude Code didn't answer, \(Phrases.title). If it's signed out, run claude auth login in Terminal."
                        Log.write("ask: claude exited \(p.terminationStatus): \(text.prefix(200))")
                    }
                }
            } catch {
                answer = "I couldn't start Claude Code: \(error.localizedDescription)"
            }
            let final = answer
            DispatchQueue.main.async { completion(final) }
        }
    }
}

// MARK: - The command bar (⌃⌥⌘Space)

final class KeyPanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

final class CommandBar: NSObject, NSTextFieldDelegate, NSWindowDelegate {
    static let shared = CommandBar()

    private var panel: KeyPanel?
    private let field = NSTextField()
    private let answer = NSTextField(wrappingLabelWithString: "")
    private let reactor = ReactorView(frame: NSRect(x: 0, y: 0, width: 54, height: 54))
    private let chips = NSStackView()
    private var history: [String] = []
    private var historyIndex = 0
    private var busy = false
    private let width: CGFloat = 720

    func toggle() {
        if panel?.isVisible == true { close() } else { show() }
    }

    func show() {
        if panel == nil { build() }
        guard let panel else { return }
        reactor.style = HUDStyle.current
        reactor.tint = HUDTint.current
        field.stringValue = ""
        answer.stringValue = ""
        answer.isHidden = true
        chips.isHidden = false
        layoutHeight()
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: f.midX - width / 2, y: f.minY + f.height * 0.68))
        }
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeFirstResponder(field)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            panel.animator().alphaValue = 1
        }
    }

    func close() {
        guard let panel, panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.15
            panel.animator().alphaValue = 0
        }, completionHandler: { panel.orderOut(nil) })
    }

    private func build() {
        let p = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: width, height: 120),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .floating
        p.isMovableByWindowBackground = true
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.appearance = Theme.dark
        p.delegate = self
        p.onCancel = { [weak self] in self?.close() }

        let root = NSView()
        root.wantsLayer = true
        root.layer?.cornerRadius = 20
        root.layer?.backgroundColor = NSColor(calibratedRed: 0.02, green: 0.05, blue: 0.09, alpha: 0.94).cgColor
        root.layer?.borderWidth = 1
        root.layer?.borderColor = Theme.tint.withAlphaComponent(0.45).cgColor
        p.contentView = root

        reactor.autoAnimate = true
        reactor.showsBackdrop = false
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 22, weight: .light)
        field.textColor = .white
        field.placeholderAttributedString = NSAttributedString(string: "Ask JARVIS anything…", attributes: [
            .foregroundColor: NSColor.white.withAlphaComponent(0.35), .font: NSFont.systemFont(ofSize: 22, weight: .light)])
        field.delegate = self
        field.cell?.isScrollable = true
        field.cell?.wraps = false

        answer.font = .systemFont(ofSize: 14.5)
        answer.textColor = NSColor.white.withAlphaComponent(0.88)
        answer.preferredMaxLayoutWidth = width - 104
        answer.isSelectable = true

        chips.orientation = .horizontal
        chips.spacing = 8
        for example in Brain.examples {
            let chip = NSButton(title: example, target: nil, action: nil)
            chip.bezelStyle = .rounded
            chip.controlSize = .small
            chip.onAction { [weak self] _ in self?.submit(example) }
            chips.addArrangedSubview(chip)
        }
        let hint = UI.label("↩ ask · esc close · ↑ previous", size: 11, color: NSColor.white.withAlphaComponent(0.3))

        for v in [reactor, field, answer, chips, hint] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(v) }
        NSLayoutConstraint.activate([
            reactor.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 18),
            reactor.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),
            reactor.widthAnchor.constraint(equalToConstant: 54), reactor.heightAnchor.constraint(equalToConstant: 54),
            field.leadingAnchor.constraint(equalTo: reactor.trailingAnchor, constant: 14),
            field.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
            field.centerYAnchor.constraint(equalTo: reactor.centerYAnchor),
            answer.leadingAnchor.constraint(equalTo: field.leadingAnchor),
            answer.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
            answer.topAnchor.constraint(equalTo: reactor.bottomAnchor, constant: 10),
            chips.leadingAnchor.constraint(equalTo: field.leadingAnchor),
            chips.topAnchor.constraint(equalTo: reactor.bottomAnchor, constant: 8),
            hint.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -18),
            hint.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -10),
        ])
        panel = p
    }

    private func layoutHeight() {
        guard let panel else { return }
        var height: CGFloat = 122
        if !answer.isHidden {
            let size = answer.attributedStringValue.boundingRect(with: NSSize(width: width - 104, height: 600),
                                                                 options: [.usesLineFragmentOrigin, .usesFontLeading]).size
            height = min(560, 82 + 10 + ceil(size.height) + 36)
        }
        var frame = panel.frame
        frame.origin.y += frame.height - height
        frame.size = NSSize(width: width, height: height)
        panel.setFrame(frame, display: true, animate: panel.isVisible)
    }

    private func submit(_ text: String) {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, !busy else { return }
        history.append(query)
        historyIndex = history.count
        field.stringValue = query
        busy = true
        chips.isHidden = true
        show(answerText: "…")
        Brain.ask(query) { [weak self] reply in
            guard let self else { return }
            self.show(answerText: reply)
            if reply != "Thinking…" { self.busy = false }
            if reply == "Dashboard online." { self.close() }
        }
        // Local commands answer at once; unblock after a moment either way.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            if self?.answer.stringValue != "Thinking…" { self?.busy = false }
        }
    }

    private func show(answerText: String) {
        answer.stringValue = answerText
        answer.isHidden = false
        layoutHeight()
    }

    // MARK: NSTextFieldDelegate

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            submit(field.stringValue); return true
        case #selector(NSResponder.cancelOperation(_:)):
            close(); return true
        case #selector(NSResponder.moveUp(_:)):
            guard !history.isEmpty else { return true }
            historyIndex = max(0, historyIndex - 1)
            field.stringValue = history[historyIndex]
            return true
        case #selector(NSResponder.moveDown(_:)):
            guard !history.isEmpty else { return true }
            historyIndex = min(history.count, historyIndex + 1)
            field.stringValue = historyIndex < history.count ? history[historyIndex] : ""
            return true
        default:
            return false
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        if !busy { close() }
    }
}
