import AppKit

// Manual app bootstrap (no storyboard / @main) so this works as a plain
// SwiftPM executable that we later wrap into a .app bundle.
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
