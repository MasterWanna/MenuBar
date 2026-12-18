import Foundation

public enum Group: String, Codable, CaseIterable, Sendable {
  case visible, popover, hidden
}

public struct Item: Identifiable, Equatable, Sendable {
  public let id: String
  public let name: String
  public let isFixed: Bool
  public let isReserved: Bool

  public init(id: String, name: String, isFixed: Bool = false, isReserved: Bool = false) {
    self.id = id
    self.name = name
    self.isFixed = isFixed || isReserved
    self.isReserved = isReserved
  }

  public static let control = Item(id: SystemItem.control, name: "MenuBar")

  public func canMove(to group: Group, hasShortcut: Bool = false) -> Bool {
    !isFixed && (id != SystemItem.control || group != .hidden || hasShortcut)
  }
}

public enum Insertion: Equatable, Sendable {
  case before(String)
  case after(String)
  case end
}

/// Persist only stable identities. Dormant entries retain their slots while their app is closed.
public struct Layout: Equatable, Sendable {
  private struct Slot: Codable, Equatable {
    let id: String
    let group: Group
  }

  private struct Document: Codable {
    let version: Int
    let slots: [Slot]
    let shortcut: Shortcut?
  }

  private var slots: [Slot] = []
  private var active: [String: Item] = [:]
  public private(set) var shortcut: Shortcut?

  public init() {}

  public var controlVisible: Bool { (group(of: SystemItem.control) ?? .visible) == .visible }

  /// Our own button uses NSStatusItem visibility, independent of other apps.
  public var concealedIDs: Set<String> {
    Set((items(in: .popover) + items(in: .hidden)).map(\.id)).subtracting([SystemItem.control])
  }

  @discardableResult
  public mutating func setShortcut(_ value: Shortcut?) -> Bool {
    shortcut = value
    guard value == nil,
      let index = slots.firstIndex(where: { $0.id == SystemItem.control && $0.group == .hidden })
    else { return false }
    slots[index] = Slot(id: SystemItem.control, group: .popover)
    return true
  }

  public mutating func update(_ items: [Item]) {
    let reserved = Set(items.filter(\.isReserved).map(\.id))
    slots.removeAll { reserved.contains($0.id) || SystemItem.persistentID($0.id) == nil }
    var items = items.filter { !$0.isReserved && SystemItem.persistentID($0.id) != nil }
    if group(of: SystemItem.control) != nil
      && !items.contains(where: { $0.id == SystemItem.control })
    {
      items.append(.control)
    }
    active = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    var known = Set(slots.map(\.id))
    for index in slots.indices
    where active[slots[index].id]?.isFixed == true {
      slots[index] = Slot(id: slots[index].id, group: .visible)
    }
    // Keep a newly launched app at its native position without moving existing apps.
    var right: String?
    for item in items.reversed() {
      if known.insert(item.id).inserted {
        // Earlier releases discarded the visual support agent's saved hidden
        // slot. Seed it only on discovery, never over an explicit placement.
        if item.id == SystemItem.visualSupport && !item.isFixed {
          slots.append(Slot(id: item.id, group: .hidden))
          continue
        }
        let index = slots.firstIndex { $0.id == right } ?? slots.endIndex
        slots.insert(Slot(id: item.id, group: .visible), at: index)
      }
      if group(of: item.id) == .visible { right = item.id }
    }
  }

  public func items(in group: Group) -> [Item] {
    slots.compactMap { $0.group == group ? active[$0.id] : nil }
  }

  /// Bootstrapping while the system bar is unavailable must not depend on
  /// active items. Preserve the saved IDs until the first live AX inventory.
  public var savedIDs: [String] { slots.map(\.id) }

  public func group(of id: String) -> Group? {
    slots.first { $0.id == id }?.group
  }

  /// A drop slot is a gap in the displayed row. Removing the source closes
  /// one gap to its right. Never choose the source itself as an anchor.
  public func insertion(for id: String, in group: Group, slot: Int) -> Insertion {
    var row = items(in: group).map(\.id)
    var gap = min(row.count, max(0, slot))
    if let source = row.firstIndex(of: id) {
      row.remove(at: source)
      if gap > source { gap -= 1 }
    }
    return gap == row.count ? .end : .before(row[gap])
  }

  @discardableResult
  public mutating func move(_ id: String, to group: Group, at insertion: Insertion = .end) -> Bool {
    guard active[id]?.canMove(to: group, hasShortcut: shortcut != nil) == true else { return false }
    var next = slots.filter { $0.id != id }
    let index: Int
    switch insertion {
    case .end:
      index = next.endIndex
    case .before(let target), .after(let target):
      guard active[target] != nil,
        let anchor = next.firstIndex(where: { $0.group == group && $0.id == target })
      else { return false }
      index = anchor + (insertion == .after(target) ? 1 : 0)
    }
    next.insert(Slot(id: id, group: group), at: index)
    guard next != slots else { return false }
    slots = next
    return true
  }

  public init(contentsOf url: URL, saveMigration: Bool = false) throws {
    self.init()
    guard FileManager.default.fileExists(atPath: url.path) else { return }
    let document = try JSONDecoder().decode(Document.self, from: Data(contentsOf: url))
    guard document.version == 1, Set(document.slots.map(\.id)).count == document.slots.count,
      document.slots.allSatisfy({ !$0.id.isEmpty })
    else { throw CocoaError(.fileReadCorruptFile) }
    var seen = Set<String>()
    slots = document.slots.compactMap { slot in
      guard let id = SystemItem.persistentID(slot.id), seen.insert(id).inserted else { return nil }
      return Slot(id: id, group: slot.group)
    }
    setShortcut(document.shortcut)
    if group(of: SystemItem.control) != nil { active[SystemItem.control] = .control }
    if saveMigration && document.slots != slots { try save(to: url) }
  }

  public func save(to url: URL) throws {
    let data = try JSONEncoder().encode(Document(version: 1, slots: slots, shortcut: shortcut))
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url, options: .atomic)
  }
}
