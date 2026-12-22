import Foundation

/// The collapsed lamp: one line with the counts that want you or move (blocked, done, working),
/// shown while herdr is in front, where the full lamp would only cover what you already see.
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

    /// Blocked, done and working, in that order, zero counts left out.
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

    public static func make(_ layout: Layout) -> Pill {
        let segments = [(Row.Status.blocked, layout.blocked), (.done, layout.done), (.working, layout.working)]
            .filter { $0.1 > 0 }
            .map { Segment(status: $0.0, count: $0.1) }
        let text: String?
        if layout.message != nil || (!layout.live && layout.agents == 0) {
            text = "offline"
        } else if segments.isEmpty {
            text = layout.agents == 0 ? "no agents" : "\(layout.agents) idle"
        } else {
            text = nil
        }
        return Pill(segments: segments, live: layout.live, text: text)
    }

    public func count(_ status: Row.Status) -> Int {
        segments.first { $0.status == status }?.count ?? 0
    }

    /// What a change from `old` to `new` should flash: blocked when more agents wait for an
    /// answer, else done when more finished; nil otherwise (fewer, more working, the first
    /// counts, or counts that are not live).
    public static func flash(from old: Pill?, to new: Pill) -> Row.Status? {
        guard let old = old, old.live, new.live else { return nil }
        if new.count(.blocked) > old.count(.blocked) { return .blocked }
        if new.count(.done) > old.count(.done) { return .done }
        return nil
    }
}

/// When the lamp collapses to the pill.
public enum Collapse {
    /// Ghostty, the terminal herdr's own window runs in.
    public static let defaultApps = ["com.mitchellh.ghostty"]

    /// Collapsed while one of `apps` (bundle identifiers) is the frontmost app, unless the user
    /// opened the lamp by hand since that app came to the front.
    public static func collapsed(enabled: Bool, frontmost: String?, apps: [String], openedByHand: Bool) -> Bool {
        guard enabled, !openedByHand, let app = frontmost else { return false }
        return apps.contains(app)
    }
}
