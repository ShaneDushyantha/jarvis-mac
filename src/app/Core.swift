import AppKit
import Foundation

// MARK: - Identity and paths

enum JARVIS {
    static let version = "3.5.1"
    static let developer = "Shane D"
    static let credit = "Developed by Shane D"
    static let fanNotice = "An unofficial, non-commercial fan project. Not affiliated with or endorsed by Marvel, Disney or Paul Bettany."
    static let bundleID = "local.shanedushyantha.jarvis"
    static let commandNotification = Notification.Name("local.shanedushyantha.jarvis.command")
    /// Voices offered in Settings: (label, Kokoro voice id, female?)
    static let voices: [(String, String, Bool)] = [
        ("Daniel — classic JARVIS (British male)", "bm_daniel", false),
        ("George (British male)", "bm_george", false),
        ("Lewis (British male)", "bm_lewis", false),
        ("Fable (British male)", "bm_fable", false),
        ("Emma (British female)", "bf_emma", true),
        ("Isabella (British female)", "bf_isabella", true),
        ("Alice (British female)", "bf_alice", true),
        ("Lily (British female)", "bf_lily", true),
        ("Heart (American female)", "af_heart", true),
        ("Nova (American female)", "af_nova", true),
    ]
    static func voiceLabel(_ id: String) -> String { voices.first { $0.1 == id }?.0 ?? voices[0].0 }
    static func isFemale(_ id: String) -> Bool { voices.first { $0.1 == id }?.2 ?? false }

    static let events = ["session-start", "acknowledge", "spam", "complete", "error", "api-error",
                         "input-required", "resource-limit", "subagent", "session-end"]
}

enum Paths {
    static let fm = FileManager.default
    static let home = fm.homeDirectoryForCurrentUser
    static let support = home.appendingPathComponent("Library/Application Support/JARVIS", isDirectory: true)
    static let settings = support.appendingPathComponent("settings.json")
    static let setupMarker = support.appendingPathComponent("setup-complete")
    static let cache = home.appendingPathComponent("Library/Caches/\(JARVIS.bundleID)", isDirectory: true)
    static let logs = home.appendingPathComponent("Library/Logs/JARVIS", isDirectory: true)
    static let logFile = logs.appendingPathComponent("JARVIS.log")
    static let launchAgent = home.appendingPathComponent("Library/LaunchAgents/\(JARVIS.bundleID).login.plist")
    static let customSounds = support.appendingPathComponent("custom-sounds", isDirectory: true)
    static let voicePack = support.appendingPathComponent("voice-pack", isDirectory: true)
    static var packLines: URL { resources.appendingPathComponent("voice/lines.json") }
    static let zshHook = support.appendingPathComponent("jarvis.zsh")
    static let zshrc = home.appendingPathComponent(".zshrc")

    static var bundle: URL { Bundle.main.bundleURL }
    static var executable: URL { Bundle.main.executableURL ?? bundle.appendingPathComponent("Contents/MacOS/JARVIS") }
    static var resources: URL { Bundle.main.resourceURL ?? bundle.appendingPathComponent("Contents/Resources") }
    static var sounds: URL { resources.appendingPathComponent("sounds", isDirectory: true) }
    static var python: URL { resources.appendingPathComponent("python/bin/python3") }
    static var kokoroServer: URL { resources.appendingPathComponent("voice/kokoro_server.py") }
    static var kokoroModel: URL { resources.appendingPathComponent("voices/kokoro-v1.0.onnx") }
    static var kokoroVoices: URL { resources.appendingPathComponent("voices/voices-v1.0.bin") }

    static func prepare() {
        for dir in [support, cache, logs] { try? fm.createDirectory(at: dir, withIntermediateDirectories: true) }
    }

    /// True when the app lives somewhere stable enough for hooks to point at.
    static var isInApplicationsFolder: Bool {
        let path = bundle.standardizedFileURL.path
        return path.hasPrefix("/Applications/") || path.hasPrefix(home.appendingPathComponent("Applications").path + "/")
    }
    static var isOnDiskImage: Bool { bundle.path.hasPrefix("/Volumes/") }

    static func shellQuote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    static func tempWAV() -> URL {
        cache.appendingPathComponent("speech-\(UUID().uuidString).wav")
    }
}

// MARK: - Log

enum Log {
    private static let queue = DispatchQueue(label: "jarvis.log")
    private static let formatter = ISO8601DateFormatter()

    static func write(_ message: String) {
        let line = "\(formatter.string(from: Date())) \(message)\n"
        queue.async {
            try? Paths.fm.createDirectory(at: Paths.logs, withIntermediateDirectories: true)
            if !Paths.fm.fileExists(atPath: Paths.logFile.path) { Paths.fm.createFile(atPath: Paths.logFile.path, contents: nil) }
            // Keep the log small: start over past 2 MB.
            if let size = (try? Paths.fm.attributesOfItem(atPath: Paths.logFile.path))?[.size] as? NSNumber, size.intValue > 2_000_000 {
                try? Data().write(to: Paths.logFile)
            }
            if let handle = try? FileHandle(forWritingTo: Paths.logFile) {
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: Data(line.utf8))
                try? handle.close()
            }
        }
    }
}

// MARK: - Settings

final class Settings {
    static let shared = Settings()
    static let changed = Notification.Name("JARVISSettingsChanged")

    static let defaults: [String: Any] = [
        "masterEnabled": true,
        "unlockGreetings": true,
        "dynamicStatus": true,
        "batteryWarnings": true,
        "hotkeysEnabled": true,
        "launchAtLogin": true,
        "claudeEnabled": true,
        "appLaunchGreetings": true,
        "openAIEnabled": true,
        "profile": "Normal",
        "soundtrackVolume": 0.8,
        "dynamicVolumeDB": -9.0,
        "dynamicSpeed": 0.85,
        "acknowledgementFrequency": 0.33,
        "voice": "bm_daniel",
        "title": "sir",
        "quietHoursEnabled": false,
        "quietStartHour": 22,
        "quietEndHour": 7,
        "respectFocus": true,
        "meetingAwareness": true,
        "mediaAwareness": true,
        "smartInterruptions": true,
        "spamDetection": true,
        "spamThresholdSeconds": 10,
        "spamCooldownSeconds": 30,
        "errorCooldownSeconds": 45,
        "subagentCooldownSeconds": 30,
        "mutedUntil": 0.0,
        // 3.1
        "hudEnabled": true,
        "hudPosition": "Top Right",
        "hudCaptions": true,
        "bootSequence": true,
        "speakSummaries": true,
        "summaryMinSeconds": 20,
        "terminalAnnounce": false,
        "terminalMinSeconds": 60,
        "morningBriefing": true,
        "weatherCity": "",
        "temperatureUnit": "celsius",
        "calendarReminders": false,
        "reminderMinutes": 5,
        "eventAudioRoute": true,
        "eventDisplays": true,
        "eventNetwork": true,
        "eventDiskSpace": true,
        "eventThermal": true,
        "eventPower": true,
        "wellbeingNudges": true,
        "wellbeingMinutes": 90,
        "githubAlerts": false,
        "githubInBriefing": true,
        "updateChecks": true,
        // 3.2
        "hudStyle": "Core",
        "hudTint": "Cyan",
        "useMacLocation": true,
        // 3.3
        "soundPack": "original",
        // 3.4
        "askUseClaude": true,
        "askSpeakAnswers": true,
        "eveningDebrief": true,
        "debriefHour": 18,
        "debriefMinute": 30,
        "focusMinutes": 25,
        "focusOnShortcut": "",
        "focusOffShortcut": "",
        "meetingLinkHints": true,
        "phoneBriefing": false,
        // 3.5
        "hudImageCircle": false,
        "jarvisWallpaper": false,
        "previousWallpapers": "{}",
    ]

    /// Volume/frequency presets. "Normal" matches the defaults above.
    static let profiles: [String: [String: Any]] = [
        "Quiet": ["soundtrackVolume": 0.45, "dynamicVolumeDB": -14.0, "acknowledgementFrequency": 0.10],
        "Normal": ["soundtrackVolume": 0.8, "dynamicVolumeDB": -9.0, "acknowledgementFrequency": 0.33],
        "Cinematic": ["soundtrackVolume": 1.0, "dynamicVolumeDB": -6.0, "acknowledgementFrequency": 0.50],
    ]

    private(set) var values: [String: Any] = Settings.defaults

    private init() { reload() }

    func reload() {
        values = Settings.defaults
        if let data = try? Data(contentsOf: Paths.settings),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for (key, value) in object { values[key] = value }
        }
    }

    func save() {
        Paths.prepare()
        if let data = try? JSONSerialization.data(withJSONObject: values, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: Paths.settings, options: .atomic)
        }
    }

    func bool(_ key: String) -> Bool {
        if let n = values[key] as? NSNumber { return n.boolValue }
        return (Settings.defaults[key] as? NSNumber)?.boolValue ?? false
    }
    func double(_ key: String) -> Double {
        if let n = values[key] as? NSNumber { return n.doubleValue }
        return (Settings.defaults[key] as? NSNumber)?.doubleValue ?? 0
    }
    func int(_ key: String) -> Int { Int(double(key).rounded()) }
    func string(_ key: String) -> String {
        (values[key] as? String) ?? (Settings.defaults[key] as? String) ?? ""
    }

    func set(_ key: String, _ value: Any) { update([key: value]) }

    func update(_ changes: [String: Any]) {
        for (key, value) in changes { values[key] = value }
        save()
        NotificationCenter.default.post(name: Settings.changed, object: nil)
    }

    func applyProfile(_ name: String) {
        var changes = Settings.profiles[name] ?? Settings.profiles["Normal"]!
        changes["profile"] = name
        update(changes)
    }

    var isMuted: Bool { double("mutedUntil") > Date().timeIntervalSince1970 }
}

// MARK: - Spoken phrases

enum Phrases {
    static var title: String { Settings.shared.string("title").isEmpty ? "sir" : Settings.shared.string("title") }

    static func time(_ date: Date = Date()) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_GB"); f.dateFormat = "h:mm a"
        return f.string(from: date).uppercased()
    }

    static func date(_ date: Date = Date()) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_GB"); f.dateFormat = "EEEE, MMMM d"
        return f.string(from: date)
    }

    static func partOfDay() -> String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 0..<5: return "You're up rather late, \(title)"
        case 5..<12: return "Good morning, \(title)"
        case 12..<17: return "Good afternoon, \(title)"
        case 17..<22: return "Good evening, \(title)"
        default: return "Working late again, \(title)"
        }
    }

    static func batteryLine() -> String {
        guard let b = SystemState.battery() else { return "" }
        if b.charging { return " Power is at \(b.percent) percent and charging." }
        if b.percent < 25 { return " Power is at \(b.percent) percent. I'd recommend a charger shortly." }
        return ""
    }

    static func fullGreeting() -> String { "The time is \(time()) on \(date()).\(batteryLine())" }
    static func shortGreeting() -> String { "The time is \(time()), \(title)." }
    static func timeLine() -> String {
        ["It's \(time()), \(title).", "The time is \(time()), \(title).", "Currently \(time()), \(title)."].randomElement()!
    }
    static func dateLine() -> String { "Today is \(date()), \(title)." }
    static func statusReport() -> String {
        var line = "Status report. It is \(time())."
        if let b = SystemState.battery() {
            line += " Power at \(b.percent) percent\(b.charging ? " and charging" : "")."
        }
        return line + " All systems are operating normally, \(title)."
    }
    static func bootLine() -> String { "Jarvis is online. \(partOfDay())." }
}
