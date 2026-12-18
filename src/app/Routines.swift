import AppKit
import EventKit
import Foundation

// MARK: - Daily activity counters (for the dashboard and the evening debrief)

final class Stats {
    static let shared = Stats()
    private let url = Paths.support.appendingPathComponent("stats.json")
    private var data: [String: Any] = [:]

    private init() {
        if let raw = try? Data(contentsOf: url), let object = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] {
            data = object
        }
        rollIfNeeded()
    }

    static func dayKey(_ date: Date = Date()) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: date)
    }

    private func rollIfNeeded() {
        let today = Stats.dayKey()
        if data["day"] as? String != today {
            data = ["day": today, "counts": [String: Int](), "firstActive": Date().timeIntervalSince1970]
            save()
        }
    }

    private func save() {
        Paths.prepare()
        if let raw = try? JSONSerialization.data(withJSONObject: data) { try? raw.write(to: url, options: .atomic) }
    }

    func record(_ key: String, by amount: Int = 1) {
        rollIfNeeded()
        var counts = data["counts"] as? [String: Int] ?? [:]
        counts[key, default: 0] += amount
        data["counts"] = counts
        save()
    }

    func count(_ key: String) -> Int {
        rollIfNeeded()
        return (data["counts"] as? [String: Int])?[key] ?? 0
    }

    func recordCommand(_ command: String, seconds: Int) {
        rollIfNeeded()
        record("terminal-commands")
        if seconds > (data["longestSeconds"] as? Int ?? 0) {
            data["longestSeconds"] = seconds
            data["longestCommand"] = command
            save()
        }
    }

    var longestCommand: (String, Int)? {
        rollIfNeeded()
        guard let secs = data["longestSeconds"] as? Int, secs > 0, let cmd = data["longestCommand"] as? String else { return nil }
        return (cmd, secs)
    }

    var firstActive: Date {
        rollIfNeeded()
        return Date(timeIntervalSince1970: (data["firstActive"] as? Double) ?? Date().timeIntervalSince1970)
    }
}

// MARK: - Live system numbers

enum SystemStats {
    private static var lastBusy: UInt64 = 0
    private static var lastTotal: UInt64 = 0

    /// CPU use since the previous call, 0…1.
    static func cpuUsage() -> Double {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        let user = UInt64(info.cpu_ticks.0), system = UInt64(info.cpu_ticks.1)
        let idle = UInt64(info.cpu_ticks.2), nice = UInt64(info.cpu_ticks.3)
        let busy = user + system + nice, total = busy + idle
        defer { lastBusy = busy; lastTotal = total }
        guard lastTotal > 0, total > lastTotal else { return 0 }
        return Double(busy - lastBusy) / Double(total - lastTotal)
    }

    /// Used and total memory in GB.
    static func memory() -> (used: Double, total: Double) {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        let total = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
        guard result == KERN_SUCCESS else { return (0, total) }
        let page = UInt64(getpagesize())
        let used = (UInt64(stats.active_count) + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * page
        return (Double(used) / 1_073_741_824, total)
    }

    static var uptime: String {
        let seconds = Int(ProcessInfo.processInfo.systemUptime)
        let days = seconds / 86_400, hours = (seconds % 86_400) / 3600, minutes = (seconds % 3600) / 60
        if days > 0 { return "\(days)d \(hours)h" }
        return hours > 0 ? "\(hours)h \(minutes)m" : "\(minutes)m"
    }

    static func storage() -> (free: Double, total: Double) {
        let values = try? Paths.home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
        let free = Double(values?.volumeAvailableCapacityForImportantUsage ?? 0) / 1_000_000_000
        let total = Double(values?.volumeTotalCapacity ?? 0) / 1_000_000_000
        return (free, total)
    }
}

// MARK: - Shortcuts app

enum ShortcutsRunner {
    static func list(completion: @escaping ([String]) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let result = captureTool("/usr/bin/shortcuts", ["list"], timeout: 10)
            let names = result.output.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            DispatchQueue.main.async { completion(names) }
        }
    }

    /// Runs the best match for `name` (exact, then case-insensitive, then "contains").
    static func run(_ name: String, completion: @escaping (String?) -> Void) {
        list { names in
            let wanted = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let match = names.first { $0 == wanted }
                ?? names.first { $0.caseInsensitiveCompare(wanted) == .orderedSame }
                ?? names.first { $0.range(of: wanted, options: .caseInsensitive) != nil }
            guard let match else { completion(nil); return }
            DispatchQueue.global(qos: .userInitiated).async {
                let result = captureTool("/usr/bin/shortcuts", ["run", match], timeout: 60)
                DispatchQueue.main.async { completion(result.status == 0 ? match : nil) }
            }
        }
    }
}

// MARK: - Meetings

enum MeetingLinks {
    private static let pattern = "https?://[^\\s<>\"]*(zoom\\.us|meet\\.google\\.com|teams\\.microsoft\\.com|teams\\.live\\.com|webex\\.com|whereby\\.com|meet\\.jit\\.si)[^\\s<>\"]*"

    static func link(for event: EKEvent) -> URL? {
        var texts: [String] = []
        if let url = event.url { texts.append(url.absoluteString) }
        if let location = event.location { texts.append(location) }
        if let notes = event.notes { texts.append(notes) }
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
        for text in texts {
            let range = NSRange(text.startIndex..., in: text)
            if let match = re.firstMatch(in: text, range: range), let r = Range(match.range, in: text) {
                return URL(string: String(text[r]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;)")))
            }
        }
        return nil
    }

    static func serviceName(_ url: URL) -> String {
        let host = url.host ?? ""
        if host.contains("zoom") { return "Zoom" }
        if host.contains("meet.google") { return "Google Meet" }
        if host.contains("teams") { return "Teams" }
        if host.contains("webex") { return "Webex" }
        return "meeting"
    }

    /// Joins the meeting that is starting now or next (within 15 minutes).
    static func joinNext() {
        let now = Date()
        let candidates = CalendarWatcher.shared.events(from: now.addingTimeInterval(-20 * 60), to: now.addingTimeInterval(15 * 60))
        guard let event = candidates.first(where: { link(for: $0) != nil }), let url = link(for: event) else {
            Speaker.shared.say("I couldn't find a meeting link in the next fifteen minutes, \(Phrases.title).")
            return
        }
        Speaker.shared.say("Joining \(event.title ?? "your meeting") on \(serviceName(url)), \(Phrases.title).")
        NSWorkspace.shared.open(url)
    }
}

// MARK: - Focus sessions

final class FocusSession {
    static let shared = FocusSession()
    private(set) var endsAt: Date?
    private var minutes = 25
    private var timer: Timer?

    var isActive: Bool { (endsAt ?? .distantPast) > Date() }

    var remaining: String {
        guard let endsAt, isActive else { return "Off" }
        let secs = Int(endsAt.timeIntervalSinceNow)
        return String(format: "%d:%02d left", secs / 60, secs % 60)
    }

    func start(minutes requested: Int? = nil) {
        let m = max(1, min(240, requested ?? Settings.shared.int("focusMinutes")))
        minutes = m
        endsAt = Date().addingTimeInterval(Double(m) * 60)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: Double(m) * 60, repeats: false) { [weak self] _ in self?.stop(completed: true) }
        Stats.shared.record("focus-started")
        runShortcut("focusOnShortcut")
        Speaker.shared.greet(clip: EventEngine.shared.pickClip("acknowledge"),
                             then: "Engaging focus protocol. \(m) minutes on the clock, \(Phrases.title). I'll hold everything else.")
    }

    func stop(completed: Bool) {
        guard endsAt != nil else { return }
        endsAt = nil
        timer?.invalidate(); timer = nil
        runShortcut("focusOffShortcut")
        if completed {
            Stats.shared.record("focus-minutes", by: minutes)
            Speaker.shared.greet(clip: EventEngine.shared.pickClip("complete"),
                                 then: "Focus session complete. \(minutes) minutes of uninterrupted work, \(Phrases.title). Well done.")
        } else {
            Speaker.shared.say("Focus session ended, \(Phrases.title).")
        }
    }

    private func runShortcut(_ key: String) {
        let name = Settings.shared.string(key).trimmingCharacters(in: .whitespaces)
        if !name.isEmpty { ShortcutsRunner.run(name) { _ in } }
    }
}

// MARK: - Evening debrief

enum Debrief {
    private static var timer: Timer?

    static func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in checkSchedule() }
    }

    private static func checkSchedule() {
        let s = Settings.shared
        guard s.bool("eveningDebrief"), s.string("lastDebriefDay") != Stats.dayKey() else { return }
        let now = Calendar.current.dateComponents([.hour, .minute], from: Date())
        let due = (now.hour ?? 0) * 60 + (now.minute ?? 0) >= s.int("debriefHour") * 60 + s.int("debriefMinute")
        guard due, QuietRules.reason() == nil else { return }
        s.set("lastDebriefDay", Stats.dayKey())
        deliver()
        if s.bool("phoneBriefing") { PhoneBridge.prepare(announce: false) }
    }

    static func compose(completion: @escaping (String) -> Void) {
        let s = Stats.shared
        var parts = ["Evening debrief, \(Phrases.title)."]
        let f = DateFormatter(); f.locale = Locale(identifier: "en_GB"); f.dateFormat = "h:mm a"
        parts.append("You've been at it since \(f.string(from: s.firstActive).uppercased()).")
        let claude = s.count("claude-complete"), codex = s.count("openai-complete")
        if claude + codex > 0 {
            var bits: [String] = []
            if claude > 0 { bits.append("Claude finished \(claude) task\(claude == 1 ? "" : "s")") }
            if codex > 0 { bits.append("Codex finished \(codex)") }
            parts.append(bits.joined(separator: " and ") + ".")
        }
        let errors = s.count("claude-error") + s.count("openai-error")
        if errors > 0 { parts.append("We hit \(errors) error\(errors == 1 ? "" : "s") along the way.") }
        let focus = s.count("focus-minutes")
        if focus > 0 { parts.append("You logged \(focus) minutes of focused work.") }
        if let longest = s.longestCommand {
            let (cmd, secs) = longest
            let tool = cmd.split(separator: " ").first.map(String.init) ?? "a command"
            parts.append("The longest command was \(tool), at \(TerminalHook.spokenDuration(secs)).")
        }
        let asks = s.count("asks")
        if asks > 0 { parts.append("You asked me \(asks) question\(asks == 1 ? "" : "s").") }

        var finished = false
        let finish: (Int?) -> Void = { commits in
            guard !finished else { return }
            finished = true
            if let commits, commits > 0 { parts.insert("You pushed \(commits) commit\(commits == 1 ? "" : "s") to GitHub.", at: 2) }
            parts.append(["Good work today, \(Phrases.title).", "Not bad at all. Perhaps call it a day, \(Phrases.title).",
                          "I'd say that's a productive day, \(Phrases.title)."].randomElement()!)
            completion(parts.joined(separator: " "))
        }
        GitHubWatcher.shared.commitsToday { finish($0) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { finish(nil) }
    }

    static func deliver() {
        compose { text in Speaker.shared.greet(clip: EventEngine.shared.pickClip("session-end"), then: text) }
    }
}

// MARK: - iPhone and car: tomorrow's briefing as audio in iCloud Drive
//
// An iPhone Shortcuts automation (CarPlay connects, or alarm stopped) plays
// iCloud Drive/JARVIS/Briefing.wav. No iPhone app needed.

enum PhoneBridge {
    static var iCloudRoot: URL { Paths.home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true) }
    static var folder: URL { iCloudRoot.appendingPathComponent("JARVIS", isDirectory: true) }
    static var file: URL { folder.appendingPathComponent("Briefing.wav") }
    static var iCloudAvailable: Bool { Paths.fm.fileExists(atPath: iCloudRoot.path) }

    static var lastPrepared: Date? {
        let t = Settings.shared.double("phoneBriefingTime")
        return t > 0 ? Date(timeIntervalSince1970: t) : nil
    }

    static func start() {
        // Each evening when the Mac locks, refresh tomorrow's briefing.
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { _ in
            let hour = Calendar.current.component(.hour, from: Date())
            guard Settings.shared.bool("phoneBriefing"), hour >= 17 || hour < 3 else { return }
            if let last = lastPrepared, Date().timeIntervalSince(last) < 3 * 3600 { return }
            prepare(announce: false)
        }
    }

    static func composeTomorrow(completion: @escaping (String) -> Void) {
        let cal = Calendar.current
        let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: Date()))!
        let end = cal.date(byAdding: .day, value: 1, to: tomorrow)!
        var parts = ["Good morning, \(Phrases.title). It's \(Phrases.date(tomorrow))."]
        Weather.tomorrow { report in
            if let w = report {
                var line = "In \(w.place), expect \(w.condition) with a high of \(w.high) degrees"
                line += w.rainChance >= 30 ? " and a \(w.rainChance) percent chance of rain." : "."
                parts.append(line)
            }
            let events = CalendarWatcher.shared.events(from: tomorrow, to: end)
            if let first = events.first {
                parts.append("Your first event is \(first.title ?? "a meeting") at \(Phrases.time(first.startDate)).")
                if events.count > 1 { parts.append("You have \(events.count) events in total.") }
            } else if CalendarWatcher.shared.isAuthorized {
                parts.append("Your calendar is clear.")
            }
            parts.append(["Drive safely, \(Phrases.title).", "Have a good day, \(Phrases.title).", "Systems are ready when you are."].randomElement()!)
            completion(parts.joined(separator: " "))
        }
    }

    static func prepare(announce: Bool, completion: ((Bool, String) -> Void)? = nil) {
        guard iCloudAvailable else { completion?(false, "iCloud Drive isn't turned on for this Mac."); return }
        composeTomorrow { text in
            try? Paths.fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let staging = Paths.cache.appendingPathComponent("phone-briefing.wav")
            try? Paths.fm.removeItem(at: staging)
            Speaker.shared.render(text, to: staging) { ok in
                guard ok else { completion?(false, KokoroRenderer.shared.lastError ?? "Voice unavailable"); return }
                try? Paths.fm.removeItem(at: file)
                do {
                    try Paths.fm.copyItem(at: staging, to: file)
                    try? text.write(to: folder.appendingPathComponent("Briefing.txt"), atomically: true, encoding: .utf8)
                    Settings.shared.set("phoneBriefingTime", Date().timeIntervalSince1970)
                    Log.write("phone briefing prepared")
                    if announce { Speaker.shared.say("Tomorrow's briefing is waiting on your iPhone, \(Phrases.title).") }
                    completion?(true, text)
                } catch {
                    completion?(false, error.localizedDescription)
                }
            }
        }
    }
}
