import AppKit
import SwitchlampCore

/// Draws the agents in one of two modes, in Switchboard's priority order:
///
/// - compact, herdr's agent panel: two lines per agent (`● machine · workspace · tab` / agent);
/// - table, Switchboard's popup: one line per agent, `● status machine workspace tab pane`.
///
/// A window of `visibleRows` entries is shown; the wheel or trackpad scrolls it. One click
/// selects a row (the app opens its preview), two clicks jump to it, a right click opens a menu
/// (anywhere), a click on the header switches the mode, and the `–` at its right end collapses
/// the lamp to the pill.
final class RowsView: NSView, NSViewToolTipOwner {
    var theme: Theme { didSet { measure(); needsDisplay = true } }
    var mode: Settings.Mode { didSet { offset = 0; needsDisplay = true } }
    var columns: Int { didSet { needsDisplay = true } }
    var visibleRows: Int { didSet { offset = clampOffset(offset, count: layout.entries.count, visible: visibleRows); needsDisplay = true } }
    var layout = Layout.make(nil) {
        didSet {
            offset = clampOffset(offset, count: layout.entries.count, visible: visibleRows)
            if let s = selected, !layout.entries.contains(where: { $0.id == s }) { selected = nil }
            needsDisplay = true
        }
    }
    /// The selected row (its preview is open).
    var selected: String? { didSet { needsDisplay = true } }
    /// A short note shown in the footer for a few seconds (the result of a click).
    var note: String? { didSet { needsDisplay = true } }

    var onSelect: ((String) -> Void)?
    var onJump: ((String) -> Void)?
    var onHeader: (() -> Void)?
    var onCollapse: (() -> Void)?
    /// A right click: on a row (its id), or anywhere else (nil).
    var onMenu: ((String?, NSEvent) -> Void)?
    var onDragStart: (() -> Void)?

    private(set) var offset = 0
    private var lineHeight: CGFloat = 16
    private var charWidth: CGFloat = 7.2
    private let pad = NSSize(width: 10, height: 8)
    private var hits: [(NSRect, String)] = []
    private var headerRect = NSRect.zero
    private var hovered: String?
    private var collapseHovered = false
    private var pressed: String?
    private var downPoint: NSPoint?
    private var dragged = false
    private var scrollRemainder: CGFloat = 0

    init(theme: Theme, mode: Settings.Mode, columns: Int, visibleRows: Int) {
        self.theme = theme
        self.mode = mode
        self.columns = columns
        self.visibleRows = visibleRows
        super.init(frame: .zero)
        measure()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func measure() {
        lineHeight = ceil(NSLayoutManager().defaultLineHeight(for: theme.font))
        charWidth = ("M" as NSString).size(withAttributes: [.font: theme.font]).width
        updateToolTips()
    }

    /// The `–` at the right end of the header, with room around it to hit.
    private var collapseRect: NSRect {
        let w = ceil(charWidth * 3)
        return NSRect(x: bounds.width - 4 - w, y: pad.height - 3, width: w, height: lineHeight + 6)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateToolTips()
    }

    /// AppKit does not retain a tooltip's owner, so the view itself answers it.
    private func updateToolTips() {
        removeAllToolTips()
        addToolTip(collapseRect, owner: self, userData: nil)
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint,
              userData data: UnsafeMutableRawPointer?) -> String {
        "Collapse to one line"
    }

    private var rowGap: CGFloat { mode == .compact ? 3 : 1 }
    private var agentHeight: CGFloat { (mode == .compact ? lineHeight * 2 : lineHeight) + rowGap }

    private func height(of e: Layout.Entry) -> CGFloat {
        switch e {
        case .agent: return agentHeight
        case .offline: return lineHeight + rowGap
        }
    }

    private var shown: ArraySlice<Layout.Entry> {
        let all = layout.entries
        let end = min(all.count, offset + visibleRows)
        return all[min(offset, end)..<end]
    }

    private var scrolls: Bool { layout.entries.count > visibleRows }

    /// The size the content needs; the panel follows it. While the list scrolls, the height is
    /// that of a full window of rows, so it does not jump as different rows come into view.
    var contentSize: NSSize {
        var h = pad.height * 2 + lineHeight + 4  // the header
        if scrolls {
            h += CGFloat(visibleRows) * agentHeight + lineHeight  // the rows and the scroll line
        } else {
            h += layout.entries.reduce(0) { $0 + height(of: $1) }
        }
        if layout.message != nil { h += lineHeight * 2 }
        if layout.footer != nil || note != nil { h += lineHeight + 2 }
        return NSSize(width: ceil(CGFloat(columns) * charWidth + pad.width * 2), height: ceil(h))
    }

    // MARK: drawing

    private func attrs(_ color: NSColor, bold: Bool = false) -> [NSAttributedString.Key: Any] {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        return [.font: bold ? theme.bold : theme.font, .foregroundColor: color, .paragraphStyle: p]
    }

    private func draw(_ parts: [(String, [NSAttributedString.Key: Any])], at y: CGFloat, indent: CGFloat = 0,
                      reserve: CGFloat = 0) {
        let s = NSMutableAttributedString()
        for (text, a) in parts { s.append(NSAttributedString(string: text, attributes: a)) }
        let x = pad.width + indent
        s.draw(with: NSRect(x: x, y: y, width: bounds.width - x - pad.width - reserve, height: lineHeight),
               options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    /// A table cell: the text cut to leave one space before the next column, then padded.
    private func col(_ text: String, _ width: Int) -> String {
        cell(text, max(1, width - 1)) + " "
    }

    /// Column widths of the table: status, machine, workspace, tab; the pane takes the rest.
    private var tableWidths: (status: Int, machine: Int, workspace: Int, tab: Int, pane: Int) {
        let status = 10, machine = 12, workspace = 14
        let rest = max(10, columns - status - machine - workspace)
        let tab = max(8, rest * 45 / 100)
        return (status, machine, workspace, tab, max(4, rest - tab))
    }

    override func draw(_ dirtyRect: NSRect) {
        hits.removeAll()
        let dim = attrs(theme.dim), fg = attrs(theme.foreground), bold = attrs(theme.foreground, bold: true)
        let live = layout.live
        var y = pad.height

        // Header: "agents", the mode mark and the counts; "priority" and the `–` on the right. A
        // click on it switches the mode; on the `–`, it collapses the lamp.
        headerRect = NSRect(x: 0, y: 0, width: bounds.width, height: y + lineHeight + 2)
        let button = collapseRect
        if collapseHovered {
            theme.hover.withAlphaComponent(0.9).setFill()
            NSBezierPath(roundedRect: button.insetBy(dx: 2, dy: 1), xRadius: 4, yRadius: 4).fill()
        }
        let dash = NSAttributedString(string: "–", attributes: attrs(collapseHovered ? theme.foreground : theme.dim, bold: true))
        dash.draw(at: NSPoint(x: button.midX - dash.size().width / 2, y: y))
        // Compact: just "agents" and "priority", as herdr's panel. Table: the mode mark and the
        // counts too, never over "priority".
        let right = NSAttributedString(string: "priority", attributes: dim)
        let rightX = button.minX - right.size().width
        let reserve = bounds.width - rightX - pad.width + charWidth
        if mode == .compact {
            draw([("agents", dim)], at: y, reserve: reserve)
        } else {
            draw([("agents ", dim), ("☰", attrs(theme.done)), ("  " + layout.summary, dim)], at: y, reserve: reserve)
        }
        right.draw(at: NSPoint(x: rightX, y: y))
        y += lineHeight + 4

        let w = tableWidths
        for e in shown {
            switch e {
            case .agent(let a):
                let h = agentHeight - rowGap
                let rect = NSRect(x: 4, y: y - 1, width: bounds.width - 8, height: h + 2)
                if a.id == pressed || a.id == selected || a.id == hovered {
                    let alpha: CGFloat = a.id == pressed ? 1 : (a.id == selected ? 0.9 : 0.55)
                    theme.hover.withAlphaComponent(alpha).setFill()
                    NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
                }
                hits.append((rect, a.id))
                // Rows kept from before the stream stopped are drawn dimmed: they may be old.
                let dot = attrs(live ? theme.color(a.status) : theme.dim)
                let tabAttrs = a.tabNamed && live ? fg : dim
                if mode == .compact {
                    draw([(theme.glyph(a.status) + " ", dot), (a.machine, dim), (" · ", dim),
                          (a.workspace, live ? bold : dim), (" · ", dim), (a.tab, tabAttrs)], at: y)
                    draw([(a.detail.isEmpty ? " " : a.detail, dim)], at: y + lineHeight, indent: charWidth * 2)
                } else {
                    draw([(theme.glyph(a.status) + " ", dot),
                          (col(a.status.rawValue, w.status - 2), attrs(live ? theme.foreground : theme.dim)),
                          (col(a.machine, w.machine), dim),
                          (col(a.workspace, w.workspace), live ? bold : dim),
                          (col(a.tab, w.tab), tabAttrs),
                          (truncate(a.paneColumn, to: w.pane), dim)], at: y)
                }
                y += agentHeight
            case .offline(let machine):
                if mode == .compact {
                    draw([("· ", dim), (machine, dim), (" · offline", dim)], at: y)
                } else {
                    draw([("· ", dim), (col("offline", w.status - 2), dim), (machine, dim)], at: y)
                }
                y += lineHeight + rowGap
            }
        }
        if scrolls {
            // Keep a full window's height, so the scroll line stays put while scrolling.
            let used = shown.reduce(CGFloat(0)) { $0 + height(of: $1) }
            y += max(0, CGFloat(visibleRows) * agentHeight - used)
            let above = offset, below = layout.entries.count - offset - shown.count
            var parts: [String] = []
            if above > 0 { parts.append("↑ \(above)") }
            if below > 0 { parts.append("↓ \(below) more") }
            draw([(parts.joined(separator: "  ·  ") + "   scroll", dim)], at: y)
            y += lineHeight
        }
        if let message = layout.message {
            draw([(message, dim)], at: y + lineHeight * 0.5)
            y += lineHeight * 2
        }
        if let text = note ?? layout.footer {
            let color = note != nil ? theme.done : (live ? theme.dim : theme.blocked)
            draw([(text, attrs(color))], at: y + 2)
        }
    }

    // MARK: scrolling

    override func scrollWheel(with event: NSEvent) {
        guard scrolls else { return }
        // Trackpads send precise pixel deltas; mouse wheels send lines.
        scrollRemainder += event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * agentHeight
        let steps = Int(scrollRemainder / agentHeight)
        guard steps != 0 else { return }
        scrollRemainder -= CGFloat(steps) * agentHeight
        let next = clampOffset(offset - steps, count: layout.entries.count, visible: visibleRows)
        if next != offset { offset = next; needsDisplay = true }
    }

    // MARK: mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    private func row(at p: NSPoint) -> String? {
        hits.first { $0.0.contains(p) }?.1
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let id = row(at: p)
        if id != hovered { hovered = id; needsDisplay = true }
        let onButton = collapseRect.contains(p)
        if onButton != collapseHovered { collapseHovered = onButton; needsDisplay = true }
    }

    override func mouseExited(with event: NSEvent) {
        if hovered != nil || collapseHovered { hovered = nil; collapseHovered = false; needsDisplay = true }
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
            window?.performDrag(with: event)  // drag anywhere to move the window (returns at once)
        }
    }

    private var ignoreUntil: Date?

    /// Clicks in the next `seconds` do nothing: the rest of a double click that opened the lamp.
    func ignoreClicks(for seconds: TimeInterval) {
        ignoreUntil = Date().addingTimeInterval(seconds)
    }

    override func mouseUp(with event: NSEvent) {
        defer { downPoint = nil }
        guard !dragged else { return }
        if let until = ignoreUntil, Date() < until { return }
        let p = convert(event.locationInWindow, from: nil)
        if collapseRect.contains(p) {
            // Any click: after a click on the header, the next one on the `–` counts as a
            // double click. Once collapsed the lamp is gone, so a double click cannot repeat it.
            collapseHovered = false  // the lamp hides: no hover left when it comes back
            needsDisplay = true
            onCollapse?()
            return
        }
        if headerRect.contains(p) {
            if event.clickCount == 1 { onHeader?() }
            return
        }
        guard let id = row(at: p) else { return }
        if event.clickCount >= 2 {
            // Two clicks: jump. The first click already selected it.
            pressed = id
            needsDisplay = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.pressed = nil
                self?.needsDisplay = true
            }
            onJump?(id)
        } else {
            onSelect?(id)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        onMenu?(row(at: convert(event.locationInWindow, from: nil)), event)
    }
}
