import Cocoa

// Top-level code is not main-actor-isolated in the Swift 5 language mode, while AppKit and
// the app delegate are. This is the main thread, so the rest of the file runs on the main actor.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)

    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
