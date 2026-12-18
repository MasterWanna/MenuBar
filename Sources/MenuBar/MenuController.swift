import AppKit
import ApplicationServices
import MenuBarCore
import Observation

@MainActor @Observable
final class MenuController {
  let status = StatusBar()
  let loginItem = LoginItem(service: MainAppLoginService())
  private let accessibility = Accessibility()
  private let hotKey = GlobalHotKey()
  private let file: URL
  let previews: MenuPreviews
  private(set) var layout = Layout()
  private(set) var trusted = AXIsProcessTrusted()
  private(set) var busy = false
  private(set) var problem: String?
  private(set) var storageError: String?
  private(set) var shortcutMessage: String?
  var recordingShortcut = false
  private var icons: [String: NSImage] = [:]
  private var cache = IconCache<NSImage>()
  private let visibility = VisibilitySession.native()
  private var online: [OnlineItem] = []
  private var hasScanned = false
  private var stopping = false
  private var work: Task<Void, Never>?
  private var pendingRefresh = false
  private var pendingTrigger = PreviewTrigger.passive
  private var pendingClick: String?
  private var reorder: Drag?
  private var menuWatch: Task<Void, Never>?
  private(set) var visibilityNotice: String?
  var insertions: [MenuBarCore.Group: Int] = [:]
  var showPanel: (() -> Void)?
  var closePopover: (() -> Void)?

  init(directory: URL = URL.applicationSupportDirectory.appending(path: "MenuBar")) {
    file = directory.appending(path: "layout.json")
    previews = MenuPreviews(directory: directory.appending(path: "previews"))
    do {
      layout = try Layout(contentsOf: file, saveMigration: true)
    } catch {
      storageError = "无法读取分组，已保留原文件。请检查 \(file.path)"
    }
    layout.update([.control])
    hotKey.onPress = { [weak self] in
      self?.recordingShortcut = false
      self?.showPanel?()
    }
    if let shortcut = layout.shortcut {
      do {
        try hotKey.replace(with: shortcut) {}
      } catch {
        let restored = layout.setShortcut(nil)
        shortcutMessage =
          "无法注册 \(shortcut.display)，请重新设置快捷键。"
          + (restored ? "MenuBar 已移回「\(MenuBarCore.Group.popover.title)」。" : "")
      }
    }
    status.controlVisible = layout.controlVisible
  }

  func toggleRecording() {
    shortcutMessage = nil
    recordingShortcut.toggle()
  }

  func record(_ event: NSEvent) {
    guard recordingShortcut, !event.isARepeat else { return }
    if event.keyCode == 53 {
      toggleRecording()
    } else if let shortcut = Shortcut(event: event) {
      setShortcut(shortcut)
    } else {
      shortcutMessage = "请按住 ⌘、⌥、⌃ 或 ⇧ 再按一个键，按 Esc 取消。"
    }
  }

  func setShortcut(_ value: Shortcut?) {
    recordingShortcut = false
    shortcutMessage = nil
    guard !stopping, storageError == nil,
      value?.keyCode != layout.shortcut?.keyCode || value?.modifiers != layout.shortcut?.modifiers
    else { return }
    var updated = layout
    let restored = updated.setShortcut(value)
    do {
      try hotKey.replace(with: value) { try updated.save(to: file) }
      layout = updated
      if restored { shortcutMessage = "已清除快捷键，MenuBar 已移回「\(MenuBarCore.Group.popover.title)」。" }
    } catch GlobalHotKey.Failure.unavailable {
      shortcutMessage = "此快捷键已被占用或不可用，请换一个组合。"
    } catch {
      shortcutMessage = "无法保存快捷键，已保留原设置。"
    }
  }

  func icon(_ id: String) -> NSImage {
    if let image = previews.image(id) ?? icons[id] { return image }
    if id == SystemItem.control { return IconSource.symbol("rectangle.3.group").image() }
    return NSWorkspace.shared.icon(for: .application)
  }

  func width(_ id: String) -> CGFloat {
    guard let image = previews.image(id) else { return PreviewMetrics.height }
    return PreviewMetrics.width(for: image.size)
  }

  func move(_ id: String, to group: MenuBarCore.Group, at anchor: Insertion = .end) {
    shortcutMessage = nil
    if id == SystemItem.control && group == .hidden && layout.shortcut == nil {
      shortcutMessage = "请先在顶部设置全局快捷键，再将 MenuBar 移至「\(group.title)」。"
      return
    }
    guard !busy, trusted, !stopping, storageError == nil else { return }
    guard let previous = layout.group(of: id) else { return }
    var updated = layout
    guard updated.move(id, to: group, at: anchor) else { return }
    do {
      try updated.save(to: file)
      if previous == .visible && group == .visible {
        reorder = Arrangement.visibleMove(
          id, from: layout.items(in: .visible).map(\.id),
          to: updated.items(in: .visible).map(\.id))
      }
      layout = updated
      if id == SystemItem.control { status.controlVisible = updated.controlVisible }
      if previous == .visible || group == .visible { refresh() }
    } catch {
      problem = "无法写入分组文件。本次移动未保存。"
    }
  }

  func checkPermissions() {
    trusted = AXIsProcessTrusted()
    previews.checkPermission()
    if !trusted {
      visibility.release()
      menuWatch?.cancel()
      menuWatch = nil
      problem = nil
    }
  }

  func openPermission() {
    if !trusted {
      _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }
    if let url = URL(
      string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    {
      NSWorkspace.shared.open(url)
    }
  }

  func openRecordingPermission() {
    if !previews.authorized { CGRequestScreenCaptureAccess() }
    if let url = URL(
      string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
    {
      NSWorkspace.shared.open(url)
    }
  }

  func manuallyRefresh() {
    loginItem.refresh()
    shortcutMessage = nil
    cache = IconCache()
    refresh(trigger: .manual)
  }

  func refresh(trigger: PreviewTrigger = .passive) {
    guard !stopping else { return }
    pendingRefresh = true
    pendingTrigger = max(pendingTrigger, trigger)
    drain()
  }

  func activate(_ id: String) {
    closePopover?()
    guard id != SystemItem.control, layout.group(of: id) == .popover else {
      showPanel?()
      return
    }
    pendingClick = id
    drain()
  }

  /// Serialize AX scans, assertion replacement and preview capture. While an
  /// original app is tracking its menu, queue refreshes until it closes.
  private func drain() {
    guard !busy, !stopping, menuWatch == nil, pendingRefresh || pendingClick != nil else { return }
    checkPermissions()
    guard trusted else {
      if pendingClick != nil { showPanel?() }
      pendingClick = nil
      pendingRefresh = false
      pendingTrigger = .passive
      return
    }
    busy = true
    work = Task {
      if let id = pendingClick {
        pendingClick = nil
        await openOriginalMenu(id)
      } else {
        let trigger = pendingTrigger
        pendingTrigger = .passive
        pendingRefresh = false
        await synchronize(trigger: trigger)
      }
      busy = false
      drain()
    }
  }

  func menuBarHit(at point: CGPoint, bar: CGRect, notch: CGRect?) async -> MenuBarHitTest.Hit {
    let workspace = NSWorkspace.shared
    guard trusted, !stopping,
      let owner = workspace.menuBarOwningApplication ?? workspace.frontmostApplication,
      let agent = NSRunningApplication.runningApplications(
        withBundleIdentifier: "com.apple.MenuBarAgent"
      ).first
    else { return .occupied }
    return await accessibility.hit(
      at: point, bar: bar, notch: notch,
      ownerPID: owner.processIdentifier, agentPID: agent.processIdentifier)
  }

  private func runningApps() -> [pid_t: ApplicationInfo] {
    var apps: [pid_t: ApplicationInfo] = [:]
    for app in NSWorkspace.shared.runningApplications
    where !app.isTerminated && app.processIdentifier > 0 {
      let name = app.localizedName ?? app.bundleIdentifier ?? "应用"
      apps[app.processIdentifier] = ApplicationInfo(
        bundle: app.bundleIdentifier ?? app.executableURL?.path ?? "/" + name, name: name)
    }
    return apps
  }

  private func read() async -> BarSnapshot? {
    let apps = runningApps()
    guard let agent = apps.first(where: { $0.value.bundle == "com.apple.MenuBarAgent" }),
      let primary = NSScreen.screens.first
    else { return nil }
    let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? primary
    let frame = Display.quartzRect(screen.frame, primaryTop: primary.frame.maxY)
    var snapshot = await accessibility.read(agentPID: agent.key, applications: apps, screen: frame)
    if !layout.controlVisible { snapshot?.icons.removeAll { $0.id == SystemItem.control } }
    return snapshot
  }

  private func plan(revealing bundle: String? = nil) -> VisibilityPlan {
    let live = runningApps().mapValues(\.bundle)
    return VisibilityPlan(
      items: online.filter { live[$0.pid] == $0.bundle }, layout: layout,
      running: Set(live.values), ownBundle: Bundle.main.bundleIdentifier, revealing: bundle)
  }

  @discardableResult
  private func apply(_ plan: VisibilityPlan) async -> Bool {
    guard !stopping && trusted else { return false }
    guard await visibility.apply(plan.request) else {
      visibilityNotice = "系统原生隐藏暂不可用，已恢复系统显示并保留分组。"
      return false
    }
    let names = Set(online.filter { plan.split.contains($0.bundle) }.map { $0.item.name })
      .union(plan.unsupported)
    visibilityNotice =
      names.isEmpty
      ? nil
      : "系统按应用隐藏。为保留「\(MenuBarCore.Group.visible.title)」中的图标，\(names.sorted().joined(separator: "、")) 的图标仍在系统菜单栏显示。"
    return true
  }

  private func synchronize(trigger: PreviewTrigger) async {
    problem = nil
    let move = reorder
    reorder = nil
    let previous = visibility.current?.excluded ?? []
    // Include newly launched processes before scanning. Otherwise the old
    // allowlist may prevent a new app from ever advertising its first slot.
    if hasScanned {
      let desired = plan()
      if desired.request != visibility.current {
        guard await apply(desired) else { return }
        try? await Task.sleep(for: .milliseconds(120))
      }
    }
    guard !stopping, var snapshot = await read(), !stopping else {
      guard !stopping else { return }
      let apps = runningApps()
      if !hasScanned {
        online = OnlineItem.restore(layout: layout, running: apps.mapValues(\.bundle)) {
          apps[$0]?.name ?? "应用"
        }
      } else {
        online.removeAll { apps[$0.pid]?.bundle != $0.bundle }
      }
      updateItems()
      _ = await previews.prepare(Set(online.map(\.id)), trigger: .passive)
      problem = "暂时无法读取系统菜单栏，请稍后刷新。"
      return
    }
    if !hasScanned && layout.controlVisible && snapshot.rectangle(SystemItem.control) == nil,
      let fresh = await settle()
    {
      snapshot = fresh
    }

    hasScanned = true
    let scanned = snapshot.managed.map { OnlineItem(item: $0.item, pid: $0.pid, bundle: $0.bundle) }
    online = OnlineItem.merge(
      scanned: scanned, previous: online, running: runningApps().mapValues(\.bundle),
      layout: layout, suppressed: previous)
    updateItems()
    let desired = plan()
    let ids = Set(online.map(\.id))
    let capture = await previews.prepare(ids, trigger: trigger)
    guard !stopping else { return }
    if capture {
      if visibility.current != nil {
        visibility.release()
        if let all = await waitForSlots(ids) { snapshot = all }
      }
      if !stopping { await updatePreviews(snapshot, trigger: trigger) }
    }
    guard !stopping, await apply(desired), !stopping else { return }
    if let move {
      await reorderVisible(move)
    } else if layout.controlVisible && snapshot.controlFolded && !snapshot.expanded,
      let latest = await settle(), latest.controlFolded && !latest.expanded
    {
      status.rescueControl()
    }
  }

  private func updateItems() {
    let knownSupport = layout.group(of: SystemItem.visualSupport) != nil
    layout.update(online.map(\.item))
    if !knownSupport, layout.group(of: SystemItem.visualSupport) == .hidden, storageError == nil {
      do {
        try layout.save(to: file)
      } catch {
        problem = "无法保存无障碍服务的初始分组。"
      }
    }
    var sources = Dictionary(
      uniqueKeysWithValues: online.map {
        ($0.id, IconSource.resolve(id: $0.id, pid: $0.pid))
      })
    sources[SystemItem.control] = .symbol("rectangle.3.group")
    icons = cache.images(for: sources, reload: false) { $0.image() }
  }

  /// Wait for live hosted elements, not the cached AX object from before hiding.
  private func waitForSlots(_ ids: Set<String>, visible: Bool = false) async -> BarSnapshot? {
    var last: BarSnapshot?
    for pause in [80, 50, 60, 90, 140, 160, 220] {
      try? await Task.sleep(for: .milliseconds(pause))
      guard !stopping && !Task.isCancelled else { return nil }
      guard let snapshot = await read() else { continue }
      last = snapshot
      let found = Set(snapshot.managed.filter { !visible || !$0.folded }.map(\.id))
      if ids.isSubset(of: found) { return snapshot }
    }
    return last
  }

  private func openOriginalMenu(_ id: String) async {
    guard let item = online.first(where: { $0.id == id }), layout.group(of: id) == .popover,
      runningApps()[item.pid]?.bundle == item.bundle
    else {
      problem = "该应用已退出，正在更新列表。"
      refresh()
      showPanel?()
      return
    }
    let wasHidden = visibility.current?.excluded.contains(item.bundle) == true
    if wasHidden, !(await apply(plan(revealing: item.bundle))) {
      showPanel?()
      return
    }
    var snapshot = await waitForSlots([id], visible: true)
    var opened = false
    if snapshot?.rectangle(id) == nil, snapshot?.overflow != nil, !stopping {
      opened = await accessibility.toggleOverflow()
      if opened { snapshot = await waitForSlots([id], visible: true) }
    }
    let monitor = MenuActivity(pid: item.pid)
    guard !stopping, snapshot?.rectangle(id) != nil, await accessibility.press(id, pid: item.pid),
      !stopping
    else {
      await finishMenu(opened: opened)
      if !stopping {
        problem = "未能唤醒该菜单栏图标，请检查应用状态和辅助功能权限。"
        showPanel?()
      }
      return
    }
    guard wasHidden || opened else { return }
    let closeOverflow = opened
    menuWatch = Task { [weak self, accessibility] in
      await monitor.waitForClose(id: id, accessibility: accessibility)
      guard !Task.isCancelled else { return }
      await self?.finishMenu(opened: closeOverflow)
    }
  }

  private func finishMenu(opened: Bool) async {
    if opened, let latest = await read(), latest.expanded {
      _ = await accessibility.toggleOverflow()
    }
    if !stopping { await apply(plan()) }
    menuWatch = nil
    drain()
  }

  /// Only an explicit same-row edit can reach the physical reorder path.
  private func reorderVisible(_ move: Drag) async {
    guard layout.group(of: move.source) == .visible, layout.group(of: move.anchor) == .visible
    else { return }
    for retry in [false, true] {
      guard !stopping, let snapshot = await read(), !snapshot.expanded,
        snapshot.rectangle(move.source) != nil && snapshot.rectangle(move.anchor) != nil
      else { break }
      let order = snapshot.managed.filter { !$0.folded && !$0.item.isFixed }.map(\.id)
      if Arrangement.hasLanded(move, in: order) { return }
      status.movingControl = move.source == SystemItem.control
      let sent = await NativeDrag.run(move, in: snapshot, retry: retry)
      status.movingControl = false
      if sent, let after = await settle(),
        Arrangement.hasLanded(
          move, in: after.managed.filter { !$0.folded && !$0.item.isFixed }.map(\.id))
      {
        return
      }
    }
    problem = "未能调整「\(MenuBarCore.Group.visible.title)」中的图标顺序，请在菜单栏有足够空间时重试。"
  }

  /// Only discovery and explicit refresh may temporarily expose missing slots.
  /// Open the native overflow once, and never close it if the user opened it.
  private func updatePreviews(_ snapshot: BarSnapshot, trigger: PreviewTrigger) async {
    var visible = snapshot
    var opened = false
    if snapshot.overflow != nil
      && snapshot.managed.contains(where: {
        $0.folded && (trigger == .manual || previews.image($0.id) == nil)
      })
    {
      opened = await accessibility.toggleOverflow()
      if opened {
        try? await Task.sleep(for: .milliseconds(440))
        if let expanded = await settle() { visible = expanded }
      }
    }
    if !stopping { await previews.update(visible, trigger: trigger) }
    if opened, let latest = await read(), latest.expanded {
      _ = await accessibility.toggleOverflow()
    }
  }

  private func settle() async -> BarSnapshot? {
    try? await Task.sleep(for: .milliseconds(320))
    return await read()
  }

  func stop() async {
    stopping = true
    hotKey.stop()
    menuWatch?.cancel()
    menuWatch = nil
    visibility.release()
    work?.cancel()
    await work?.value
    status.remove()
  }
}
