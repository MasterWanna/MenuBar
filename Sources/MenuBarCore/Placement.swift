import CoreGraphics
import Foundation

/// All rectangles here use AppKit's global, bottom-left coordinate space.
public struct Display: Equatable, Sendable {
  public let frame: CGRect
  public let visibleFrame: CGRect
  public let safeTop: CGFloat

  public init(frame: CGRect, visibleFrame: CGRect, safeTop: CGFloat = 0) {
    self.frame = frame
    self.visibleFrame = visibleFrame
    self.safeTop = safeTop
  }

  public static func popup(
    at click: CGPoint, button: CGRect?, displays: [Display], menuHeight: CGFloat, size: CGSize
  ) -> CGRect? {
    let anchored = displays.first { screen in
      guard let button else { return false }
      return screen.frame.contains(CGPoint(x: button.midX, y: button.midY))
    }
    let clicked = displays.first { $0.frame.contains(click) }
    guard let display = clicked ?? anchored ?? displays.first else { return nil }
    let safe = display.visibleFrame.intersection(display.frame).insetBy(dx: 8, dy: 0)
    guard !safe.isNull, safe.width > 0 else { return nil }
    let icon = anchored == display ? button : nil
    let center = clicked != nil ? click.x : (icon?.midX ?? display.frame.midX)
    let barBottom = display.frame.maxY - max(display.safeTop, menuHeight)
    let top = min(safe.maxY, barBottom, icon?.minY ?? barBottom) - 5
    let width = min(size.width, safe.width)
    let height = min(size.height, top - safe.minY)
    guard width > 0, height > 0 else { return nil }
    let left = min(max(center - width / 2, safe.minX), safe.maxX - width)
    return CGRect(x: left, y: top - height, width: width, height: height)
  }

  /// AX uses top-left coordinates relative to the primary display.
  public static func quartzRect(_ rect: CGRect, primaryTop: CGFloat) -> CGRect {
    CGRect(x: rect.minX, y: primaryTop - rect.maxY, width: rect.width, height: rect.height)
  }
}
