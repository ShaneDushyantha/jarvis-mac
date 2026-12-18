import AppKit

/// Settings pages added in 3.4: Ask JARVIS, Routines, iPhone & Car.
extension SettingsWindowController {

    func askTab() -> NSView {
        let cli = Brain.claudeCLI
        let field = NSTextField(string: "")
        field.placeholderString = "Try: what's on my calendar this afternoon?"
        field.widthAnchor.constraint(equalToConstant: 420).isActive = true
        let answer = UI.note("")
        let send = UI.button("Ask") {
            let q = field.stringValue
            answer.stringValue = "…"
            Brain.ask(q) { reply in answer.stringValue = reply }
        }
        (field.cell as? NSTextFieldCell)?.sendsActionOnEndEditing = false
        field.onAction { _ in send.performClick(nil) }
        return UI.page([
            UI.heading("Ask JARVIS"),
            UI.note("Press ⌃⌥⌘Space anywhere for the command bar, or choose Ask JARVIS from the menu-bar icon. Everyday commands run instantly on this Mac; anything else is answered by Claude Code and spoken back."),
            UI.row([UI.button("Open the Command Bar") { CommandBar.shared.show() }, UI.button("Open the Dashboard") { Dashboard.shared.show() }]),
            UI.heading("Try it here"),
            UI.row([field, send]),
            answer,
            UI.heading("Brain"),
            UI.statusLine(cli != nil, cli.map { "Claude Code found: \($0)" } ?? "Claude Code not found. Install it to ask open questions."),
            UI.toggle("Answer open questions with Claude Code", "askUseClaude"),
            UI.toggle("Speak answers out loud", "askSpeakAnswers"),
            UI.note("JARVIS sends your question plus the facts it already knows (time, location, and when relevant your calendar, open pull requests, weather or system stats). Claude Code isn't allowed to run commands or edit files for these questions. If answers stop, run “claude auth login” in Terminal."),
            UI.heading("Commands"),
            UI.note(Brain.help, width: 600),
        ])
    }

    func routinesTab() -> NSView {
        let hours = (0..<24).map { UI.hourName($0) }
        let hour = UI.popup(hours, selected: UI.hourName(Settings.shared.int("debriefHour"))) { index, _ in Settings.shared.set("debriefHour", index) }
        let minutes = ["00", "15", "30", "45"]
        let minute = UI.popup(minutes, selected: String(format: "%02d", Settings.shared.int("debriefMinute") / 15 * 15)) { index, _ in
            Settings.shared.set("debriefMinute", index * 15)
        }
        func shortcutField(_ key: String, _ placeholder: String) -> NSTextField {
            let f = NSTextField(string: Settings.shared.string(key))
            f.placeholderString = placeholder
            f.widthAnchor.constraint(equalToConstant: 240).isActive = true
            (f.cell as? NSTextFieldCell)?.sendsActionOnEndEditing = true
            f.onAction { control in Settings.shared.set(key, (control as! NSTextField).stringValue.trimmingCharacters(in: .whitespaces)) }
            return f
        }
        let available = UI.note("Loading your shortcuts…")
        ShortcutsRunner.list { names in
            available.stringValue = names.isEmpty ? "No shortcuts found in the Shortcuts app."
                : "Your shortcuts: " + names.prefix(25).joined(separator: " · ") + (names.count > 25 ? " …" : "")
        }
        return UI.page([
            UI.heading("Evening debrief"),
            UI.toggle("Give me a debrief at the end of the day", "eveningDebrief"),
            UI.row([UI.label("At").withWidth(190), hour, UI.label(":"), minute]),
            UI.note("Tasks Claude and Codex finished, commits pushed, focus time, your longest build and questions asked."),
            UI.row([UI.button("Play Today's Debrief") { Debrief.deliver() }]),
            UI.heading("Focus sessions"),
            UI.slider("Default length", "focusMinutes", min: 10, max: 120, step: 5) { "\(Int($0)) minutes" },
            UI.note("While a session runs, JARVIS holds every sound and announcement. Start one from the menu-bar icon, the command bar (“focus 45”) or jarvis://focus."),
            UI.row([UI.label("Run when it starts").withWidth(190), shortcutField("focusOnShortcut", "Shortcut name, e.g. Focus On")]),
            UI.row([UI.label("Run when it ends").withWidth(190), shortcutField("focusOffShortcut", "Shortcut name, e.g. Focus Off")]),
            UI.note("Tip: make two shortcuts with the “Set Focus” action to switch Do Not Disturb on and off automatically."),
            UI.row([UI.button(FocusSession.shared.isActive ? "End Focus Session" : "Start Focus Session") { [weak self] in
                if FocusSession.shared.isActive { FocusSession.shared.stop(completed: false) } else { FocusSession.shared.start() }
                self?.rebuild(keepTab: true)
            }]),
            UI.heading("Meetings"),
            UI.toggle("Mention Zoom, Meet and Teams links in meeting reminders", "meetingLinkHints"),
            UI.note("Press ⌃⌥⌘M (or say “join meeting” in the command bar) to open the link of the meeting that's starting."),
            UI.heading("Shortcuts"),
            UI.note("Run any shortcut from the command bar: “run Lights Off”, “run Start Focus Music”. Shortcuts can control your HomeKit devices, music and apps."),
            available,
        ])
    }

    func phoneTab() -> NSView {
        let status = UI.note("")
        if !PhoneBridge.iCloudAvailable {
            status.stringValue = "iCloud Drive isn't turned on for this Mac (System Settings → your name → iCloud → iCloud Drive)."
        } else if let last = PhoneBridge.lastPrepared {
            let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .short
            status.stringValue = "Last prepared \(f.string(from: last)). File: iCloud Drive › JARVIS › Briefing.wav"
        } else {
            status.stringValue = "Not prepared yet."
        }
        let prepare = UI.button("Prepare Tomorrow's Briefing Now") {
            status.stringValue = "Preparing…"
            PhoneBridge.prepare(announce: true) { ok, text in
                status.stringValue = ok ? "Ready in iCloud Drive › JARVIS › Briefing.wav\n“\(text)”" : "Couldn't prepare it: \(text)"
            }
        }
        let reveal = UI.button("Show in Finder") {
            if Paths.fm.fileExists(atPath: PhoneBridge.file.path) { NSWorkspace.shared.activateFileViewerSelecting([PhoneBridge.file]) }
            else if Paths.fm.fileExists(atPath: PhoneBridge.folder.path) { NSWorkspace.shared.open(PhoneBridge.folder) }
        }
        let steps = """
        1. On your iPhone, open Shortcuts → Automation → New Automation.
        2. Choose “CarPlay” → “Connects” (or “Alarm” → “Is Stopped” for a wake-up briefing), and set it to Run Immediately.
        3. Add the action “Get File”: iCloud Drive › JARVIS › Briefing.wav, with Show Document Picker off.
        4. Add the action “Play Sound” and save.
        Each evening your Mac refreshes the file, so the next drive starts with JARVIS.
        """
        return UI.page([
            UI.heading("JARVIS in your car"),
            UI.note("Each evening JARVIS records tomorrow's briefing (weather, first meeting, number of events) in the JARVIS voice and saves it to iCloud Drive. An iPhone automation plays it when you connect to CarPlay or stop your alarm. No iPhone app needed."),
            UI.toggle("Prepare tomorrow's briefing every evening", "phoneBriefing"),
            UI.row([prepare, reveal]),
            status,
            UI.heading("Set up your iPhone (once)"),
            UI.note(steps, width: 600),
        ])
    }
}
