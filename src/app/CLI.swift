import AppKit
import Foundation

/// Small command-line front end. Hooks call it, so it must be fast and must
/// never fail loudly: it forwards to the running app and exits 0.
enum CLI {
    static let flags: Set<String> = ["--event", "--speak", "--status", "--preview", "--diagnostics", "--version",
                                     "--command-done", "--briefing", "--render-wallpaper", "--help", "-h"]

    static func handles(_ first: String) -> Bool { flags.contains(first) }

    static func run(_ args: [String]) -> Int32 {
        switch args.first ?? "" {
        case "--event":
            let payload = readHookPayload()
            // JARVIS's own Claude Code calls ("Ask JARVIS") must not trigger its sounds.
            if ProcessInfo.processInfo.environment["JARVIS_INTERNAL"] == "1" { return 0 }
            guard args.count >= 3 else { return 0 }
            var info = ["action": "event", "provider": args[1], "event": args[2]]
            // Claude Code and Codex both send the turn's final reply as last_assistant_message.
            if args[2] == "complete", let message = payload?["last_assistant_message"] as? String, !message.isEmpty {
                info["summary"] = String(message.prefix(4000))
            }
            post(info)
        case "--command-done":
            post(["action": "commandDone",
                  "code": args.count > 1 ? args[1] : "0",
                  "seconds": args.count > 2 ? args[2] : "0",
                  "command": args.count > 3 ? args[3] : ""])
        case "--speak":
            post(["action": "speak", "text": args.dropFirst().joined(separator: " ")])
        case "--status":
            post(["action": "status"])
        case "--briefing":
            post(["action": "briefing"])
        case "--preview":
            post(["action": "preview", "event": args.count > 1 ? args[1] : "session-start"])
        case "--render-wallpaper":
            // Writes a sample lock-screen picture for the main display (for checking the artwork).
            _ = NSApplication.shared
            guard args.count > 1, let screen = NSScreen.main else { return 1 }
            let size = screen.frame.size
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                             bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                             colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                  let gc = NSGraphicsContext(bitmapImageRep: rep) else { return 1 }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = gc
            JarvisWallpaper.draw(gc.cgContext, size: size, lines: ["Colombo  27°  drizzling", "NEXT  9:30 AM  Team stand-up"])
            NSGraphicsContext.restoreGraphicsState()
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: args[1]))
            print("wrote \(args[1])")
        case "--diagnostics":
            print(Diagnostics.report())
            if !isAppRunning { print("! The JARVIS app isn't running. Open it from Applications.") }
        case "--version":
            print("JARVIS \(JARVIS.version)")
        default:
            print("""
            JARVIS \(JARVIS.version)
              --event <claude|openai|system> <event>   play a lifecycle sound (used by hooks)
              --preview <event>                       play a sound now, ignoring quiet rules
              --speak "text"                          speak text in the JARVIS voice
              --status                                speak the status report
              --briefing                              play the morning briefing
              --diagnostics                           print a health check
            Events: \(JARVIS.events.joined(separator: ", "))
            Links:  jarvis://status, jarvis://time, jarvis://briefing, jarvis://speak?text=…
            """)
        }
        return 0
    }

    static var isAppRunning: Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: JARVIS.bundleID)
            .contains { $0.processIdentifier != getpid() }
    }

    private static func post(_ info: [String: String]) {
        DistributedNotificationCenter.default().postNotificationName(JARVIS.commandNotification, object: nil,
                                                                     userInfo: info, deliverImmediately: true)
    }

    /// Hook runners write a JSON payload to stdin. Read it (so they never see a
    /// broken pipe), but give up quickly if nothing arrives.
    private static func readHookPayload() -> [String: Any]? {
        guard isatty(STDIN_FILENO) == 0 else { return nil }
        final class Box: @unchecked Sendable { var data = Data() }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            box.data = FileHandle.standardInput.readDataToEndOfFile()
            done.signal()
        }
        guard done.wait(timeout: .now() + 0.5) == .success, !box.data.isEmpty else { return nil }
        return try? JSONSerialization.jsonObject(with: box.data) as? [String: Any]
    }
}
