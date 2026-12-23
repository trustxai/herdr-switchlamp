import Foundation
import SwitchlampCore

/// Finds Switchboard and runs `switchboard --watch --json` as a child, restarting it when it
/// exits or goes silent. Everything Switchlamp shows comes from here.
///
/// Nothing here blocks the main thread: finding Switchboard asks herdr in the background with
/// a time limit, and the child's output arrives through readability handlers.
final class SwitchboardWatcher {
    var onDocument: ((RowsDocument) -> Void)?
    /// A problem with the stream (nil once a document arrives again).
    var onProblem: ((String) -> Void)?

    private let settings: Settings
    private var process: Process?
    private var stdinPipe: Pipe?
    private var buffer = LineBuffer()
    private var supervisor = Supervisor()
    private var stderrTail = ""
    private var watchdog: Timer?
    private var stopped = false
    private var launching = false
    private var generation = 0
    private var lastSchemaWarning: String?
    /// bin/switchboard, once found. Found again whenever a launch fails (an update moves it).
    private var script: String?
    /// The demo setting as the running stream took it. The jump and the preview use the same
    /// value, so a click on a demo row never runs a real `--goto` (and the other way round).
    private var demo: Bool

    init(settings: Settings) {
        self.settings = settings
        self.demo = settings.demo
    }

    // MARK: locating herdr and Switchboard

    static func herdrBinary(_ settings: Settings) -> String? {
        let candidates = [settings.herdrPath, NSHomeDirectory() + "/.local/bin/herdr",
                          "/opt/homebrew/bin/herdr", "/usr/local/bin/herdr"].compactMap { $0 }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// The environment the children run with. An app started by launchd has a minimal PATH, so
    /// Homebrew's directory goes in, and Switchboard is told which herdr to use.
    static func environment(_ settings: Settings) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let extra = [NSHomeDirectory() + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
        let path = (env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin").split(separator: ":").map(String.init)
        env["PATH"] = (extra.filter { !path.contains($0) } + path).joined(separator: ":")
        if let herdr = herdrBinary(settings) { env["HERDR_BIN_PATH"] = herdr }
        // Never look like a pane of herdr: Switchboard would read that pane's context.
        for key in ["HERDR_ENV", "HERDR_PANE_ID", "HERDR_TAB_ID", "HERDR_WORKSPACE_ID", "HERDR_PLUGIN_ID",
                    "HERDR_PLUGIN_ROOT", "HERDR_PLUGIN_STATE_DIR", "HERDR_PLUGIN_CONFIG_DIR"] {
            env.removeValue(forKey: key)
        }
        return env
    }

    /// Runs a child to completion with a time limit; nil when it does not finish in time.
    /// Call it off the main thread.
    static func output(_ executable: String, _ args: [String], env: [String: String], timeout: TimeInterval) -> (Int32, Data)? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = args
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        do { try p.run() } catch { return nil }
        var data = Data()
        let reader = DispatchQueue(label: "switchlamp.read")
        let readDone = DispatchSemaphore(value: 0)
        reader.async {
            data = out.fileHandleForReading.readDataToEndOfFile()
            readDone.signal()
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            p.terminate()
            if done.wait(timeout: .now() + 2) == .timedOut { kill(p.processIdentifier, SIGKILL) }
            return nil
        }
        _ = readDone.wait(timeout: .now() + 2)
        return (p.terminationStatus, data)
    }

    /// A plugin's directory, from `herdr plugin list --json` (`timeout` seconds at most); nil when
    /// herdr is missing, fails or does not list it. It reads herdr's files: no server needed.
    static func pluginRoot(_ id: String, _ settings: Settings, timeout: TimeInterval = 5) -> String? {
        guard let herdr = herdrBinary(settings),
              let (status, data) = output(herdr, ["plugin", "list", "--json"], env: environment(settings), timeout: timeout),
              status == 0,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = obj["result"] as? [String: Any],
              let plugins = result["plugins"] as? [[String: Any]] else { return nil }
        return plugins.first { ($0["plugin_id"] as? String) == id }?["plugin_root"] as? String
    }

    /// bin/switchboard: from the setting, else from herdr (5 s at most). Call it off the main thread.
    static func findScript(_ settings: Settings) -> String? {
        guard let r = settings.switchboardRoot ?? pluginRoot("trustxai.switchboard", settings) else { return nil }
        let path = r + "/bin/switchboard"
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }

    /// `--demo` in front of every Switchboard command while the stream runs in demo mode.
    static func demoArgs(_ demo: Bool) -> [String] { demo ? ["--demo"] : [] }

    /// nil when `switchboard --version` says it is new enough (or says nothing readable: then
    /// the stream itself shows what is wrong); else the message to show. Off the main thread.
    static func versionProblem(_ script: String, _ settings: Settings) -> String? {
        guard let (status, data) = output("/usr/bin/python3", [script, "--version"],
                                          env: environment(settings), timeout: 10),
              status == 0,
              let version = SwitchboardVersion.parse(String(decoding: data, as: UTF8.self)),
              !SwitchboardVersion.isSupported(version) else { return nil }
        let have = version.map(String.init).joined(separator: ".")
        return "Switchboard \(have) is too old (Switchlamp needs \(SwitchboardVersion.minimumText)): "
            + "herdr plugin update trustxai.switchboard"
    }

    /// A stream is running that can take acks.
    var isConnected: Bool { stdinPipe != nil && process?.isRunning == true }

    // MARK: the child

    func start() {
        stopped = false
        launch()
        watchdog?.invalidate()
        var lastTick = Date()
        watchdog = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            let now = Date()
            defer { lastTick = now }
            guard let self = self, let p = self.process, p.isRunning else { return }
            // A tick far later than 15 s means the Mac slept: the wake notification may not
            // have arrived yet (or never, after a dark wake), and the time asleep is not silence.
            if now.timeIntervalSince(lastTick) > 45 {
                self.supervisor.started(at: now)
                return
            }
            if self.supervisor.isSilent(at: now) {
                self.onProblem?("switchboard went quiet: restarting it")
                self.end(p)
            }
        }
    }

    func stop() {
        stopped = true
        watchdog?.invalidate()
        if let p = process, p.isRunning { end(p) }
        process = nil
    }

    /// The Mac woke up: the time asleep is not silence.
    func didWake() {
        if process?.isRunning == true { supervisor.started(at: Date()) }
    }

    /// SIGTERM, then SIGKILL if it is still there 5 s later (a child stuck in its exit cleanup
    /// ignores a second SIGTERM).
    private func end(_ p: Process) {
        p.terminate()
        let pid = p.processIdentifier
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            if p.isRunning { kill(pid, SIGKILL) }
        }
    }

    private func launch() {
        guard !stopped, !launching else { return }
        launching = true
        let settings = self.settings
        let known = script
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let found = known ?? SwitchboardWatcher.findScript(settings)
            // A checkout named in switchboardRoot is trusted as it is: between releases it has
            // the new commands under the old version number.
            let tooOld = settings.switchboardRoot != nil ? nil
                : found.flatMap { SwitchboardWatcher.versionProblem($0, settings) }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.launching = false
                guard !self.stopped else { return }
                guard let found = found else {
                    self.script = nil
                    if let root = settings.switchboardRoot {
                        self.onProblem?("no bin/switchboard in switchboardRoot (\(root))")
                    } else if SwitchboardWatcher.herdrBinary(settings) == nil {
                        self.onProblem?("herdr not found: set herdrPath (see the README)")
                    } else {
                        self.onProblem?("Switchboard not found: herdr plugin install trustxai/herdr-switchboard")
                    }
                    self.schedule(after: 30)
                    return
                }
                if let problem = tooOld {
                    // Checked again after a while: the update needs no restart of Switchlamp.
                    self.script = nil
                    self.onProblem?(problem)
                    self.schedule(after: 60)
                    return
                }
                self.script = found
                self.run(found)
            }
        }
    }

    private func run(_ script: String) {
        generation += 1
        let gen = generation
        demo = settings.demo
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        p.arguments = [script] + SwitchboardWatcher.demoArgs(demo) + ["--watch", "--json"]
        p.environment = SwitchboardWatcher.environment(settings)
        let out = Pipe(), err = Pipe(), inp = Pipe()
        p.standardOutput = out
        p.standardError = err
        // It carries "mark as seen" acks (ack()); and when Switchlamp dies it closes, and
        // Switchboard sees EOF and exits.
        p.standardInput = inp
        buffer = LineBuffer()
        stderrTail = ""
        lastSchemaWarning = nil
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let chunk = h.availableData
            guard !chunk.isEmpty else { h.readabilityHandler = nil; return }
            DispatchQueue.main.async { self?.consume(chunk, gen: gen) }
        }
        err.fileHandleForReading.readabilityHandler = { [weak self] h in
            let chunk = h.availableData
            guard !chunk.isEmpty else { h.readabilityHandler = nil; return }
            let text = String(decoding: chunk, as: UTF8.self)
            DispatchQueue.main.async {
                guard let self = self, gen == self.generation else { return }
                self.stderrTail = String((self.stderrTail + text).suffix(600))
            }
        }
        p.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async {
                guard let self = self, gen == self.generation else { return }
                let delay = self.supervisor.exited()
                if !self.stopped {
                    let last = self.stderrTail.split(separator: "\n").last.map(String.init) ?? ""
                    self.onProblem?("switchboard exited (\(proc.terminationStatus))" + (last.isEmpty ? "" : ": \(last)"))
                    self.script = nil  // find it again: an update may have moved it
                }
                self.schedule(after: delay)
            }
        }
        do {
            try p.run()
            process = p
            stdinPipe = inp
            supervisor.started(at: Date())
        } catch {
            self.script = nil
            onProblem?("cannot start switchboard: \(error.localizedDescription)")
            schedule(after: supervisor.exited())
        }
    }

    private func schedule(after delay: TimeInterval) {
        guard !stopped else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self, !self.stopped, self.process?.isRunning != true else { return }
            self.launch()
        }
    }

    private func consume(_ chunk: Data, gen: Int) {
        guard gen == generation else { return }
        for line in buffer.append(chunk) {
            do {
                let doc = try RowsDocument.parse(line: line)
                supervisor.gotLine(at: Date())
                onDocument?(doc)
            } catch DocumentError.unsupportedSchema(let s) {
                // A newer Switchboard is alive and talking: not silence, and said once.
                supervisor.gotLine(at: Date())
                if lastSchemaWarning != s {
                    lastSchemaWarning = s
                    onProblem?("this Switchlamp reads switchboard-rows/1, Switchboard sends \(s): update Switchlamp")
                }
            } catch {
                // Not a document (a warning on stdout, a partial write): skip it.
            }
        }
    }

    private let ackQueue = DispatchQueue(label: "switchlamp.ack")

    /// Marks rows as seen in the running stream: `{"ack": "<row id>"}` per row on its stdin.
    /// What finished in each row's tab stops being done, as after Enter in the popup. It lives in
    /// the stream's memory only (Switchboard's design): a restarted stream reads the popup's
    /// record again. Written off the main thread, so a stuck child cannot freeze the window.
    /// False when no stream is running to take them.
    @discardableResult
    func ack(_ rowIDs: [String]) -> Bool {
        guard let pipe = stdinPipe, process?.isRunning == true else { return false }
        guard !rowIDs.isEmpty else { return true }
        var data = Data()
        for id in rowIDs {
            if let line = try? JSONSerialization.data(withJSONObject: ["ack": id]) { data += line + Data([0x0A]) }
        }
        ackQueue.async { try? pipe.fileHandleForWriting.write(contentsOf: data) }
        return true
    }

    // MARK: the jump

    /// Runs `switchboard --goto <id>` and reports its message. Switchboard records the pick
    /// itself (its picks file), so the stream clears what was seen on its own.
    func goto(_ rowID: String, completion: @escaping (Bool, String) -> Void) {
        let settings = self.settings
        let known = script
        let demo = self.demo
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            // An update replaces Switchboard's checkout while the stream keeps running from the
            // old one: a cached path that is gone is found again.
            var path = known.flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil }
            if path == nil { path = SwitchboardWatcher.findScript(settings) }
            guard var script = path else {
                DispatchQueue.main.async { completion(false, "Switchboard not found") }
                return
            }
            var result = SwitchboardWatcher.runGoto(script, rowID, demo: demo, settings)
            if result.usage, let again = SwitchboardWatcher.findScript(settings), again != script {
                script = again  // the cached one was old: try the installed one once
                result = SwitchboardWatcher.runGoto(script, rowID, demo: demo, settings)
            }
            let found = script
            DispatchQueue.main.async {
                self?.script = found
                completion(result.ok, result.message)
            }
        }
    }

    /// The last lines of a session, as Switchboard's popup previews it (`--preview`, SGR colors
    /// kept). Off the main thread; nil text means it could not be read.
    func preview(_ rowID: String, lines: Int, completion: @escaping (String?) -> Void) {
        let settings = self.settings
        let known = script
        let demo = self.demo
        DispatchQueue.global(qos: .userInitiated).async {
            let path = known.flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil }
                ?? SwitchboardWatcher.findScript(settings)
            guard let script = path else { DispatchQueue.main.async { completion(nil) }; return }
            var env = SwitchboardWatcher.environment(settings)
            env["FZF_PREVIEW_LINES"] = String(lines)
            let result = SwitchboardWatcher.output("/usr/bin/python3", [script] + SwitchboardWatcher.demoArgs(demo) + ["--preview", rowID],
                                                   env: env, timeout: 12)
            let text = result.map { String(decoding: $0.1, as: UTF8.self) }
            DispatchQueue.main.async { completion(text) }
        }
    }

    /// One `switchboard --goto`: ok and the message from its JSON line. `usage` is true when it
    /// printed no JSON and exited 2 (an old Switchboard without --goto, or a missing file).
    static func runGoto(_ script: String, _ rowID: String, demo: Bool, _ settings: Settings) -> (ok: Bool, message: String, usage: Bool) {
        // --goto reads every machine for a few seconds at most; 20 s is a hang.
        guard let (status, data) = output("/usr/bin/python3", [script] + demoArgs(demo) + ["--goto", rowID],
                                          env: environment(settings), timeout: 20) else {
            return (false, "the jump did not answer", false)
        }
        let last = String(decoding: data, as: UTF8.self).split(separator: "\n").last.map { Data($0.utf8) } ?? Data()
        if let obj = try? JSONSerialization.jsonObject(with: last) as? [String: Any] {
            let ok = obj["ok"] as? Bool ?? false
            return (ok, obj["message"] as? String ?? (ok ? "" : "the jump failed"), false)
        }
        return status == 2 ? (false, "this Switchboard has no --goto: update it", true)
                           : (false, "the jump failed (\(status))", false)
    }
}
