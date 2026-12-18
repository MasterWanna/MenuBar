import Foundation
import Testing

@testable import MenuBarCore

private let stats = "eu.exelban.Stats"
private let input = "com.apple.TextInputMenuAgent"
private let guests = [
  "com.microsoft.OneDrive-mac", "clash", "uu", "docker", "terminal", "snip", input,
]

private func sample() -> (Layout, [OnlineItem]) {
  let entries = (Array(repeating: stats, count: 7) + guests).enumerated().map { index, bundle in
    OnlineItem(
      item: Item(id: "\(bundle)/status#\(index < 7 ? index : 0)", name: bundle),
      pid: index < 7 ? 1 : Int32(index), bundle: bundle)
  }
  var layout = Layout()
  layout.update(entries.map(\.item) + [.control])
  for (index, entry) in entries.enumerated() where index >= 7 {
    layout.move(entry.id, to: index < 12 ? .popover : .hidden)
  }
  layout.setShortcut(Shortcut(keyCode: 27, modifiers: .option, keyName: "-"))
  layout.move(SystemItem.control, to: .hidden)
  return (layout, entries)
}

private func plan(_ layout: Layout, _ items: [OnlineItem], revealing: String? = nil)
  -> VisibilityPlan
{
  VisibilityPlan(
    items: items, layout: layout, running: Set(items.map(\.bundle)).union(["new.app", "self"]),
    ownBundle: "self", revealing: revealing)
}

@Test func allSevenIndependentBundlesAreConcealedAndOnlyOneIsRevealed() throws {
  let (layout, entries) = sample()
  let normal = try #require(plan(layout, entries).request)
  #expect(normal.excluded == Set(guests))
  #expect(normal.allowed.isSuperset(of: [stats, "new.app", "self", "com.apple.MenuBarAgent"]))
  #expect(normal.allowed.isDisjoint(with: normal.excluded))
  #expect(layout.items(in: .popover).map(\.name) == Array(guests.prefix(5)))
  #expect(layout.items(in: .hidden).map(\.name) == ["snip", input, "MenuBar"])
  let opened = try #require(plan(layout, entries, revealing: "terminal").request)
  #expect(opened.excluded == Set(guests).subtracting(["terminal"]))
  #expect(opened.allowed == normal.allowed.union(["terminal"]))
  #expect(normal.hiddenSystemItems == [4])
  #expect(plan(layout, entries, revealing: input).request?.hiddenSystemItems == [])
  #expect(plan(layout, entries).request == normal)
}

@Test func visualSupportStatusIsManagedButItsCapsulesAreNot() {
  let owner = "com.apple.accessibility.AXVisualSupportAgent"
  #expect(!SystemItem.isTransient(owner: owner, identifier: ""))
  #expect(!SystemItem.isFixed(owner: owner, identifier: "", isSelf: false))
  for key in [
    "live-activity-pill-session", "av-module-pill-camera",
    "menu-bar-overflow-indicator", "menu-bar-overflow-indicator-expanded",
  ] {
    #expect(SystemItem.isTransient(owner: owner, identifier: key))
    #expect(SystemItem.persistentID("\(owner)/\(key)#0") == nil)
  }
}

@Test func visualSupportCanMoveBetweenAllGroupsAndSurviveNativeHiding() throws {
  var (layout, entries) = sample()
  let bundle = "com.apple.accessibility.AXVisualSupportAgent"
  let support = OnlineItem(
    item: Item(id: bundle + "/status#0", name: "无障碍服务"), pid: 77, bundle: bundle)
  entries.append(support)
  layout.update(entries.map(\.item))
  #expect(layout.items(in: .hidden).last == support.item)
  layout.move(support.id, to: .visible)
  layout.update(entries.map(\.item))
  let visible = try #require(plan(layout, entries).request)
  #expect(visible.allowed.contains(bundle))
  layout.move(support.id, to: .popover)
  let concealed = try #require(plan(layout, entries).request)
  #expect(concealed.excluded == Set(guests + [bundle]))
  #expect(concealed.allowed == visible.allowed.subtracting([bundle]))
  #expect(concealed.hiddenSystemItems == [4])
  let inputShown = try #require(plan(layout, entries, revealing: input).request)
  #expect(inputShown.hiddenSystemItems.isEmpty)
  #expect(inputShown.excluded.contains(bundle))
  #expect(plan(layout, entries, revealing: bundle).request == visible)
  let retained = OnlineItem.merge(
    scanned: Array(entries.dropLast()), previous: entries, running: [77: bundle],
    layout: layout, suppressed: concealed.excluded)
  layout.update(retained.map(\.item))
  #expect(layout.items(in: .popover).last == support.item)
  layout.move(support.id, to: .hidden)
  #expect(layout.items(in: .hidden).last == support.item)
  #expect(plan(layout, retained).request == concealed)
  layout.move(support.id, to: .visible)
  #expect(layout.items(in: .visible).last == support.item)
  #expect(plan(layout, retained).request == visible)
}

@Test func mixedBundleFailsOpenLocallyAndAllHiddenBundleLeavesTheAllowlist() throws {
  var (layout, items) = sample()
  layout.move(items[0].id, to: .popover)
  let mixed = plan(layout, items)
  #expect(mixed.split == [stats])
  #expect(mixed.request?.excluded == Set(guests))
  #expect(mixed.request?.allowed.contains(stats) == true)
  for i in 1..<7 { layout.move(items[i].id, to: .hidden) }
  #expect(plan(layout, items).split.isEmpty)
  #expect(plan(layout, items).request?.excluded == Set(guests + [stats]))
  for i in items { layout.move(i.id, to: .visible) }
  #expect(plan(layout, items).request == nil)
}

@Test func nativeHiddenItemsSurviveAXGapsButNotExitOrPIDReuse() {
  var (layout, items) = sample()
  var running: [Int32: String] = [:]
  for item in items { running[item.pid] = item.bundle }
  let visible = Array(items.prefix(7))
  let merged = OnlineItem.merge(
    scanned: visible, previous: items, running: running, layout: layout, suppressed: Set(guests))
  #expect(merged == items)
  running[items[7].pid] = nil
  running[items[8].pid] = "unrelated"
  let reduced = OnlineItem.merge(
    scanned: visible, previous: merged, running: running, layout: layout, suppressed: Set(guests))
  layout.update(reduced.map(\.item))
  #expect(layout.items(in: .popover).map(\.name) == ["uu", "docker", "terminal"])
  #expect(layout.group(of: items[7].id) == .popover)
  let relaunched = OnlineItem(item: items[7].item, pid: 112, bundle: guests[0])
  running[112] = guests[0]
  let again = OnlineItem.merge(
    scanned: visible + [relaunched], previous: reduced, running: running, layout: layout,
    suppressed: Set(guests))
  layout.update(again.map(\.item))
  #expect(layout.items(in: .popover).first == relaunched.item)
  #expect(again.filter { $0.id == relaunched.id } == [relaunched])
}

@Test func oneDriveSyncMessageIsNotPartOfAnItemsCacheKey() {
  let name = "OneDrive — 个人"
  for suffix in ["", "\n已备份和同步", "\r\n正在同步", "\n已暂停"] {
    let key = SystemItem.stableIdentifier(owner: guests[0], identifier: name + suffix)
    #expect(key == name)
    #expect(
      SystemItem.persistentID(guests[0] + "/" + name + suffix + "#0") == guests[0] + "/" + name
        + "#0")
  }
  #expect(SystemItem.stableIdentifier(owner: "other", identifier: "a\nb") == "a\nb")
}

@MainActor
private final class Token: VisibilityToken {
  var invalidations = 0
  func invalidate() { invalidations += 1 }
}

@Test @MainActor func swapOnlyAfterAcknowledgementAndFailOpenOnRejection() async throws {
  let (layout, items) = sample()
  let normal = try #require(plan(layout, items).request)
  let partial = try #require(plan(layout, items, revealing: "terminal").request)
  var tokens: [Token] = []
  let session = VisibilitySession { _, reply in
    if let last = tokens.last { #expect(last.invalidations == 0) }
    let token = Token()
    tokens.append(token)
    reply(tokens.count <= 2)
    return token
  }
  let first = await session.apply(normal)
  let unchanged = await session.apply(normal)
  #expect(first && unchanged && tokens.count == 1)
  await session.apply(partial)
  #expect(tokens.map(\.invalidations) == [1, 0])
  let rejected = await session.apply(normal)
  #expect(!rejected && session.current == nil)
  #expect(tokens.map(\.invalidations) == [1, 1, 1])
  session.release()
  #expect(tokens.allSatisfy { $0.invalidations == 1 })
}

@Test @MainActor func timeoutStopAndLateCallbackCannotReinstateHiding() async throws {
  let (layout, items) = sample()
  let request = try #require(plan(layout, items).request)
  var reply: (@Sendable (Bool) -> Void)?
  let token = Token()
  let session = VisibilitySession(timeout: .milliseconds(12)) { _, callback in
    reply = callback
    return token
  }
  let accepted = await session.apply(request)
  #expect(!accepted && token.invalidations == 1)
  reply?(true)
  await Task.yield()
  #expect(session.current == nil)
  let none = VisibilitySession { _, _ in nil }
  let unsupported = await none.apply(request)
  #expect(!unsupported && none.current == nil)
  let pending = Token()
  let cancellable = VisibilitySession { _, callback in
    reply = callback
    return pending
  }
  reply = nil
  let work = Task { await cancellable.apply(request) }
  while reply == nil { await Task.yield() }
  cancellable.release()
  reply?(true)
  let applied = await work.value
  #expect(!applied && pending.invalidations == 1 && cancellable.current == nil)
}

@Test func savedRowsCanBeRecoveredBeforeFirstAXSnapshot() {
  var (layout, items) = sample()
  let running = Dictionary(
    items.map { ($0.pid, $0.bundle) }, uniquingKeysWith: { first, _ in first })
  layout.update([.control])
  let restored = OnlineItem.restore(layout: layout, running: running) { running[$0] ?? "" }
  layout.update(restored.map(\.item))
  #expect(layout.items(in: .visible).count == 7)
  #expect(layout.items(in: .popover).count == 5)
  #expect(layout.items(in: .hidden).count == 3)
  #expect(Set(restored.map(\.id)) == Set(items.map(\.id)))
  #expect(OnlineItem.restore(layout: layout, running: [:]) { _ in "offline" }.isEmpty)
}

@Test @MainActor func replacingInFlightRequestAndReleasingAfterWakeCannotLeakTokens() async throws {
  let (layout, items) = sample()
  let normal = try #require(plan(layout, items).request)
  let open = try #require(plan(layout, items, revealing: "terminal").request)
  var callbacks: [@Sendable (Bool) -> Void] = []
  var tokens: [Token] = []
  let session = VisibilitySession { _, complete in
    let token = Token()
    tokens.append(token)
    callbacks.append(complete)
    return token
  }
  let old = Task { await session.apply(normal) }
  while callbacks.isEmpty { await Task.yield() }
  let new = Task { await session.apply(open) }
  while callbacks.count == 1 { await Task.yield() }
  callbacks[1](true)
  callbacks[0](true)
  let first = await old.value
  let second = await new.value
  #expect(!first && second)
  #expect(session.current == open)
  await session.apply(nil)
  #expect(tokens.map(\.invalidations) == [1, 1])
  #expect(session.current == nil)
}
