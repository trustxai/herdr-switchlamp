import AppKit
import SwitchlampCore

/// The preview: the last lines of one session, in the terminal's colors, in a window of its own.
///
/// It is a normal macOS window as far as the hands go: macOS itself resizes it from any edge or
/// corner, and it moves by dragging its top bar. It floats like the lamp and never takes focus.
/// The first time it opens next to the lamp; once the user moves or resizes it, it stays where
/// they left it (its frame is remembered) and no longer follows the lamp.
final class PreviewPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The top bar: dragging it moves the window, as a title bar does.
final class DragBar: NSView {
    override var mouseDownCanMoveWindow: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// A title label that does not swallow the drag of the bar it sits on.
final class DragLabel: NSTextField {
    override var mouseDownCanMoveWindow: Bool { true }
}

final class Preview: NSObject, NSWindowDelegate {
    var onClose: (() -> Void)?
    /// The user moved or resized the window: its new frame, to remember.
    var onFrameChange: ((NSRect) -> Void)?
    /// Where the user left it; nil while it still sits next to the lamp.
    var savedFrame: NSRect?
    /// Next to the lamp and following it: no saved frame, or the saved one is on another display.
    private var docked = true
    private(set) var rowID: String?
    var isOpen: Bool { panel.isVisible }

    private let panel: PreviewPanel
    private let title = DragLabel(labelWithString: "")
    private let text = NSTextView()
    private let scroll = NSScrollView()
    private let theme: Theme
    private let lines: Int
    /// True while the app sets the frame itself, so that is not taken as the user's move.
    private var placing = false
    static let minSize = NSSize(width: 360, height: 200)

    init(theme: Theme, opacity: Double, lines: Int) {
        self.theme = theme
        self.lines = lines
        // A titled, resizable window with its title bar made invisible: macOS gives it the real
        // resize edges and corners, and the drag of its top area.
        panel = PreviewPanel(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                             styleMask: [.titled, .resizable, .fullSizeContentView, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        super.init()
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            panel.standardWindowButton(b)?.isHidden = true
        }
        panel.minSize = Preview.minSize
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.isOpaque = false
        panel.backgroundColor = theme.background.withAlphaComponent(opacity)
        panel.hasShadow = true
        panel.delegate = self

        let box = NSView()
        let bar = DragBar()
        bar.translatesAutoresizingMaskIntoConstraints = false

        title.font = theme.bold
        title.textColor = theme.foreground
        title.lineBreakMode = .byTruncatingTail
        title.translatesAutoresizingMaskIntoConstraints = false
        let close = NSButton(title: "×", target: nil, action: nil)
        close.isBordered = false
        close.font = theme.bold
        close.contentTintColor = theme.dim
        close.translatesAutoresizingMaskIntoConstraints = false

        text.isEditable = false
        text.isSelectable = false
        text.drawsBackground = false
        text.textContainerInset = NSSize(width: 6, height: 4)
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        scroll.documentView = text
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.scrollerStyle = .overlay
        scroll.translatesAutoresizingMaskIntoConstraints = false

        box.addSubview(bar)
        bar.addSubview(title)
        bar.addSubview(close)
        box.addSubview(scroll)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            bar.topAnchor.constraint(equalTo: box.topAnchor),
            bar.heightAnchor.constraint(equalToConstant: 30),
            title.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 12),
            title.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            title.trailingAnchor.constraint(lessThanOrEqualTo: close.leadingAnchor, constant: -8),
            close.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -10),
            close.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            scroll.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 4),
            scroll.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -4),
            scroll.topAnchor.constraint(equalTo: bar.bottomAnchor),
            scroll.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -6),
        ])
        panel.contentView = box
        close.target = self
        close.action = #selector(closeClicked)
    }

    @objc private func closeClicked() {
        hide()
        onClose?()
    }

    /// Opens (or retargets) the preview for a row: where the user left it on the lamp's display,
    /// else next to the lamp.
    func show(row: String, title t: String, beside lamp: NSRect) {
        rowID = row
        title.stringValue = t
        text.textStorage?.setAttributedString(NSAttributedString(string: "reading…", attributes: [
            .font: theme.font, .foregroundColor: theme.dim]))
        if !panel.isVisible {
            // Where the user left it while that is on the lamp's display; else next to the lamp.
            let screens = NSScreen.screens.map(\.visibleFrame)
            if let f = savedFrame, Placement.previewKeepsPlace(lamp: lamp, saved: f, screens: screens) {
                docked = false
                set(frame: f)
            } else {
                docked = true
                place(beside: lamp)
            }
        }
        panel.orderFrontRegardless()
    }

    func hide() {
        rowID = nil
        panel.orderOut(nil)
    }

    /// The lamp moved: the preview follows it only while the user has not placed it themselves.
    func follow(lamp: NSRect) {
        guard panel.isVisible, docked else { return }
        place(beside: lamp)
    }

    /// Back next to the lamp, and following it again (the menu's "Dock the preview").
    func dock(beside lamp: NSRect) {
        savedFrame = nil
        docked = true
        if panel.isVisible { place(beside: lamp) }
    }

    /// Next to the lamp: on the side with room (left first, as the lamp usually sits at the right
    /// edge), top-aligned, inside the lamp's screen.
    private func place(beside lamp: NSRect) {
        let screen = NSScreen.screens.first { $0.frame.intersects(lamp) } ?? NSScreen.main
        guard let v = screen?.visibleFrame else { return }
        let charW = ("M" as NSString).size(withAttributes: [.font: theme.font]).width
        let lineH = ceil(NSLayoutManager().defaultLineHeight(for: theme.font))
        let gap: CGFloat = 8
        var width = min(CGFloat(110) * charW + 32, v.width - 16)
        let height = min(CGFloat(lines) * lineH + 48, v.height - 16)
        let left = lamp.minX - v.minX - gap, right = v.maxX - lamp.maxX - gap
        var x: CGFloat
        if left >= width { x = lamp.minX - gap - width }
        else if right >= width { x = lamp.maxX + gap }
        else if left >= right { width = max(Preview.minSize.width, left); x = lamp.minX - gap - width }
        else { width = max(Preview.minSize.width, right); x = lamp.maxX + gap }
        x = max(v.minX + 8, min(x, v.maxX - width - 8))
        var y = lamp.maxY - height
        y = max(v.minY + 8, min(y, v.maxY - height))
        set(frame: NSRect(x: x, y: y, width: width, height: height))
    }

    private func set(frame: NSRect) {
        placing = true
        panel.setFrame(frame, display: true)
        placing = false
    }

    // MARK: the user moving or resizing it

    private func userChanged() {
        guard !placing, panel.isVisible else { return }
        savedFrame = panel.frame
        docked = false
        onFrameChange?(panel.frame)
    }

    func windowDidMove(_ notification: Notification) { userChanged() }
    func windowDidEndLiveResize(_ notification: Notification) { userChanged() }

    /// The session's text, with its SGR colors; scrolled to the end, where the new lines are,
    /// unless the user scrolled up to read.
    func set(_ ansi: String) {
        let atBottom = (scroll.documentVisibleRect.maxY >= text.bounds.maxY - 4)
        let out = NSMutableAttributedString()
        for run in ANSI.parse(ansi) {
            out.append(NSAttributedString(string: run.text, attributes: theme.attributes(for: run.style)))
        }
        text.textStorage?.setAttributedString(out)
        if atBottom { text.scrollToEndOfDocument(nil) }
    }
}
