import Foundation
import Testing

@testable import MenuBarCore

@Test func transitions() {
  var layout = Layout()
  layout.update([Item(id: "a", name: "A")])
  for group in [Group.popover, .hidden, .visible] {
    let changed = layout.move("a", to: group)
    #expect(changed)
    #expect(layout.items(in: group).map(\.id) == ["a"])
    #expect(Group.allCases.flatMap { layout.items(in: $0) }.count == 1)
  }
}

private let fixtures = ["a", "b", "c", "d"].map { Item(id: $0, name: $0.uppercased()) }

@Test func reorderingAndMovingBetweenGroups() {
  var layout = Layout()
  layout.update(fixtures)
  layout.move("c", to: .visible, at: .before("a"))
  layout.move("a", to: .visible, at: .after("b"))
  #expect(layout.items(in: .visible).map(\.id) == ["c", "b", "a", "d"])
  layout.move("d", to: .popover)
  layout.move("a", to: .popover, at: .before("d"))
  layout.move("c", to: .hidden)
  #expect(layout.items(in: .visible).map(\.id) == ["b"])
  #expect(layout.items(in: .popover).map(\.id) == ["a", "d"])
  #expect(layout.items(in: .hidden).map(\.id) == ["c"])
  layout.move("c", to: .popover, at: .after("a"))
  #expect(layout.items(in: .popover).map(\.id) == ["a", "c", "d"])
}

@Test func invalidOrProtectedMovesAreAtomic() {
  let locked = Item(id: "clock", name: "时钟", isFixed: true)
  var layout = Layout()
  layout.update(fixtures + [locked])
  layout.move("c", to: .hidden)
  let original = layout
  layout.move("clock", to: .popover)
  layout.move("clock", to: .visible, at: .before("b"))
  layout.move("a", to: .hidden, at: .before("a"))
  layout.move("a", to: .hidden, at: .after("b"))
  layout.move("a", to: .visible, at: .before("missing"))
  layout.move("unknown", to: .visible)
  #expect(layout == original)
}

@Test func incrementalUpdatesKeepDormantOrderAndRespectNewLocks() {
  var layout = Layout()
  layout.update(fixtures)
  layout.move("b", to: .popover)
  layout.move("c", to: .popover)
  layout.update([fixtures[2], fixtures[2]])
  #expect(layout.items(in: .popover).map(\.id) == ["c"])
  layout.move("b", to: .hidden)
  layout.update(fixtures.reversed())
  #expect(layout.items(in: .popover).map(\.id) == ["b", "c"])
  layout.update([Item(id: "b", name: "Protected", isFixed: true)])
  #expect(layout.group(of: "b") == .visible)
}

private func temporaryFile() -> URL {
  URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().appending(path: ".build/tests/\(UUID().uuidString)/layout.json")
}

@Test func visualSupportDefaultNeverOverridesASavedGroup() throws {
  let file = temporaryFile()
  defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
  let support = Item(id: SystemItem.visualSupport, name: "无障碍服务")
  let ordinary = Item(id: "other/status#0", name: "Other")
  var layout = Layout()
  layout.update([ordinary])
  #expect(layout.group(of: support.id) == nil)
  layout.update([ordinary, support])
  #expect(layout.items(in: .visible) == [ordinary])
  #expect(layout.items(in: .hidden) == [support])
  for group in [Group.visible, .popover, .hidden] {
    layout.move(support.id, to: group)
    try layout.save(to: file)
    layout = try Layout(contentsOf: file, saveMigration: true)
    layout.update([ordinary])
    layout.update([support, ordinary])
    #expect(layout.group(of: support.id) == group)
  }
}

@Test func savesAndRestoresAfterRelaunch() throws {
  let url = temporaryFile()
  defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
  var layout = try Layout(contentsOf: url)
  layout.update(fixtures)
  layout.move("a", to: .hidden)
  layout.move("c", to: .popover)
  layout.move("b", to: .popover, at: .before("c"))
  layout.update([fixtures[3]])
  try layout.save(to: url)
  var loaded = try Layout(contentsOf: url)
  #expect(loaded.items(in: .popover).isEmpty)
  loaded.update(fixtures.reversed())
  #expect(loaded.items(in: .hidden).map(\.id) == ["a"])
  #expect(loaded.items(in: .popover).map(\.id) == ["b", "c"])
  #expect(loaded.items(in: .visible).map(\.id) == ["d"])
  loaded.move("b", to: .hidden)
  try loaded.save(to: url)
  #expect(try Layout(contentsOf: url).group(of: "b") == .hidden)
}

@Test func rejectsCorruptOrUnsupportedConfiguration() throws {
  let url = temporaryFile()
  defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
  try Layout().save(to: url)
  for json in [
    "broken", #"{"version":2,"slots":[]}"#,
    #"{"version":1,"slots":[{"id":"a","group":"visible"},{"id":"a","group":"hidden"}]}"#,
  ] {
    try Data(json.utf8).write(to: url)
    #expect(throws: (any Error).self) { try Layout(contentsOf: url) }
  }
}

@Test func newAppsAppearAtTheirNativePosition() {
  var layout = Layout()
  layout.update([fixtures[0], fixtures[3]])
  layout.update(fixtures)
  #expect(layout.items(in: .visible) == fixtures)
  layout.move("d", to: .visible, at: .before("a"))
  layout.update(fixtures)
  #expect(layout.items(in: .visible).map(\.id) == ["d", "a", "b", "c"])
}
