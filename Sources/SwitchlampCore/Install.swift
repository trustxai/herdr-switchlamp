import Foundation

/// herdr installs each version of a plugin in a new directory next to the old ones
/// (`<plugin dir>/<install>/checkout`) and keeps the old ones. An app started from an old one
/// (a login item registered before an update) hands off to the current install.
/// Decided without AppKit so it can be tested.
public enum Install {
    /// The app to start instead of this one: the current install's app, when `bundle` lives in an
    /// older install of the same plugin. Nil to keep running: this is the current install, a build
    /// outside herdr's plugin directory, herdr did not say, or its layout is not the expected one.
    /// Paths are expected already resolved (symlinks).
    public static func handoffTarget(bundle: String, currentRoot: String?, app: String = "dist/Switchlamp.app",
                                     exists: (String) -> Bool) -> String? {
        guard let rootPath = currentRoot else { return nil }
        let root = clean(rootPath), here = clean(bundle)
        guard (root as NSString).lastPathComponent == "checkout" else { return nil }
        let current = root + "/" + app
        guard here != current else { return nil }
        // The directory that holds every install of this plugin.
        let installs = ((root as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
        guard installs.count > 1, here.hasPrefix(installs + "/") else { return nil }
        return exists(current) ? current : nil
    }

    static func clean(_ path: String) -> String {
        var p = (path as NSString).standardizingPath
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p
    }
}
