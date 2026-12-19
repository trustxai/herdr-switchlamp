import Foundation

/// Splits the child's stdout into lines. Pipes deliver arbitrary chunks: a document can arrive
/// in two reads, or two documents in one.
public struct LineBuffer {
    private var pending = Data()
    private var discarding = false
    /// A line longer than this is dropped whole instead of growing memory without bound
    /// (a full fleet's document is a few tens of KB).
    public let maxLine: Int

    public init(maxLine: Int = 4 << 20) {
        self.maxLine = maxLine
    }

    /// Appends a chunk and returns the complete lines it closed, without their newline.
    public mutating func append(_ chunk: Data) -> [Data] {
        var data = Data(chunk)
        if discarding {
            // The rest of a line that was already too long: skip it up to its newline.
            guard let nl = data.firstIndex(of: 0x0A) else { return [] }
            data = Data(data[data.index(after: nl)...])
            discarding = false
        }
        pending.append(data)
        var lines: [Data] = []
        var start = pending.startIndex
        while let nl = pending[start...].firstIndex(of: 0x0A) {
            let line = pending[start..<nl]
            if !line.isEmpty && line.count <= maxLine {
                lines.append(Data(line))
            }
            start = pending.index(after: nl)
        }
        pending = Data(pending[start...])  // one copy per chunk, not one per line
        if pending.count > maxLine {
            pending = Data()  // an endless line: drop it and wait for its newline
            discarding = true
        }
        return lines
    }
}

/// Decides when the Switchboard child must be restarted.
///
/// Switchboard writes a line at least every 30 s (a heartbeat). Silence for `timeout` means the
/// child hangs; a child that exits is restarted after a delay that grows on repeated failures.
/// The delay resets only after a child stayed healthy for `healthyAfter`, so one that prints a
/// line and then crashes does not restart every second.
public struct Supervisor {
    public let timeout: TimeInterval
    public let delays: [TimeInterval]
    public let healthyAfter: TimeInterval
    public private(set) var failures = 0
    public private(set) var lastLine: Date?
    private var startedAt: Date?

    public init(timeout: TimeInterval = 90, delays: [TimeInterval] = [1, 2, 5, 10, 30], healthyAfter: TimeInterval = 60) {
        self.timeout = timeout
        self.delays = delays
        self.healthyAfter = healthyAfter
    }

    /// A child started (or the Mac woke up and silence starts counting again).
    public mutating func started(at now: Date) {
        lastLine = now
        if startedAt == nil { startedAt = now }
    }

    /// A line arrived: the child is alive.
    public mutating func gotLine(at now: Date) {
        lastLine = now
        if let s = startedAt, now.timeIntervalSince(s) >= healthyAfter { failures = 0 }
    }

    public func isSilent(at now: Date) -> Bool {
        guard let last = lastLine else { return false }
        return now.timeIntervalSince(last) > timeout
    }

    /// The child ended (or was killed for silence): how long to wait before starting it again.
    public mutating func exited() -> TimeInterval {
        let d = delays[min(failures, delays.count - 1)]
        failures += 1
        lastLine = nil
        startedAt = nil
        return d
    }
}
