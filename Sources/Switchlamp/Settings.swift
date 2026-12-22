import AppKit
import SwitchlampCore

/// Settings live in the app's defaults domain (`defaults write com.trustxai.switchlamp <key>
/// <value>`); every one has a default, so there is nothing to configure to start.
struct Settings {
    static let domain = "com.trustxai.switchlamp"
    // The app's own domain: the binary always runs from inside Switchlamp.app.
    private let d = UserDefaults.standard

    /// Path to Switchboard's plugin directory (the one with bin/switchboard). Default: asked to
    /// herdr (`herdr plugin list --json`).
    var switchboardRoot: String? { d.string(forKey: "switchboardRoot") }
    /// The herdr binary. Default: ~/.local/bin, Homebrew, /usr/local/bin.
    var herdrPath: String? { d.string(forKey: "herdrPath") }
    /// Palette name; default: herdr's own theme.
    var theme: String? { d.string(forKey: "theme") }
    var fontName: String? { d.string(forKey: "fontName") }
    var fontSize: Double { d.object(forKey: "fontSize") as? Double ?? 12 }
    enum Mode: String { case compact, table }

    /// compact: herdr's agent panel (two lines per agent). table: Switchboard's popup (one line
    /// per agent, in columns). Switched by a click on the header.
    var mode: Mode {
        get { Mode(rawValue: d.string(forKey: "mode") ?? "") ?? .compact }
        nonmutating set { d.set(newValue.rawValue, forKey: "mode") }
    }
    /// Width in terminal columns: compact like herdr's sidebar_width, table like Switchboard.
    var columns: Int { max(20, d.object(forKey: "columns") as? Int ?? 34) }
    var tableColumns: Int { max(50, d.object(forKey: "tableColumns") as? Int ?? 84) }
    /// Rows shown before scrolling, per mode.
    var maxAgents: Int { max(1, d.object(forKey: "maxAgents") as? Int ?? 12) }
    var tableRows: Int { max(3, d.object(forKey: "tableRows") as? Int ?? 24) }
    /// Show Switchboard's bundled example agents instead of yours (`switchboard --demo`): for
    /// screenshots and trying it out without herdr.
    var demo: Bool { d.bool(forKey: "demo") }
    /// The show/hide shortcut, as text ("ctrl+alt+cmd+l", "cmd+shift+space", "f13"), or "off".
    var hotkey: String { d.string(forKey: "hotkey") ?? HotkeySpec.defaultText }
    /// Lines of the session the preview shows.
    var previewLines: Int { min(200, max(10, d.object(forKey: "previewLines") as? Int ?? 40)) }
    var opacity: Double { min(1, max(0.3, d.object(forKey: "opacity") as? Double ?? 0.96)) }

    /// The panel's top-left corner, where the user left it. The top left and not the origin:
    /// the panel grows and shrinks from its top edge, so its origin moves with every resize.
    var topLeft: NSPoint? {
        get {
            guard let s = d.string(forKey: "topLeft") else { return nil }
            let p = NSPointFromString(s)
            return p == .zero && s != "{0, 0}" ? nil : p
        }
        nonmutating set {
            if let p = newValue { d.set(NSStringFromPoint(p), forKey: "topLeft") } else { d.removeObject(forKey: "topLeft") }
        }
    }

    /// Where the user left the preview window (origin and size); nil while it sits next to
    /// the lamp.
    var previewFrame: NSRect? {
        get {
            guard let s = d.string(forKey: "previewFrame") else { return nil }
            let r = NSRectFromString(s)
            return r.width > 0 && r.height > 0 ? r : nil
        }
        nonmutating set {
            if let r = newValue { d.set(NSStringFromRect(r), forKey: "previewFrame") } else { d.removeObject(forKey: "previewFrame") }
        }
    }

    /// The lamp is collapsed to the one-line pill. The user's choice (the `–` in the header, a
    /// click on the pill, the menus), kept across screens, apps and restarts.
    var collapsed: Bool {
        get { flag("collapsed", default: false) }
        nonmutating set { d.set(newValue, forKey: "collapsed") }
    }
    /// Collapse by itself while one of `collapseApps` is in front, and expand with any other
    /// app in front. Off by default: then only the user collapses or expands it.
    var autoCollapse: Bool {
        get { flag("autoCollapse", default: false) }
        nonmutating set { d.set(newValue, forKey: "autoCollapse") }
    }

    /// A bool, also when `defaults write` stored it as text (without -bool).
    private func flag(_ key: String, default value: Bool) -> Bool {
        switch d.object(forKey: key) {
        case let on as Bool: return on
        case let text as String:
            let t = text.trimmingCharacters(in: .whitespaces).lowercased()
            if ["true", "yes", "1", "on"].contains(t) { return true }
            if ["false", "no", "0", "off"].contains(t) { return false }
            return value
        default: return value
        }
    }

    /// Bundle identifiers of the apps that collapse it with `autoCollapse` (an array, or one
    /// text with them separated by commas or spaces). Default: Ghostty.
    var collapseApps: [String] {
        let raw = d.object(forKey: "collapseApps")
        let items: [String]
        if let list = raw as? [Any] {
            items = list.compactMap { $0 as? String }
        } else if let text = raw as? String {
            items = text.split(whereSeparator: { $0 == "," || $0 == " " }).map(String.init)
        } else {
            items = []
        }
        let apps = items.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return apps.isEmpty ? Collapse.defaultApps : apps
    }

    /// The pill's top-left corner, where the user left it; nil: where the lamp is.
    var pillTopLeft: NSPoint? {
        get {
            guard let s = d.string(forKey: "pillTopLeft") else { return nil }
            let p = NSPointFromString(s)
            return p == .zero && s != "{0, 0}" ? nil : p
        }
        nonmutating set {
            if let p = newValue { d.set(NSStringFromPoint(p), forKey: "pillTopLeft") } else { d.removeObject(forKey: "pillTopLeft") }
        }
    }

    var visible: Bool {
        get { d.object(forKey: "visible") as? Bool ?? true }
        nonmutating set { d.set(newValue, forKey: "visible") }
    }
}
