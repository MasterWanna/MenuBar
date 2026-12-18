import AppKit
import MenuBarCore
import SwiftUI

@MainActor
final class StripPanel: NSPanel {
  override var canBecomeKey: Bool { true }
  override func cancelOperation(_ sender: Any?) { orderOut(sender) }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
  private lazy var model = MenuController()
  private var panel: NSWindow?
  private var strip: StripPanel?
  private var localMonitor: Any?
  private var globalMonitor: Any?
  private var appLaunched = false
  private var debounce: Task<Void, Never>?
  private var launchFollowup: Task<Void, Never>?
  private var pendingClick: Task<Void, Never>?

  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.accessory)
    model.status.onClick = { [weak self] click, button, right in
      guard let self else { return }
      pendingClick?.cancel()
      if right {
        showPanel()
      } else if strip?.isVisible == true {
        closeStrip()
      } else {
        showStrip(at: click, button: button)
      }
    }
    model.showPanel = { [weak self] in self?.showPanel() }
    model.closePopover = { [weak self] in self?.closeStrip() }
    installMonitors()
    for event in [
      NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
      NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
      NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
      NSWorkspace.sessionDidBecomeActiveNotification,
    ] {
      NSWorkspace.shared.notificationCenter.addObserver(
        self, selector: #selector(scheduleRefresh), name: event, object: nil)
    }
    NotificationCenter.default.addObserver(
      self, selector: #selector(screenChanged),
      name: NSApplication.didChangeScreenParametersNotification, object: nil)
    DistributedNotificationCenter.default().addObserver(
      self, selector: #selector(scheduleRefresh),
      name: Notification.Name("com.apple.screenIsUnlocked"),
      object: nil)
    if model.trusted { model.refresh(trigger: .discovery) }
    if !model.trusted || model.shortcutMessage != nil { showPanel() }
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    showPanel()
    return true
  }

  @objc private func scheduleRefresh(_ notification: Notification) {
    if notification.name == NSWorkspace.didLaunchApplicationNotification {
      appLaunched = true
      // Some apps attach their status items after the launch notification.
      launchFollowup?.cancel()
      launchFollowup = Task { [weak self] in
        do { try await Task.sleep(for: .seconds(2)) } catch { return }
        self?.model.refresh()
      }
    }
    debounce?.cancel()
    debounce = Task {
      try? await Task.sleep(for: .milliseconds(550))
      guard !Task.isCancelled else { return }
      let trigger: PreviewTrigger = appLaunched ? .discovery : .passive
      appLaunched = false
      model.refresh(trigger: trigger)
    }
  }

  @objc private func screenChanged() {
    closeStrip()
    model.refresh()
  }

  private func showPanel() {
    closeStrip()
    if panel == nil {
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 720, height: 440),
        styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
        backing: .buffered, defer: false)
      window.title = "MenuBar"
      window.titleVisibility = .hidden
      window.titlebarAppearsTransparent = true
      window.titlebarSeparatorStyle = .none
      window.minSize = NSSize(width: 620, height: 400)
      window.isReleasedWhenClosed = false
      window.collectionBehavior.insert(.moveToActiveSpace)
      window.delegate = self
      let hosting = NSHostingView(rootView: ControlPanel(model: model))
      hosting.sizingOptions = []
      window.contentView = hosting
      window.center()
      panel = window
    }
    if panel?.isMiniaturized == true { panel?.deminiaturize(nil) }
    NSApp.activate()
    panel?.makeKeyAndOrderFront(nil)
  }

  private func showStrip(at click: CGPoint, button: CGRect?) {
    let widths = model.trusted ? model.layout.items(in: .popover).map { model.width($0.id) } : []
    let width = PreviewMetrics.stripWidth(widths)
    let displays = NSScreen.screens.map {
      Display(frame: $0.frame, visibleFrame: $0.visibleFrame, safeTop: $0.safeAreaInsets.top)
    }
    guard
      let frame = Display.popup(
        at: click, button: button, displays: displays,
        menuHeight: NSStatusBar.system.thickness, size: CGSize(width: width, height: 50))
    else { return }

    let window = StripPanel(
      contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.delegate = self
    window.level = .popUpMenu
    window.isOpaque = false
    window.backgroundColor = .clear
    window.hasShadow = true
    window.hidesOnDeactivate = false
    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    let glass = NSVisualEffectView(frame: CGRect(origin: .zero, size: frame.size))
    glass.material = .popover
    glass.blendingMode = .behindWindow
    glass.state = .active
    glass.wantsLayer = true
    glass.layer?.cornerRadius = 16
    glass.layer?.masksToBounds = true
    let row = NSHostingView(rootView: IconStrip(model: model))
    row.sizingOptions = []
    row.frame = glass.bounds
    row.autoresizingMask = [.width, .height]
    glass.addSubview(row)
    window.contentView = glass
    strip = window
    window.makeKeyAndOrderFront(nil)
  }

  private func installMonitors() {
    let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] event in
      self?.mouseDown(event)
    }
    localMonitor = NSEvent.addLocalMonitorForEvents(matching: clicks.union(.keyDown)) {
      [weak self] event in
      guard let self else { return event }
      if event.type == .keyDown {
        if model.recordingShortcut && panel?.isKeyWindow == true {
          model.record(event)
          return nil
        }
        if event.keyCode == 53 && strip?.isVisible == true {
          closeStrip()
          return nil
        }
      } else if let window = event.window, window === strip || model.status.owns(window) {
        pendingClick?.cancel()
      } else {
        mouseDown(event)
      }
      return event
    }
  }

  private func mouseDown(_ event: NSEvent) {
    pendingClick?.cancel()
    let right = event.type == .rightMouseDown
    guard right || event.type == .leftMouseDown, !event.modifierFlags.contains(.command),
      let point = event.cgEvent?.location, let top = NSScreen.screens.first?.frame.maxY,
      let screen = NSScreen.screens.first(where: {
        Display.quartzRect($0.frame, primaryTop: top).contains(point)
      })
    else {
      closeStrip()
      return
    }

    var bar = Display.quartzRect(screen.frame, primaryTop: top)
    let inset = screen.frame.maxY - screen.visibleFrame.maxY
    bar.size.height = max(
      NSStatusBar.system.thickness, screen.safeAreaInsets.top, inset <= 80 ? inset : 0)
    guard bar.contains(point) else {
      closeStrip()
      return
    }
    var notch: CGRect?
    if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
      notch = CGRect(x: left.maxX, y: bar.minY, width: right.minX - left.maxX, height: bar.height)
    }
    // Decide once for this mouse-down. A second outside-click listener would
    // dismiss an open strip before the async hit test and immediately reopen it.
    let wasOpen = strip?.isVisible == true
    pendingClick = Task { [weak self] in
      guard let self else { return }
      let hit = await model.menuBarHit(at: point, bar: bar, notch: notch)
      guard !Task.isCancelled, hit != .control else { return }
      if hit != .blank {
        closeStrip()
      } else if right {
        showPanel()
      } else if wasOpen {
        closeStrip()
      } else {
        showStrip(at: CGPoint(x: point.x, y: top - max(point.y, bar.minY + 0.5)), button: nil)
      }
    }
  }

  private func closeStrip() {
    pendingClick?.cancel()
    strip?.orderOut(nil)
    strip = nil
  }

  func windowDidResignKey(_ notification: Notification) {
    if notification.object as? NSWindow === panel && model.recordingShortcut {
      model.toggleRecording()
    }
  }

  func windowDidBecomeKey(_ notification: Notification) {
    guard notification.object as? NSWindow === panel else { return }
    model.loginItem.refresh()
    model.refresh()
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    DistributedNotificationCenter.default().removeObserver(self)
    debounce?.cancel()
    launchFollowup?.cancel()
    if let localMonitor { NSEvent.removeMonitor(localMonitor) }
    if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
    closeStrip()
    Task {
      await model.stop()
      sender.reply(toApplicationShouldTerminate: true)
    }
    return .terminateLater
  }
}

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.run()
