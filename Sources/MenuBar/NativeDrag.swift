import AppKit
import MenuBarCore

@MainActor
enum NativeDrag {
  private static var idle: Bool {
    !CGEventSource.buttonState(.combinedSessionState, button: .left)
      && !CGEventSource.buttonState(.combinedSessionState, button: .right)
      && !CGEventSource.buttonState(.combinedSessionState, button: .center)
      && CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .mouseMoved) > 0.12
  }

  static func run(_ move: Drag, in snapshot: BarSnapshot, retry: Bool) async -> Bool {
    let movable =
      snapshot.managed.contains { $0.id == move.source && !$0.item.isFixed && !$0.folded }
    guard AXIsProcessTrusted(), !Task.isCancelled, movable,
      let source = snapshot.rectangle(move.source),
      let anchor = snapshot.rectangle(move.anchor),
      snapshot.bar.contains(anchor.center), snapshot.bar.contains(source.center),
      let events = CGEventSource(stateID: .privateState)
    else { return false }
    events.localEventsSuppressionInterval = 0
    let start = source.center
    let end = CGPoint(x: move.before ? anchor.minX + 2 : anchor.maxX - 2, y: start.y)
    let distance = end.x - start.x
    guard abs(distance) > 5,
      !snapshot.icons.contains(where: { $0.item.isReserved && $0.frame.contains(end) })
    else { return false }

    // Never compete with a physical drag. All waiting happens before taking
    // the cursor out of normal operation.
    for _ in 0..<16 where !idle {
      try? await Task.sleep(for: .milliseconds(35))
      guard !Task.isCancelled else { return false }
    }
    guard idle, !Task.isCancelled, let origin = CGEvent(source: nil)?.location else { return false }
    let lead = CGPoint(x: start.x + min(8, abs(distance) / 3) * (distance > 0 ? 1 : -1), y: start.y)
    let path: [(CGEventType, CGPoint)] = [
      (.mouseMoved, start), (.leftMouseDown, start), (.leftMouseDragged, lead),
      (.leftMouseDragged, end), (.leftMouseDragged, end), (.leftMouseUp, end),
    ]
    var sequence: [CGEvent] = []
    var previous = start
    for (kind, point) in path {
      guard
        let event = CGEvent(
          mouseEventSource: events, mouseType: kind,
          mouseCursorPosition: point, mouseButton: .left)
      else { return false }
      event.flags = .maskCommand
      event.setIntegerValueField(.mouseEventClickState, value: kind == .leftMouseDragged ? 0 : 1)
      event.setIntegerValueField(.mouseEventDeltaX, value: Int64((point.x - previous.x).rounded()))
      sequence.append(event)
      previous = point
    }
    guard
      let restore = CGEvent(
        mouseEventSource: events, mouseType: .mouseMoved,
        mouseCursorPosition: origin, mouseButton: .left)
    else { return false }
    restore.flags = []
    return send(sequence, restore: restore, delay: retry ? 8000 : 5000)
  }

  /// WindowServer updates its internal pointer even with a private source.
  /// No suspension point, fallible event creation or cancellation between
  /// mouse-down and mouse-up. Restore the original point before showing it.
  private static func send(_ sequence: [CGEvent], restore: CGEvent, delay: useconds_t) -> Bool {
    var display = CGMainDisplayID()
    var count: UInt32 = 0
    guard CGGetDisplaysWithPoint(restore.location, 1, &display, &count) == .success,
      count == 1
    else { return false }
    guard idle, CGDisplayHideCursor(display) == .success else { return false }
    defer { CGDisplayShowCursor(display) }
    guard CGAssociateMouseAndMouseCursorPosition(0) == .success else { return false }
    defer { CGAssociateMouseAndMouseCursorPosition(1) }
    defer {
      restore.post(tap: .cgSessionEventTap)
      for _ in 0..<40 {
        if CGEvent(source: nil)?.location == restore.location { break }
        usleep(200)
      }
      if CGEvent(source: nil)?.location != restore.location {
        CGWarpMouseCursorPosition(restore.location)
      }
    }
    for event in sequence {
      event.post(tap: .cgSessionEventTap)
      usleep(event.type == .leftMouseDown ? delay * 2 : delay)
    }
    return true
  }
}
