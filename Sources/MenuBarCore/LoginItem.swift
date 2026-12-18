import Foundation
import Observation

public enum LoginItemStatus: Sendable {
  case enabled, notRegistered, requiresApproval, notFound
}

@MainActor
public protocol LoginItemService {
  var status: LoginItemStatus { get }
  func register() throws
  func unregister() throws
  func openSettings()
}

@MainActor @Observable
public final class LoginItem {
  public enum Failure: Equatable {
    case rejected(String)
    case unchanged
  }

  private let service: any LoginItemService
  public private(set) var status: LoginItemStatus
  public private(set) var failure: Failure?
  public private(set) var showingSettingsGuide = false
  public var isEnabled: Bool { status == .enabled }

  public init(service: any LoginItemService) {
    self.service = service
    status = service.status
  }

  public func refresh() {
    let wasEnabled = isEnabled
    status = service.status
    failure = nil
    // Returning from Settings must not reopen it or discard unfinished steps.
    if isEnabled != wasEnabled { showingSettingsGuide = false }
  }

  public func openSettings() {
    showingSettingsGuide = true
    service.openSettings()
  }

  public func setEnabled(_ enabled: Bool) {
    // Settings may have changed since the panel became key.
    refresh()
    guard enabled != isEnabled || status == .requiresApproval else { return }

    do {
      if enabled {
        try service.register()
      } else {
        try service.unregister()
      }
    } catch {
      failure = .rejected(error.localizedDescription)
    }
    // Even a thrown registration can leave a pending approval. Always show
    // the effective system state, including changes made by another process.
    status = service.status
    guard isEnabled != enabled else {
      failure = nil
      showingSettingsGuide = false
      return
    }
    failure = status == .requiresApproval ? nil : (failure ?? .unchanged)
    openSettings()
  }
}
