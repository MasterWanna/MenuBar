import Foundation

public enum SystemItem {
  public static let control = "MenuBar.main"
  public static let visualSupport = "com.apple.accessibility.AXVisualSupportAgent/status#0"
  private static let hosts = [
    "com.apple.menubaragent", "com.apple.controlcenter", "com.apple.systemuiserver",
  ]

  // A system agent can also host an ordinary, unlabelled status item.
  // Filter the individual capsule or overflow button, never its entire process.
  public static func isTransient(owner _: String, identifier: String) -> Bool {
    let key = identifier.lowercased()
    return ["av-module-pill-", "live-activity-pill-", "menu-bar-overflow-indicator"]
      .contains(where: key.hasPrefix)
  }

  /// OneDrive appends a changing sync message after its account name.
  public static func stableIdentifier(owner: String, identifier: String) -> String {
    guard owner == "com.microsoft.OneDrive-mac" else { return identifier }
    return String(identifier.prefix { !$0.isNewline }).trimmingCharacters(in: .whitespaces)
  }

  public static func persistentID(_ id: String) -> String? {
    guard let split = id.firstIndex(of: "/"), let suffix = id.lastIndex(of: "#"),
      split < suffix
    else { return id }
    let owner = String(id[..<split])
    let key = String(id[id.index(after: split)..<suffix])
    guard !isTransient(owner: owner, identifier: key),
      !isReserved(owner: owner, identifier: key)
    else { return nil }
    return owner + "/" + stableIdentifier(owner: owner, identifier: key) + id[suffix...]
  }

  public static func isReserved(owner: String, identifier: String, label: String = "") -> Bool {
    let bundle = owner.lowercased()
    if ["com.apple.menuextra.clock", "com.apple.menuextra.controlcenter"].contains(bundle) {
      return true
    }
    guard hosts.contains(bundle) else { return false }
    let key = identifier.lowercased().replacingOccurrences(of: " ", with: "")
    if ["controlcenter", "clock", "com.apple.menuextra.clock", "com.apple.menuextra.controlcenter"]
      .contains(key)
    {
      return true
    }
    return key.isEmpty && ["时钟", "控制中心", "clock", "control center"].contains(label.lowercased())
  }

  public static func isFixed(owner: String, identifier: String, isSelf: Bool) -> Bool {
    if isSelf { return identifier != control }
    if isTransient(owner: owner, identifier: identifier) { return true }
    if isReserved(owner: owner, identifier: identifier) { return true }
    let host = owner.lowercased()
    guard
      hosts.contains(host)
    else { return false }
    let key = identifier.lowercased()
    // An unidentified system slot may be a clock, privacy indicator or overflow button.
    return !key.hasPrefix("com.apple.menuextra.")
      || [
        "clock", "controlcenter", "siri", "spotlight", "screenrecording", "privacy", "overflow",
        "notificationcenter",
      ]
      .contains(where: key.contains)
  }
}

public struct Drag: Equatable, Sendable {
  public let source: String
  public let anchor: String
  public let before: Bool

  public init(_ source: String, _ anchor: String, before: Bool) {
    self.source = source
    self.anchor = anchor
    self.before = before
  }
}

/// Work from a fresh AX snapshot after every drag. No screen coordinates survive a reflow.
public enum Arrangement {
  /// A panel drop of the main button is a single move relative to its new
  /// neighbour. The ordering of unrelated system overflow slots can change.
  public static func controlMove(from original: [String], to desired: [String]) -> Drag? {
    visibleMove(SystemItem.control, from: original, to: desired)
  }

  public static func visibleMove(_ main: String, from original: [String], to desired: [String])
    -> Drag?
  {
    guard let new = desired.firstIndex(of: main) else { return nil }
    let old = original.firstIndex(of: main) ?? desired.count
    guard old != new else { return nil }
    if new < old, new + 1 < desired.count {
      return Drag(main, desired[new + 1], before: true)
    }
    guard new > 0 else { return nil }
    return Drag(main, desired[new - 1], before: false)
  }

  public static func hasLanded(_ move: Drag, in order: [String]) -> Bool {
    guard let source = order.firstIndex(of: move.source),
      let anchor = order.firstIndex(of: move.anchor)
    else { return false }
    return move.before ? source + 1 == anchor : anchor + 1 == source
  }

  /// Pinned items may be used as anchors but can never become drag sources.
  public static func reorder(current: [String], target: [String], fixed: Set<String>) -> Drag? {
    let common = Set(current).intersection(target)
    let actual = current.filter(common.contains)
    let desired = target.filter(common.contains)
    // In a two-item swap prefer moving our own button over a third-party item.
    let main = SystemItem.control
    if actual != desired, !fixed.contains(main), desired.contains(main),
      actual.filter({ $0 != main }) == desired.filter({ $0 != main })
    {
      return controlMove(from: actual, to: desired)
    }
    // A single item moved to the right should not drag all its neighbours left.
    if let first = actual.indices.first(where: { actual[$0] != desired[$0] }) {
      let source = actual[first]
      if !fixed.contains(source), let end = desired.firstIndex(of: source), end > first,
        actual.filter({ $0 != source }) == desired.filter({ $0 != source })
      {
        return Drag(source, desired[end - 1], before: false)
      }
    }
    for (here, wanted) in zip(actual, desired) where here != wanted {
      if !fixed.contains(wanted) { return Drag(wanted, here, before: true) }
      if !fixed.contains(here) { return Drag(here, wanted, before: false) }
      return nil
    }
    return nil
  }
}
