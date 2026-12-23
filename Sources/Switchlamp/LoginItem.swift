import ServiceManagement

/// Open at login, through macOS's login items (System Settings › General › Login Items). The
/// system holds the state, and the menu reads it, so turning it off there shows here.
///
/// macOS keeps one item per app, whatever copy registered it: measured on macOS 26.6 with two
/// copies at different paths, versions and ad-hoc signatures, turning it on or off in one showed
/// in the other. The item may still start an older copy (an update installs the app in a new
/// directory and keeps the old one); that copy hands off to the current install as it starts
/// (main.swift, Install.handoffTarget), and the current one registers the item again.
enum LoginItem {
    static var status: SMAppService.Status { SMAppService.mainApp.status }
    static var isOn: Bool { status == .enabled }
    static var waitsForApproval: Bool { status == .requiresApproval }

    static func set(_ on: Bool) throws {
        if on {
            try SMAppService.mainApp.register()
        } else if status == .enabled || status == .requiresApproval {
            try SMAppService.mainApp.unregister()
        }
    }

    static func openSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    static var statusText: String {
        switch status {
        case .enabled: return "on"
        case .requiresApproval: return "waiting for your approval in System Settings › General › Login Items"
        case .notRegistered, .notFound: return "off"  // notFound: never registered, or removed by the user
        @unknown default: return "unknown"
        }
    }
}
