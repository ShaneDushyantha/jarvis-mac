import AppKit
import CoreAudio
import CoreWLAN
import CoreLocation
import EventKit
import Foundation
import Network

// MARK: - Small helpers

/// Run a command and capture its output (always call off the main thread).
func captureTool(_ path: String, _ arguments: [String], timeout: TimeInterval = 10) -> (status: Int32, output: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = arguments
    var env = ProcessInfo.processInfo.environment
    env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
    env["GH_PROMPT_DISABLED"] = "1"
    env["NO_COLOR"] = "1"
    p.environment = env
    let out = Pipe()
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    p.standardInput = FileHandle.nullDevice
    final class Box: @unchecked Sendable { var data = Data() }
    let box = Box()
    let handle = out.fileHandleForReading
    let done = DispatchSemaphore(value: 0)
    do { try p.run() } catch { return (-1, "") }
    DispatchQueue.global(qos: .utility).async { box.data = handle.readDataToEndOfFile(); done.signal() }
    if done.wait(timeout: .now() + timeout) == .timedOut { p.terminate(); return (-2, "") }
    p.waitUntilExit()
    return (p.terminationStatus, String(data: box.data, encoding: .utf8) ?? "")
}

func fetchJSON(_ url: URL, timeout: TimeInterval = 6, completion: @escaping (Any?) -> Void) {
    var request = URLRequest(url: url)
    request.timeoutInterval = timeout
    URLSession.shared.dataTask(with: request) { data, _, _ in
        let object = data.flatMap { try? JSONSerialization.jsonObject(with: $0) }
        DispatchQueue.main.async { completion(object) }
    }.resume()
}

// MARK: - Location (Mac's Location Services; asked once, cached for an hour)

final class LocationService: NSObject, CLLocationManagerDelegate {
    static let shared = LocationService()
    static let changed = Notification.Name("JARVISLocationChanged")
    private let manager = CLLocationManager()
    private var waiters: [(CLLocation?) -> Void] = []
    private let geocoder = CLGeocoder()

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    var status: CLAuthorizationStatus { manager.authorizationStatus }
    var isAuthorized: Bool { status != .notDetermined && status != .denied && status != .restricted }
    var isDenied: Bool { status == .denied || status == .restricted }

    var placeName: String? {
        let name = Settings.shared.string("locationName")
        return name.isEmpty ? nil : name
    }

    func requestAccess() {
        manager.requestWhenInUseAuthorization()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: LocationService.changed, object: nil)
            if self.isAuthorized { self.current { _ in } }
        }
    }

    /// Cached coordinates if fresh, otherwise a new fix (gives up after 10 s).
    func current(completion: @escaping (CLLocation?) -> Void) {
        let s = Settings.shared
        let age = Date().timeIntervalSince1970 - s.double("locationTime")
        if s.double("locationTime") > 0 && age < 3600 {
            completion(CLLocation(latitude: s.double("locationLat"), longitude: s.double("locationLon")))
            return
        }
        guard isAuthorized else { completion(nil); return }
        waiters.append(completion)
        if waiters.count == 1 { manager.requestLocation() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in self?.finish(nil) }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        DispatchQueue.main.async {
            Settings.shared.update(["locationLat": location.coordinate.latitude, "locationLon": location.coordinate.longitude,
                                    "locationTime": Date().timeIntervalSince1970])
            self.geocoder.reverseGeocodeLocation(location) { placemarks, _ in
                DispatchQueue.main.async {
                    if let place = placemarks?.first, let name = place.locality ?? place.subAdministrativeArea ?? place.administrativeArea {
                        Settings.shared.set("locationName", name)
                        NotificationCenter.default.post(name: LocationService.changed, object: nil)
                    }
                }
            }
            self.finish(location)
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Log.write("location failed: \(error.localizedDescription)")
        DispatchQueue.main.async { self.finish(nil) }
    }

    private func finish(_ location: CLLocation?) {
        let pending = waiters
        waiters.removeAll()
        pending.forEach { $0(location) }
    }
}

// MARK: - Weather (Open-Meteo: free, no account; only coordinates or a city name are sent)

enum Weather {
    struct Report { let place: String; let temperature: Int; let high: Int; let rainChance: Int; let condition: String }

    static func fetch(completion: @escaping (Report?) -> Void) {
        if Settings.shared.bool("useMacLocation") && LocationService.shared.isAuthorized {
            LocationService.shared.current { location in
                if let location {
                    forecast(lat: location.coordinate.latitude, lon: location.coordinate.longitude,
                             place: LocationService.shared.placeName ?? "your area", completion: completion)
                } else {
                    fetchByCity(completion: completion)
                }
            }
        } else {
            fetchByCity(completion: completion)
        }
    }

    private static func fetchByCity(completion: @escaping (Report?) -> Void) {
        let city = Settings.shared.string("weatherCity").trimmingCharacters(in: .whitespaces)
        guard !city.isEmpty,
              let q = city.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let geo = URL(string: "https://geocoding-api.open-meteo.com/v1/search?name=\(q)&count=1&language=en&format=json") else {
            completion(nil); return
        }
        fetchJSON(geo) { object in
            guard let first = ((object as? [String: Any])?["results"] as? [[String: Any]])?.first,
                  let lat = (first["latitude"] as? NSNumber)?.doubleValue,
                  let lon = (first["longitude"] as? NSNumber)?.doubleValue else { completion(nil); return }
            let name = first["name"] as? String ?? city
            forecast(lat: lat, lon: lon, place: name, completion: completion)
        }
    }

    private static func forecast(lat: Double, lon: Double, place name: String, completion: @escaping (Report?) -> Void) {
        do {
            let unit = Settings.shared.string("temperatureUnit") == "fahrenheit" ? "&temperature_unit=fahrenheit" : ""
            guard let url = URL(string: "https://api.open-meteo.com/v1/forecast?latitude=\(lat)&longitude=\(lon)" +
                                "&current=temperature_2m,weather_code&daily=temperature_2m_max,precipitation_probability_max" +
                                "&timezone=auto&forecast_days=1\(unit)") else { completion(nil); return }
            fetchJSON(url) { object in
                guard let root = object as? [String: Any],
                      let current = root["current"] as? [String: Any],
                      let daily = root["daily"] as? [String: Any] else { completion(nil); return }
                let temp = (current["temperature_2m"] as? NSNumber)?.doubleValue ?? 0
                let code = (current["weather_code"] as? NSNumber)?.intValue ?? 0
                let high = ((daily["temperature_2m_max"] as? [NSNumber])?.first)?.doubleValue ?? temp
                let rain = ((daily["precipitation_probability_max"] as? [NSNumber])?.first)?.intValue ?? 0
                completion(Report(place: name, temperature: Int(temp.rounded()), high: Int(high.rounded()),
                                  rainChance: rain, condition: describe(code)))
            }
        }
    }

    /// Coordinates and a place name from the Mac's location, or the typed city.
    static func coordinates(completion: @escaping ((Double, Double, String)?) -> Void) {
        let byCity = {
            let city = Settings.shared.string("weatherCity").trimmingCharacters(in: .whitespaces)
            guard !city.isEmpty, let q = city.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
                  let geo = URL(string: "https://geocoding-api.open-meteo.com/v1/search?name=\(q)&count=1&language=en&format=json") else {
                completion(nil); return
            }
            fetchJSON(geo) { object in
                guard let first = ((object as? [String: Any])?["results"] as? [[String: Any]])?.first,
                      let lat = (first["latitude"] as? NSNumber)?.doubleValue,
                      let lon = (first["longitude"] as? NSNumber)?.doubleValue else { completion(nil); return }
                completion((lat, lon, first["name"] as? String ?? city))
            }
        }
        if Settings.shared.bool("useMacLocation") && LocationService.shared.isAuthorized {
            LocationService.shared.current { location in
                if let location {
                    completion((location.coordinate.latitude, location.coordinate.longitude, LocationService.shared.placeName ?? "your area"))
                } else { byCity() }
            }
        } else { byCity() }
    }

    /// Tomorrow's forecast (temperature = expected high).
    static func tomorrow(completion: @escaping (Report?) -> Void) {
        coordinates { place in
            guard let place else { completion(nil); return }
            let (lat, lon, name) = place
            let unit = Settings.shared.string("temperatureUnit") == "fahrenheit" ? "&temperature_unit=fahrenheit" : ""
            guard let url = URL(string: "https://api.open-meteo.com/v1/forecast?latitude=\(lat)&longitude=\(lon)" +
                                "&daily=temperature_2m_max,precipitation_probability_max,weather_code&timezone=auto&forecast_days=2\(unit)") else {
                completion(nil); return
            }
            fetchJSON(url) { object in
                guard let daily = (object as? [String: Any])?["daily"] as? [String: Any],
                      let highs = daily["temperature_2m_max"] as? [NSNumber], highs.count > 1 else { completion(nil); return }
                let rain = (daily["precipitation_probability_max"] as? [NSNumber]).flatMap { $0.count > 1 ? $0[1].intValue : nil } ?? 0
                let code = (daily["weather_code"] as? [NSNumber]).flatMap { $0.count > 1 ? $0[1].intValue : nil } ?? 0
                let high = Int(highs[1].doubleValue.rounded())
                completion(Report(place: name, temperature: high, high: high, rainChance: rain, condition: describe(code)))
            }
        }
    }

    static func describe(_ code: Int) -> String {
        switch code {
        case 0: return "clear skies"
        case 1, 2: return "partly cloudy"
        case 3: return "overcast"
        case 45, 48: return "foggy"
        case 51...57: return "drizzling"
        case 61...67, 80...82: return "raining"
        case 71...77, 85, 86: return "snowing"
        case 95...99: return "stormy"
        default: return "mild"
        }
    }
}

// MARK: - Calendar (one-time permission; nothing leaves the Mac)

final class CalendarWatcher {
    static let shared = CalendarWatcher()
    private let store = EKEventStore()
    private var announced: Set<String> = []
    private var timer: Timer?

    var isAuthorized: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    func requestAccess(completion: @escaping (Bool) -> Void) {
        store.requestFullAccessToEvents { granted, _ in DispatchQueue.main.async { completion(granted) } }
    }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.checkReminders() }
    }

    func events(from start: Date, to end: Date) -> [EKEvent] {
        guard isAuthorized else { return [] }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        return store.events(matching: predicate).filter { !$0.isAllDay }.sorted { $0.startDate < $1.startDate }
    }

    func nextEventToday() -> EKEvent? {
        let now = Date()
        let end = Calendar.current.date(bySettingHour: 23, minute: 59, second: 59, of: now) ?? now
        return events(from: now, to: end).first
    }

    func countToday() -> Int {
        let now = Date()
        let end = Calendar.current.date(bySettingHour: 23, minute: 59, second: 59, of: now) ?? now
        return events(from: now, to: end).count
    }

    private func checkReminders() {
        guard Settings.shared.bool("calendarReminders"), isAuthorized else { return }
        let lead = Settings.shared.double("reminderMinutes") * 60
        let now = Date()
        for event in events(from: now, to: now.addingTimeInterval(lead + 30)) {
            let key = (event.eventIdentifier ?? event.title ?? "") + "\(event.startDate.timeIntervalSince1970)"
            guard !announced.contains(key) else { continue }
            let minutes = max(1, Int((event.startDate.timeIntervalSince(now) / 60).rounded()))
            guard Double(minutes) * 60 <= lead + 30 else { continue }
            announced.insert(key)
            guard QuietRules.reason() == nil || QuietRules.reason() == "microphone in use" else { continue }
            let title = (event.title ?? "Your meeting").trimmingCharacters(in: .whitespaces)
            var line = "\(Phrases.title.capitalized), \(title) starts in \(minutes) minute\(minutes == 1 ? "" : "s")."
            if Settings.shared.bool("meetingLinkHints"), let link = MeetingLinks.link(for: event) {
                line += " There's a \(MeetingLinks.serviceName(link)) link ready. Press control option command M to join."
            }
            Speaker.shared.say(line)
        }
    }
}

// MARK: - GitHub (uses the GitHub CLI's existing sign-in on this Mac)

final class GitHubWatcher {
    static let shared = GitHubWatcher()
    private var timer: Timer?
    private var seen: Set<String> = []
    private var primed = false
    private(set) var status = "Not checked"
    private(set) var unreadCount: Int?

    /// Commits I authored today, via GitHub search.
    func commitsToday(completion: @escaping (Int?) -> Void) {
        guard let gh = Self.cli else { completion(nil); return }
        let day = Stats.dayKey()
        DispatchQueue.global(qos: .utility).async {
            let result = captureTool(gh, ["search", "commits", "--author=@me", "--author-date=>=\(day)", "--json", "sha", "--limit", "100"], timeout: 8)
            let count = (try? JSONSerialization.jsonObject(with: Data(result.output.utf8)) as? [Any])?.count
            DispatchQueue.main.async { completion(result.status == 0 ? count : nil) }
        }
    }

    static var cli: String? {
        ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"].first { Paths.fm.isExecutableFile(atPath: $0) }
    }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in self?.poll() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.poll() }
    }

    /// Open pull requests waiting for my review (for the briefing).
    func reviewCount(completion: @escaping (Int?) -> Void) {
        guard let gh = Self.cli else { completion(nil); return }
        DispatchQueue.global(qos: .utility).async {
            let result = captureTool(gh, ["search", "prs", "--review-requested=@me", "--state=open", "--json", "number", "--limit", "50"], timeout: 8)
            let count = (try? JSONSerialization.jsonObject(with: Data(result.output.utf8)) as? [Any])?.count
            DispatchQueue.main.async { completion(result.status == 0 ? count : nil) }
        }
    }

    func poll() {
        guard Settings.shared.bool("githubAlerts"), let gh = Self.cli else { return }
        DispatchQueue.global(qos: .utility).async {
            let result = captureTool(gh, ["api", "notifications"], timeout: 10)
            guard result.status == 0, let items = try? JSONSerialization.jsonObject(with: Data(result.output.utf8)) as? [[String: Any]] else {
                DispatchQueue.main.async { self.status = "Couldn't reach GitHub (is `gh auth login` done?)" }
                return
            }
            DispatchQueue.main.async { self.process(items) }
        }
    }

    private func process(_ items: [[String: Any]]) {
        status = "Connected · \(items.count) unread"
        unreadCount = items.count
        var lines: [String] = []
        for item in items {
            guard let id = item["id"] as? String, let updated = item["updated_at"] as? String else { continue }
            let key = id + updated
            if seen.contains(key) { continue }
            seen.insert(key)
            guard primed else { continue }
            let reason = item["reason"] as? String ?? ""
            let title = (item["subject"] as? [String: Any])?["title"] as? String ?? "an update"
            let repo = (item["repository"] as? [String: Any])?["name"] as? String ?? "GitHub"
            switch reason {
            case "review_requested": lines.append("New review request on \(repo): \(title).")
            case "mention", "team_mention": lines.append("You were mentioned on \(repo): \(title).")
            case "ci_activity": lines.append("\(repo): \(title).")
            case "assign": lines.append("You've been assigned on \(repo): \(title).")
            case "security_alert": lines.append("Security alert on \(repo).")
            case "approval_requested": lines.append("Approval requested on \(repo): \(title).")
            default: break
            }
        }
        primed = true
        guard !lines.isEmpty, QuietRules.reason() == nil else { return }
        let text = lines.count > 2 ? "\(lines.count) GitHub updates, \(Phrases.title). " + lines.prefix(2).joined(separator: " ")
                                   : "GitHub, \(Phrases.title). " + lines.joined(separator: " ")
        Speaker.shared.say(text)
    }
}

// MARK: - Morning briefing

enum Briefing {
    private static let lastKey = "lastBriefingDay"

    static var dueToday: Bool {
        let today = DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .none)
        return Settings.shared.bool("morningBriefing")
            && Settings.shared.string(lastKey) != today
            && Calendar.current.component(.hour, from: Date()) >= 4
    }

    static func markDelivered() {
        Settings.shared.set(lastKey, DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .none))
    }

    /// Builds the briefing text, waiting at most a few seconds for the network.
    static func compose(completion: @escaping (String) -> Void) {
        var weather: Weather.Report?
        var reviews: Int?
        let group = DispatchGroup()
        group.enter(); Weather.fetch { weather = $0; group.leave() }
        if Settings.shared.bool("githubInBriefing") {
            group.enter(); GitHubWatcher.shared.reviewCount { reviews = $0; group.leave() }
        }
        var finished = false
        let finish = {
            guard !finished else { return }
            finished = true
            var parts = ["\(Phrases.partOfDay()). It's \(Phrases.time()) on \(Phrases.date())."]
            if let w = weather {
                var line = "In \(w.place) it's \(w.temperature) degrees and \(w.condition), with a high of \(w.high)"
                line += w.rainChance >= 30 ? " and a \(w.rainChance) percent chance of rain." : "."
                parts.append(line)
            }
            if let event = CalendarWatcher.shared.nextEventToday() {
                let count = CalendarWatcher.shared.countToday()
                let more = count > 1 ? " You have \(count) events today." : ""
                parts.append("Your next event is \(event.title ?? "a meeting") at \(Phrases.time(event.startDate)).\(more)")
            } else if CalendarWatcher.shared.isAuthorized {
                parts.append("Your calendar is clear for the rest of the day.")
            }
            if let reviews, reviews > 0 {
                parts.append("\(reviews) pull request\(reviews == 1 ? " is" : "s are") waiting for your review.")
            }
            if let b = SystemState.battery(), !b.onAC || b.percent < 30 {
                parts.append("Power is at \(b.percent) percent.")
            }
            completion(parts.joined(separator: " "))
        }
        group.notify(queue: .main) { finish() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { finish() }
    }

    static func deliver() {
        compose { text in Speaker.shared.greet(clip: Speaker.greetingClip(), then: text) }
    }
}

// MARK: - Mac events: audio route, displays, network, disk, heat, power

final class MacEvents {
    static let shared = MacEvents()
    private var lastOutput: String?
    private var screenCount = NSScreen.screens.count
    private let pathMonitor = NWPathMonitor()
    private var online = true
    var isOnline: Bool { online }
    private var lastWiFi: String?
    private var onWired = false
    private var networkChange: DispatchWorkItem?
    private var lastDiskWarning = Date.distantPast
    private var lastOnAC: Bool?
    private var lastSpoken: [String: Date] = [:]
    private var diskTimer: Timer?

    func start() {
        lastOutput = Self.defaultOutputName()
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main) { [weak self] _, _ in
            self?.outputChanged()
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.screensChanged()
        }
        NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.thermalChanged()
        }
        lastWiFi = Self.wifiName()
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let up = path.status == .satisfied
            let wired = path.usesInterfaceType(.wiredEthernet) && !path.usesInterfaceType(.wifi)
            DispatchQueue.main.async { self?.networkChanged(up, wired: wired) }
        }
        pathMonitor.start(queue: DispatchQueue(label: "jarvis.network"))
        lastOnAC = SystemState.battery()?.onAC
        diskTimer = Timer.scheduledTimer(withTimeInterval: 30 * 60, repeats: true) { [weak self] _ in self?.checkDisk() }
        Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in self?.checkPower() }
    }

    private func speak(_ key: String, _ setting: String, _ text: String, cooldown: TimeInterval = 20) {
        guard Settings.shared.bool(setting), QuietRules.reason() == nil else { return }
        if let last = lastSpoken[key], Date().timeIntervalSince(last) < cooldown { return }
        lastSpoken[key] = Date()
        Speaker.shared.say(text)
    }

    static func defaultOutputName() -> String? {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else { return nil }
        var name: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        address.mSelector = kAudioObjectPropertyName
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr, let value = name?.takeRetainedValue() else { return nil }
        return value as String
    }

    private func outputChanged() {
        guard let name = Self.defaultOutputName(), name != lastOutput else { return }
        lastOutput = name
        // Give the new device a moment so the line actually plays through it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            self.speak("audio", "eventAudioRoute", "Audio is now on \(name), \(Phrases.title).")
        }
    }

    private func screensChanged() {
        let count = NSScreen.screens.count
        defer { screenCount = count }
        guard count != screenCount else { return }
        if count > screenCount {
            let name = NSScreen.screens.last?.localizedName ?? "an external display"
            speak("display", "eventDisplays", "\(name) connected. Extending the workspace, \(Phrases.title).")
        } else {
            speak("display", "eventDisplays", "External display disconnected.")
        }
    }

    /// The Wi-Fi network's name. macOS only reveals it to apps allowed to use Location.
    static func wifiName() -> String? {
        guard let name = CWWiFiClient.shared().interface()?.ssid(), !name.isEmpty else { return nil }
        return name
    }

    /// Wi-Fi names often use dashes and underscores; read them as words.
    private static func spoken(_ name: String) -> String {
        name.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
    }

    private func networkChanged(_ isOnline: Bool, wired: Bool) {
        if isOnline == online {
            // Still online, but maybe on a different Wi-Fi network.
            if isOnline { onWired = wired }
            guard isOnline, !wired else { return }
            networkChange?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.online, let name = Self.wifiName(), let previous = self.lastWiFi, name != previous else { return }
                self.lastWiFi = name
                self.speak("network-switch", "eventNetwork", "Switched to the \(Self.spoken(name)) network, \(Phrases.title).", cooldown: 20)
            }
            networkChange = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
            return
        }
        let wasWired = onWired
        online = isOnline
        onWired = wired
        networkChange?.cancel()
        let previous = wasWired ? nil : lastWiFi
        // Ignore drops shorter than 8 seconds; announce a reconnection after 4 (the name needs a moment).
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.online == isOnline else { return }
            if isOnline {
                let name = Self.wifiName()
                self.lastWiFi = name
                let detail: String
                if wired { detail = " We're on the wired network." }
                else if let name { detail = " Connected to \(Self.spoken(name))." }
                else { detail = "" }
                self.speak("network-up", "eventNetwork", "Connection restored, \(Phrases.title).\(detail)", cooldown: 20)
            } else {
                let from = previous.map { " from \(Self.spoken($0))" } ?? ""
                self.speak("network-down", "eventNetwork", "\(wasWired ? "Network" : "Wi-Fi") disconnected\(from), \(Phrases.title). We're offline.", cooldown: 20)
            }
        }
        networkChange = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (isOnline ? 4 : 8), execute: work)
    }

    private func thermalChanged() {
        switch ProcessInfo.processInfo.thermalState {
        case .serious: speak("thermal", "eventThermal", "The Mac is running rather hot, \(Phrases.title). Performance may be throttled.", cooldown: 600)
        case .critical: speak("thermal", "eventThermal", "Thermal state is critical, \(Phrases.title). I'd suggest closing something heavy.", cooldown: 300)
        default: break
        }
    }

    func checkDisk() {
        let values = try? Paths.home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let bytes = values?.volumeAvailableCapacityForImportantUsage else { return }
        let gb = Int(bytes / 1_000_000_000)
        if gb < 15 && Date().timeIntervalSince(lastDiskWarning) > 6 * 3600 {
            lastDiskWarning = Date()
            speak("disk", "eventDiskSpace", "Storage is running low, \(Phrases.title). Only \(gb) gigabytes free.", cooldown: 3600)
        }
    }

    private func checkPower() {
        guard let b = SystemState.battery() else { return }
        defer { lastOnAC = b.onAC }
        guard let was = lastOnAC, was != b.onAC else { return }
        speak("power", "eventPower", b.onAC ? "Power connected. \(b.percent) percent and charging."
                                            : "Running on battery, \(Phrases.title). \(b.percent) percent remaining.")
    }

    static func freeSpaceDescription() -> String {
        let values = try? Paths.home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let bytes = values?.volumeAvailableCapacityForImportantUsage else { return "unknown" }
        return "\(bytes / 1_000_000_000) GB free"
    }
}

// MARK: - Wellbeing nudges

final class Wellbeing {
    static let shared = Wellbeing()
    private var activeSince = Date()
    private var lastNudge = Date()
    private var timer: Timer?

    private let lines = [
        "You've been at it for %@, %@. Perhaps a glass of water.",
        "%@ without a break, %@. Even I recommend stretching occasionally.",
        "It's been %@, %@. A short walk might do wonders for the next bug.",
        "%@ of focus, %@. Your eyes would appreciate a look out of the window.",
    ]

    func start() {
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            self?.reset()
        }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            self?.reset()
        }
        timer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in self?.check() }
    }

    private func reset() { activeSince = Date(); lastNudge = Date() }

    private func check() {
        let interval = Settings.shared.double("wellbeingMinutes") * 60
        guard Settings.shared.bool("wellbeingNudges"), interval >= 600,
              Date().timeIntervalSince(lastNudge) >= interval, QuietRules.reason() == nil else { return }
        lastNudge = Date()
        let minutes = Int(Date().timeIntervalSince(activeSince) / 60)
        let span = minutes >= 120 ? "\(minutes / 60) hours" + (minutes % 60 >= 15 ? " and \(minutes % 60) minutes" : "")
                                  : "\(minutes) minutes"
        let template = lines.randomElement()!
        let text = String(format: template, span, Phrases.title)
        Speaker.shared.say(text.prefix(1).uppercased() + text.dropFirst())
    }
}

// MARK: - Long Terminal commands (zsh)

enum TerminalHook {
    static let begin = "# >>> JARVIS long-command announcements >>>"
    static let end = "# <<< JARVIS long-command announcements <<<"

    static var isInstalled: Bool {
        ((try? String(contentsOf: Paths.zshrc, encoding: .utf8)) ?? "").contains(begin)
    }

    static func script() -> String {
        let exe = Paths.shellQuote(Paths.executable.path)
        let minimum = Settings.shared.int("terminalMinSeconds")
        return """
        # Written by JARVIS. Announces commands that run longer than \(minimum) seconds.
        zmodload zsh/datetime 2>/dev/null
        typeset -g __jarvis_start="" __jarvis_cmd=""
        __jarvis_preexec() { __jarvis_start=$EPOCHSECONDS; __jarvis_cmd="$1"; }
        __jarvis_precmd() {
          local code=$?
          [[ -n "$__jarvis_start" ]] || return 0
          local secs=$(( EPOCHSECONDS - __jarvis_start ))
          __jarvis_start=""
          (( secs >= \(minimum) )) || return 0
          case "${__jarvis_cmd%% *}" in
            vim|nvim|vi|nano|emacs|less|more|man|ssh|top|htop|btop|claude|codex|tail|watch|tmux|screen|python|python3|node|irb|psql|mysql|sqlite3|ftp|sftp) return 0;;
          esac
          [[ -x \(exe) ]] && \(exe) --command-done "$code" "$secs" "${__jarvis_cmd[1,80]}" >/dev/null 2>&1 &!
          return 0
        }
        autoload -Uz add-zsh-hook
        add-zsh-hook preexec __jarvis_preexec
        add-zsh-hook precmd __jarvis_precmd

        """
    }

    static func install() throws {
        Paths.prepare()
        try script().write(to: Paths.zshHook, atomically: true, encoding: .utf8)
        var rc = (try? String(contentsOf: Paths.zshrc, encoding: .utf8)) ?? ""
        guard !rc.contains(begin) else { return }
        if Paths.fm.fileExists(atPath: Paths.zshrc.path) {
            let backup = Paths.zshrc.appendingPathExtension("jarvis-backup")
            try? Paths.fm.removeItem(at: backup)
            try? Paths.fm.copyItem(at: Paths.zshrc, to: backup)
        }
        let quoted = Paths.zshHook.path.replacingOccurrences(of: "\"", with: "\\\"")
        rc += (rc.isEmpty || rc.hasSuffix("\n") ? "" : "\n") + """
        \(begin)
        [ -f "\(quoted)" ] && source "\(quoted)"
        \(end)

        """
        try rc.write(to: Paths.zshrc, atomically: true, encoding: .utf8)
        Log.write("terminal hook installed")
    }

    static func remove() {
        guard var rc = try? String(contentsOf: Paths.zshrc, encoding: .utf8), rc.contains(begin),
              let start = rc.range(of: begin), let finish = rc.range(of: end, range: start.upperBound..<rc.endIndex) else { return }
        var upper = finish.upperBound
        if upper < rc.endIndex, rc[upper] == "\n" { upper = rc.index(after: upper) }
        rc.removeSubrange(start.lowerBound..<upper)
        try? rc.write(to: Paths.zshrc, atomically: true, encoding: .utf8)
        try? Paths.fm.removeItem(at: Paths.zshHook)
        Log.write("terminal hook removed")
    }

    /// Re-write the hook script (path or threshold changed).
    static func refresh() {
        if isInstalled { try? script().write(to: Paths.zshHook, atomically: true, encoding: .utf8) }
    }

    static func announce(code: Int, seconds: Int, command: String) {
        Stats.shared.recordCommand(command, seconds: seconds)
        guard Settings.shared.bool("terminalAnnounce"), QuietRules.reason() == nil else { return }
        let tool = friendlyName(command)
        let duration = spokenDuration(seconds)
        if code == 0 {
            Speaker.shared.say("\(tool) finished in \(duration), \(Phrases.title).")
        } else {
            let clip = EventEngine.shared.pickClip("error")
            Speaker.shared.greet(clip: clip, then: "I'm afraid \(tool.lowercasedFirst) failed after \(duration), \(Phrases.title).")
        }
    }

    static func spokenDuration(_ seconds: Int) -> String {
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let secs = seconds % 60
        if hours > 0 {
            let h = hours == 1 ? "1 hour" : "\(hours) hours"
            return minutes > 0 ? "\(h) \(minutes) minutes" : h
        }
        if minutes > 0 {
            let m = minutes == 1 ? "1 minute" : "\(minutes) minutes"
            return secs >= 5 ? "\(m) \(secs) seconds" : m
        }
        return "\(secs) seconds"
    }

    private static func friendlyName(_ command: String) -> String {
        let words = command.split(separator: " ").map(String.init).filter { !$0.contains("=") && $0 != "sudo" }
        guard let first = words.first else { return "Your command" }
        let second = words.count > 1 ? words[1] : ""
        switch first {
        case "npm", "pnpm", "yarn", "bun": return second.isEmpty ? "Your \(first) task" : "\(first) \(second)"
        case "swift", "cargo", "go", "make", "xcodebuild", "gradle", "./gradlew", "mvn": return "Your \(first == "./gradlew" ? "Gradle" : first) build"
        case "docker": return "Docker \(second)"
        case "git": return "git \(second)"
        case "brew": return "Homebrew \(second)"
        case "pip", "pip3": return "pip \(second)"
        default: return "Your \(URL(fileURLWithPath: first).lastPathComponent) command"
        }
    }
}

extension String {
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}

// MARK: - Custom phrases (rendered into the user's own folder, never the original pack)

enum CustomPhrases {
    struct Item { let url: URL; let event: String; let text: String }

    static func all() -> [Item] {
        var items: [Item] = []
        for event in JARVIS.events {
            let dir = Paths.customSounds.appendingPathComponent(event)
            for url in ((try? Paths.fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []) where url.pathExtension == "wav" {
                let text = (try? String(contentsOf: url.deletingPathExtension().appendingPathExtension("txt"), encoding: .utf8)) ?? url.lastPathComponent
                items.append(Item(url: url, event: event, text: text))
            }
        }
        return items
    }

    static func create(_ text: String, event: String, completion: @escaping (Bool) -> Void) {
        let dir = Paths.customSounds.appendingPathComponent(event, isDirectory: true)
        try? Paths.fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let id = "custom-\(Int(Date().timeIntervalSince1970))"
        let wav = dir.appendingPathComponent(id + ".wav")
        Speaker.shared.render(text, to: wav) { ok in
            if ok { try? text.write(to: dir.appendingPathComponent(id + ".txt"), atomically: true, encoding: .utf8) }
            completion(ok)
        }
    }

    static func delete(_ item: Item) {
        try? Paths.fm.trashItem(at: item.url, resultingItemURL: nil)
        try? Paths.fm.removeItem(at: item.url.deletingPathExtension().appendingPathExtension("txt"))
    }
}

// MARK: - jarvis:// links (for Shortcuts, Siri and the command line)

enum URLCommands {
    static let examples: [(String, String)] = [
        ("jarvis://status", "Status report"),
        ("jarvis://time", "Say the time"),
        ("jarvis://briefing", "Morning briefing"),
        ("jarvis://greet", "Play the greeting"),
        ("jarvis://speak?text=Hello%20sir", "Say any text"),
        ("jarvis://mute?minutes=60", "Mute for an hour"),
        ("jarvis://unmute", "Unmute"),
        ("jarvis://ask?q=What%27s%20next", "Ask JARVIS a question"),
        ("jarvis://dashboard", "Show the dashboard"),
        ("jarvis://focus?minutes=25", "Start a focus session"),
        ("jarvis://debrief", "Evening debrief"),
    ]

    static func handle(_ url: URL) {
        guard url.scheme?.lowercased() == "jarvis" else { return }
        let command = (url.host ?? url.path).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        Log.write("url command: \(command)")
        switch command {
        case "status": Monitors.speakIfAllowed(Phrases.statusReport())
        case "time": Monitors.speakIfAllowed(Phrases.timeLine())
        case "date": Monitors.speakIfAllowed(Phrases.dateLine())
        case "briefing": Briefing.deliver()
        case "greet": Speaker.shared.greet(clip: Speaker.greetingClip(), then: Phrases.fullGreeting())
        case "speak", "say": if let text = value("text"), !text.isEmpty { Monitors.speakIfAllowed(text) }
        case "mute":
            let minutes = Double(value("minutes") ?? "60") ?? 60
            Settings.shared.set("mutedUntil", Date().addingTimeInterval(minutes * 60).timeIntervalSince1970)
            Speaker.shared.stopAll()
        case "unmute": Settings.shared.set("mutedUntil", 0.0)
        case "settings": (NSApp.delegate as? AppDelegate)?.showSettings()
        case "hud": HUD.shared.preview()
        case "ask": if let q = value("q") ?? value("text"), !q.isEmpty { Brain.ask(q) { _ in } } else { CommandBar.shared.toggle() }
        case "dashboard": Dashboard.shared.toggle()
        case "debrief": Debrief.deliver()
        case "focus": FocusSession.shared.start(minutes: Int(value("minutes") ?? ""))
        case "join": MeetingLinks.joinNext()
        case "shortcut": if let name = value("name") { ShortcutsRunner.run(name) { _ in } }
        default: break
        }
    }
}

// MARK: - Updates (dormant until a feed URL is set in Info.plist: JARVISUpdateFeedURL)
//
// Feed format (JSON): {"version": "3.2.0", "url": "https://…/JARVIS-3.2.0.dmg", "notes": "What's new"}

final class Updater {
    static let shared = Updater()
    private(set) var status = "Updates aren't set up yet"

    var feedURL: URL? {
        guard let s = Bundle.main.object(forInfoDictionaryKey: "JARVISUpdateFeedURL") as? String,
              !s.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return URL(string: s)
    }

    func start() {
        guard feedURL != nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in self?.check(userInitiated: false) }
        Timer.scheduledTimer(withTimeInterval: 24 * 3600, repeats: true) { [weak self] _ in self?.check(userInitiated: false) }
    }

    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }

    func check(userInitiated: Bool) {
        guard let feed = feedURL else { status = "Updates aren't set up yet"; return }
        guard userInitiated || Settings.shared.bool("updateChecks") else { return }
        status = "Checking…"
        fetchJSON(feed, timeout: 10) { [weak self] object in
            guard let self else { return }
            guard let info = object as? [String: Any], let version = info["version"] as? String,
                  let link = info["url"] as? String, let url = URL(string: link) else {
                self.status = "Couldn't check for updates"
                if userInitiated { self.alert("Couldn't check for updates", "Please try again later.") }
                return
            }
            guard Self.isNewer(version, than: JARVIS.version) else {
                self.status = "JARVIS \(JARVIS.version) is up to date"
                if userInitiated { self.alert("You're up to date", "JARVIS \(JARVIS.version) is the latest version.") }
                return
            }
            self.status = "JARVIS \(version) is available"
            let a = NSAlert()
            a.icon = NSApp.applicationIconImage
            a.messageText = "JARVIS \(version) is available"
            a.informativeText = ((info["notes"] as? String) ?? "") + "\n\nInstall it now? JARVIS restarts in a few seconds and keeps your settings."
            a.addButton(withTitle: "Install Update")
            a.addButton(withTitle: "Later")
            NSApp.activate(ignoringOtherApps: true)
            if a.runModal() == .alertFirstButtonReturn { self.install(from: url) }
        }
    }

    private func alert(_ title: String, _ text: String) {
        let a = NSAlert(); a.messageText = title; a.informativeText = text
        NSApp.activate(ignoringOtherApps: true); a.runModal()
    }

    private func install(from url: URL) {
        let progress = ProgressPanel(title: "Downloading the update…")
        progress.show()
        URLSession.shared.downloadTask(with: url) { file, _, error in
            guard let file else {
                DispatchQueue.main.async { progress.close(); self.alert("Download failed", error?.localizedDescription ?? "") }
                return
            }
            let dmg = Paths.cache.appendingPathComponent("update.dmg")
            try? Paths.fm.removeItem(at: dmg)
            try? Paths.fm.moveItem(at: file, to: dmg)
            let mount = Paths.cache.appendingPathComponent("update-mount")
            try? Paths.fm.createDirectory(at: mount, withIntermediateDirectories: true)
            let attach = captureTool("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path, dmg.path], timeout: 60)
            let newApp = mount.appendingPathComponent("JARVIS.app")
            let staged = Paths.cache.appendingPathComponent("JARVIS-update.app")
            try? Paths.fm.removeItem(at: staged)
            var failure: String?
            if attach.status != 0 || !Paths.fm.fileExists(atPath: newApp.path) { failure = "The update image couldn't be opened." }
            else if (try? Paths.fm.copyItem(at: newApp, to: staged)) == nil { failure = "The update couldn't be copied." }
            else if captureTool("/usr/bin/codesign", ["--verify", "--deep", "--strict", staged.path], timeout: 60).status != 0 { failure = "The update failed its signature check." }
            _ = captureTool("/usr/bin/hdiutil", ["detach", mount.path, "-force"], timeout: 30)
            try? Paths.fm.removeItem(at: dmg)
            if failure == nil {
                do {
                    let current = Paths.bundle
                    try Paths.fm.trashItem(at: current, resultingItemURL: nil)
                    try Paths.fm.moveItem(at: staged, to: current)
                } catch { failure = "The new version couldn't be put in place: \(error.localizedDescription)" }
            }
            DispatchQueue.main.async {
                progress.close()
                if let failure { self.alert("Update failed", failure); return }
                Log.write("updated; relaunching")
                let config = NSWorkspace.OpenConfiguration()
                config.createsNewApplicationInstance = true
                config.arguments = ["--moved"]
                NSWorkspace.shared.openApplication(at: Paths.bundle, configuration: config) { _, _ in
                    DispatchQueue.main.async { NSApp.terminate(nil) }
                }
            }
        }.resume()
    }
}

// MARK: - Voice pack: the event clips re-recorded in the chosen voice
//
// The original prerecorded clips are a male voice. When someone picks another
// voice (for example a female one), JARVIS can record a matching pack from
// Resources/voice/lines.json into Application Support. The originals are never
// touched and can be switched back to at any time.

enum VoicePack {
    private static var info: URL { Paths.voicePack.appendingPathComponent("pack.json") }

    static var recordedVoice: String? {
        guard let data = try? Data(contentsOf: info),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return object["voice"] as? String
    }

    static var exists: Bool { recordedVoice != nil }

    /// True when events should play the recorded pack instead of the originals.
    static var isActive: Bool { Settings.shared.string("soundPack") == "generated" && exists }

    static var lines: [String: [String]] {
        guard let data = try? Data(contentsOf: Paths.packLines),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: [String]] else { return [:] }
        return object
    }

    private static var running = false

    /// Records every line in `voice`. Calls `progress(done, total)` on the main thread.
    static func record(voice: String, progress: @escaping (Int, Int) -> Void, completion: @escaping (Bool, String?) -> Void) {
        guard !running else { completion(false, "Already recording"); return }
        let title = Phrases.title
        var jobs: [(String, Int, String)] = []
        let table = lines
        for event in table.keys.sorted() {
            for (number, text) in (table[event] ?? []).enumerated() {
                jobs.append((event, number, text.replacingOccurrences(of: "\\bsir\\b", with: title, options: .regularExpression)))
            }
        }
        guard !jobs.isEmpty else { completion(false, "The line list is missing from the app"); return }
        running = true
        let staging = Paths.support.appendingPathComponent("voice-pack-recording", isDirectory: true)
        try? Paths.fm.removeItem(at: staging)
        try? Paths.fm.createDirectory(at: staging, withIntermediateDirectories: true)
        var index = 0
        func next() {
            if index == jobs.count { finish(); return }
            let (event, number, text) = jobs[index]
            let dir = staging.appendingPathComponent(event, isDirectory: true)
            try? Paths.fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let file = dir.appendingPathComponent(String(format: "%02d.wav", number + 1))
            Speaker.shared.render(text, to: file, voice: voice) { ok in
                guard ok else {
                    running = false
                    try? Paths.fm.removeItem(at: staging)
                    completion(false, KokoroRenderer.shared.lastError ?? "The voice engine stopped")
                    return
                }
                index += 1
                progress(index, jobs.count)
                next()
            }
        }
        func finish() {
            let meta: [String: Any] = ["voice": voice, "lines": jobs.count, "recorded": Date().timeIntervalSince1970]
            if let data = try? JSONSerialization.data(withJSONObject: meta) {
                try? data.write(to: staging.appendingPathComponent("pack.json"))
            }
            if Paths.fm.fileExists(atPath: Paths.voicePack.path) {
                try? Paths.fm.trashItem(at: Paths.voicePack, resultingItemURL: nil)
            }
            do {
                try Paths.fm.moveItem(at: staging, to: Paths.voicePack)
                running = false
                Settings.shared.set("soundPack", "generated")
                Log.write("voice pack recorded in \(voice) (\(jobs.count) lines)")
                completion(true, nil)
            } catch {
                running = false
                completion(false, error.localizedDescription)
            }
        }
        next()
    }

    static func remove() {
        if Paths.fm.fileExists(atPath: Paths.voicePack.path) { try? Paths.fm.trashItem(at: Paths.voicePack, resultingItemURL: nil) }
        Settings.shared.set("soundPack", "original")
    }
}
