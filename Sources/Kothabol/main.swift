import AppKit

// written out rather than @main, so that the delegate lives as long as the app
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
