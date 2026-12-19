import AppKit

// `Switchlamp --toggle` and `--quit` talk to the running instance (the herdr plugin's actions
// call them); `--toggle` starts the app when it is not running. Anything else runs the app.
let bundleID = "com.trustxai.switchlamp"
let args = CommandLine.arguments.dropFirst()

func running() -> Bool {
    NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        .contains { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
}

func post(_ name: Notification.Name) {
    DistributedNotificationCenter.default().postNotificationName(name, object: nil, userInfo: nil, deliverImmediately: true)
}

if args.contains("--toggle") || args.contains("--quit") {
    if running() {
        if args.contains("--quit") { post(AppDelegate.quitNote) }
        if args.contains("--toggle") { post(AppDelegate.toggleNote) }
        exit(0)
    }
    if args.contains("--quit") { exit(0) }
    // Asked to show it: start visible even if it was hidden when it last quit.
    UserDefaults.standard.set(true, forKey: "visible")
    // Start the app bundle this binary lives in, in the background.
    let open = Process()
    open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    open.arguments = ["-g", Bundle.main.bundleURL.path]
    do { try open.run(); open.waitUntilExit() } catch { exit(1) }
    exit(open.terminationStatus)
}

// Belt and braces: no write to a child that just exited may kill the app.
signal(SIGPIPE, SIG_IGN)

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)  // no Dock icon, no Cmd-Tab entry
app.run()
