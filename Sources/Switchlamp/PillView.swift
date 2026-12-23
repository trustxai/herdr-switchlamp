import AppKit
import SwitchlampCore

/// The collapsed lamp: one line with the blocked, done, working and idle counts in herdr's colors.
/// A click expands it to the lamp, a drag moves it, a right click shows its menu.
final class PillView: NSView {
    var pill = Pill(segments: [], live: true, text: "no agents") {
        didSet { if pill != oldValue { needsDisplay = true } }
    }
    /// A short message instead of the counts (a jump that failed, a shortcut that is taken).
    var note: String? {
        didSet { if note != oldValue { needsDisplay = true } }
    }
    var onClick: (() -> Void)?
    var onDragStart: (() -> Void)?
    var onMenu: ((NSEvent) -> Void)?

    private let theme: Theme
    private var downPoint: NSPoint?
    private var dragged = false
    private let padX: CGFloat = 12
    private let padY: CGFloat = 5

    init(theme: Theme) {
        self.theme = theme
        super.init(frame: .zero)
        toolTip = "Switchlamp: blocked · done · working · idle. Click to expand, drag to move, right-click for more."
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var text: NSAttributedString {
        let out = NSMutableAttributedString()
        func add(_ s: String, _ color: NSColor, bold: Bool = true) {
            out.append(NSAttributedString(string: s, attributes: [.font: bold ? theme.bold : theme.font,
                                                                  .foregroundColor: color]))
        }
        if let n = note {
            add(n, theme.done, bold: false)
        } else if let t = pill.text {
            add(pill.live ? "○ " : "◌ ", theme.dim)
            add(t, theme.dim, bold: false)
        } else {
            for (i, seg) in pill.segments.enumerated() {
                if i > 0 { add("   ", theme.dim) }
                add(theme.glyph(seg.status) + " ", pill.live ? theme.color(seg.status) : theme.dim)  // ○ for idle
                add("\(seg.count)", pill.live ? theme.foreground : theme.dim)
            }
        }
        return out
    }

    var contentSize: NSSize {
        let s = text.size()
        return NSSize(width: ceil(s.width + padX * 2), height: ceil(s.height + padY * 2))
    }

    override func draw(_ dirtyRect: NSRect) {
        let t = text
        let s = t.size()
        t.draw(at: NSPoint(x: (bounds.width - s.width) / 2, y: (bounds.height - s.height) / 2))
    }

    override func mouseDown(with event: NSEvent) {
        downPoint = convert(event.locationInWindow, from: nil)
        dragged = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !dragged, let start = downPoint else { return }
        let p = convert(event.locationInWindow, from: nil)
        if hypot(p.x - start.x, p.y - start.y) > 3 {
            dragged = true
            onDragStart?()
            window?.performDrag(with: event)  // returns at once; the window server moves it
        }
    }

    private var ignoreUntil: Date?

    /// Clicks in the next `seconds` do nothing: the rest of a double click that collapsed the lamp.
    func ignoreClicks(for seconds: TimeInterval) {
        ignoreUntil = Date().addingTimeInterval(seconds)
    }

    override func mouseUp(with event: NSEvent) {
        defer { downPoint = nil }
        if let until = ignoreUntil, Date() < until { return }
        if !dragged { onClick?() }
    }

    override func rightMouseDown(with event: NSEvent) {
        onMenu?(event)
    }
}
