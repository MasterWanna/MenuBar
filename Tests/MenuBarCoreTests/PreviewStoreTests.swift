import CoreGraphics
import Foundation
import Testing

@testable import MenuBarCore

private actor FrameSource {
  var calls = 0
  func capture(_ rect: CGRect) throws -> CGImage {
    calls += 1
    let space = CGColorSpaceCreateDeviceRGB()
    let context = try #require(
      CGContext(
        data: nil, width: Int(rect.width * 2), height: Int(rect.height * 2),
        bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    context.fill(
      CGRect(origin: .zero, size: CGSize(width: rect.width * 2, height: rect.height * 2)))
    return try #require(context.makeImage())
  }
}

private let bar = CGRect(x: -1512, y: -120, width: 1512, height: 32)
private let stats = PreviewStrip(
  rect: bar,
  frames: [
    "stats/component#0": CGRect(x: -180, y: -120, width: 60, height: 32),
    "stats/component#1": CGRect(x: -120, y: -120, width: 100, height: 32),
    "out-of-bounds": CGRect(x: -10, y: -120, width: 70, height: 32),
  ])

private func tempCacheDirectory() -> URL {
  URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().appending(path: ".build/tests/\(UUID().uuidString)/previews")
}

@Test func mergedCaptureAndPersistentRetinaCrops() async throws {
  let directory = tempCacheDirectory()
  defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
  let source = FrameSource()
  let store = PreviewStore(directory: directory)
  let ids = Set(stats.frames.keys)
  #expect(await store.cached(for: ids).isEmpty)
  let images = try await store.update(stats, trigger: .discovery, authorized: true) {
    try await source.capture($0)
  }
  #expect(await source.calls == 1)
  #expect(images.count == 2)
  #expect(images["stats/component#0"]?.width == 120)
  #expect(images["stats/component#1"]?.width == 200)
  #expect(images["stats/component#1"]?.height == 64)
  let files = try FileManager.default.contentsOfDirectory(
    at: directory, includingPropertiesForKeys: nil)
  #expect(files.count == 2)
  #expect(files.allSatisfy { $0.pathExtension == "png" })
  let next = PreviewStore(directory: directory)
  let loaded = await next.cached(for: ids)
  #expect(loaded["stats/component#0"]?.width == 120)
  #expect(loaded["stats/component#1"]?.width == 200)
  _ = try await next.update(stats, trigger: .discovery, authorized: true) {
    try await source.capture($0)
  }
  #expect(await source.calls == 1)
  _ = try await next.update(stats, trigger: .manual, authorized: true) {
    try await source.capture($0)
  }
  #expect(await source.calls == 2)
  try Data("corrupt".utf8).write(to: files[0])
  let repaired = PreviewStore(directory: directory)
  #expect(await repaired.cached(for: ids).count == 1)
  _ = try await repaired.update(stats, trigger: .discovery, authorized: true) {
    try await source.capture($0)
  }
  #expect(await source.calls == 3)
}

@Test func passiveAndUnapprovedEventsNeverCapture() async throws {
  let directory = tempCacheDirectory()
  let store = PreviewStore(directory: directory)
  let source = FrameSource()
  for _ in 0..<20 {
    _ = try await store.update(stats, trigger: .passive, authorized: true) {
      try await source.capture($0)
    }
    _ = try await store.update(stats, trigger: .manual, authorized: false) {
      try await source.capture($0)
    }
    _ = try await store.update(stats, trigger: .discovery, authorized: false) {
      try await source.capture($0)
    }
  }
  let empty = PreviewStrip(rect: bar, frames: [:])
  _ = try await store.update(empty, trigger: .discovery, authorized: true) {
    try await source.capture($0)
  }
  #expect(await source.calls == 0)
  #expect(!FileManager.default.fileExists(atPath: directory.path))
}

@Test func failedBatchDoesNotAutomaticallyRepeat() async {
  let directory = tempCacheDirectory()
  let store = PreviewStore(directory: directory)
  enum Failure: Error { case unavailable }
  _ = try? await store.update(stats, trigger: .discovery, authorized: true) { _ in
    throw Failure.unavailable
  }
  let ids = Set(stats.frames.keys)
  #expect(await !store.needsCapture(ids, trigger: .discovery, authorized: true))
  #expect(await store.needsCapture(ids, trigger: .manual, authorized: true))
  #expect(await store.needsCapture(ids.union(["new"]), trigger: .discovery, authorized: true))
}

@Test func changedOneDriveCaptionReusesWidePreviewOnRelaunch() async throws {
  let directory = tempCacheDirectory()
  defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
  let source = FrameSource()
  let first = PreviewStore(directory: directory)
  let name = "com.microsoft.OneDrive-mac/OneDrive — 个人"
  let frame = CGRect(x: bar.minX, y: bar.minY, width: 90, height: bar.height)
  let strip = PreviewStrip(rect: bar, frames: [name + "\n已备份和同步#0": frame])
  _ = try await first.update(strip, trigger: .manual, authorized: true) {
    try await source.capture($0)
  }
  let second = PreviewStore(directory: directory)
  let id = name + "#0"
  let images = await second.cached(for: [id])
  #expect(images[id]?.width == 180)
  #expect(await !second.needsCapture([id], trigger: .discovery, authorized: true))
  #expect(await source.calls == 1)
}
