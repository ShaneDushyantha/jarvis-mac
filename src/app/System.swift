import AppKit
import Carbon
import CoreAudio
import Foundation
import IOKit.ps

// MARK: - Read-only system state (no permissions required)

enum SystemState {
    struct Battery { let percent: Int; let charging: Bool; let onAC: Bool }

    static func battery() -> Battery? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  (d["Type"] as? String) == "InternalBattery" else { continue }
            let current = (d["Current Capacity"] as? NSNumber)?.intValue ?? 0
            let maximum = (d["Max Capacity"] as? NSNumber)?.intValue ?? 100
            let charging = (d["Is Charging"] as? NSNumber)?.boolValue ?? false
            let onAC = (d["Power Source State"] as? String) == "AC Power"
            let percent = maximum > 0 ? Int((Double(current) / Double(maximum) * 100).rounded()) : current
            return Battery(percent: max(0, min(100, percent)), charging: charging, onAC: onAC)
        }
        return nil
    }

    /// True while any app is using the default microphone (calls, meetings,
    /// dictation). Reads a CoreAudio flag only; JARVIS never opens the mic and
    /// needs no Microphone permission.
    static func microphoneInUse() -> Bool {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != 0 else { return false }
        var running: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        address.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &running) == noErr else { return false }
        return running != 0
    }

    private static let focusFile = Paths.home.appendingPathComponent("Library/DoNotDisturb/DB/Assertions.json")

    /// Whether macOS lets us read the Focus state at all.
    static var focusDetectionAvailable: Bool {
        (try? Data(contentsOf: focusFile)) != nil
    }

    /// Best effort: detects a Focus switched on manually. Scheduled Focus modes
    /// and Macs that protect this file report false.
    static func focusActive() -> Bool {
        guard let data = try? Data(contentsOf: focusFile),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = object["data"] as? [[String: Any]] else { return false }
        return entries.contains { (($0["storeAssertionRecords"] as? [Any])?.isEmpty == false) }
    }

    static let mediaApps: Set<String> = ["com.apple.Music", "com.apple.TV", "org.videolan.vlc", "com.colliderli.iina",
                                         "com.apple.QuickTimePlayerX", "com.spotify.client", "com.apple.podcasts"]

    static func mediaInFront() -> Bool {
        guard let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return false }
        return mediaApps.contains(id)
    }
}

// MARK: - When JARVIS should stay quiet

enum QuietRules {
    /// Returns a reason to stay silent, or nil when speaking is fine.
    /// `feature` is an optional settings key that must also be on.
    static func reason(feature: String? = nil) -> String? {
        let s = Settings.shared
        if !s.bool("masterEnabled") { return "JARVIS is switched off" }
        if let feature, !s.bool(feature) { return "\(feature) is off" }
        if s.isMuted { return "muted" }
        if FocusSession.shared.isActive { return "focus session" }
        if s.bool("quietHoursEnabled") {
            let hour = Calendar.current.component(.hour, from: Date())
            let start = s.int("quietStartHour"), end = s.int("quietEndHour")
            let inside = start > end ? (hour >= start || hour < end) : (hour >= start && hour < end)
            if inside && start != end { return "quiet hours" }
        }
        if s.bool("respectFocus") && SystemState.focusActive() { return "Focus is on" }
        if s.bool("meetingAwareness") && SystemState.microphoneInUse() { return "microphone in use" }
        if s.bool("mediaAwareness") && SystemState.mediaInFront() { return "media playing" }
        return nil
    }
}

// MARK: - Unlock, battery and hotkey triggers

final class Monitors {
    static let shared = Monitors()
    private var batteryTimer: Timer?
    private var warned20 = false
    private var warned10 = false
    private var lastFullGreeting = Date.distantPast
    private(set) var hotkeysRegistered = false

    func start() {
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"),
                                                            object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self?.onUnlock() }
        }
        batteryTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.checkBattery() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification,
                                                          object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let id = app.bundleIdentifier else { return }
            self?.onAppLaunch(id)
        }
        refreshHotkeys()
        NotificationCenter.default.addObserver(forName: Settings.changed, object: nil, queue: .main) { [weak self] _ in
            self?.refreshHotkeys()
        }
    }

    func onUnlock() {
        if let why = QuietRules.reason(feature: "unlockGreetings") { Log.write("unlock greeting skipped: \(why)"); return }
        if Briefing.dueToday {
            Briefing.markDelivered()
            lastFullGreeting = Date()
            Briefing.deliver()
            return
        }
        let full = Date().timeIntervalSince(lastFullGreeting) > 2 * 60 * 60
        if full { lastFullGreeting = Date() }
        Speaker.shared.greet(clip: Speaker.greetingClip(), then: full ? Phrases.fullGreeting() : Phrases.shortGreeting())
    }

    /// AI apps whose ordinary chats have no hooks: greet when they open instead.
    static let assistantApps: [String: String] = [
        "com.anthropic.claudefordesktop": "claude",
        "com.openai.chat": "openai",
        "com.openai.codex": "openai",
    ]
    private var lastAppGreeting: [String: Date] = [:]

    private func onAppLaunch(_ bundleID: String) {
        guard let provider = Monitors.assistantApps[bundleID], Settings.shared.bool("appLaunchGreetings") else { return }
        if let last = lastAppGreeting[bundleID], Date().timeIntervalSince(last) < 60 { return }
        lastAppGreeting[bundleID] = Date()
        // Give the app a moment to appear, then play a session-start line.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            EventEngine.shared.handle(provider: provider, event: "session-start")
        }
    }

    private func checkBattery() {
        guard let b = SystemState.battery() else { return }
        if b.charging || b.onAC { warned20 = false; warned10 = false; return }
        guard QuietRules.reason(feature: "batteryWarnings") == nil else { return }
        if b.percent <= 10 && !warned10 {
            warned10 = true; warned20 = true
            Speaker.shared.say("\(Phrases.title.capitalized), power is critical at \(b.percent) percent. Please connect a charger.")
        } else if b.percent <= 20 && !warned20 {
            warned20 = true
            Speaker.shared.say("Power is down to \(b.percent) percent, \(Phrases.title).")
        }
    }

    private func refreshHotkeys() {
        let wanted = Settings.shared.bool("hotkeysEnabled")
        if wanted == hotkeysRegistered { return }
        if wanted {
            // Control-Option-Command avoids clashing with system shortcuts
            // (Command-Option-D, for example, hides the Dock).
            HotKeys.shared.register(keyCode: UInt32(kVK_ANSI_J), id: 1) { Monitors.speakIfAllowed(Phrases.timeLine()) }
            HotKeys.shared.register(keyCode: UInt32(kVK_ANSI_D), id: 2) { Monitors.speakIfAllowed(Phrases.dateLine()) }
            HotKeys.shared.register(keyCode: UInt32(kVK_ANSI_S), id: 3) { Monitors.speakIfAllowed(Phrases.statusReport()) }
            HotKeys.shared.register(keyCode: UInt32(kVK_Space), id: 5) { CommandBar.shared.toggle() }
            HotKeys.shared.register(keyCode: UInt32(kVK_ANSI_H), id: 6) { Dashboard.shared.toggle() }
            HotKeys.shared.register(keyCode: UInt32(kVK_ANSI_M), id: 7) { MeetingLinks.joinNext() }
            HotKeys.shared.register(keyCode: UInt32(kVK_ANSI_B), id: 4) {
                if Settings.shared.bool("masterEnabled") && !Settings.shared.isMuted { Briefing.deliver() }
            }
            hotkeysRegistered = true
        } else {
            HotKeys.shared.unregisterAll()
            hotkeysRegistered = false
        }
    }

    /// Hotkeys are explicit requests, so only the master switch and mute apply.
    static func speakIfAllowed(_ text: String) {
        let s = Settings.shared
        guard s.bool("masterEnabled"), !s.isMuted else { return }
        Speaker.shared.say(text)
    }
}

final class HotKeys {
    static let shared = HotKeys()
    private var refs: [EventHotKeyRef] = []
    private var handlers: [UInt32: () -> Void] = [:]
    private var handlerInstalled = false

    func register(keyCode: UInt32, id: UInt32, handler: @escaping () -> Void) {
        installHandlerIfNeeded()
        handlers[id] = handler
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x4A52_5653), id: id) // 'JRVS'
        let modifiers = UInt32(cmdKey | optionKey | controlKey)
        let status = RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref { refs.append(ref) } else { Log.write("hotkey \(id) not registered (status \(status))") }
    }

    func unregisterAll() {
        for ref in refs { UnregisterEventHotKey(ref) }
        refs.removeAll()
        handlers.removeAll()
    }

    fileprivate func fire(_ id: UInt32) { handlers[id]?() }

    private func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hotKeyID = EventHotKeyID()
            let err = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                        nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            if err == noErr {
                let id = hotKeyID.id
                DispatchQueue.main.async { HotKeys.shared.fire(id) }
            }
            return noErr
        }, 1, &spec, nil, nil)
        handlerInstalled = status == noErr
    }
}
