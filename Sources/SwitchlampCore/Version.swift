import Foundation

/// Which Switchboard this Switchlamp works with. `--watch --json`, `{"ack": …}` and `--goto` came
/// in Switchboard 0.3.0; an older one does not know them and would open its fzf popup instead.
public enum SwitchboardVersion {
    public static let minimum = [0, 3, 0]
    public static var minimumText: String { minimum.map(String.init).joined(separator: ".") }

    /// The numbers of `switchboard --version` ("switchboard 0.3.0"); nil for anything else.
    public static func parse(_ output: String) -> [Int]? {
        let words = output.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" })
        guard words.count >= 2, words[0] == "switchboard" else { return nil }
        // "0.3.0", or "0.4.0-rc1": the numbers before any suffix.
        let core = words[1].prefix { $0.isNumber || $0 == "." }
        let parts = core.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !parts.isEmpty, parts.count <= 3, parts.allSatisfy({ $0 != nil }) else { return nil }
        return parts.map { $0! }
    }

    /// True when `version` is the minimum or newer (missing parts count as 0).
    public static func isSupported(_ version: [Int]) -> Bool {
        for i in 0..<max(version.count, minimum.count) {
            let a = i < version.count ? version[i] : 0
            let b = i < minimum.count ? minimum[i] : 0
            if a != b { return a > b }
        }
        return true
    }
}
