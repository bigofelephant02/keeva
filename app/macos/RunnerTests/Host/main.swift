import AppKit

// The contract tests use an isolated, signed process with no visible windows.
let application = NSApplication.shared
application.setActivationPolicy(.prohibited)
application.run()
