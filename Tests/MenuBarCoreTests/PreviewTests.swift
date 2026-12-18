import Foundation
import Testing

@testable import MenuBarCore

@Test func mainCanSwapInBothDirectionsAndEnterPopover() {
  var layout = Layout()
  let main = SystemItem.control
  let button = Item(
    id: main, name: "MenuBar",
    isFixed: SystemItem.isFixed(owner: "app", identifier: main, isSelf: true))
  let a = Item(id: "a", name: "A")
  let b = Item(id: "b", name: "B")
  layout.update([a, button, b])
  layout.move(main, to: .visible, at: .before(a.id))
  #expect(layout.items(in: .visible).map(\.id) == [main, "a", "b"])
  #expect(
    Arrangement.reorder(current: ["a", main, "b"], target: [main, "a", "b"], fixed: [])
      == Drag(main, "a", before: true))
  layout.move(main, to: .visible, at: .after("b"))
  #expect(layout.items(in: .visible).map(\.id) == ["a", "b", main])
  #expect(
    Arrangement.reorder(current: ["a", main, "b"], target: ["a", "b", main], fixed: [])
      == Drag(main, "b", before: false))
  layout.move(main, to: .popover)
  layout.move(main, to: .hidden)
  #expect(layout.group(of: main) == .popover)
  #expect(SystemItem.isFixed(owner: "app", identifier: "MenuBar.divider.0", isSelf: true))
}

@Test func reservedItemsAreNotPresentedOrMovable() {
  var layout = Layout()
  let reserved = ["com.apple.menuextra.clock", "com.apple.menuextra.controlcenter"].map {
    Item(
      id: $0, name: $0,
      isReserved: SystemItem.isReserved(owner: "com.apple.MenuBarAgent", identifier: $0))
  }
  #expect(reserved.allSatisfy { $0.isFixed && $0.isReserved })
  layout.update(reserved + [Item(id: "thirdParty", name: "Clock")])
  for item in reserved { layout.move(item.id, to: .popover) }
  #expect(layout.items(in: .visible).map(\.id) == ["thirdParty"])
  #expect(layout.items(in: .popover).isEmpty)
  #expect(layout.items(in: .hidden).isEmpty)
  #expect(SystemItem.isReserved(owner: "com.apple.ControlCenter", identifier: "", label: "控制中心"))
  #expect(!SystemItem.isReserved(owner: "com.example.clock", identifier: "Clock"))
  #expect(
    !SystemItem.isReserved(owner: "com.apple.ControlCenter", identifier: "com.apple.menuextra.wifi")
  )
}

@Test func variableWidthsShareCentersGapsAndScrolledCoordinates() {
  let metrics = PreviewMetrics(widths: [24, 120, 36])
  #expect(metrics.index(x: -1) == 0)
  #expect(metrics.index(x: 23.9) == 0)
  #expect(metrics.index(x: 24) == 1)
  #expect(metrics.index(x: 101.9) == 1)
  #expect(metrics.index(x: 102) == 2)
  #expect(metrics.index(x: 186) == 3)
  #expect(metrics.index(x: 30, scrollOffset: 72) == 2)
  #expect(metrics.index(x: 900) == 3)
  #expect((0...3).map { metrics.line(at: $0) } == [9, 39, 165, 207])
  for i in 0...3 { #expect(metrics.index(x: metrics.line(at: i)) == i) }
  let empty = PreviewMetrics(widths: [])
  #expect(empty.line(at: 0) == 9)
  #expect(empty.index(x: 300) == 0)
}

@Test func naturalAspectRatioAndStripFit() {
  #expect(PreviewMetrics.width(for: CGSize(width: 192, height: 48)) == 96)
  #expect(PreviewMetrics.width(for: CGSize(width: 24, height: 48)) == 24)
  #expect(PreviewMetrics.width(for: CGSize(width: 800, height: 48)) == 150)
  #expect(PreviewMetrics.stripWidth([24, 120, 36]) == 260)
  #expect(PreviewMetrics.stripWidth([]) == 210)
}

@Test func sameRowDropResolvesAfterRemovingSource() {
  var layout = Layout()
  let main = SystemItem.control
  layout.update(["a", "b", main, "d"].map { Item(id: $0, name: $0) })
  layout.move("d", to: .popover)
  func drop(_ source: String, _ slot: Int, into group: Group = .visible) {
    let anchor = layout.insertion(for: source, in: group, slot: slot)
    #expect(anchor != .before(source))
    layout.move(source, to: group, at: anchor)
  }
  drop(main, 2)
  drop(main, 3)
  #expect(layout.items(in: .visible).map(\.id) == ["a", "b", main])
  drop(main, 1)
  #expect(layout.items(in: .visible).map(\.id) == ["a", main, "b"])
  drop(main, 3)
  #expect(layout.items(in: .visible).map(\.id) == ["a", "b", main])
  drop(main, 0)
  #expect(layout.items(in: .visible).map(\.id) == [main, "a", "b"])
  drop("d", 1)
  #expect(layout.items(in: .visible).map(\.id) == [main, "d", "a", "b"])
  drop(main, 0, into: .hidden)
  #expect(layout.group(of: main) == .visible)
}

@Test func localArtworkOnlyReloadsOnMissProcessChangeOrExplicitInvalidation() {
  var cache = IconCache<Int>()
  var loads = 0
  func image(_ source: IconSource) -> Int {
    loads += 1
    return loads
  }
  let first = IconSource.resolve(id: "test/a", pid: 88)
  let other = IconSource.resolve(id: "test/b", pid: 88)
  let sources = ["a": first, "b": other]
  #expect(first == .application(88))
  let original = cache.images(for: sources, reload: false, load: image)
  #expect(loads == 1)
  for _ in 0..<20 {
    let current = cache.images(for: sources, reload: false, load: image)
    #expect(current == original)
  }
  #expect(loads == 1)
  _ = cache.images(for: sources, reload: true, load: image)
  #expect(loads == 2)
  _ = cache.images(for: ["a": .application(89)], reload: false, load: image)
  #expect(loads == 3)
  _ = cache.images(for: sources, reload: false, load: image)
  #expect(loads == 4)
  #expect(IconSource.resolve(id: SystemItem.control, pid: 42) == .symbol("rectangle.3.group"))
  #expect(
    IconSource.resolve(id: "com.apple.MenuBarAgent/com.apple.menuextra.wifi#0", pid: 42)
      == .symbol("wifi"))
}
