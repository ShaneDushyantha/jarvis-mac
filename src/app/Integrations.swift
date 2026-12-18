import AppKit
import Foundation

// MARK: - Shared hooks.json editing (Claude Code and Codex use the same shape)

enum HookFile {
    enum Failure: LocalizedError {
        case unreadable(String)
        var errorDescription: String? {
            switch self { case .unreadable(let path): return "\(path) isn't valid JSON, so JARVIS left it untouched." }
        }
    }

    static func load(_ url: URL) throws -> [String: Any] {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return [:] }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Failure.unreadable(url.path.replacingOccurrences(of: Paths.home.path, with: "~"))
        }
        return object
    }

    static func save(_ root: [String: Any], to url: URL) throws {
        try Paths.fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // One rolling backup of the user's file before JARVIS edits it.
        if Paths.fm.fileExists(atPath: url.path) {
            let backup = url.appendingPathExtension("jarvis-backup")
            try? Paths.fm.removeItem(at: backup)
            try? Paths.fm.copyItem(at: url, to: backup)
        }
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try data.write(to: url, options: .atomic)
    }

    static func isJarvisCommand(_ command: String) -> Bool {
        command.contains("jarvis-hook.sh") || command.contains("jarvis-codex-hook.sh")
            || command.contains("JARVIS.app/Contents/MacOS/JARVIS")
    }

    static func commands(in root: [String: Any]) -> [String] {
        guard let hooks = root["hooks"] as? [String: Any] else { return [] }
        return hooks.values.compactMap { $0 as? [[String: Any]] }.flatMap { $0 }
            .compactMap { $0["hooks"] as? [[String: Any]] }.flatMap { $0 }
            .compactMap { $0["command"] as? String }
    }

    /// Removes every JARVIS hook (any version) and keeps everything else.
    static func stripJarvis(_ root: inout [String: Any]) {
        guard var hooks = root["hooks"] as? [String: Any] else { return }
        for (event, value) in hooks {
            guard let groups = value as? [[String: Any]] else { continue }
            let kept: [[String: Any]] = groups.compactMap { group in
                guard let handlers = group["hooks"] as? [[String: Any]] else { return group }
                let remaining = handlers.filter { !isJarvisCommand(($0["command"] as? String) ?? "") }
                if remaining.isEmpty { return nil }
                var copy = group; copy["hooks"] = remaining; return copy
            }
            if kept.isEmpty { hooks.removeValue(forKey: event) } else { hooks[event] = kept }
        }
        if hooks.isEmpty { root.removeValue(forKey: "hooks") } else { root["hooks"] = hooks }
    }

    static func command(provider: String, event: String) -> String {
        let exe = Paths.shellQuote(Paths.executable.path)
        return "[ -x \(exe) ] && \(exe) --event \(provider) \(event) || true"
    }
}

// MARK: - Claude Code

enum ClaudeIntegration {
    static var settingsURL: URL { Paths.home.appendingPathComponent(".claude/settings.json") }

    static var detected: Bool {
        Paths.fm.fileExists(atPath: Paths.home.appendingPathComponent(".claude").path)
            || ["/opt/homebrew/bin/claude", "/usr/local/bin/claude", Paths.home.appendingPathComponent(".local/bin/claude").path]
                .contains { Paths.fm.fileExists(atPath: $0) }
    }

    // (Claude hook event, JARVIS sound, Notification matcher)
    static let mapping: [(String, String, String?)] = [
        ("SessionStart", "session-start", nil),
        ("UserPromptSubmit", "acknowledge", nil),
        ("Stop", "complete", nil),
        ("PostToolUseFailure", "error", nil),
        ("StopFailure", "api-error", nil),
        ("Notification", "input-required", "permission_prompt|idle_prompt|agent_needs_input|elicitation_dialog"),
        ("PreCompact", "resource-limit", nil),
        ("SubagentStart", "subagent", nil),
        ("SessionEnd", "session-end", nil),
    ]

    static var isConnected: Bool {
        let commands = (try? HookFile.commands(in: HookFile.load(settingsURL))) ?? []
        return commands.contains { $0.contains("--event claude") }
    }

    static var isCurrent: Bool {
        let commands = (try? HookFile.commands(in: HookFile.load(settingsURL))) ?? []
        let ours = commands.filter(HookFile.isJarvisCommand)
        return ours.count == mapping.count && ours.allSatisfy { $0.contains(Paths.executable.path) && $0.contains("--event claude") }
    }

    static func connect() throws {
        var root = try HookFile.load(settingsURL)
        HookFile.stripJarvis(&root)
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        for (hookEvent, sound, matcher) in mapping {
            let handler: [String: Any] = ["type": "command", "command": HookFile.command(provider: "claude", event: sound),
                                          "async": true, "timeout": 5]
            var group: [String: Any] = ["hooks": [handler]]
            if let matcher { group["matcher"] = matcher }
            var groups = hooks[hookEvent] as? [[String: Any]] ?? []
            groups.append(group)
            hooks[hookEvent] = groups
        }
        root["hooks"] = hooks
        try HookFile.save(root, to: settingsURL)
        Log.write("Claude Code hooks connected")
    }

    static func disconnect() throws {
        guard Paths.fm.fileExists(atPath: settingsURL.path) else { return }
        var root = try HookFile.load(settingsURL)
        let before = HookFile.commands(in: root).count
        HookFile.stripJarvis(&root)
        if HookFile.commands(in: root).count != before { try HookFile.save(root, to: settingsURL) }
        Log.write("Claude Code hooks removed")
    }
}

// MARK: - Codex / ChatGPT Work (user-level ~/.codex/hooks.json)

enum CodexIntegration {
    static var home: URL { Paths.home.appendingPathComponent(".codex") }
    static var hooksURL: URL { home.appendingPathComponent("hooks.json") }

    static var detected: Bool {
        Paths.fm.fileExists(atPath: home.path)
            || Paths.fm.fileExists(atPath: "/Applications/ChatGPT.app")
            || Paths.fm.fileExists(atPath: "/Applications/Codex.app")
    }

    // (Codex hook event, JARVIS sound, run in background)
    static let mapping: [(String, String, Bool)] = [
        ("SessionStart", "session-start", true),
        ("UserPromptSubmit", "acknowledge", true),
        ("Stop", "complete", true),
        ("PermissionRequest", "input-required", true),
        ("PreCompact", "resource-limit", true),
        ("SubagentStart", "subagent", true),
        ("SessionEnd", "session-end", false),   // Codex always runs SessionEnd synchronously
    ]

    static var isConnected: Bool {
        let commands = (try? HookFile.commands(in: HookFile.load(hooksURL))) ?? []
        return commands.contains { $0.contains("--event openai") }
    }

    static var isCurrent: Bool {
        let commands = (try? HookFile.commands(in: HookFile.load(hooksURL))) ?? []
        let ours = commands.filter(HookFile.isJarvisCommand)
        return ours.count == mapping.count && ours.allSatisfy { $0.contains(Paths.executable.path) && $0.contains("--event openai") }
    }

    static func connect() throws {
        var root = try HookFile.load(hooksURL)
        HookFile.stripJarvis(&root)
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        for (hookEvent, sound, background) in mapping {
            var handler: [String: Any] = ["type": "command", "command": HookFile.command(provider: "openai", event: sound),
                                          "timeout": background ? 5 : 2]
            if background { handler["async"] = true }
            var groups = hooks[hookEvent] as? [[String: Any]] ?? []
            groups.append(["hooks": [handler]])
            hooks[hookEvent] = groups
        }
        root["hooks"] = hooks
        try HookFile.save(root, to: hooksURL)
        Log.write("Codex hooks connected")
    }

    static func disconnect() throws {
        guard Paths.fm.fileExists(atPath: hooksURL.path) else { return }
        var root = try HookFile.load(hooksURL)
        let before = HookFile.commands(in: root).count
        HookFile.stripJarvis(&root)
        if HookFile.commands(in: root).count != before { try HookFile.save(root, to: hooksURL) }
        Log.write("Codex hooks removed")
    }

    /// Codex CLI, used only to remove the 2.x plugin.
    static var cli: String? {
        ["/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
         "/Applications/Codex.app/Contents/Resources/codex", "/opt/homebrew/bin/codex", "/usr/local/bin/codex"]
            .first { Paths.fm.isExecutableFile(atPath: $0) }
    }
}

// MARK: - Start at login

enum LoginItem {
    static var isEnabled: Bool { Paths.fm.fileExists(atPath: Paths.launchAgent.path) }

    static func enable() {
        let plist: [String: Any] = [
            "Label": "\(JARVIS.bundleID).login",
            "ProgramArguments": [Paths.executable.path, "--login"],
            "RunAtLoad": true,
            "ProcessType": "Interactive",
            "LimitLoadToSessionType": "Aqua",
            "AssociatedBundleIdentifiers": [JARVIS.bundleID],
        ]
        do {
            try Paths.fm.createDirectory(at: Paths.launchAgent.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: Paths.launchAgent, options: .atomic)
            Log.write("login item enabled")
        } catch { Log.write("login item failed: \(error)") }
    }

    /// Deleting the file is what keeps it off after the next login. (No
    /// `launchctl bootout`: when launchd started this very process, that
    /// would quit JARVIS on the spot.)
    static func disable() {
        try? Paths.fm.removeItem(at: Paths.launchAgent)
        Log.write("login item disabled")
    }

    static func sync() {
        if Settings.shared.bool("launchAtLogin") {
            if !isEnabled || !((try? String(contentsOf: Paths.launchAgent, encoding: .utf8))?.contains(Paths.executable.path) ?? false) { enable() }
        } else if isEnabled { disable() }
    }
}

@discardableResult
func runTool(_ path: String, _ arguments: [String], timeout: TimeInterval = 15) -> Int32 {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = arguments
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    p.standardInput = FileHandle.nullDevice
    do { try p.run() } catch { return -1 }
    let deadline = Date().addingTimeInterval(timeout)
    while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
    if p.isRunning { p.terminate(); return -2 }
    return p.terminationStatus
}

// MARK: - Earlier JARVIS versions (2.x used Hammerspoon and ~/.jarvis-voice)

enum Legacy {
    static let runtime = Paths.home.appendingPathComponent(".jarvis-voice")
    static let hammerspoonConfig = Paths.home.appendingPathComponent(".hammerspoon/init.lua")
    static let oldAgent = Paths.home.appendingPathComponent("Library/LaunchAgents/local.jarvis.app.plist")

    static var hammerspoonConfigIsOurs: Bool {
        ((try? String(contentsOf: hammerspoonConfig, encoding: .utf8)) ?? "").contains("J.A.R.V.I.S.")
    }

    static var claudeHasOldHooks: Bool {
        ((try? HookFile.commands(in: HookFile.load(ClaudeIntegration.settingsURL))) ?? []).contains { $0.contains("jarvis-hook.sh") }
    }

    static var found: Bool {
        Paths.fm.fileExists(atPath: runtime.path) || hammerspoonConfigIsOurs
            || Paths.fm.fileExists(atPath: oldAgent.path) || claudeHasOldHooks
    }

    /// Imports old preferences, then moves every 2.x piece to the Trash (recoverable).
    static func cleanUp() -> [String] {
        var notes: [String] = []
        let oldSettings = runtime.appendingPathComponent("settings.json")
        if let data = try? Data(contentsOf: oldSettings),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let keep = object.filter { Settings.defaults[$0.key] != nil && $0.key != "mutedUntil" && $0.key != "launchAtLogin" }
            DispatchQueue.main.sync { Settings.shared.update(keep) }
            notes.append("Kept your earlier preferences")
        }
        if Paths.fm.fileExists(atPath: oldAgent.path) {
            runTool("/bin/launchctl", ["bootout", "gui/\(getuid())/local.jarvis.app"])
            try? Paths.fm.trashItem(at: oldAgent, resultingItemURL: nil)
        }
        if claudeHasOldHooks, var root = try? HookFile.load(ClaudeIntegration.settingsURL) {
            HookFile.stripJarvis(&root)
            try? HookFile.save(root, to: ClaudeIntegration.settingsURL)
        }
        if let codex = CodexIntegration.cli {
            runTool(codex, ["plugin", "remove", "jarvis-sounds@jarvis-local"])
            runTool(codex, ["plugin", "marketplace", "remove", "jarvis-local"])
        }
        if hammerspoonConfigIsOurs {
            DispatchQueue.main.sync {
                NSRunningApplication.runningApplications(withBundleIdentifier: "org.hammerspoon.Hammerspoon").forEach { $0.terminate() }
            }
            try? Paths.fm.trashItem(at: hammerspoonConfig, resultingItemURL: nil)
            notes.append("Hammerspoon is no longer needed. You can delete it from Applications if you don't use it for anything else.")
        }
        if Paths.fm.fileExists(atPath: runtime.path) {
            do { try Paths.fm.trashItem(at: runtime, resultingItemURL: nil); notes.append("Moved the old JARVIS 2 files to the Trash") }
            catch { notes.append("Couldn't move ~/.jarvis-voice to the Trash: \(error.localizedDescription)") }
        }
        Log.write("legacy cleanup: \(notes.joined(separator: "; "))")
        return notes
    }
}

// MARK: - Moving into Applications

enum AppMover {
    static func move(completion: @escaping (Result<URL, Error>) -> Void) {
        let source = Paths.bundle
        DispatchQueue.global(qos: .userInitiated).async {
            var lastError: Error = CocoaError(.fileWriteUnknown)
            for folder in [URL(fileURLWithPath: "/Applications"), Paths.home.appendingPathComponent("Applications")] {
                let destination = folder.appendingPathComponent("JARVIS.app")
                do {
                    try Paths.fm.createDirectory(at: folder, withIntermediateDirectories: true)
                    if Paths.fm.fileExists(atPath: destination.path) {
                        DispatchQueue.main.sync {
                            NSRunningApplication.runningApplications(withBundleIdentifier: JARVIS.bundleID)
                                .filter { $0.bundleURL?.standardizedFileURL == destination.standardizedFileURL }
                                .forEach { $0.terminate() }
                        }
                        Thread.sleep(forTimeInterval: 0.5)
                        try Paths.fm.trashItem(at: destination, resultingItemURL: nil)
                    }
                    try Paths.fm.copyItem(at: source, to: destination)
                    DispatchQueue.main.async { completion(.success(destination)) }
                    return
                } catch { lastError = error; Log.write("move to \(folder.path) failed: \(error)") }
            }
            DispatchQueue.main.async { completion(.failure(lastError)) }
        }
    }
}

// MARK: - Diagnostics (file checks only, so it never blocks)

enum Diagnostics {
    static func report() -> String {
        func mark(_ ok: Bool) -> String { ok ? "✓" : "✗" }
        var lines = ["JARVIS \(JARVIS.version) diagnostics", String(repeating: "=", count: 34)]
        lines.append("\(mark(Paths.isInApplicationsFolder)) App location: \(Paths.bundle.path)")
        lines.append("\(mark(KokoroRenderer.shared.isInstalled)) JARVIS voice files bundled")
        lines.append("  Voice: \(Speaker.shared.lastVoiceResult)")
        let clips = EventEngine.clipCount()
        lines.append("\(mark(clips == 72)) Sound pack: \(clips) of 72 clips")
        lines.append("\(mark(ClaudeIntegration.isConnected)) Claude Code \(ClaudeIntegration.isConnected ? "connected" : (ClaudeIntegration.detected ? "found, not connected" : "not found"))")
        lines.append("\(mark(CodexIntegration.isConnected)) Codex / ChatGPT Work \(CodexIntegration.isConnected ? "connected (trust the hooks once in Codex)" : (CodexIntegration.detected ? "found, not connected" : "not found"))")
        lines.append("\(mark(LoginItem.isEnabled)) Start at login")
        lines.append("\(mark(Settings.shared.bool("hotkeysEnabled"))) Shortcuts ⌃⌥⌘ J time · D date · S status · B briefing · Space ask · H dashboard · M join")
        lines.append("\(SystemState.focusDetectionAvailable ? "✓" : "!") Focus detection \(SystemState.focusDetectionAvailable ? "available" : "not available on this Mac (use Quiet Hours instead)")")
        lines.append("  Microphone in use right now: \(SystemState.microphoneInUse() ? "yes (JARVIS stays quiet)" : "no")")
        lines.append("  Quiet right now: \(QuietRules.reason() ?? "no")")
        if let b = SystemState.battery() { lines.append("  Battery: \(b.percent)%\(b.charging ? ", charging" : "")") }
        lines.append("\(mark(Settings.shared.bool("hudEnabled"))) On-screen display (\(Settings.shared.string("hudPosition")))")
        lines.append("\(mark(CalendarWatcher.shared.isAuthorized)) Calendar access\(CalendarWatcher.shared.isAuthorized ? "" : " not granted")")
        lines.append("\(mark(TerminalHook.isInstalled)) Terminal announcements\(TerminalHook.isInstalled ? "" : " off")")
        lines.append("\(mark(GitHubWatcher.cli != nil)) GitHub CLI \(GitHubWatcher.cli ?? "not installed")")
        let city = Settings.shared.string("weatherCity")
        let located = LocationService.shared.isAuthorized && Settings.shared.bool("useMacLocation")
        lines.append("\(mark(located || !city.isEmpty)) Weather location: \(located ? "this Mac's location (\(LocationService.shared.placeName ?? "locating…"))" : (city.isEmpty ? "not set (Settings → Briefing)" : city))")
        lines.append("  Display: \(HUDStyle.current.rawValue), \(HUDTint.current.rawValue)")
        lines.append("\(mark(Brain.claudeCLI != nil)) Ask JARVIS brain: \(Brain.claudeCLI ?? "Claude Code not found")")
        lines.append("\(mark(!Settings.shared.bool("phoneBriefing") || PhoneBridge.iCloudAvailable)) iPhone briefing: \(Settings.shared.bool("phoneBriefing") ? (PhoneBridge.lastPrepared.map { "last prepared \($0)" } ?? "not prepared yet") : "off")")
        lines.append("  Audio output: \(MacEvents.defaultOutputName() ?? "unknown") · Storage: \(MacEvents.freeSpaceDescription())")
        lines.append("\(mark(!Legacy.found)) No leftovers from JARVIS 2")
        lines.append("  Microphone listener: none (JARVIS never records)")
        lines.append("  Logs: ~/Library/Logs/JARVIS/JARVIS.log")
        return lines.joined(separator: "\n")
    }
}

// MARK: - Uninstall

enum Uninstaller {
    static func run(completion: @escaping ([String]) -> Void) {
        KokoroRenderer.shared.stop()
        Speaker.shared.stopAll()
        DispatchQueue.global(qos: .userInitiated).async {
            var notes: [String] = []
            do { try ClaudeIntegration.disconnect() } catch { notes.append(error.localizedDescription) }
            do { try CodexIntegration.disconnect() } catch { notes.append(error.localizedDescription) }
            LoginItem.disable()
            TerminalHook.remove()
            if Settings.shared.bool("jarvisWallpaper") { JarvisWallpaper.restore() }
            JarvisScreenSaver.uninstall()
            if Legacy.found { notes += Legacy.cleanUp() }
            for url in [Paths.support, Paths.cache] where Paths.fm.fileExists(atPath: url.path) {
                try? Paths.fm.trashItem(at: url, resultingItemURL: nil)
            }
            if Paths.isInApplicationsFolder {
                do { try Paths.fm.trashItem(at: Paths.bundle, resultingItemURL: nil) }
                catch { notes.append("Drag JARVIS from Applications to the Trash to finish.") }
            }
            DispatchQueue.main.async { completion(notes) }
        }
    }
}
