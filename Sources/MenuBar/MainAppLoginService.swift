import MenuBarCore
import ServiceManagement

struct MainAppLoginService: LoginItemService {
  var status: LoginItemStatus {
    switch SMAppService.mainApp.status {
    case .enabled: .enabled
    case .notRegistered: .notRegistered
    case .requiresApproval: .requiresApproval
    case .notFound: .notFound
    @unknown default: .notFound
    }
  }

  func register() throws {
    try SMAppService.mainApp.register()
  }

  func unregister() throws {
    try SMAppService.mainApp.unregister()
  }

  func openSettings() {
    SMAppService.openSystemSettingsLoginItems()
  }
}
