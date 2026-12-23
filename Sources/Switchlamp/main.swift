import AppKit
import SwitchlampCore

// `Switchlamp --toggle` and `--quit` talk to the running instance (the herdr plugin's actions
// call them); `--toggle` starts the app when it is not running. `--login-item on|off|status`
// sets or reports opening at login. Anything else runs the app.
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

if let i = args.firstIndex(of: "--login-item") {
    let next = args.index(after: i)
    let what = next < args.endIndex ? args[next] : "status"
    do {
        switch what {
        case "on": try LoginItem.set(true)
        case "off": try LoginItem.set(false)
        case "status": break
        default:
            FileHandle.standardError.write("usage: Switchlamp --login-item on|off|status\n".data(using: .utf8)!)
            exit(2)
        }
        print("open at login: \(LoginItem.statusText)")
        exit(0)
    } catch {
        FileHandle.standardError.write("open at login: \(error.localizedDescription)\n".data(using: .utf8)!)
        exit(1)
    }
}

// Started from an older install of the plugin (a login item registered before an update):
// start the current install instead, unless it already runs, and leave. `--handoff` marks the
// one started here, so it never hands off again. herdr is asked only from inside one of its
// installs (`…/checkout/…`); if the current one does not start, this one keeps running.
let here = Bundle.main.bundleURL.resolvingSymlinksInPath().path
if !args.contains("--handoff"), here.contains("/checkout/") {
    let root = SwitchboardWatcher.pluginRoot("trustxai.switchlamp", Settings(), timeout: 3)
        .map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }
    if let target = Install.handoffTarget(bundle: here, currentRoot: root,
                                          exists: { FileManager.default.fileExists(atPath: $0) }) {
        if running() { exit(0) }
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = ["-n", "-g", target, "--args", "--handoff"]
        if (try? open.run()) != nil {
            open.waitUntilExit()
            if open.terminationStatus == 0 { exit(0) }
        }
    }
}

// One instance at a time: a lock held for the process's life. Two copies can start at once (an
// old and a current one at login); the second leaves.
let lockFD = open(FileManager.default.temporaryDirectory.appendingPathComponent("com.trustxai.switchlamp.lock").path,
                  O_CREAT | O_RDWR, 0o600)
if lockFD >= 0, flock(lockFD, LOCK_EX | LOCK_NB) != 0 { exit(0) }

// Belt and braces: no write to a child that just exited may kill the app.
signal(SIGPIPE, SIG_IGN)

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)  // no Dock icon, no Cmd-Tab entry
app.run()
