import Foundation
import MenuBarCore
import MenuBarRuntime

@MainActor
private final class NativeVisibility: VisibilityToken {
  private let token: MBVisibilityToken

  init?(_ request: VisibilityRequest, completion: @escaping @Sendable (Bool) -> Void) {
    // MenuBarAgent uses numeric system items alongside its bundle allowlist.
    let items = (0...255).filter { !request.hiddenSystemItems.contains($0) }.map {
      NSNumber(value: $0)
    }
    guard
      let token = MBVisibilityToken.start(
        bundles: request.allowed.sorted(),
        systemItems: items, completion: completion)
    else { return nil }
    self.token = token
  }

  func invalidate() { token.invalidate() }
}

extension VisibilitySession {
  static func native() -> VisibilitySession {
    VisibilitySession { request, completion in NativeVisibility(request, completion: completion) }
  }
}
