import AppKit
import MenuBarCore
import SwiftUI

private typealias SectionID = MenuBarCore.Group
// The standalone Command Line Tools lack the SwiftUI State macro plug-in.
// Use the State property wrapper directly.
private typealias ViewState<Value> = SwiftUI.State<Value>

extension MenuBarCore.Group {
  var title: String {
    switch self {
    case .visible: "显示的项目"
    case .popover: "隐藏的项目"
    case .hidden: "一直隐藏的项目"
    }
  }

  var symbol: String {
    switch self {
    case .visible: "menubar.rectangle"
    case .popover: "rectangle.on.rectangle"
    case .hidden: "eye.slash"
    }
  }

  var detail: String {
    switch self {
    case .visible: "常驻顶部菜单栏"
    case .popover: "点击菜单栏空白处展开"
    case .hidden: "仅在控制面板中显示"
    }
  }
}

struct ControlPanel: View {
  let model: MenuController

  var body: some View {
    VStack(spacing: 0) {
      header
      banner
      ForEach(SectionID.allCases, id: \.self) { section in
        Spacer(minLength: 8)
        PreviewBar(section: section, model: model)
      }
      Spacer(minLength: 8)
      Divider().opacity(0.6)
      footer.padding(.top, 10)
    }
    .padding(.horizontal, 22)
    .padding(.top, 6)
    .padding(.bottom, 14)
  }

  private var header: some View {
    HStack(spacing: 8) {
      Image(nsImage: NSApp.applicationIconImage)
        .resizable().frame(width: 28, height: 28).accessibilityHidden(true)
      Text("MenuBar").font(.title2.weight(.semibold))
      Spacer(minLength: 12)
      shortcutRecorder
      Button("刷新", systemImage: "arrow.clockwise") { model.manuallyRefresh() }
        .keyboardShortcut("r").disabled(model.busy)
      Button("退出", systemImage: "power") { NSApp.terminate(nil) }
        .keyboardShortcut("q")
    }
    .buttonStyle(.bordered)
    .buttonBorderShape(.capsule)
    .controlSize(.regular)
    .lineLimit(1)
  }

  private var shortcutRecorder: some View {
    let shortcut = model.layout.shortcut
    let title = model.recordingShortcut ? "按组合键…" : shortcut?.display ?? "设置快捷键"
    return Button(action: model.toggleRecording) {
      Label(title, systemImage: "keyboard")
        .padding(.trailing, shortcut == nil ? 0 : 20)
    }
    .tint(model.recordingShortcut ? .accentColor : nil)
    .help(model.recordingShortcut ? "按 Esc 取消录制" : "设置打开控制面板的全局快捷键")
    .overlay(alignment: .trailing) {
      if shortcut != nil {
        Button {
          model.setShortcut(nil)
        } label: {
          Image(systemName: "xmark.circle.fill")
            .frame(width: 24, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .accessibilityLabel("清除快捷键")
        .help("清除快捷键")
        .padding(.trailing, 3)
      }
    }
    .disabled(model.storageError != nil)
  }

  @ViewBuilder private var banner: some View {
    if let message = loginNotice {
      notice(
        message, actionTitle: model.loginItem.showingSettingsGuide ? "重新打开" : "打开登录项",
        action: model.loginItem.openSettings)
    } else if let message = model.storageError ?? model.shortcutMessage {
      notice(message)
    } else if !model.trusted {
      notice("授权辅助功能后，即可读取、移动和点击菜单栏图标。", action: model.openPermission)
    } else if let message = model.problem ?? model.visibilityNotice ?? model.previews.warning {
      notice(message)
    } else if !model.previews.authorized {
      notice("当前显示应用图标。授权屏幕录制后，可查看真实菜单栏预览。", action: model.openRecordingPermission)
    }
  }

  private var loginNotice: String? {
    let item = model.loginItem
    if item.showingSettingsGuide {
      let steps =
        item.isEnabled
        ? "在「登录时打开」中选中 MenuBar，点「−」移除。"
        : "请允许 MenuBar 在登录时打开。若未列出，点「+」添加「应用程序」中的 MenuBar。"
      return "已打开系统「登录项与扩展」。\(steps)切回面板后开关将自动同步。"
    }
    guard item.status == .requiresApproval else { return nil }
    return "开机自启需要批准。请在系统「登录项与扩展」中允许 MenuBar 在登录时打开。"
  }

  private func notice(_ text: String, actionTitle: String = "前往授权", action: (() -> Void)? = nil)
    -> some View
  {
    HStack(spacing: 8) {
      Image(systemName: "info.circle").foregroundStyle(Color.accentColor)
      Text(text).lineLimit(2).fixedSize(horizontal: false, vertical: true)
        .help(text).textSelection(.enabled)
      Spacer(minLength: 0)
      if let action {
        Button(actionTitle, action: action).controlSize(.small).fixedSize()
      }
    }
    .font(.callout)
    .padding(.horizontal, 10).padding(.vertical, 6)
    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
    .padding(.top, 10)
  }

  private var footer: some View {
    HStack(spacing: 14) {
      Text("拖动图标调整分组或顺序 · 右键快捷移动")
      Spacer(minLength: 0)
      loginToggle
      Divider().frame(height: 12)
      permission("辅助功能", allowed: model.trusted, action: model.openPermission)
      permission("屏幕录制", allowed: model.previews.authorized, action: model.openRecordingPermission)
    }
    .font(.caption)
    .foregroundStyle(.secondary)
  }

  private var loginToggle: some View {
    let item = model.loginItem
    return Toggle("开机自启", isOn: Binding(get: { item.isEnabled }, set: item.setEnabled))
      .toggleStyle(.switch)
      .controlSize(.small)
      .fixedSize()
      .help(loginHelp)
  }

  private var loginHelp: String {
    let item = model.loginItem
    if case .rejected(let reason) = item.failure { return reason }
    if let loginNotice { return loginNotice }
    if item.status == .notFound { return "系统未找到登录项，点击尝试注册 MenuBar" }
    return "登录 Mac 时自动启动 MenuBar"
  }

  private func permission(_ label: String, allowed: Bool, action: @escaping () -> Void) -> some View
  {
    Button(action: action) {
      HStack(spacing: 5) {
        Circle().fill(allowed ? Color.green : Color.orange).frame(width: 6, height: 6)
        Text(label)
      }
      .frame(height: 18).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .help("\(label)\(allowed ? "已授权" : "未授权")，点击打开系统设置")
    .accessibilityValue(allowed ? "已授权" : "未授权")
  }
}

private struct PreviewBar: View {
  let section: SectionID
  let model: MenuController
  @ViewState private var hovered: String?
  private let trackHeight: CGFloat = 46
  private var items: [Item] { model.layout.items(in: section) }
  private var editable: Bool { model.trusted && model.storageError == nil && !model.busy }
  private var insertionIndex: Int? {
    get { model.insertions[section] }
    nonmutating set { model.insertions[section] = newValue }
  }

  var body: some View {
    VStack(spacing: 7) {
      HStack(spacing: 7) {
        Image(systemName: section.symbol)
          .font(.system(size: 14, weight: .medium))
          .foregroundStyle(.secondary).frame(width: 18).accessibilityHidden(true)
        Text(section.title).font(.headline)
        Text("\(items.count)")
          .font(.caption.weight(.medium).monospacedDigit())
          .foregroundStyle(.secondary)
          .padding(.horizontal, 6).frame(minWidth: 20, minHeight: 18)
          .background(Color.primary.opacity(0.07), in: Capsule())
        Spacer()
        Text(section.detail).font(.callout).foregroundStyle(.secondary)
      }
      track
    }
  }

  private var track: some View {
    let widths = items.map { model.width($0.id) }
    let metrics = PreviewMetrics(widths: widths)
    let rowWidth = widths.reduce(0, +) + CGFloat(max(0, widths.count - 1)) * PreviewMetrics.spacing
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    let targeted = insertionIndex != nil
    return GeometryReader { viewport in
      // Drop coordinates are local to the scrolling row. Only the extra
      // centering inset is outside PreviewMetrics' coordinate system.
      let inset = max(PreviewMetrics.padding, (viewport.size.width - rowWidth) / 2)
      let offset = inset - PreviewMetrics.padding
      ScrollView(.horizontal) {
        HStack(spacing: PreviewMetrics.spacing) {
          ForEach(items) { item in
            tile(item)
          }
        }
        .padding(.horizontal, inset)
        .frame(height: trackHeight)
        .contentShape(Rectangle())
        .overlay {
          if items.isEmpty && !targeted {
            Text(model.trusted ? "将图标拖到这里" : "等待授权").font(.callout)
              .foregroundStyle(.tertiary).allowsHitTesting(false)
          }
        }
        .overlay(alignment: .leading) {
          if let insertionIndex {
            let x =
              items.isEmpty ? viewport.size.width / 2 : metrics.line(at: insertionIndex) + offset
            Capsule().fill(Color.accentColor).frame(width: 2, height: 28)
              .offset(x: x - 1).allowsHitTesting(false)
          }
        }
        .dropDestination(for: String.self, isEnabled: editable) { ids, session in
          defer { model.insertions.removeAll() }
          guard session.localSession != nil, let id = ids.first else { return }
          let index = metrics.index(x: session.location.x - offset)
          let anchor = model.layout.insertion(for: id, in: section, slot: index)
          model.move(id, to: section, at: anchor)
        }
        .onDropSessionUpdated { session in
          switch session.phase {
          case .active, .entering:
            insertionIndex = metrics.index(x: session.location.x - offset)
          default:
            insertionIndex = nil
          }
        }
      }
      .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
      .scrollIndicators(.hidden)
    }
    .frame(height: trackHeight)
    .background {
      shape.fill(Color.primary.opacity(0.035))
        .overlay(shape.fill(Color.accentColor.opacity(targeted ? 0.09 : 0)))
        .animation(.easeInOut(duration: 0.14), value: targeted)
    }
    .clipShape(shape)
    .overlay {
      shape.strokeBorder(
        targeted ? Color.accentColor : Color.primary.opacity(0.1),
        lineWidth: targeted ? 1.5 : 0.75
      )
      .animation(.easeInOut(duration: 0.14), value: targeted)
      .allowsHitTesting(false)
    }
  }

  @ViewBuilder private func tile(_ item: Item) -> some View {
    let icon = PreviewIcon(model: model, item: item)
      .background {
        RoundedRectangle(cornerRadius: 7)
          .fill(Color.primary.opacity(hovered == item.id ? 0.08 : 0))
          .padding(.horizontal, -2)
          .animation(.easeOut(duration: 0.12), value: hovered == item.id)
      }
      .onHover { inside in
        if inside { hovered = item.id } else if hovered == item.id { hovered = nil }
      }
    if item.isFixed || !editable {
      icon
    } else {
      icon.draggable(item.id)
        .contextMenu {
          ForEach(
            SectionID.allCases.filter {
              $0 != section && item.canMove(to: $0, hasShortcut: model.layout.shortcut != nil)
            }, id: \.self
          ) { destination in
            Button(destination.title, systemImage: destination.symbol) {
              model.move(item.id, to: destination)
            }
          }
        }
    }
  }
}

private struct PreviewIcon: View {
  let model: MenuController
  let item: Item

  var body: some View {
    Image(nsImage: model.icon(item.id))
      .resizable().scaledToFit()
      .frame(width: model.width(item.id), height: PreviewMetrics.height)
      .clipShape(RoundedRectangle(cornerRadius: 4))
      .frame(height: 36)
      .contentShape(Rectangle()).help(item.name).accessibilityLabel(item.name)
  }
}

struct IconStrip: View {
  let model: MenuController

  var body: some View {
    let items = model.layout.items(in: .popover)
    HStack(spacing: 6) {
      if model.trusted && !items.isEmpty {
        ScrollView(.horizontal) {
          HStack(spacing: PreviewMetrics.spacing) {
            ForEach(items) { item in
              Button {
                model.activate(item.id)
              } label: {
                PreviewIcon(model: model, item: item)
              }
              .buttonStyle(.plain)
              .help(item.name)
              .accessibilityLabel(item.name)
            }
          }
        }
        .scrollIndicators(.hidden)
        .frame(height: 36)
      } else {
        Text(model.trusted ? "在控制面板添加图标" : "请先授权辅助功能")
          .lineLimit(1)
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity)
      }
      Divider().frame(height: 20)
      Button {
        model.showPanel?()
      } label: {
        Image(systemName: "slider.horizontal.3")
          .font(.system(size: 16, weight: .medium))
          .frame(width: 32, height: 34).contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .help("打开控制面板")
      .accessibilityLabel("打开控制面板")
    }
    .padding(.horizontal, 10)
    .frame(maxHeight: .infinity)
  }
}
