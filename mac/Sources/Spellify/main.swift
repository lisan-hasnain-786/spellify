import AppKit
import SpellifyKit

MainActor.assumeIsolated {
    let application = NSApplication.shared
    if CommandLine.arguments.contains("--self-test") {
        exit(AppDelegate.selfTest())
    }
    let delegate = AppDelegate()
    application.delegate = delegate
    application.setActivationPolicy(.accessory)
    application.run()
}
