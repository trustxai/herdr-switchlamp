import Foundation

/// The SGR escape sequences a terminal pane's text carries (`ESC[…m`: colors, bold, dim,
/// italic, underline), turned into runs of text with a style. Switchboard's preview keeps only
/// these sequences; anything else that slipped through is dropped.
public enum ANSI {
    public enum Color: Equatable {
        case palette(Int)                // 0–255: 0–15 the theme's ANSI colors, 16–255 xterm's
        case rgb(UInt8, UInt8, UInt8)
    }

    public struct Style: Equatable {
        public var fg: Color?
        public var bg: Color?
        public var bold = false
        public var dim = false
        public var italic = false
        public var underline = false
        public init() {}
    }

    public struct Run: Equatable {
        public let text: String
        public let style: Style
    }

    public static func parse(_ input: String) -> [Run] {
        var runs: [Run] = []
        var style = Style()
        var text = ""
        func flush() {
            if !text.isEmpty { runs.append(Run(text: text, style: style)); text = "" }
        }
        var chars = Array(input.unicodeScalars)[...]
        while let c = chars.popFirst() {
            guard c == "\u{1B}" else {
                if c == "\t" || c == "\n" || c.value >= 0x20 && c.value != 0x7F {
                    text.unicodeScalars.append(c)
                }
                continue
            }
            // ESC [ params final
            guard chars.first == "[" else { continue }
            chars.removeFirst()
            var params = ""
            var final: Unicode.Scalar?
            while let p = chars.popFirst() {
                if (0x40...0x7E).contains(p.value) { final = p; break }
                params.unicodeScalars.append(p)
            }
            guard final == "m" else { continue }  // only SGR changes the text's look
            flush()
            apply(params, to: &style)
        }
        flush()
        return runs
    }

    /// Applies one SGR parameter list ("1;38;5;208", "38:2::255:0:0") to a style.
    static func apply(_ params: String, to style: inout Style) {
        // ';' separates parameters; ':' separates sub-parameters of one (38:2::r:g:b).
        let groups = params.isEmpty ? [[0]] : params.split(separator: ";", omittingEmptySubsequences: false).map {
            $0.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) ?? -1 }
        }
        var i = 0
        func color(_ group: [Int]) -> (Color?, Int) {
            // Sub-parameter form: [38, 5, n] or [38, 2, (cs), r, g, b] inside one group.
            if group.count > 1 {
                if group[1] == 5, group.count >= 3 { return (.palette(clamp(group[2])), 0) }
                if group[1] == 2 {
                    let v = Array(group.dropFirst(2).suffix(3))
                    if v.count == 3 { return (.rgb(byte(v[0]), byte(v[1]), byte(v[2])), 0) }
                }
                return (nil, 0)
            }
            // Separate-parameter form: 38;5;n or 38;2;r;g;b.
            let rest = groups.dropFirst(i + 1).map { $0.first ?? -1 }
            if rest.first == 5, rest.count >= 2 { return (.palette(clamp(rest[1])), 2) }
            if rest.first == 2, rest.count >= 4 { return (.rgb(byte(rest[1]), byte(rest[2]), byte(rest[3])), 4) }
            return (nil, 0)
        }
        while i < groups.count {
            let g = groups[i]
            let n = g.first ?? 0
            switch n {
            case 0, -1: style = Style()
            case 1: style.bold = true
            case 2: style.dim = true
            case 3: style.italic = true
            case 4: style.underline = true
            case 22: style.bold = false; style.dim = false
            case 23: style.italic = false
            case 24: style.underline = false
            case 30...37: style.fg = .palette(n - 30)
            case 39: style.fg = nil
            case 40...47: style.bg = .palette(n - 40)
            case 49: style.bg = nil
            case 90...97: style.fg = .palette(n - 90 + 8)
            case 100...107: style.bg = .palette(n - 100 + 8)
            case 38, 48:
                let (c, skip) = color(g)
                if n == 38 { style.fg = c } else { style.bg = c }
                i += skip
            default: break
            }
            i += 1
        }
    }

    static func clamp(_ v: Int) -> Int { max(0, min(255, v)) }
    static func byte(_ v: Int) -> UInt8 { UInt8(max(0, min(255, v))) }

    /// xterm's RGB for palette entries 16–255 (the 6×6×6 cube and the gray ramp).
    public static func xterm(_ n: Int) -> (UInt8, UInt8, UInt8) {
        if n >= 232 {
            let v = UInt8(8 + (n - 232) * 10)
            return (v, v, v)
        }
        let i = max(0, n - 16)
        let steps: [UInt8] = [0, 95, 135, 175, 215, 255]
        return (steps[(i / 36) % 6], steps[(i / 6) % 6], steps[i % 6])
    }
}
