import Testing

@testable import MenuBarCore

@MainActor
private final class LoginServiceStub: LoginItemService {
  enum ServiceError: Error { case rejected }
  enum Action { case register, unregister, settings }

  var status: LoginItemStatus
  var registrationStatus: LoginItemStatus = .enabled
  var unregistrationStatus: LoginItemStatus = .notRegistered
  var statusOnRejection: LoginItemStatus?
  var rejected = false
  private(set) var actions: [Action] = []

  init(_ status: LoginItemStatus = .notRegistered) {
    self.status = status
  }

  func register() throws {
    actions.append(.register)
    if rejected {
      if let statusOnRejection { status = statusOnRejection }
      throw ServiceError.rejected
    }
    status = registrationStatus
  }

  func unregister() throws {
    actions.append(.unregister)
    if rejected {
      if let statusOnRejection { status = statusOnRejection }
      throw ServiceError.rejected
    }
    status = unregistrationStatus
  }

  func openSettings() {
    actions.append(.settings)
  }
}

@Test @MainActor func loginItemRegistersAndUnregistersOnlyOnChanges() {
  let service = LoginServiceStub()
  let item = LoginItem(service: service)
  #expect(!item.isEnabled)
  #expect(service.actions.isEmpty)

  item.setEnabled(true)
  item.setEnabled(true)
  #expect(item.isEnabled)
  #expect(item.failure == nil)
  #expect(!item.showingSettingsGuide)
  #expect(service.actions == [.register])

  item.setEnabled(false)
  item.setEnabled(false)
  #expect(item.status == .notRegistered)
  #expect(!item.isEnabled)
  #expect(service.actions == [.register, .unregister])
}

@Test @MainActor func pendingLoginItemOpensSettingsImmediatelyAndRefreshOnlyReadsStatus() {
  let service = LoginServiceStub()
  service.registrationStatus = .requiresApproval
  let item = LoginItem(service: service)
  item.setEnabled(true)
  #expect(item.status == .requiresApproval)
  #expect(!item.isEnabled)
  #expect(item.failure == nil)
  #expect(item.showingSettingsGuide)
  #expect(service.actions == [.register, .settings])
  item.refresh()
  #expect(item.showingSettingsGuide)
  #expect(service.actions == [.register, .settings])

  service.status = .enabled
  item.refresh()
  #expect(item.isEnabled)
  #expect(!item.showingSettingsGuide)
  service.status = .requiresApproval
  item.refresh()
  #expect(!item.isEnabled)
  #expect(!item.showingSettingsGuide)
  #expect(service.actions == [.register, .settings])
}

@Test @MainActor func existingApprovalRequestStillTriesRegistrationBeforeOpeningSettings() {
  let service = LoginServiceStub(.requiresApproval)
  service.registrationStatus = .requiresApproval
  let item = LoginItem(service: service)
  #expect(service.actions.isEmpty)
  item.setEnabled(true)
  #expect(service.actions == [.register, .settings])
  service.registrationStatus = .enabled
  item.setEnabled(true)
  #expect(service.actions == [.register, .settings, .register])
  #expect(item.isEnabled)
  #expect(!item.showingSettingsGuide)
}

@Test @MainActor func loginItemErrorsRetainSystemStateAndClearOnRetryOrRefresh() {
  let service = LoginServiceStub()
  let item = LoginItem(service: service)
  service.rejected = true
  item.setEnabled(true)
  #expect(item.failure != nil)
  #expect(!item.isEnabled)
  #expect(item.showingSettingsGuide)
  #expect(service.actions == [.register, .settings])

  service.rejected = false
  item.setEnabled(true)
  #expect(item.failure == nil)
  #expect(item.isEnabled)
  #expect(!item.showingSettingsGuide)
  service.rejected = true
  item.setEnabled(false)
  #expect(item.failure != nil)
  #expect(item.isEnabled)
  #expect(item.showingSettingsGuide)
  #expect(service.actions == [.register, .settings, .register, .unregister, .settings])

  service.status = .notRegistered
  item.refresh()
  #expect(!item.isEnabled)
  #expect(item.failure == nil)
  #expect(!item.showingSettingsGuide)
  #expect(service.actions == [.register, .settings, .register, .unregister, .settings])
}

@Test @MainActor func missingLoginItemAllowsAnExplicitRegistrationButNeverAutoRegisters() {
  let service = LoginServiceStub(.notFound)
  let item = LoginItem(service: service)
  item.refresh()
  #expect(item.status == .notFound)
  #expect(!item.isEnabled)
  #expect(service.actions.isEmpty)
  item.setEnabled(true)
  #expect(item.isEnabled)
  #expect(service.actions == [.register])
  service.status = .notRegistered
  item.setEnabled(false)
  #expect(item.status == .notRegistered)
  #expect(service.actions == [.register])
}

@Test(arguments: [LoginItemStatus.notFound, .notRegistered])
@MainActor func unchangedRegistrationOpensSettingsAndAllowsRetry(_ status: LoginItemStatus) {
  let service = LoginServiceStub(status)
  service.registrationStatus = status
  let item = LoginItem(service: service)
  item.setEnabled(true)
  #expect(!item.isEnabled)
  #expect(item.failure == .unchanged)
  #expect(item.showingSettingsGuide)
  #expect(service.actions == [.register, .settings])
  service.registrationStatus = .enabled
  item.setEnabled(true)
  #expect(item.failure == nil)
  #expect(item.isEnabled)
  #expect(!item.showingSettingsGuide)
  #expect(service.actions == [.register, .settings, .register])
}

@Test @MainActor func unchangedUnregistrationOpensSettingsAndWaitsForManualRemoval() {
  let service = LoginServiceStub(.enabled)
  service.unregistrationStatus = .enabled
  let item = LoginItem(service: service)
  item.setEnabled(false)
  #expect(item.isEnabled)
  #expect(item.failure == .unchanged)
  #expect(item.showingSettingsGuide)
  #expect(service.actions == [.unregister, .settings])
  item.refresh()
  #expect(item.showingSettingsGuide)
  #expect(service.actions == [.unregister, .settings])
  service.status = .notRegistered
  item.refresh()
  #expect(!item.isEnabled)
  #expect(!item.showingSettingsGuide)
  #expect(service.actions == [.unregister, .settings])
}

@Test @MainActor func loginItemReadsBackApprovalEvenWhenRegistrationThrows() {
  let service = LoginServiceStub()
  service.rejected = true
  service.statusOnRejection = .requiresApproval
  let item = LoginItem(service: service)
  item.setEnabled(true)
  #expect(item.status == .requiresApproval)
  #expect(!item.isEnabled)
  #expect(item.failure == nil)
  #expect(item.showingSettingsGuide)
  #expect(service.actions == [.register, .settings])
}

@Test @MainActor func loginItemDoesNotRedirectWhenReadbackAlreadyMatchesTheRequest() {
  let service = LoginServiceStub()
  let item = LoginItem(service: service)
  service.rejected = true
  service.statusOnRejection = .enabled
  item.setEnabled(true)
  #expect(item.isEnabled)
  #expect(item.failure == nil)
  service.statusOnRejection = .notRegistered
  item.setEnabled(false)
  #expect(!item.isEnabled)
  #expect(item.failure == nil)
  #expect(!item.showingSettingsGuide)
  #expect(service.actions == [.register, .unregister])
}
