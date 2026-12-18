import AppKit
import MenuBarCore

@MainActor
final class StatusBar: NSObject {
  private var main: NSStatusItem
  var movingControl = false
  var onClick: ((CGPoint, CGRect?, Bool) -> Void)?

  override init() {
    // A registration default only seeds our own item on first launch.
    UserDefaults.standard.register(defaults: ["NSStatusItem Preferred Position MenuBar.main": 1])
    main = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    super.init()
    configure(name: SystemItem.control)
  }

  private func configure(name: String) {
    main.autosaveName = name
    if let button = main.button {
      button.image = NSImage(
        systemSymbolName: "rectangle.3.group", accessibilityDescription: "MenuBar")
      button.setAccessibilityIdentifier(SystemItem.control)
      button.toolTip = "MenuBar · 左键显示图标，右键管理"
      button.target = self
      button.action = #selector(clicked(_:))
      button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }
  }

  @objc private func clicked(_ button: NSStatusBarButton) {
    let event = NSApp.currentEvent
    // MenuBarAgent can synthesize an event without its original modifiers.
    guard !movingControl, event?.modifierFlags.contains(.command) != true,
      !NSEvent.modifierFlags.contains(.command),
      !CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand)
    else { return }
    // Hosted buttons may receive a synthesized left click for a physical right click.
    let right =
      event?.type == .rightMouseDown || event?.type == .rightMouseUp
      || NSEvent.pressedMouseButtons & 2 != 0 || NSEvent.modifierFlags.contains(.control)
    let rect = button.window?.convertToScreen(button.convert(button.bounds, to: nil))
    onClick?(NSEvent.mouseLocation, rect, right)
  }

  /// A smaller screen can invalidate a previously safe saved position.
  func rescueControl() {
    NSStatusBar.system.removeStatusItem(main)
    let key = "MenuBar.rescue"
    UserDefaults.standard.register(defaults: ["NSStatusItem Preferred Position " + key: 1])
    main = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    configure(name: key)
  }

  var controlVisible: Bool {
    get { main.isVisible }
    set {
      if main.isVisible != newValue { main.isVisible = newValue }
    }
  }

  func owns(_ window: NSWindow?) -> Bool {
    guard let window else { return false }
    return main.button?.window === window
  }

  func remove() {
    NSStatusBar.system.removeStatusItem(main)
  }
}
