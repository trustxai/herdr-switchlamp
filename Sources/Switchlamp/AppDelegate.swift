import AppKit
import Carbon.HIToolbox
import SwitchlampCore

extension Display {
    /// The displays now, for Placement.
    static var current: [Display] {
        NSScreen.screens.map { Display(frame: $0.frame, visible: $0.visibleFrame) }
    }
}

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
    private var theme: Theme!
    /// The collapsed lamp: one line with the counts.
    private var pillPanel: LampPanel!
    private var pillView: PillView!
    private var pillBox: NSView!
    private var collapseItem: NSMenuItem!
    /// What is on screen now: the pill (true) or the lamp.
    private var collapsed = false
    /// What was last laid out on screen; nil until the first time (at launch each window opens
    /// at its own place). A change while hidden is placed when it shows.
    private var laidOut: Bool?
    /// With autoCollapse on: the user collapsed (true) or expanded (false) it by hand since the
    /// frontmost app last changed; nil: the frontmost app decides.
    private var byHand: Bool?
    private var frontmost: String?
    /// The layout the last flash was decided against; nil until the first document, so the
    /// counts that were already there at launch do not flash.
    private var lastFlashLayout: Layout?
    private var activationWork: DispatchWorkItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let theme = Theme.load(settings: settings)
        self.theme = theme
        let mode = settings.mode
        view = RowsView(theme: theme, mode: mode, columns: columns(for: mode), visibleRows: rows(for: mode))
        view.onSelect = { [weak self] id in self?.select(id) }
        view.onJump = { [weak self] id in self?.jump(id) }
        view.onHeader = { [weak self] in self?.switchMode() }
        view.onCollapse = { [weak self] in
            // The second click of a double click on the `–` must not expand it again.
            self?.pillView.ignoreClicks(for: 0.5)
            self?.collapseByHand()
        }
        view.onMenu = { [weak self] id, event in self?.menu(for: id, event: event) }
        view.onDragStart = { [weak self] in self?.dragStarted() }
        UserDefaults.standard.removeObject(forKey: "origin")  // the pre-topLeft key
        migrateCollapse()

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
        makePill(theme: theme)

        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status.button?.title = "○"
        status.button?.toolTip = "Switchlamp"
        let menu = NSMenu()
        let toggleItem = menu.addItem(withTitle: "Show / Hide", action: #selector(toggle), keyEquivalent: "")
        modeItem = menu.addItem(withTitle: "", action: #selector(switchMode), keyEquivalent: "")
        collapseItem = menu.addItem(withTitle: "Collapse to one line", action: #selector(toggleCollapsed), keyEquivalent: "")
        menu.addItem(withTitle: autoTitle, action: #selector(toggleAutoCollapse), keyEquivalent: "")
        menu.addItem(withTitle: "Open at login", action: #selector(toggleOpenAtLogin), keyEquivalent: "")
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
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(appActivated(_:)),
                                                          name: NSWorkspace.didActivateApplicationNotification, object: nil)
        // Started by an older install handing off (a login item from before an update): the
        // login item is registered again from here, so it points at the current install.
        if CommandLine.arguments.contains("--handoff"), LoginItem.isOn { try? LoginItem.set(true) }

        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        frontmost = front == Bundle.main.bundleIdentifier ? nil : front
        applyVisibility()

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
        // The pill: the same counts, and a flash when more agents are blocked or done while it
        // is all there is on screen.
        let pill = Pill.make(layout, hasDocument: lastDocument != nil, docError: lastDocument?.error != nil)
        if collapsed, pillPanel.isVisible, let status = Pill.flash(from: lastFlashLayout, to: layout) { flashPill(status) }
        lastFlashLayout = lastDocument == nil ? nil : layout
        pillView.pill = pill
        resizePill()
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
        pillView.note = note  // also while collapsed: the pill may be all there is on screen
        resize()
        resizePill()
        noteClear?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.view.note = nil
            self?.pillView.note = nil
            self?.resize()
            self?.resizePill()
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
            // Collapsing by itself: you are in herdr now, so a lamp expanded by hand collapses
            // again. Otherwise it stays as the user left it.
            if ok, let self = self, self.settings.autoCollapse, self.byHand == false {
                self.byHand = nil
                self.applyVisibility()
            }
        }
    }

    /// Right click on a row: jump, preview, mark it seen; anywhere on the lamp: collapse it,
    /// switch the mode, hide it.
    private func menu(for id: String?, event: NSEvent) {
        let m = NSMenu()
        if let id = id {
            let jumpItem = m.addItem(withTitle: "Jump to this session", action: #selector(menuJump(_:)), keyEquivalent: "")
            jumpItem.representedObject = id
            let open = preview.isOpen && preview.rowID == id
            let previewItem = m.addItem(withTitle: open ? "Hide preview" : "Show preview", action: #selector(menuPreview(_:)), keyEquivalent: "")
            previewItem.representedObject = id
            if doneIDs.contains(id) {
                let seen = m.addItem(withTitle: "Mark as seen", action: #selector(menuSeen(_:)), keyEquivalent: "")
                seen.representedObject = id
            }
        }
        if !doneIDs.isEmpty {
            m.addItem(withTitle: "Mark all done as seen (\(doneIDs.count))", action: #selector(markAllSeen), keyEquivalent: "")
        }
        if !m.items.isEmpty { m.addItem(.separator()) }
        m.addItem(withTitle: "Collapse to one line", action: #selector(collapseByHand), keyEquivalent: "")
        m.addItem(withTitle: settings.mode == .compact ? "Table mode" : "Compact mode", action: #selector(switchMode), keyEquivalent: "")
        m.addItem(.separator())
        m.addItem(withTitle: "Hide", action: #selector(toggle), keyEquivalent: "")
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
        if item.action == #selector(toggleCollapsed) {
            item.title = collapsed ? "Expand the lamp" : "Collapse to one line"
        }
        if item.action == #selector(toggleOpenAtLogin) {
            // The system's state: also after a change in System Settings.
            let status = LoginItem.status
            item.state = status == .enabled ? .on : (status == .requiresApproval ? .mixed : .off)
            item.title = status == .requiresApproval ? "Open at login (approve in System Settings)" : "Open at login"
        }
        if item.action == #selector(toggleAutoCollapse) {
            item.title = autoTitle  // also after a `defaults write`
            item.state = settings.autoCollapse ? .on : .off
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
        if let tl = settings.topLeft, Placement.display(ofTopLeft: tl, in: Display.current) != nil {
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
    private func dragStarted(save: (() -> Void)? = nil) {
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
                if let save = save { save() } else { self.saveTopLeft() }
                self.userDragging = false
            }
        }
    }

    private func saveTopLeft() {
        settings.topLeft = NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
    }

    @objc private func screensChanged() {
        place()
        placePill()
    }

    @objc private func didWake() {
        watcher.didWake()
    }

    // MARK: actions

    /// Show or hide, from the shortcut, the menu bar or the plugin action: the lamp or the pill,
    /// whichever is up.
    @objc func toggle() {
        settings.visible = !(panel.isVisible || pillPanel.isVisible)
        applyVisibility()
    }

    /// The lamp and the pill go to the next screen together, collapsed or not as they were.
    @objc private func resetPosition() {
        let screens = NSScreen.screens
        // The display of what was last on screen: the pill or the lamp as last laid out (a change
        // while hidden has not been placed yet).
        let shown = (laidOut ?? collapsed) ? pillPanel.frame : panel.frame
        if screens.count > 1, let i = Placement.display(of: shown, in: Display.current) {
            let v = screens[(i + 1) % screens.count].visibleFrame
            move { panel.setFrameOrigin(NSPoint(x: v.maxX - panel.frame.width - 16, y: v.maxY - panel.frame.height - 16)) }
            settings.topLeft = NSPoint(x: panel.frame.minX, y: panel.frame.maxY)  // asked from the menu
        } else {
            settings.topLeft = nil
            place()
        }
        preview.follow(lamp: panel.frame)
        settings.pillTopLeft = nil
        placePill()
        settings.visible = true
        applyVisibility()
    }

    /// The preview goes back next to the lamp and follows it again.
    @objc private func dockPreview() {
        settings.previewFrame = nil
        preview.dock(beside: panel.frame)
    }

    /// Registers or removes the login item. macOS may ask to approve it in System Settings.
    @objc private func toggleOpenAtLogin() {
        // Waiting for approval: the menu says to approve it, so it opens System Settings.
        if LoginItem.waitsForApproval {
            LoginItem.openSettings()
            return
        }
        let on = !LoginItem.isOn
        do {
            try LoginItem.set(on)
            if on, LoginItem.waitsForApproval {
                show(note: "allow Switchlamp in System Settings › Login Items")
                LoginItem.openSettings()
            } else {
                show(note: on ? "opens at login" : "no longer opens at login", for: 3)
            }
        } catch {
            show(note: "open at login: \(error.localizedDescription)")
        }
    }

    @objc func quit() {
        NSApp.terminate(nil)
    }

    // MARK: the pill

    /// 0.2 collapsed by itself unless `collapse` was off. A 0.2 user who named other terminals in
    /// `collapseApps` relied on that: they keep it as `autoCollapse`. Everyone else starts by hand.
    /// Once: `migratedTo` marks it done, so a 0.3 user who sets `collapseApps` later is not
    /// switched to collapsing by itself.
    private func migrateCollapse() {
        let d = UserDefaults.standard
        guard d.integer(forKey: "migratedTo") < 3 else { return }
        defer { d.set(3, forKey: "migratedTo") }
        let oldOn: Bool
        switch d.object(forKey: "collapse") {
        case let on as Bool: oldOn = on
        case let text as String: oldOn = !["false", "no", "0", "off"].contains(text.lowercased())
        default: oldOn = true
        }
        if d.object(forKey: "autoCollapse") == nil, oldOn, d.object(forKey: "collapseApps") != nil {
            settings.autoCollapse = true
        }
        d.removeObject(forKey: "collapse")
    }

    private var autoTitle: String {
        settings.collapseApps == Collapse.defaultApps
            ? "Collapse by itself while Ghostty is in front"
            : "Collapse by itself while the terminal is in front"
    }

    private func makePill(theme: Theme) {
        pillView = PillView(theme: theme)
        pillView.onClick = { [weak self] in
            // The second click of a double click on the pill must not land on a row of the lamp.
            self?.view.ignoreClicks(for: 0.5)
            self?.expandByHand()
        }
        pillView.onDragStart = { [weak self] in
            self?.dragStarted(save: { [weak self] in
                guard let self = self else { return }
                self.settings.pillTopLeft = NSPoint(x: self.pillPanel.frame.minX, y: self.pillPanel.frame.maxY)
            })
        }
        pillView.onMenu = { [weak self] event in self?.pillMenu(event) }
        let size = pillView.contentSize
        pillPanel = LampPanel(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        pillPanel.level = .floating
        pillPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        pillPanel.hidesOnDeactivate = false
        pillPanel.isFloatingPanel = true
        pillPanel.isOpaque = false
        pillPanel.backgroundColor = .clear
        pillPanel.hasShadow = true
        pillBox = NSView(frame: NSRect(origin: .zero, size: size))
        pillBox.wantsLayer = true
        pillBox.layer?.backgroundColor = theme.background.withAlphaComponent(settings.opacity).cgColor
        pillBox.layer?.cornerRadius = size.height / 2
        pillBox.layer?.borderWidth = 1
        pillBox.layer?.borderColor = theme.hover.cgColor
        pillBox.autoresizesSubviews = true
        pillView.frame = pillBox.bounds
        pillView.autoresizingMask = [.width, .height]
        pillBox.addSubview(pillView)
        pillPanel.contentView = pillBox
        placePill()
    }

    /// Where the user left it, while that is on a screen; else at the lamp's top left (also
    /// after the lamp moved: applyVisibility places it again when it collapses).
    private func placePill() {
        guard pillPanel != nil, !NSScreen.screens.isEmpty else { return }
        let size = pillView.contentSize
        var tl = settings.pillTopLeft ?? NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
        if Placement.display(ofTopLeft: tl, in: Display.current) == nil {
            tl = NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
        }
        move { pillPanel.setFrame(NSRect(x: tl.x, y: tl.y - size.height, width: size.width, height: size.height), display: true) }
    }

    /// New counts or a note change its width: from its place (the saved one, or the lamp's top
    /// left), kept inside the screen. From the place and not the current origin, so a long note
    /// that pushed it in from the right edge does not leave it there.
    private func resizePill() {
        guard pillPanel != nil else { return }
        let size = pillView.contentSize
        var frame = pillPanel.frame
        guard frame.size != size else { return }
        let top = frame.maxY
        frame.size = size
        frame.origin.y = top - size.height
        // While the user drags it, where it is: the saved place is the one before the drag.
        frame.origin.x = userDragging ? pillPanel.frame.minX : (settings.pillTopLeft?.x ?? panel.frame.minX)
        if let v = (pillPanel.screen ?? NSScreen.main)?.visibleFrame, frame.maxX > v.maxX {
            frame.origin.x = max(v.minX, v.maxX - frame.width)
        }
        pillBox.layer?.cornerRadius = size.height / 2
        move { pillPanel.setFrame(frame, display: true) }
    }

    /// The lamp or the pill: as the user left it, or, collapsing by itself, as the frontmost
    /// app and the last collapse or expand by hand decide; nothing at all while hidden.
    private func applyVisibility() {
        collapsed = Collapse.collapsed(auto: settings.autoCollapse, stored: settings.collapsed, frontmost: frontmost,
                                       apps: settings.collapseApps, byHand: byHand)
        guard settings.visible else {
            panel.orderOut(nil)
            pillPanel.orderOut(nil)
            if preview.isOpen { preview.hide(); previewClosed() }
            return
        }
        // On a change, the window that appears goes to the display of the one it replaces, also
        // when the change happened while hidden: that one's frame is where it was last.
        let changed = laidOut != nil && laidOut != collapsed
        laidOut = collapsed
        let displays = Display.current
        if collapsed {
            if preview.isOpen { preview.hide(); previewClosed() }
            // From the lamp: the pill goes to the lamp's display, to its own place there, else to
            // the lamp's top-left (and follows the lamp from then on).
            if changed, !Placement.pillKeepsPlace(lamp: panel.frame, saved: settings.pillTopLeft, displays: displays) {
                settings.pillTopLeft = nil
            }
            if settings.pillTopLeft == nil { placePill() }  // where the lamp is now
            panel.orderOut(nil)
            resizePill()
            pillPanel.orderFrontRegardless()
        } else {
            // From the pill: the lamp opens on the pill's display, at its own place there, else
            // where the pill is.
            if changed,
               let tl = Placement.lampTopLeft(pill: pillPanel.frame, saved: settings.topLeft,
                                              size: panel.frame.size, displays: displays) {
                move { panel.setFrameOrigin(NSPoint(x: tl.x, y: tl.y - panel.frame.height)) }
                settings.topLeft = tl
            }
            pillPanel.orderOut(nil)
            panel.orderFrontRegardless()
        }
    }

    /// Another app came to the front. It only matters while collapsing by itself: from here on
    /// the new app decides, not the last collapse or expand by hand. An app without a bundle
    /// identifier counts as one that does not collapse it. Applied after a moment, so a launcher
    /// or app switcher passing through does not flicker it. By hand, nothing changes: a click on
    /// an app on the other screen must not expand a collapsed lamp.
    @objc private func appActivated(_ note: Notification) {
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        let id = app?.bundleIdentifier
        guard id != Bundle.main.bundleIdentifier else { return }
        frontmost = id
        guard settings.autoCollapse else { return }
        byHand = nil
        activationWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.applyVisibility() }
        activationWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    /// The user's choice: kept in the settings, or, collapsing by itself, until another app
    /// comes to the front. It also shows it: "Expand the lamp" from the menu bar while hidden
    /// must not leave nothing on screen.
    private func setCollapsed(_ value: Bool) {
        activationWork?.cancel()
        if settings.autoCollapse { byHand = value } else { settings.collapsed = value }
        settings.visible = true
        applyVisibility()
    }

    /// The pill, from a click on the lamp's `–` or a menu.
    @objc private func collapseByHand() {
        setCollapsed(true)
    }

    /// The lamp, from a click on the pill or a menu.
    @objc private func expandByHand() {
        setCollapsed(false)
    }

    @objc private func toggleCollapsed() {
        if collapsed { expandByHand() } else { collapseByHand() }
    }

    /// Turning it off keeps what is on screen; turning it on hands it to the frontmost app.
    @objc private func toggleAutoCollapse() {
        let on = !settings.autoCollapse
        if !on { settings.collapsed = collapsed }
        settings.autoCollapse = on
        byHand = nil
        activationWork?.cancel()
        applyVisibility()
    }

    private func pillMenu(_ event: NSEvent) {
        let m = NSMenu()
        m.addItem(withTitle: "Expand the lamp", action: #selector(expandByHand), keyEquivalent: "")
        let auto = m.addItem(withTitle: autoTitle, action: #selector(toggleAutoCollapse), keyEquivalent: "")
        auto.state = settings.autoCollapse ? .on : .off
        m.addItem(.separator())
        m.addItem(withTitle: "Hide", action: #selector(toggle), keyEquivalent: "")
        m.items.forEach { $0.target = self }
        NSMenu.popUpContextMenu(m, with: event, for: pillView)
    }

    /// Two pulses of the border in the color of what changed: the pill says so without a sound.
    private func flashPill(_ status: Row.Status) {
        guard let layer = pillBox.layer else { return }
        let color = theme.color(status).cgColor
        let normal = theme.hover.cgColor
        let border = CAKeyframeAnimation(keyPath: "borderColor")
        border.values = [color, normal, color, normal]
        border.keyTimes = [0, 0.35, 0.55, 1]
        border.duration = 1.6
        let width = CAKeyframeAnimation(keyPath: "borderWidth")
        width.values = [2.5, 1, 2.5, 1]
        width.keyTimes = [0, 0.35, 0.55, 1]
        width.duration = 1.6
        layer.add(border, forKey: "flashColor")
        layer.add(width, forKey: "flashWidth")
    }
}
