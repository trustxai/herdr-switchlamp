import ServiceManagement

/// Open at login, through macOS's login items (System Settings › General › Login Items). The
/// system holds the state, and the menu reads it, so turning it off there shows here.
///
/// The item points at this copy of the app. An update installs the app in a new directory and
/// keeps the old one, so an item registered before an update starts an old copy at login; that
/// copy hands off to the current install as it starts (main.swift, Install.handoffTarget).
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
        case .notRegistered, .notFound: return "off"  // notFound: never registered
        @unknown default: return "unknown"
        }
    }
}
