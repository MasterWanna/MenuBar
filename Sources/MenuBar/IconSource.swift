import AppKit
import MenuBarCore

extension IconSource {
  @MainActor func image() -> NSImage {
    switch self {
    case .symbol(let name):
      if let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil) {
        return symbol
      }
    case .application(let pid):
      if let app = NSRunningApplication(processIdentifier: pid) {
        if let icon = app.icon { return icon }
        if let url = app.bundleURL { return NSWorkspace.shared.icon(forFile: url.path) }
      }
    }
    return NSWorkspace.shared.icon(for: .application)
  }
}
