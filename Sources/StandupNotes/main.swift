import AppKit

// Manual app bootstrap (no storyboard / @main) so this works as a plain
// SwiftPM executable that we later wrap into a .app bundle.
let app = NSApplication.shared

if ProcessInfo.processInfo.environment["STANDUP_SELFTEST"] == "1" {
    SelfTest.run()
    exit(0)
}

let delegate = AppDelegate()
app.delegate = delegate
app.run()
