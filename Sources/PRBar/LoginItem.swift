import Foundation
import ServiceManagement

/// The gear menu's "Open at Login".
final class LoginItem: ObservableObject {
    @Published private(set) var isOn = SMAppService.mainApp.status == .enabled

    func set(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("PRBar: login item toggle failed: \(error)")
        }
        isOn = SMAppService.mainApp.status == .enabled
    }
}
