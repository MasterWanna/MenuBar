import Foundation

/// Locations are measured in points. The SwiftUI drop target lives inside the
/// scroll content, so its local location already includes the scroll offset.
public struct PreviewMetrics: Sendable {
  public static let height: CGFloat = 24
  public static let spacing: CGFloat = 6
  public static let padding: CGFloat = 12
  private let centers: [CGFloat]
  private let lines: [CGFloat]

  public static func width(for size: CGSize) -> CGFloat {
    guard size.height > 0 else { return height }
    return min(150, max(height, (height * size.width / size.height).rounded()))
  }

  public init(widths: [CGFloat]) {
    var x = Self.padding
    var centers = [CGFloat]()
    var lines: [CGFloat] = [x - Self.spacing / 2]
    for width in widths {
      centers.append(x + width / 2)
      x += width + Self.spacing
      lines.append(x - Self.spacing / 2)
    }
    self.centers = centers
    self.lines = lines
  }

  public func index(x: CGFloat, scrollOffset: CGFloat = 0) -> Int {
    centers.firstIndex { x + scrollOffset < $0 } ?? centers.count
  }

  public func line(at index: Int) -> CGFloat {
    lines[min(centers.count, max(0, index))]
  }

  public static func stripWidth(_ widths: [CGFloat]) -> CGFloat {
    guard !widths.isEmpty else { return 210 }
    return widths.reduce(0, +) + CGFloat(widths.count - 1) * spacing + 68
  }
}

/// Only local assets can enter this cache. An app restart changes the PID, while
/// switching groups, opening a window and reordering reuse the same artwork.
public enum IconSource: Hashable, Sendable {
  case symbol(String)
  case application(Int32)

  public static func resolve(id: String, pid: Int32) -> IconSource {
    if id == SystemItem.control { return .symbol("rectangle.3.group") }
    let parts = id.lowercased().split(separator: "/")
    if parts.count == 2, parts[0].hasPrefix("com.apple."),
      parts[1].hasPrefix("com.apple.menuextra.")
    {
      let key = parts[1].split(separator: "#").first?.split(separator: ".").last
      switch key {
      case "wifi", "airport": return .symbol("wifi")
      case "bluetooth": return .symbol("antenna.radiowaves.left.and.right")
      case "sound", "volume": return .symbol("speaker.wave.2")
      case "battery": return .symbol("battery.75percent")
      case "display", "displays": return .symbol("display")
      case "focus", "donotdisturb": return .symbol("moon.fill")
      case "spotlight": return .symbol("magnifyingglass")
      case "timemachine": return .symbol("clock.arrow.circlepath")
      default: break
      }
    }
    return .application(pid)
  }
}

public struct IconCache<Image> {
  private var values: [IconSource: Image] = [:]
  public init() {}

  public mutating func images(
    for sources: [String: IconSource], reload: Bool,
    load: (IconSource) -> Image
  ) -> [String: Image] {
    let active = Set(sources.values)
    values = reload ? [:] : values.filter { active.contains($0.key) }
    return sources.mapValues { source in
      if let image = values[source] { return image }
      let image = load(source)
      values[source] = image
      return image
    }
  }
}
