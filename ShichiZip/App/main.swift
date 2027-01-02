import Cocoa

// Select the store (including any writable UI-test seed) before delegate initialization.
_ = SZSharedUserDefaults.defaults

let delegate: AppDelegate = MainActor.assumeIsolated {
    AppDelegate()
}

MainActor.assumeIsolated {
    NSApplication.shared.delegate = delegate
}

_ = NSApplicationMain(CommandLine.argc, CommandLine.unsafeArgv)
