import AppKit
import SwitchlampCore

/// Colors and font, chosen to look like herdr's own agent panel: the palette of the herdr
/// theme in use (read from herdr's config.toml) and the terminal font.
struct Theme {
    let background: NSColor
    let foreground: NSColor
    let dim: NSColor
    let hover: NSColor
    let blocked: NSColor
    let done: NSColor
    let working: NSColor
    let idle: NSColor
    let unknown: NSColor
    let font: NSFont
    let bold: NSFont
    /// The 16 ANSI colors of the terminal, for the preview.
    let ansi: [NSColor]

    func color(_ status: Row.Status) -> NSColor {
        switch status {
        case .blocked: return blocked
        case .done: return done
        case .working: return working
        case .idle: return idle
        case .unknown, .shell: return unknown
        }
    }

    /// herdr's "dots": filled for what moves or wants you, hollow for idle.
    func glyph(_ status: Row.Status) -> String {
        switch status {
        case .blocked, .done, .working: return "●"
        case .idle: return "○"
        case .unknown, .shell: return "·"
        }
    }

    static func hex(_ s: String) -> NSColor {
        var v: UInt64 = 0
        Scanner(string: s.replacingOccurrences(of: "#", with: "")).scanHexInt64(&v)
        return NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255,
                       blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }

    static func load(settings: Settings) -> Theme {
        let size = CGFloat(settings.fontSize)
        let font = settings.fontName.flatMap { NSFont(name: $0, size: size) }
            ?? ["HackNerdFontMono-Regular", "HackNerdFont-Regular", "Hack-Regular", "JetBrainsMono-Regular", "Menlo-Regular"]
                .lazy.compactMap { NSFont(name: $0, size: size) }.first
            ?? NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        let bold = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
        let name = settings.theme ?? herdrThemeName() ?? "catppuccin"
        let key = palettes[name.lowercased()] == nil ? "catppuccin" : name.lowercased()
        let p = palettes[key]!
        let a = ansiPalettes[key] ?? ansiPalettes["catppuccin"]!
        return Theme(background: hex(p[0]), foreground: hex(p[1]), dim: hex(p[2]), hover: hex(p[3]),
                     blocked: hex(p[4]), done: hex(p[5]), working: hex(p[6]), idle: hex(p[7]),
                     unknown: hex(p[2]), font: font, bold: bold, ansi: a.map(hex))
    }

    func color(_ c: ANSI.Color) -> NSColor {
        switch c {
        case .palette(let n) where n < 16: return ansi[n]
        case .palette(let n):
            let (r, g, b) = ANSI.xterm(n)
            return NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
        case .rgb(let r, let g, let b):
            return NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
        }
    }

    /// Text attributes for one SGR style of the preview.
    func attributes(for s: ANSI.Style) -> [NSAttributedString.Key: Any] {
        var fg = s.fg.map(color) ?? foreground
        if s.dim { fg = fg.withAlphaComponent(0.6) }
        var a: [NSAttributedString.Key: Any] = [.font: s.bold ? bold : font, .foregroundColor: fg]
        if let bg = s.bg { a[.backgroundColor] = color(bg) }
        if s.underline { a[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if s.italic { a[.obliqueness] = 0.15 }
        return a
    }

    /// The 16 ANSI colors (black, red, green, yellow, blue, magenta, cyan, white, then bright).
    static let ansiPalettes: [String: [String]] = [
        "dracula": ["#21222c", "#ff5555", "#50fa7b", "#f1fa8c", "#bd93f9", "#ff79c6", "#8be9fd", "#f8f8f2",
                    "#6272a4", "#ff6e6e", "#69ff94", "#ffffa5", "#d6acff", "#ff92df", "#a4ffff", "#ffffff"],
        "catppuccin": ["#45475a", "#f38ba8", "#a6e3a1", "#f9e2af", "#89b4fa", "#f5c2e7", "#94e2d5", "#bac2de",
                       "#585b70", "#f38ba8", "#a6e3a1", "#f9e2af", "#89b4fa", "#f5c2e7", "#94e2d5", "#a6adc8"],
        "catppuccin-latte": ["#5c5f77", "#d20f39", "#40a02b", "#df8e1d", "#1e66f5", "#ea76cb", "#179299", "#acb0be",
                             "#6c6f85", "#d20f39", "#40a02b", "#df8e1d", "#1e66f5", "#ea76cb", "#179299", "#bcc0cc"],
        "tokyo-night": ["#15161e", "#f7768e", "#9ece6a", "#e0af68", "#7aa2f7", "#bb9af7", "#7dcfff", "#a9b1d6",
                        "#414868", "#f7768e", "#9ece6a", "#e0af68", "#7aa2f7", "#bb9af7", "#7dcfff", "#c0caf5"],
        "gruvbox": ["#282828", "#cc241d", "#98971a", "#d79921", "#458588", "#b16286", "#689d6a", "#a89984",
                    "#928374", "#fb4934", "#b8bb26", "#fabd2f", "#83a598", "#d3869b", "#8ec07c", "#ebdbb2"],
        "nord": ["#3b4252", "#bf616a", "#a3be8c", "#ebcb8b", "#81a1c1", "#b48ead", "#88c0d0", "#e5e9f0",
                 "#4c566a", "#bf616a", "#a3be8c", "#ebcb8b", "#81a1c1", "#b48ead", "#8fbcbb", "#eceff4"],
    ]

    /// background, foreground, dim, hover, blocked, done, working, idle.
    static let palettes: [String: [String]] = [
        "dracula": ["#282a36", "#f8f8f2", "#6272a4", "#44475a", "#ff5555", "#8be9fd", "#f1fa8c", "#50fa7b"],
        "catppuccin": ["#1e1e2e", "#cdd6f4", "#7f849c", "#313244", "#f38ba8", "#89dceb", "#f9e2af", "#a6e3a1"],
        "catppuccin-latte": ["#eff1f5", "#4c4f69", "#8c8fa1", "#ccd0da", "#d20f39", "#04a5e5", "#df8e1d", "#40a02b"],
        "tokyo-night": ["#1a1b26", "#c0caf5", "#565f89", "#292e42", "#f7768e", "#7dcfff", "#e0af68", "#9ece6a"],
        "gruvbox": ["#282828", "#ebdbb2", "#928374", "#3c3836", "#fb4934", "#83a598", "#fabd2f", "#b8bb26"],
        "nord": ["#2e3440", "#eceff4", "#7b88a1", "#3b4252", "#bf616a", "#88c0d0", "#ebcb8b", "#a3be8c"],
    ]

    /// `[theme] name = "…"` from herdr's config.toml, or nil.
    static func herdrThemeName() -> String? {
        let env = ProcessInfo.processInfo.environment
        let path = env["HERDR_CONFIG_PATH"]
            ?? ((env["XDG_CONFIG_HOME"] ?? (NSHomeDirectory() + "/.config")) + "/herdr/config.toml")
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        var inTheme = false
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") { inTheme = (line == "[theme]"); continue }
            guard inTheme, line.hasPrefix("name"), let eq = line.firstIndex(of: "=") else { continue }
            let value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            return value.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        }
        return nil
    }
}
