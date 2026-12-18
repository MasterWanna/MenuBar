import AppKit
import MenuBarCore
import Observation
import ScreenCaptureKit

extension BarSnapshot {
  var previewStrip: PreviewStrip {
    let visible = managed.filter { !$0.folded && bar.contains($0.frame) }
    return PreviewStrip(
      rect: bar, frames: Dictionary(uniqueKeysWithValues: visible.map { ($0.id, $0.frame) }))
  }
}

@MainActor @Observable
final class MenuPreviews {
  private let store: PreviewStore
  private var images: [String: NSImage] = [:]
  private(set) var authorized = CGPreflightScreenCaptureAccess()
  private(set) var warning: String?

  init(directory: URL) {
    store = PreviewStore(directory: directory)
  }

  func checkPermission() {
    authorized = CGPreflightScreenCaptureAccess()
    if !authorized {
      images.removeAll()
      warning = nil
    }
  }

  func image(_ id: String) -> NSImage? { authorized ? images[id] : nil }

  func prepare(_ ids: Set<String>, trigger: PreviewTrigger) async -> Bool {
    guard authorized else { return false }
    let cached = await store.cached(for: ids)
    images = images.filter { ids.contains($0.key) }
    for (id, image) in cached where images[id] == nil {
      images[id] = NSImage(cgImage: image, size: .zero)
    }
    return await store.needsCapture(ids, trigger: trigger, authorized: authorized)
  }

  func update(_ snapshot: BarSnapshot, trigger: PreviewTrigger) async {
    guard authorized, CGPreflightScreenCaptureAccess() else {
      checkPermission()
      return
    }
    do {
      let crops = try await store.update(
        snapshot.previewStrip, trigger: trigger, authorized: authorized
      ) { stripRect in
        try await SCScreenshotManager.captureImage(in: stripRect)
      }
      for (id, image) in crops {
        images[id] = NSImage(cgImage: image, size: .zero)
      }
      warning = nil
    } catch {
      warning = "未能更新菜单栏预览。已保留可用图标，可稍后手动刷新。"
    }
  }
}
