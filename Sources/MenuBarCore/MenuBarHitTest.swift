import CoreGraphics

/// Screen, notch and occupied slots all use the top-left AX coordinate system.
/// A title or status slot owns the full height of the bar, including its padding.
public struct MenuBarHitTest: Sendable {
  public enum Hit: Equatable, Sendable { case blank, control, occupied, outside }

  public let bar: CGRect
  public let notch: CGRect?
  public let titles: [CGRect]
  public let statusItems: [CGRect]
  public let control: CGRect?

  public init(
    bar: CGRect, notch: CGRect? = nil, titles: [CGRect], statusItems: [CGRect],
    control: CGRect? = nil
  ) {
    self.bar = bar
    self.notch = notch
    self.titles = titles
    self.statusItems = statusItems
    self.control = control
  }

  public func hit(at point: CGPoint, command: Bool = false) -> Hit {
    guard !command, bar.contains(point), notch?.contains(point) != true else { return .outside }
    func covers(_ rect: CGRect) -> Bool {
      rect.intersects(bar) && rect.minX <= point.x && point.x < rect.maxX
    }
    if let control, covers(control) { return .control }
    guard !titles.isEmpty, !titles.contains(where: covers), !statusItems.contains(where: covers)
    else { return .occupied }
    // Skip small gaps between the front application's menu titles as well.
    let menuEnd = titles.filter { $0.intersects(bar) }.map(\.maxX).max()
    guard let menuEnd, point.x >= menuEnd else { return .occupied }
    return .blank
  }
}
