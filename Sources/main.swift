import AppKit

// StudioWatt – live power, electricity cost and hardware utilization widgets for macOS.
if CommandLine.arguments.contains("--diagnose") {
    Diagnostics.run()
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)   // no Dock icon; lives on the desktop + menu bar
app.run()
