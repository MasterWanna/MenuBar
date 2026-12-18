import AppKit
import ApplicationServices
import MenuBarCore

struct ApplicationInfo: Sendable {
  let bundle: String
  let name: String
}

struct StatusIcon: Identifiable, Sendable {
  let item: Item
  let pid: pid_t
  let frame: CGRect
  let folded: Bool
  let bundle: String
  var id: String { item.id }
}

struct BarSnapshot: Sendable {
  var icons: [StatusIcon] = []
  var overflow: CGRect?
  var expanded = false
  var bar: CGRect = .zero

  var managed: [StatusIcon] { icons.filter { !$0.item.isReserved } }
  var controlFolded: Bool { icons.contains { $0.id == SystemItem.control && $0.folded } }

  func rectangle(_ id: String) -> CGRect? {
    return icons.first { $0.id == id && !$0.folded }?.frame
  }
}

/// Keep synchronous AX messaging and long-running menu tracking off the AppKit thread.
/// AX objects stay on this actor. Only value snapshots cross back into the UI.
actor Accessibility {
  private struct Target {
    let pid: pid_t
    let element: AXUIElement
    let container: AXUIElement
  }

  private var targets: [String: Target] = [:]
  private var overflowButton: AXUIElement?
  private let ownPID = ProcessInfo.processInfo.processIdentifier

  private func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
    var result: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else {
      return nil
    }
    return result as? T
  }

  private func children(_ element: AXUIElement) -> [AXUIElement] {
    attribute(element, kAXChildrenAttribute) ?? []
  }

  private func bounds(_ element: AXUIElement) -> CGRect? {
    guard let value: AXValue = attribute(element, "AXFrame") else { return nil }
    var frame = CGRect.zero
    guard AXValueGetValue(value, .cgRect, &frame), !frame.isEmpty, !frame.isInfinite else {
      return nil
    }
    return frame
  }

  private func content(of node: AXUIElement, depth: Int = 0) -> AXUIElement? {
    let role: String? = attribute(node, kAXRoleAttribute)
    if role == kAXButtonRole || role == kAXMenuBarItemRole { return node }
    guard depth < 4 else { return nil }
    for child in children(node) {
      if let match = content(of: child, depth: depth + 1) { return match }
    }
    return nil
  }

  private func statusBar(agentPID: pid_t, screen: CGRect, requireIntersection: Bool = false)
    -> ([AXUIElement], CGRect)?
  {
    let agent = AXUIElementCreateApplication(agentPID)
    AXUIElementSetMessagingTimeout(agent, 0.35)
    guard let windows: [AXUIElement] = attribute(agent, kAXWindowsAttribute) else { return nil }
    // The agent can expose an empty overlay on top of the actual menu bar.
    let bars = windows.compactMap { window -> ([AXUIElement], CGRect, Int)? in
      guard let rect = bounds(window), rect.height <= 80, rect.width > 200,
        !requireIntersection || rect.intersects(screen)
      else { return nil }
      let slots = children(window)
      guard !slots.isEmpty else { return nil }
      // Mirrored bars can have identical bounds and slot counts but no hosted buttons.
      let hosted =
        windows.count == 1
        ? 0
        : slots.filter { slot in
          children(slot).contains { (attribute($0, kAXRoleAttribute) as String?) == kAXButtonRole }
        }.count
      return (slots, rect, hosted)
    }
    guard
      let (slots, bar, _) = bars.max(by: {
        if ($0.2 == 0) != ($1.2 == 0) { return $0.2 == 0 }
        let lhs = $0.1.intersection(screen).width
        let rhs = $1.1.intersection(screen).width
        return lhs == rhs ? $0.2 < $1.2 : lhs < rhs
      })
    else { return nil }
    return (slots, bar)
  }

  private func overflowIndicator(in slots: [AXUIElement]) -> AXUIElement? {
    slots.first {
      let id: String? = attribute($0, kAXIdentifierAttribute)
      return id == "menu-bar-overflow-indicator" || id == "menu-bar-overflow-indicator-expanded"
    }
  }

  private func folded(_ frame: CGRect, behind overflow: CGRect?) -> Bool {
    guard let overflow else { return false }
    return abs(frame.maxX - overflow.maxX) < 3 || overflow.contains(frame.center)
  }

  /// A live hit test must include unrecognized and reserved slots, without
  /// replacing the AX targets used for arranging or pressing managed icons.
  func hit(at point: CGPoint, bar: CGRect, notch: CGRect?, ownerPID: pid_t, agentPID: pid_t)
    -> MenuBarHitTest.Hit
  {
    let owner = AXUIElementCreateApplication(ownerPID)
    AXUIElementSetMessagingTimeout(owner, 0.25)
    guard let menu: AXUIElement = attribute(owner, kAXMenuBarAttribute),
      let menuFrame = bounds(menu),
      let (slots, frame) = statusBar(agentPID: agentPID, screen: bar, requireIntersection: true),
      frame.contains(point)
    else { return .occupied }

    // AX can report only the active display's copy of the app menu.
    let titles = children(menu).compactMap(bounds).map { rect in
      rect.offsetBy(dx: bar.minX - menuFrame.minX, dy: bar.minY - menuFrame.minY)
    }
    var control: CGRect?
    var occupied: [CGRect] = []
    let indicator = overflowIndicator(in: slots)
    let collapsed = indicator.flatMap { element -> CGRect? in
      let id: String? = attribute(element, kAXIdentifierAttribute)
      return id == "menu-bar-overflow-indicator" ? bounds(element) : nil
    }
    // Hidden AX slots share the arrow's right edge and can extend well into
    // empty space. Only the arrow itself is a live click target there.
    if let collapsed { occupied.append(collapsed) }
    for slot in slots {
      guard let rect = bounds(slot), rect.minX <= point.x, point.x < rect.maxX,
        !folded(rect, behind: collapsed)
      else { continue }
      var pid: pid_t = 0
      if let button = content(of: slot), AXUIElementGetPid(button, &pid) == .success, pid == ownPID,
        let key: String = attribute(button, kAXIdentifierAttribute)
      {
        if key == SystemItem.control {
          control = rect
          continue
        }
      }
      occupied.append(rect)
    }
    return MenuBarHitTest(
      bar: bar, notch: notch, titles: titles, statusItems: occupied,
      control: control
    ).hit(at: point)
  }

  func read(agentPID: pid_t, applications: [pid_t: ApplicationInfo], screen: CGRect) -> BarSnapshot?
  {
    guard let (slots, bar) = statusBar(agentPID: agentPID, screen: screen) else { return nil }
    overflowButton = overflowIndicator(in: slots)
    let expanded =
      overflowButton.map {
        (attribute($0, kAXIdentifierAttribute) as String?) == "menu-bar-overflow-indicator-expanded"
      } ?? false
    let overflow = expanded ? nil : overflowButton.flatMap(bounds)
    var snapshot = BarSnapshot(overflow: overflow, expanded: expanded, bar: bar)
    var next: [String: Target] = [:]

    for slot in slots {
      guard let frame = bounds(slot), let button = content(of: slot) else { continue }
      var pid: pid_t = 0
      guard AXUIElementGetPid(button, &pid) == .success, let app = applications[pid] else {
        continue
      }
      let raw: String = attribute(button, kAXIdentifierAttribute) ?? ""
      let containerID: String = attribute(slot, kAXIdentifierAttribute) ?? ""
      guard !SystemItem.isTransient(owner: app.bundle, identifier: raw),
        !SystemItem.isTransient(owner: app.bundle, identifier: containerID)
      else { continue }
      let key = SystemItem.stableIdentifier(owner: app.bundle, identifier: raw)
      let owned = pid == ownPID
      if owned && key != SystemItem.control { continue }
      let fixed = SystemItem.isFixed(owner: app.bundle, identifier: key, isSelf: owned)
      let prefix = app.bundle + "/" + (key.isEmpty ? "status" : key) + "#"
      let previous = targets.first { id, old in
        id.hasPrefix(prefix) && old.pid == pid && CFEqual(old.element, button)
      }
      var index = 0
      while next[prefix + String(index)] != nil { index += 1 }
      let id = owned ? SystemItem.control : previous?.key ?? prefix + String(index)
      guard next[id] == nil else { continue }
      let systemName: String? =
        key.hasPrefix("com.apple.menuextra.") || (fixed && key.isEmpty)
        ? attribute(button, kAXDescriptionAttribute) : nil
      let reserved = SystemItem.isReserved(
        owner: app.bundle, identifier: key, label: systemName ?? "")
      let name = owned ? "MenuBar" : (systemName.flatMap { $0.isEmpty ? nil : $0 } ?? app.name)
      let folded = folded(frame, behind: overflow)
      let icon = StatusIcon(
        item: Item(id: id, name: name, isFixed: fixed, isReserved: reserved), pid: pid,
        frame: frame, folded: folded, bundle: app.bundle
      )
      next[id] = Target(pid: pid, element: button, container: slot)
      snapshot.icons.append(icon)
    }
    guard !snapshot.icons.isEmpty else { return nil }
    // Collapsed slots share the same right edge. Preserve the agent's order for them.
    snapshot.icons.sort { lhs, rhs in
      if lhs.folded && rhs.folded { return false }
      if lhs.folded != rhs.folded { return lhs.folded }
      return lhs.frame.midX < rhs.frame.midX
    }
    targets = next
    return snapshot
  }

  func toggleOverflow() -> Bool {
    guard let overflowButton else { return false }
    return performPress(overflowButton)
  }

  func press(_ id: String, pid: pid_t) -> Bool {
    guard let target = targets[id], target.pid == pid, pid != ownPID else { return false }
    if performPress(target.element) { return true }
    return !CFEqual(target.element, target.container) && performPress(target.container)
  }

  func hasOpenMenu(_ id: String, pid: pid_t) -> Bool {
    guard let target = targets[id], target.pid == pid else { return false }
    AXUIElementSetMessagingTimeout(target.element, 0.12)
    return children(target.element).contains { child in
      (attribute(child, kAXRoleAttribute) as String?) == kAXMenuRole && bounds(child) != nil
    }
  }

  private func performPress(_ element: AXUIElement) -> Bool {
    AXUIElementSetMessagingTimeout(element, 0.65)
    let result = AXUIElementPerformAction(element, kAXPressAction as CFString)
    // AXPress can time out while the remote app runs its menu's tracking loop.
    // Retrying that press would immediately close the menu.
    return result == .success || result == .cannotComplete
  }
}

extension CGRect {
  var center: CGPoint { CGPoint(x: midX, y: midY) }
}
