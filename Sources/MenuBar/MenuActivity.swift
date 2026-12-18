import AppKit

/// Observe only window metadata while an original app's status item is open.
/// Status menus and custom popovers do not consistently post the same AX events.
@MainActor
struct MenuActivity {
  let pid: pid_t
  private let baseline: Set<CGWindowID>
  private let process: NSRunningApplication?

  init(pid: pid_t) {
    self.pid = pid
    process = NSRunningApplication(processIdentifier: pid)
    baseline = Self.windows(pid)
  }

  private static func windows(_ pid: pid_t) -> Set<CGWindowID> {
    let entries =
      CGWindowListCopyWindowInfo(
        [.optionOnScreenOnly, .excludeDesktopElements],
        kCGNullWindowID) as? [[String: Any]] ?? []
    return Set(
      entries.compactMap { entry -> CGWindowID? in
        guard entry[kCGWindowOwnerPID as String] as? pid_t == pid,
          let layer = entry[kCGWindowLayer as String] as? Int, layer >= 0,
          let size = entry[kCGWindowBounds as String] as? [String: CGFloat],
          let width = size["Width"], let height = size["Height"], width > 12, height > 12,
          layer > 0 || (size["Y"] ?? .infinity) < 90
        else { return nil }
        return entry[kCGWindowNumber as String] as? CGWindowID
      })
  }

  func waitForClose(id: String, accessibility: Accessibility) async {
    var seen = false
    var absent = 0
    while !Task.isCancelled && process?.isTerminated == false {
      let windowVisible = !Self.windows(pid).isSubset(of: baseline)
      let menuVisible = windowVisible ? true : await accessibility.hasOpenMenu(id, pid: pid)
      if !menuVisible {
        absent += 1
        // Allow for submenus replacing each other. Some hosted controls
        // present no observable window; give those a longer grace period.
        if absent >= (seen ? 3 : 36) { return }
      } else {
        seen = true
        absent = 0
      }
      do { try await Task.sleep(for: .milliseconds(140)) } catch { return }
    }
  }
}
