import Foundation

/// The identity of a hosted item includes its live process. A recycled PID
/// or a newly launched copy must not inherit a stale AX element.
public struct OnlineItem: Equatable, Sendable {
  public let item: Item
  public let pid: Int32
  public let bundle: String
  public var id: String { item.id }

  public init(item: Item, pid: Int32, bundle: String) {
    self.item = item
    self.pid = pid
    self.bundle = bundle
  }

  public static func restore(
    layout: Layout, running: [Int32: String],
    name: (Int32) -> String
  ) -> [Self] {
    let owners = Dictionary(grouping: running.keys, by: { running[$0] ?? "" })
    return layout.savedIDs.compactMap { id in
      guard let separator = id.firstIndex(of: "/") else { return nil }
      let bundle = String(id[..<separator])
      guard !bundle.isEmpty, let candidates = owners[bundle], candidates.count == 1,
        let pid = candidates.first
      else { return nil }
      return Self(item: Item(id: id, name: name(pid)), pid: pid, bundle: bundle)
    }
  }

  public static func merge(
    scanned: [Self], previous: [Self], running: [Int32: String], layout: Layout,
    suppressed: Set<String>
  ) -> [Self] {
    let seen = Set(scanned.map(\.id))
    return scanned
      + previous.filter {
        !seen.contains($0.id) && $0.id != SystemItem.control && running[$0.pid] == $0.bundle
          && (layout.group(of: $0.id) != .visible || suppressed.contains($0.bundle))
      }
  }
}

public struct VisibilityRequest: Equatable, Sendable {
  public let allowed: Set<String>
  public let excluded: Set<String>
  public let hiddenSystemItems: Set<Int>
}

public struct VisibilityPlan: Equatable, Sendable {
  public let request: VisibilityRequest?
  public let split: Set<String>
  public let unsupported: Set<String>

  public init(
    items: [OnlineItem], layout: Layout, running: Set<String>, ownBundle: String?,
    revealing: String? = nil
  ) {
    var show = Set<String>()
    var hide = Set<String>()
    var unsupported = Set<String>()
    let protected: Set<String> = [
      "com.apple.MenuBarAgent", "com.apple.controlcenter", ownBundle ?? "",
    ]
    for entry in items where entry.id != SystemItem.control {
      let bundle = entry.bundle
      guard let group = layout.group(of: entry.id) else { continue }
      if group == .visible || entry.item.isFixed {
        show.insert(bundle)
      } else if !running.contains(bundle) || protected.contains(bundle) || bundle.hasPrefix("/") {
        unsupported.insert(entry.item.name)
      } else {
        hide.insert(bundle)
      }
    }
    split = hide.intersection(show)
    self.unsupported = unsupported
    var excluded = hide.subtracting(show)
    if let revealing { excluded.remove(revealing) }
    let allowed = running.union(protected).subtracting(excluded).filter {
      !$0.isEmpty && !$0.hasPrefix("/")
    }
    let hiddenSystemItems: Set<Int> = excluded.contains("com.apple.TextInputMenuAgent") ? [4] : []
    request =
      excluded.isEmpty
      ? nil
      : VisibilityRequest(
        allowed: allowed, excluded: excluded, hiddenSystemItems: hiddenSystemItems)
  }
}

@MainActor
public protocol VisibilityToken: AnyObject {
  func invalidate()
}

/// Retain the old assertion until its successor is acknowledged. If activation
/// fails, times out or is superseded, no obsolete restriction may survive.
@MainActor
public final class VisibilitySession {
  public typealias Start =
    @MainActor (
      VisibilityRequest, @escaping @Sendable (Bool) -> Void
    ) -> (any VisibilityToken)?

  private let start: Start
  private let timeout: Duration
  private var generation: UInt64 = 0
  private var active: (any VisibilityToken)?
  private var candidate: (any VisibilityToken)?
  private var timer: Task<Void, Never>?
  private var waiter: CheckedContinuation<Bool, Never>?
  public private(set) var current: VisibilityRequest?

  public init(timeout: Duration = .seconds(2), start: @escaping Start) {
    self.timeout = timeout
    self.start = start
  }

  public func release() {
    generation &+= 1
    timer?.cancel()
    timer = nil
    candidate?.invalidate()
    candidate = nil
    active?.invalidate()
    active = nil
    current = nil
    waiter?.resume(returning: false)
    waiter = nil
  }

  @discardableResult
  public func apply(_ request: VisibilityRequest?) async -> Bool {
    guard let request else {
      release()
      return true
    }
    if waiter != nil { release() }
    if current == request { return true }
    generation &+= 1
    let ticket = generation
    return await withCheckedContinuation { continuation in
      waiter = continuation
      candidate = start(request) { [weak self] success in
        Task { @MainActor in
          self?.finish(ticket, request, success: success)
        }
      }
      guard candidate != nil else {
        release()
        return
      }
      timer = Task { [weak self, timeout] in
        do { try await Task.sleep(for: timeout) } catch { return }
        self?.finish(ticket, request, success: false)
      }
    }
  }

  private func finish(_ ticket: UInt64, _ request: VisibilityRequest, success: Bool) {
    guard ticket == generation, let waiter else { return }
    guard success else {
      release()
      return
    }
    timer?.cancel()
    timer = nil
    active?.invalidate()
    active = candidate
    candidate = nil
    current = request
    self.waiter = nil
    waiter.resume(returning: true)
  }
}
