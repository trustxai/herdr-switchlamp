import AppKit
import Carbon.HIToolbox
import SwitchlampCore

/// A panel that floats over every Space and over full-screen apps, and never takes focus.
final class LampPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    static let toggleNote = Notification.Name("com.trustxai.switchlamp.toggle")
    static let quitNote = Notification.Name("com.trustxai.switchlamp.quit")

    private let settings = Settings()
    private var panel: LampPanel!
    private var view: RowsView!
    private var preview: Preview!
    private var watcher: SwitchboardWatcher!
    private var status: NSStatusItem!
    private var modeItem: NSMenuItem!
    private var hotKey: HotKey?
    private var lastDocument: RowsDocument?
    private var problem: String?
    private var noteClear: DispatchWorkItem?
    /// True while the app moves the panel itself (placing, resizing).
    private var placing = false
    /// True from the start of a user drag until the mouse button is released: only those moves
    /// are remembered, not macOS moving the panel off a display that went away.
    private var userDragging = false
    private var dragWatch: Timer?
    private var jumping = false
    private var previewTimer: Timer?
    private var previewReading = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let theme = Theme.load(settings: settings)
        let mode = settings.mode
        view = RowsView(theme: theme, mode: mode, columns: columns(for: mode), visibleRows: rows(for: mode))
        view.onSelect = { [weak self] id in self?.select(id) }
        view.onJump = { [weak self] id in self?.jump(id) }
        view.onHeader = { [weak self] in self?.switchMode() }
        view.onMenu = { [weak self] id, event in self?.menu(for: id, event: event) }
        view.onDragStart = { [weak self] in self?.dragStarted() }
        UserDefaults.standard.removeObject(forKey: "origin")  // the pre-topLeft key

        preview = Preview(theme: theme, opacity: settings.opacity, lines: settings.previewLines)
        preview.onClose = { [weak self] in self?.previewClosed() }
        preview.savedFrame = settings.previewFrame
        preview.onFrameChange = { [weak self] frame in self?.settings.previewFrame = frame }
        UserDefaults.standard.removeObject(forKey: "previewSize")  // replaced by previewFrame

        panel = LampPanel(contentRect: NSRect(origin: .zero, size: view.contentSize),
                          styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.delegate = self
        let box = NSView(frame: NSRect(origin: .zero, size: view.contentSize))
        box.wantsLayer = true
        box.layer?.backgroundColor = theme.background.withAlphaComponent(settings.opacity).cgColor
        box.layer?.cornerRadius = 10
        box.layer?.borderWidth = 1
        box.layer?.borderColor = theme.hover.cgColor
        box.autoresizesSubviews = true
        view.frame = box.bounds
        view.autoresizingMask = [.width, .height]
        box.addSubview(view)
        panel.contentView = box
        place()
        if settings.visible { panel.orderFrontRegardless() }

        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status.button?.title = "○"
        status.button?.toolTip = "Switchlamp"
        let menu = NSMenu()
        let toggleItem = menu.addItem(withTitle: "Show / Hide", action: #selector(toggle), keyEquivalent: "")
        modeItem = menu.addItem(withTitle: "", action: #selector(switchMode), keyEquivalent: "")
        menu.addItem(withTitle: "Mark all done as seen", action: #selector(markAllSeen), keyEquivalent: "")
        menu.addItem(withTitle: "Move to the other screen", action: #selector(resetPosition), keyEquivalent: "")
        menu.addItem(withTitle: "Put the preview next to the lamp", action: #selector(dockPreview), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Switchlamp", action: #selector(quit), keyEquivalent: "")
        menu.items.forEach { $0.target = self }
        status.menu = menu
        updateModeItem()

        // The shortcut from the settings (`defaults write com.trustxai.switchlamp hotkey …`),
        // "off" for none. Text that is not a shortcut falls back to the default and says so.
        var hotkeyNote: String?
        let text = settings.hotkey.trimmingCharacters(in: .whitespaces)
        if text.lowercased() != "off" {
            let spec = HotkeySpec.parse(text) ?? HotkeySpec.parse(HotkeySpec.defaultText)!
            if HotkeySpec.parse(text) == nil { hotkeyNote = "hotkey \"\(text)\" is not a shortcut: using \(spec.display)" }
            hotKey = HotKey(keyCode: spec.keyCode, modifiers: spec.modifiers) { [weak self] in self?.toggle() }
            if hotKey == nil {
                // Another app holds it: say so instead of advertising a key that does nothing.
                toggleItem.title = "Show / Hide   (\(spec.display) is taken by another app)"
                hotkeyNote = "\(spec.display) is taken by another app: use the menu bar item"
            } else {
                toggleItem.title = "Show / Hide   \(spec.display)"
            }
        }

        let center = DistributedNotificationCenter.default()
        center.addObserver(self, selector: #selector(toggle), name: AppDelegate.toggleNote, object: nil)
        center.addObserver(self, selector: #selector(quit), name: AppDelegate.quitNote, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(didWake),
                                                          name: NSWorkspace.didWakeNotification, object: nil)

        watcher = SwitchboardWatcher(settings: settings)
        watcher.onDocument = { [weak self] doc in
            self?.problem = nil
            self?.lastDocument = doc
            self?.refresh()
        }
        watcher.onProblem = { [weak self] text in
            self?.problem = text
            self?.refresh()
        }
        watcher.start()
        refresh()
        if let note = hotkeyNote { show(note: note) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        watcher?.stop()
    }

    // MARK: content

    private func columns(for mode: Settings.Mode) -> Int {
        mode == .compact ? settings.columns : settings.tableColumns
    }

    private func rows(for mode: Settings.Mode) -> Int {
        mode == .compact ? settings.maxAgents : settings.tableRows
    }

    /// The rows of the last document; when the stream has stopped since, they stay but are
    /// marked not live (dimmed, with the problem in the footer) until a new document arrives.
    private func refresh() {
        let layout = Layout.make(lastDocument, message: lastDocument == nil ? problem : nil,
                                 stale: lastDocument == nil ? nil : problem)
        view.layout = layout
        // The row whose preview is open went away (the pane closed): close the preview.
        if let open = preview.rowID, !layout.entries.contains(where: { $0.id == open }) {
            preview.hide()
            previewClosed()
        }
        // ◌ whenever the rows are not live, also before the first document (Switchboard
        // missing or failing): with the panel hidden, the menu bar is all there is.
        status.button?.title = !layout.live ? "◌" : (layout.attention > 0 ? "● \(layout.attention)" : "○")
        resize()
    }

    /// Grow or shrink from the top edge, so the window does not walk down the screen, and stay
    /// inside the screen when it gets wider (the table mode next to the right edge).
    private func resize() {
        let size = view.contentSize
        var frame = panel.frame
        guard frame.size != size else { return }
        let top = frame.maxY
        frame.size = size
        frame.origin.y = top - size.height
        if let v = (panel.screen ?? NSScreen.main)?.visibleFrame {
            if frame.maxX > v.maxX { frame.origin.x = max(v.minX, v.maxX - frame.width) }
            if frame.minY < v.minY { frame.origin.y = v.minY }
        }
        move { panel.setFrame(frame, display: true) }
        preview.follow(lamp: panel.frame)
    }

    /// A move the app makes; windowDidMove does not save it.
    private func move(_ body: () -> Void) {
        placing = true
        body()
        placing = false
    }

    private func show(note: String, for seconds: Double = 5) {
        view.note = note
        resize()
        noteClear?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.view.note = nil
            self?.resize()
        }
        noteClear = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    @objc private func switchMode() {
        let mode: Settings.Mode = settings.mode == .compact ? .table : .compact
        settings.mode = mode
        view.mode = mode
        view.columns = columns(for: mode)
        view.visibleRows = rows(for: mode)
        updateModeItem()
        resize()
    }

    private func updateModeItem() {
        modeItem?.title = settings.mode == .compact ? "Table mode (one line per agent)" : "Compact mode (as herdr's panel)"
    }

    // MARK: clicks

    /// One click: the row's preview opens beside the lamp, or closes if it was already open.
    private func select(_ id: String) {
        if preview.isOpen, preview.rowID == id {
            preview.hide()
            previewClosed()
            return
        }
        view.selected = id
        preview.show(row: id, title: title(of: id), beside: panel.frame)
        readPreview()
        previewTimer?.invalidate()
        previewTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.readPreview() }
    }

    private func readPreview() {
        guard let id = preview.rowID, !previewReading else { return }
        previewReading = true
        watcher.preview(id, lines: settings.previewLines) { [weak self] text in
            guard let self = self else { return }
            self.previewReading = false
            guard self.preview.rowID == id else { return }  // it moved to another row meanwhile
            self.preview.set(text ?? "could not read this session")
        }
    }

    private func previewClosed() {
        previewTimer?.invalidate()
        previewTimer = nil
        view.selected = nil
    }

    private func title(of id: String) -> String {
        for case .agent(let a) in view.layout.entries where a.id == id {
            return [a.machine, a.workspace, a.tab, a.paneColumn].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        return ""
    }

    /// Two clicks: jump to the session. One jump at a time: a double click must not run two
    /// --goto that type into the same herdr window at once.
    private func jump(_ id: String) {
        guard !jumping else { show(note: "still jumping to the last one…", for: 2); return }
        jumping = true
        if preview.isOpen { preview.hide(); previewClosed() }
        watcher.goto(id) { [weak self] ok, message in
            self?.jumping = false
            if !ok || !message.isEmpty { self?.show(note: message.isEmpty ? "jump failed" : message) }
        }
    }

    /// Right click on a row: jump, preview, or switch the mode.
    private func menu(for id: String, event: NSEvent) {
        let m = NSMenu()
        let jumpItem = m.addItem(withTitle: "Jump to this session", action: #selector(menuJump(_:)), keyEquivalent: "")
        jumpItem.representedObject = id
        let open = preview.isOpen && preview.rowID == id
        let previewItem = m.addItem(withTitle: open ? "Hide preview" : "Show preview", action: #selector(menuPreview(_:)), keyEquivalent: "")
        previewItem.representedObject = id
        if doneIDs.contains(id) {
            let seen = m.addItem(withTitle: "Mark as seen", action: #selector(menuSeen(_:)), keyEquivalent: "")
            seen.representedObject = id
        }
        if !doneIDs.isEmpty {
            m.addItem(withTitle: "Mark all done as seen (\(doneIDs.count))", action: #selector(markAllSeen), keyEquivalent: "")
        }
        m.addItem(.separator())
        m.addItem(withTitle: settings.mode == .compact ? "Table mode" : "Compact mode", action: #selector(switchMode), keyEquivalent: "")
        m.items.forEach { $0.target = self }
        NSMenu.popUpContextMenu(m, with: event, for: view)
    }

    @objc private func menuJump(_ item: NSMenuItem) {
        if let id = item.representedObject as? String { jump(id) }
    }

    @objc private func menuPreview(_ item: NSMenuItem) {
        if let id = item.representedObject as? String { select(id) }
    }

    /// The rows Switchboard shows as done right now.
    private var doneIDs: [String] {
        view.layout.entries.compactMap { e -> String? in
            if case .agent(let a) = e, a.status == .done { return a.id }
            return nil
        }
    }

    /// "Mark as seen" needs a running stream to take it: greyed out without one.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(markAllSeen) || item.action == #selector(menuSeen(_:)) {
            return watcher.isConnected
        }
        return true
    }

    @objc private func menuSeen(_ item: NSMenuItem) {
        if let id = item.representedObject as? String, !watcher.ack([id]) {
            show(note: "not connected to Switchboard", for: 3)
        }
    }

    /// herdr's own panel starts a reattached client with everything that already finished as
    /// seen; Switchboard cannot read that, so this lines the lamp up with it.
    @objc private func markAllSeen() {
        let ids = doneIDs
        if !watcher.ack(ids) {
            show(note: "not connected to Switchboard", for: 3)
        } else if !ids.isEmpty {
            show(note: "marked \(ids.count) as seen", for: 3)
        }
    }

    // MARK: position

    /// The saved position when it is still on a screen; else the top right of the screen that
    /// does not hold the menu bar (the one next to you), or of the main screen.
    private func place() {
        guard !NSScreen.screens.isEmpty else { return }  // lid closed, no display: nowhere to go
        let size = panel.frame.size
        if let tl = settings.topLeft,
           NSScreen.screens.contains(where: { $0.visibleFrame.contains(NSPoint(x: tl.x + 20, y: tl.y - 20)) }) {
            move { panel.setFrameOrigin(NSPoint(x: tl.x, y: tl.y - size.height)) }
        } else {
            guard let screen = NSScreen.screens.first(where: { $0 != NSScreen.screens.first }) ?? NSScreen.main ?? NSScreen.screens.first else { return }
            let v = screen.visibleFrame
            move { panel.setFrameOrigin(NSPoint(x: v.maxX - size.width - 16, y: v.maxY - size.height - 16)) }
        }
        preview?.follow(lamp: panel.frame)
    }

    /// Only a move the user made is remembered: a display that goes away moves the panel to
    /// the fallback spot (macOS's move or ours), and that spot must not replace the place it had
    /// on that display. A preview the user has not placed follows the lamp.
    func windowDidMove(_ notification: Notification) {
        preview?.follow(lamp: panel.frame)
        guard userDragging, !placing else { return }
        saveTopLeft()
    }

    /// performDrag returns at once, the window server moves the panel afterwards, and the view
    /// gets no mouseUp: the drag ends when the left button is no longer down, however long it
    /// took or paused, and the place is saved then.
    private func dragStarted() {
        userDragging = true
        dragWatch?.invalidate()
        let started = Date()
        dragWatch = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] t in
            guard let self = self else { t.invalidate(); return }
            let released = NSEvent.pressedMouseButtons & 1 == 0
            guard released || Date().timeIntervalSince(started) > 300 else { return }
            t.invalidate()
            // The last move can land just after the release.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                self.saveTopLeft()
                self.userDragging = false
            }
        }
    }

    private func saveTopLeft() {
        settings.topLeft = NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
    }

    @objc private func screensChanged() {
        place()
    }

    @objc private func didWake() {
        watcher.didWake()
    }

    // MARK: actions

    @objc func toggle() {
        if panel.isVisible {
            panel.orderOut(nil)
            if preview.isOpen { preview.hide(); previewClosed() }
            settings.visible = false
        } else {
            panel.orderFrontRegardless()
            settings.visible = true
        }
    }

    @objc private func resetPosition() {
        let screens = NSScreen.screens
        guard screens.count > 1, let current = panel.screen, let i = screens.firstIndex(of: current) else {
            settings.topLeft = nil
            place()
            return
        }
        let v = screens[(i + 1) % screens.count].visibleFrame
        move { panel.setFrameOrigin(NSPoint(x: v.maxX - panel.frame.width - 16, y: v.maxY - panel.frame.height - 16)) }
        settings.topLeft = NSPoint(x: panel.frame.minX, y: panel.frame.maxY)  // asked from the menu
        preview.follow(lamp: panel.frame)
        panel.orderFrontRegardless()
        settings.visible = true
    }

    /// The preview goes back next to the lamp and follows it again.
    @objc private func dockPreview() {
        settings.previewFrame = nil
        preview.dock(beside: panel.frame)
    }

    @objc func quit() {
        NSApp.terminate(nil)
    }
}
