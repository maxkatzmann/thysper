import AppKit

// Keep a strong reference to the delegate for the lifetime of the app.
private let appDelegate = AppDelegate()

NSApplication.shared.delegate = appDelegate
NSApp.run()
