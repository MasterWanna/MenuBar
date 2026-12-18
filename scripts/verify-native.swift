// Read-only AX acceptance check. Run on the desktop both while MenuBar is
// managing the bar and with --restored after quitting. Never infer success
// from an empty or inaccessible tree.
import AppKit
import Foundation

struct Document: Decodable {
  struct Slot: Decodable {
    let id: String
    let group: String
  }
  let slots: [Slot]
}

func fail(_ message: String) -> Never {
  FileHandle.standardError.write(Data((message + "\n").utf8))
  exit(1)
}

func attribute<T>(_ element: AXUIElement, _ key: String) -> T? {
  var value: CFTypeRef?
  guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else {
    return nil
  }
  return value as? T
}

func hostedButton(_ slot: AXUIElement, depth: Int = 0) -> AXUIElement? {
  let role: String? = attribute(slot, kAXRoleAttribute)
  if role == kAXButtonRole || role == kAXMenuBarItemRole { return slot }
  guard depth < 5 else { return nil }
  let children: [AXUIElement] = attribute(slot, kAXChildrenAttribute) ?? []
  for child in children {
    if let button = hostedButton(child, depth: depth + 1) { return button }
  }
  return nil
}

guard AXIsProcessTrusted() else { fail("无法验收，运行检查的终端需要辅助功能权限。") }
guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
  session["CGSSessionScreenIsLocked"] as? Bool != true
else { fail("无法验收，请先解锁桌面。") }
let restored = CommandLine.arguments.contains("--restored")
let file = URL.applicationSupportDirectory.appending(path: "MenuBar/layout.json")
let layout = try JSONDecoder().decode(Document.self, from: Data(contentsOf: file))
let running = NSWorkspace.shared.runningApplications
let live = Set(running.compactMap(\.bundleIdentifier))
let own = "local.wanna.MenuBar"
guard live.contains(own) != restored else { fail("MenuBar 运行状态与检查模式不匹配。") }
var visible: [String: Int] = [:]
var hidden: [String: Int] = [:]
for slot in layout.slots {
  guard let slash = slot.id.firstIndex(of: "/") else { continue }
  let bundle = String(slot.id[..<slash])
  guard live.contains(bundle), bundle != own, bundle != "com.apple.MenuBarAgent" else { continue }
  if slot.group == "visible" {
    visible[bundle, default: 0] += 1
  } else {
    hidden[bundle, default: 0] += 1
  }
}
for bundle in visible.keys {
  visible[bundle, default: 0] += hidden.removeValue(forKey: bundle) ?? 0
}
let visualSupport = "com.apple.accessibility.AXVisualSupportAgent"
let checkVisualSupport = CommandLine.arguments.contains("--visual-support")
if checkVisualSupport {
  guard live.contains(visualSupport), hidden[visualSupport] != nil else {
    fail("无障碍服务未运行，或其普通图标尚未移出常驻组。")
  }
}
guard !hidden.isEmpty else { fail("没有在线且应整组隐藏的应用，无法验证隐藏效果。") }
guard let agent = running.first(where: { $0.bundleIdentifier == "com.apple.MenuBarAgent" }),
  let windows: [AXUIElement] = attribute(
    AXUIElementCreateApplication(agent.processIdentifier), kAXWindowsAttribute)
else { fail("无法读取 MenuBarAgent。") }

var counts: [String: Int] = [:]
var arrows = 0
var dividers = 0
var observed = 0
for window in windows {
  var frame = CGRect.zero
  guard let bounds: AXValue = attribute(window, "AXFrame"),
    AXValueGetValue(bounds, .cgRect, &frame),
    !frame.isEmpty, frame.width > 200, frame.height <= 80,
    let slots: [AXUIElement] = attribute(window, kAXChildrenAttribute)
  else { continue }
  // A mirrored display may contain the same status items again. Check every
  // window for leaks, without counting duplicate displays as extra components.
  var local: [String: Int] = [:]
  for slot in slots {
    let button = hostedButton(slot)
    let buttonID: String = button.flatMap { attribute($0, kAXIdentifierAttribute) } ?? ""
    let slotID: String = attribute(slot, kAXIdentifierAttribute) ?? ""
    let keys = [buttonID, slotID]
    if keys.contains(where: { $0.hasPrefix("menu-bar-overflow-indicator") }) {
      arrows += 1
      continue
    }
    if keys.contains(where: { $0.hasPrefix("MenuBar.divider.") }) { dividers += 1 }
    if keys.contains(where: {
      $0.hasPrefix("live-activity-pill-") || $0.hasPrefix("av-module-pill-")
    }) {
      continue
    }
    guard let button else { continue }
    var pid: pid_t = 0
    guard AXUIElementGetPid(button, &pid) == .success,
      let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
    else { continue }
    observed += 1
    local[bundle, default: 0] += 1
  }
  counts.merge(local, uniquingKeysWith: max)
}
guard observed > 0 else { fail("没有可读取的托管槽位，无法验收。") }
if checkVisualSupport {
  print("AXVisualSupportAgent 普通槽位 \(counts[visualSupport, default: 0])")
}
let found = hidden.keys.reduce(0) { $0 + counts[$1, default: 0] }
let expected = hidden.values.reduce(0, +)
let visibleCount = visible.keys.reduce(0) { $0 + counts[$1, default: 0] }
print(
  "AX 托管项 \(observed)，常驻组 \(visibleCount)，待隐藏组命中 \(found)/\(expected)，溢出箭头 \(arrows)，分隔符 \(dividers)"
)
guard dividers == 0, visible.allSatisfy({ counts[$0.key, default: 0] >= $0.value }) else {
  fail("常驻组缺少组件或存在旧分隔符。")
}
if restored {
  guard hidden.allSatisfy({ counts[$0.key, default: 0] >= $0.value }) else { fail("退出后尚有图标未恢复。") }
} else {
  guard found == 0 else { fail("已隐藏的应用仍有槽位残留。") }
  if CommandLine.arguments.contains("--no-overflow") && arrows != 0 { fail("仍有系统溢出箭头。") }
}
