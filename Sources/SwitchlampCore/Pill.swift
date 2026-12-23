import Foundation

/// The collapsed lamp: one line with the counts that want you or move (blocked, done, working)
/// and the idle ones (sessions that could be closed),
/// for when the full lamp would cover what you are working on.
/// Decided without AppKit so it can be tested.
public struct Pill: Equatable {
    public struct Segment: Equatable {
        public let status: Row.Status
        public let count: Int

        public init(status: Row.Status, count: Int) {
            self.status = status
            self.count = count
        }
    }

    /// Blocked, done, working and idle, in that order, zero counts left out.
    public let segments: [Segment]
    /// False while the counts are the last ones before the stream stopped (drawn dimmed).
    public let live: Bool
    /// What to show when no count is shown: "12 idle", "no agents", or "offline".
    public let text: String?

    public init(segments: [Segment], live: Bool, text: String?) {
        self.segments = segments
        self.live = live
        self.text = text
    }

    /// hasDocument: a document from Switchboard has arrived (before it the layout says
    /// "waiting for Switchboard…", or the problem). docError: that document carries an error.
    /// A document's error does not hide its counts (the lamp shows both); with no agents, it is
    /// "offline", never "no agents", so a dead local herdr does not read as an idle fleet.
    public static func make(_ layout: Layout, hasDocument: Bool, docError: Bool = false) -> Pill {
        let idle = layout.entries.filter { if case .agent(let a) = $0 { return a.status == .idle }; return false }.count
        let segments = [(Row.Status.blocked, layout.blocked), (.done, layout.done), (.working, layout.working), (.idle, idle)]
            .filter { $0.1 > 0 }
            .map { Segment(status: $0.0, count: $0.1) }
        let text: String?
        var live = layout.live
        if !hasDocument {
            text = layout.live ? "waiting…" : "offline"
        } else if docError && layout.agents == 0 {
            text = "offline"
            live = false
        } else if segments.isEmpty {
            // Only agents of unknown state: nothing to count.
            text = layout.agents == 0 ? "no agents" : "\(layout.agents) agent" + (layout.agents == 1 ? "" : "s")
        } else {
            text = nil
        }
        return Pill(segments: segments, live: live, text: text)
    }

    public func count(_ status: Row.Status) -> Int {
        segments.first { $0.status == status }?.count ?? 0
    }

    /// What a new layout should flash: blocked when an agent is blocked that was not before
    /// (also when another one stopped being blocked in the same update, so the count is the
    /// same), else done the same way; nil without an earlier layout (the first document) or when
    /// either is not live.
    public static func flash(from old: Layout?, to new: Layout) -> Row.Status? {
        guard let old = old, old.live, new.live else { return nil }
        func ids(_ layout: Layout, _ status: Row.Status) -> Set<String> {
            Set(layout.entries.compactMap { e -> String? in
                if case .agent(let a) = e, a.status == status { return a.id }
                return nil
            })
        }
        if !ids(new, .blocked).subtracting(ids(old, .blocked)).isEmpty { return .blocked }
        if !ids(new, .done).subtracting(ids(old, .done)).isEmpty { return .done }
        return nil
    }
}

/// When the lamp is collapsed to the pill.
public enum Collapse {
    /// Ghostty, the terminal herdr's own window runs in.
    public static let defaultApps = ["com.mitchellh.ghostty"]

    /// By hand (the default): what the user chose last (`stored`), whatever app or screen is in
    /// front, so a click in another app on the other screen does not open it. Automatic: while
    /// one of `apps` (bundle identifiers) is the frontmost app, unless the user collapsed or
    /// expanded it by hand since that app came to the front (`byHand`).
    public static func collapsed(auto: Bool, stored: Bool, frontmost: String?, apps: [String], byHand: Bool?) -> Bool {
        guard auto else { return stored }
        if let byHand = byHand { return byHand }
        guard let app = frontmost else { return false }
        return apps.contains(app)
    }
}
