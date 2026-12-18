import Foundation
import Testing

@testable import MenuBarCore

@Test func restoreWithFixedAndDepartedItems() {
  let target = ["a", "clock", "b", "c", "quit"]
  #expect(
    Arrangement.reorder(current: ["a", "c", "clock", "b"], target: target, fixed: ["clock"])
      == Drag("c", "b", before: false))
  #expect(
    Arrangement.reorder(current: ["a", "clock", "c", "b"], target: target, fixed: ["clock"])
      == Drag("c", "b", before: false))
  #expect(
    Arrangement.reorder(current: ["a", "clock", "b", "c"], target: target, fixed: ["clock"]) == nil)
}

@Test func locksProtectedSystemItems() {
  #expect(SystemItem.isFixed(owner: "local.app", identifier: "x", isSelf: true))
  for key in ["", "com.apple.menuextra.clock", "com.apple.menuextra.controlcenter", "Siri"] {
    #expect(SystemItem.isFixed(owner: "com.apple.controlcenter", identifier: key, isSelf: false))
  }
  #expect(
    !SystemItem.isFixed(
      owner: "com.apple.controlcenter", identifier: "com.apple.menuextra.wifi", isSelf: false))
  #expect(!SystemItem.isFixed(owner: "org.test.clock", identifier: "clock", isSelf: false))
}

@Test func restoringOnlyTouchesItemsThatWereMoved() {
  let fixed: Set<String> = ["other", "clock"]
  let original = ["other", "test", "clock"]
  #expect(
    Arrangement.reorder(current: ["test", "other", "clock"], target: original, fixed: fixed)
      == Drag("test", "other", before: false))
  #expect(
    Arrangement.reorder(current: ["other", "clock", "test"], target: original, fixed: fixed)
      == Drag("test", "clock", before: true))
}

@Test func directControlDropUsesTheCrossedNeighbourEvenWhenOtherSlotsChanged() {
  let main = SystemItem.control
  let left = Arrangement.controlMove(from: ["a", "b", main], to: ["a", main, "b"])
  let right = Arrangement.controlMove(from: [main, "a", "b"], to: ["a", main, "b"])
  #expect(left == Drag(main, "b", before: true))
  #expect(right == Drag(main, "a", before: false))
  #expect(Arrangement.controlMove(from: ["a", main], to: ["a", main]) == nil)
  #expect(Arrangement.hasLanded(Drag(main, "b", before: true), in: ["new", "a", main, "b"]))
  #expect(!Arrangement.hasLanded(Drag(main, "b", before: true), in: [main, "a", "b"]))
}
