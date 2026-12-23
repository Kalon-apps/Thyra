import Foundation
import ServiceManagement

/// Keeps the app's login item in line with the config, via SMAppService (macOS 13+).
enum LoginItem {
    /// Only a real bundle can be a login item; `swift run` binaries are skipped.
    static var isBundled: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    static func sync(enabled: Bool) {
        guard isBundled else { return }
        let service = SMAppService.mainApp
        do {
            switch (enabled, service.status) {
            case (true, .notRegistered), (true, .notFound):
                try service.register()
            case (false, .enabled), (false, .requiresApproval):
                try service.unregister()
            default:
                break
            }
        } catch {
            NSLog("thyra: could not \(enabled ? "enable" : "disable") launch at login: \(error)")
        }
        if service.status == .requiresApproval {
            NSLog("thyra: approve Thyra under System Settings > General > Login Items")
        }
    }
}
