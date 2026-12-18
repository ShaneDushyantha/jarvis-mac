import AppKit
import Foundation

// JARVIS 3 entry point.
//
// The same executable serves two roles:
//  * Command-line helper, used by Claude Code / Codex hooks and for support:
//      JARVIS --event <claude|openai|system> <event>
//      JARVIS --speak "text" | --status | --preview <event> | --diagnostics | --version
//    It forwards the request to the running app and exits immediately.
//  * The normal macOS app (menu bar + Settings + Dock).

signal(SIGPIPE, SIG_IGN)

let arguments = CommandLine.arguments
if arguments.count >= 2, CLI.handles(arguments[1]) {
    exit(CLI.run(Array(arguments.dropFirst())))
}

// Explicit AppKit start-up. An earlier `@main` delegate build never received
// applicationDidFinishLaunching on this toolchain, so keep this form.
let jarvisApplication = NSApplication.shared
let jarvisDelegate = AppDelegate()
jarvisApplication.delegate = jarvisDelegate
jarvisApplication.run()
