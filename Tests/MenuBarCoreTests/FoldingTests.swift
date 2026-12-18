import Foundation
import Testing

@testable import MenuBarCore

@Test func cleanLegacySlotsOnDiskWithoutLosingOrdinaryGroups() throws {
  let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().appending(path: ".build/tests/\(UUID().uuidString)")
  try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: dir) }
  let url = dir.appending(path: "layout.json")
  let support = "com.apple.accessibility.AXVisualSupportAgent/status#0"
  let bad = [
    "com.apple.accessibility.AXVisualSupportAgent/live-activity-pill-UUID#0",
    "com.apple.MenuBarAgent/av-module-pill-UUID#0",
    "com.apple.MenuBarAgent/live-activity-pill-session#0",
    "com.apple.MenuBarAgent/menu-bar-overflow-indicator-expanded#0",
    "com.apple.MenuBarAgent/com.apple.menuextra.clock#0",
    "com.apple.MenuBarAgent/com.apple.menuextra.controlcenter#0",
  ]
  let drive = "com.microsoft.OneDrive-mac/OneDrive — Personal"
  var slots = bad.map { ["id": $0, "group": "hidden"] }
  slots += [
    ["id": support, "group": "hidden"],
    ["id": "stats#0", "group": "visible"], ["id": drive + "\nReady#0", "group": "popover"],
    ["id": "sleeping", "group": "hidden"], ["id": "stats#1", "group": "visible"],
  ]
  try JSONSerialization.data(withJSONObject: ["version": 1, "slots": slots]).write(to: url)
  var layout = try Layout(contentsOf: url, saveMigration: true)
  let clean = try String(contentsOf: url, encoding: .utf8)
  #expect(clean.contains("AXVisualSupportAgent") && !clean.contains("pill-"))
  #expect(try Layout(contentsOf: url).group(of: support) == .hidden)
  #expect(layout.group(of: "sleeping") == .hidden)
  #expect(layout.group(of: drive + "#0") == .popover)
  layout.update(
    (bad + [support, "stats#1", "stats#0", drive + "#0"]).map { Item(id: $0, name: "icon") })
  #expect(bad.allSatisfy { layout.group(of: $0) == nil })
  #expect(layout.items(in: .visible).map(\.id) == ["stats#0", "stats#1"])
  #expect(layout.concealedIDs == [drive + "#0", support])
  #expect(
    SystemItem.isFixed(
      owner: "com.apple.MenuBarAgent", identifier: "av-module-pill-A", isSelf: false))
  #expect(!SystemItem.isTransient(owner: "com.apple.TextInputMenuAgent", identifier: "status"))
}
