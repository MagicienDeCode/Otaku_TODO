import AppKit
import ServiceManagement

/// Launch at Login, through `SMAppService.mainApp`.
@MainActor
enum LoginItem {
    private static let requestedKey = "loginItem.requestedOnFirstRun"
    private static let approvalAlertShownKey = "loginItem.approvalAlertShown"

    static var status: SMAppService.Status { SMAppService.mainApp.status }
    static var isEnabled: Bool { status == .enabled }
    static var needsApproval: Bool { status == .requiresApproval }

    /// Asks to launch at login once, on the first run.
    static func requestOnFirstRun(defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: requestedKey) else { return }
        defaults.set(true, forKey: requestedKey)
        if status != .enabled { _ = register() }
        if needsApproval { showApprovalAlertOnce(defaults: defaults) }
    }

    /// Menu toggle.
    static func toggle(defaults: UserDefaults = .standard) {
        if isEnabled || needsApproval {
            do { try SMAppService.mainApp.unregister() } catch {
                showError("Couldn't turn off Launch at Login.", error)
            }
        } else {
            if let error = register() {
                showError("Couldn't turn on Launch at Login.", error)
                return
            }
            if needsApproval { showApprovalAlert() }
        }
    }

    static func openSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    @discardableResult
    private static func register() -> Error? {
        do {
            try SMAppService.mainApp.register()
            return nil
        } catch {
            NSLog("OTAKU: login item registration failed: \(error)")
            return error
        }
    }

    private static func showApprovalAlertOnce(defaults: UserDefaults) {
        guard !defaults.bool(forKey: approvalAlertShownKey) else { return }
        defaults.set(true, forKey: approvalAlertShownKey)
        showApprovalAlert()
    }

    private static func showApprovalAlert() {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Allow OTAKU to open at login"
        alert.informativeText = "macOS needs your approval. Turn on OTAKU in System Settings → General → Login Items. "
            + "OTAKU opens from where it is now, so keep its folder in place for login launch to keep working."
        alert.addButton(withTitle: "Open Login Items Settings")
        alert.addButton(withTitle: "Later")
        if alert.runModal() == .alertFirstButtonReturn { openSettings() }
    }

    private static func showError(_ message: String, _ error: Error) {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }
}
