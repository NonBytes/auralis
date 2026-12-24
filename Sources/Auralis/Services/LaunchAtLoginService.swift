import Foundation
import ServiceManagement
import Combine

@MainActor
final class LaunchAtLoginService: ObservableObject {
    @Published private(set) var isEnabled: Bool = false
    @Published private(set) var statusDescription: String = ""

    init() {
        refreshStatus()
    }

    func refreshStatus() {
        let status = SMAppService.mainApp.status
        switch status {
        case .enabled:
            isEnabled = true
            statusDescription = "Enabled"
        case .requiresApproval:
            isEnabled = true
            statusDescription = "Requires approval in System Settings"
        case .notRegistered, .notFound:
            isEnabled = false
            statusDescription = "Disabled"
        @unknown default:
            isEnabled = false
            statusDescription = ""
        }
    }

    func setEnabled(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("[LaunchAtLogin] Failed to update SMAppService: %@", error.localizedDescription)
        }
        refreshStatus()
    }
}
