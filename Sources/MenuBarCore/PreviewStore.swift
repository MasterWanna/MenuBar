import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum PreviewTrigger: Int, Comparable, Sendable {
  case passive, discovery, manual

  public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// AX frames and the capture rect are in global display points. A screenshot has
/// a local pixel origin and may be scaled differently on each attached display.
public struct PreviewStrip: Sendable {
  public let rect: CGRect
  public let frames: [String: CGRect]

  public init(rect: CGRect, frames: [String: CGRect]) {
    self.rect = rect
    self.frames = frames.filter { !$0.value.isEmpty && rect.contains($0.value) }
  }

  public func crops(from image: CGImage) -> [String: CGImage] {
    guard !rect.isEmpty else { return [:] }
    let sx = CGFloat(image.width) / rect.width
    let sy = CGFloat(image.height) / rect.height
    let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
    return frames.compactMapValues { frame in
      let pixels = CGRect(
        x: (frame.minX - rect.minX) * sx, y: (frame.minY - rect.minY) * sy,
        width: frame.width * sx, height: frame.height * sy
      ).integral.intersection(bounds)
      guard !pixels.isNull else { return nil }
      return image.cropping(to: pixels)
    }
  }
}

/// Keeps only per-item crops. Never serialize the strip or use an AX label as a path.
public actor PreviewStore {
  private let directory: URL
  private var images: [String: CGImage] = [:]
  private var checked = Set<String>()
  private var attempted = Set<String>()

  public init(directory: URL) { self.directory = directory }

  private func url(for id: String) -> URL {
    let canonical = SystemItem.persistentID(id) ?? id
    let digest = SHA256.hash(data: Data(canonical.utf8)).map { String(format: "%02x", $0) }.joined()
    return directory.appending(path: digest + ".png")
  }

  public func cached(for ids: Set<String>) -> [String: CGImage] {
    images = images.filter { ids.contains($0.key) }
    checked.formIntersection(ids)
    for id in ids where checked.insert(id).inserted {
      guard let data = try? Data(contentsOf: url(for: id)),
        let source = CGImageSourceCreateWithData(data as CFData, nil)
      else { continue }
      images[id] = CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
    return images
  }

  public func needsCapture(_ ids: Set<String>, trigger: PreviewTrigger, authorized: Bool) -> Bool {
    guard authorized, !ids.isEmpty else { return false }
    switch trigger {
    case .passive: return false
    case .manual: return true
    case .discovery: return ids.contains { images[$0] == nil && !attempted.contains($0) }
    }
  }

  /// One batch per request, even for several items owned by the same process.
  /// A failed automatic attempt is retried only on an explicit refresh.
  public func update(
    _ strip: PreviewStrip, trigger: PreviewTrigger, authorized: Bool,
    capture: @Sendable (CGRect) async throws -> CGImage
  ) async throws -> [String: CGImage] {
    let ids = Set(strip.frames.keys)
    guard needsCapture(ids, trigger: trigger, authorized: authorized) else { return [:] }
    attempted.formUnion(ids)
    let image = try await capture(strip.rect)
    let crops = strip.crops(from: image)
    images.merge(crops) { _, new in new }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    for (id, crop) in crops {
      let data = NSMutableData()
      guard
        let destination = CGImageDestinationCreateWithData(
          data, UTType.png.identifier as CFString, 1, nil
        )
      else { throw CocoaError(.fileWriteUnknown) }
      CGImageDestinationAddImage(destination, crop, nil)
      guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
      try (data as Data).write(to: url(for: id), options: .atomic)
    }
    return crops
  }
}
