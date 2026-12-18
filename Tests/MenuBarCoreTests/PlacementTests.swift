import CoreGraphics
import Testing

@testable import MenuBarCore

private let primary = Display(
  frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
  visibleFrame: CGRect(x: 0, y: 60, width: 1440, height: 868 - 60), safeTop: 38)
private let left = Display(
  frame: CGRect(x: -1920, y: -200, width: 1920, height: 1080),
  visibleFrame: CGRect(x: -1870, y: -200, width: 1870, height: 1056))
private let above = Display(
  frame: CGRect(x: 300, y: 900, width: 1280, height: 780),
  visibleFrame: CGRect(x: 300, y: 900, width: 1280, height: 780))

private func popup(_ x: CGFloat, _ y: CGFloat, button: CGRect? = nil, width: CGFloat = 240) throws
  -> CGRect
{
  try #require(
    Display.popup(
      at: CGPoint(x: x, y: y), button: button,
      displays: [primary, left, above], menuHeight: 24, size: CGSize(width: width, height: 50)))
}

@Test func centersUnderClickAndClearsNotch() throws {
  let rect = try popup(730, 890)
  #expect(rect.midX == 730)
  #expect(rect.maxY == 857)
  #expect(try popup(1, 895).minX == 8)
  #expect(try popup(1439, 896).maxX == 1432)
  #expect(try popup(900, 885, button: CGRect(x: 880, y: 852, width: 30, height: 48)).maxY == 847)
}

@Test func handlesDisplaysWithDifferentOriginsAndStaleButtonFrame() throws {
  let stale = CGRect(x: 1100, y: 869, width: 28, height: 31)
  let secondary = try popup(-1900, 874, button: stale)
  #expect(secondary.minX == -1862)
  #expect(secondary.maxY == 851)
  #expect(try popup(-1, 870).maxX == -8)
  let upper = try popup(650, 1674)
  #expect(upper.midX == 650)
  #expect(upper.maxY == 1651)
  #expect(try popup(-2500, 0, button: stale).midX == stale.midX)
}

@Test func wideStripAndMissingScreen() throws {
  let full = try popup(850, 1675, width: 8000)
  #expect(full.width == 1264)
  #expect(full.minX == 308)
  #expect(
    Display.popup(at: .zero, button: nil, displays: [], menuHeight: 24, size: full.size) == nil)
  #expect(Display.quartzRect(above.frame, primaryTop: 900).minY == -780)
  #expect(Display.quartzRect(left.frame, primaryTop: 900).minY == 20)
}
