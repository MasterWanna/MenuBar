import Foundation
import Testing

@testable import MenuBarCore

@Test func mainStaysOnlineWithoutAnAXSlotAndCanReturnBetweenNeighbors() {
  let main = SystemItem.control
  let a = Item(id: "a", name: "A")
  let b = Item(id: "b", name: "B")
  var layout = Layout()
  layout.update([a, b, .control])
  layout.move(main, to: .hidden)
  #expect(layout.controlVisible)
  layout.move("b", to: .popover)
  layout.move(main, to: .popover, at: .before("b"))
  layout.update([a, b])
  #expect(layout.items(in: .popover) == [.control, b])
  #expect(!layout.controlVisible)
  #expect(layout.concealedIDs == ["b"])
  layout.move(main, to: .popover, at: .after("b"))
  #expect(layout.items(in: .popover) == [b, .control])
  layout.move("b", to: .visible)
  #expect(layout.concealedIDs.isEmpty)
  layout.move(main, to: .visible, at: .before("b"))
  #expect(layout.controlVisible)
  let visible = layout.items(in: .visible).map(\.id)
  #expect(visible == ["a", main, "b"])
  #expect(Arrangement.controlMove(from: ["a", "b"], to: visible) == Drag(main, "b", before: true))
  #expect(Arrangement.controlMove(from: ["a"], to: ["a", main]) == Drag(main, "a", before: false))
  #expect(Arrangement.controlMove(from: visible, to: ["a", "b"]) == nil)
}

@Test func shortcutUnlocksHiddenControlAcrossLaunchesAndClearingRescuesIt() throws {
  let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent().appending(path: ".build/tests/\(UUID().uuidString)")
  let file = directory.appending(path: "layout.json")
  defer { try? FileManager.default.removeItem(at: directory) }
  let shortcut = try #require(Shortcut(keyCode: 46, modifiers: [.command, .option], keyName: "M"))
  #expect(shortcut.display == "⌥⌘M")
  var layout = Layout()
  layout.update([.control])
  layout.setShortcut(shortcut)
  layout.move(SystemItem.control, to: .hidden)
  #expect(!layout.controlVisible && layout.concealedIDs.isEmpty)
  try layout.save(to: file)
  var loaded = try Layout(contentsOf: file)
  loaded.update([])
  #expect(loaded.shortcut == shortcut)
  #expect(loaded.items(in: .hidden) == [.control])
  let changed = loaded.setShortcut(nil)
  #expect(changed)
  let changedAgain = loaded.setShortcut(nil)
  #expect(!changedAgain)
  #expect(loaded.items(in: .popover) == [.control])
  loaded.move(SystemItem.control, to: .hidden)
  #expect(loaded.group(of: SystemItem.control) == .popover)
  try loaded.save(to: file)
  #expect(try Layout(contentsOf: file) == loaded)
  try Data(#"{"version":1,"slots":[{"id":"MenuBar.main","group":"hidden"}]}"#.utf8).write(to: file)
  let legacy = try Layout(contentsOf: file)
  #expect(legacy.shortcut == nil)
  #expect(legacy.items(in: .popover) == [.control])
}

@Test func invalidCombinationsDoNotUnlockTheThirdRow() throws {
  #expect(Shortcut(keyCode: 0, modifiers: [], keyName: "A") == nil)
  for code: UInt16 in [53, 54, 56, 59, 63, 128] {
    #expect(Shortcut(keyCode: code, modifiers: .control, keyName: "Key") == nil)
  }
  for flags: Shortcut.Modifiers in [.command, .control, .option, .shift] {
    let key = try #require(Shortcut(keyCode: 0, modifiers: flags, keyName: "A"))
    #expect(try JSONDecoder().decode(Shortcut.self, from: JSONEncoder().encode(key)) == key)
  }
  let invalid = Data(#"{"keyCode":0,"modifiers":16,"keyName":"A"}"#.utf8)
  #expect(throws: DecodingError.self) { try JSONDecoder().decode(Shortcut.self, from: invalid) }
}

@Test func blankMenuBarExcludesTitlesNotchButtonsAndCommandClicks() {
  let bar = CGRect(x: -1200, y: -40, width: 1200, height: 32)
  func slot(_ x: CGFloat, _ width: CGFloat) -> CGRect {
    CGRect(x: x, y: -36, width: width, height: 24)
  }
  let region = MenuBarHitTest(
    bar: bar, notch: slot(-660, 120),
    titles: [slot(-1200, 45), slot(-1150, 220)],
    statusItems: [slot(-315, 20), slot(-205, 90), slot(-80, 80)],
    control: slot(-115, 35))
  func hit(_ x: CGFloat) -> MenuBarHitTest.Hit { region.hit(at: CGPoint(x: x, y: -22)) }
  #expect(hit(-1190) == .occupied)
  #expect(hit(-1152) == .occupied)
  #expect(hit(-1100) == .occupied)
  #expect(hit(-930) == .blank)
  #expect(hit(-600) == .outside)
  #expect(hit(-305) == .occupied)
  #expect(hit(-286) == .blank)
  #expect(hit(-205) == .occupied)
  #expect(hit(-100) == .control)
  #expect(hit(-10) == .occupied)
  #expect(hit(0) == .outside)
  #expect(region.hit(at: CGPoint(x: -1000, y: -40)) == .occupied)
  #expect(region.hit(at: CGPoint(x: -812, y: -8)) == .outside)
  #expect(region.hit(at: CGPoint(x: -812, y: -16), command: true) == .outside)
  let unreadable = MenuBarHitTest(bar: bar, titles: [], statusItems: [])
  #expect(unreadable.hit(at: CGPoint(x: -900, y: -16)) == .occupied)
}
