import AppKit
import Carbon.HIToolbox
import MenuBarCore

extension Shortcut {
  init?(event: NSEvent) {
    var modifiers = Modifiers()
    if event.modifierFlags.contains(.command) { modifiers.insert(.command) }
    if event.modifierFlags.contains(.option) { modifiers.insert(.option) }
    if event.modifierFlags.contains(.control) { modifiers.insert(.control) }
    if event.modifierFlags.contains(.shift) { modifiers.insert(.shift) }
    let key: String
    switch Int(event.keyCode) {
    case kVK_Space: key = "空格"
    case kVK_Tab: key = "⇥"
    case kVK_Return, kVK_ANSI_KeypadEnter: key = "↩"
    case kVK_Delete: key = "⌫"
    case kVK_ForwardDelete: key = "⌦"
    case kVK_LeftArrow: key = "←"
    case kVK_RightArrow: key = "→"
    case kVK_UpArrow: key = "↑"
    case kVK_DownArrow: key = "↓"
    case kVK_Home: key = "↖"
    case kVK_End: key = "↘"
    case kVK_PageDown: key = "⇟"
    case kVK_PageUp: key = "⇞"
    default:
      let text =
        event.characters(byApplyingModifiers: []) ?? event.charactersIgnoringModifiers ?? ""
      if let scalar = text.unicodeScalars.first, (0xF704...0xF726).contains(scalar.value) {
        key = "F\(scalar.value - 0xF704 + 1)"
      } else {
        key = text.isEmpty ? "键 \(event.keyCode)" : text.uppercased()
      }
    }
    self.init(keyCode: event.keyCode, modifiers: modifiers, keyName: key)
  }

  var carbonFlags: UInt32 {
    var flags = 0
    if modifiers.contains(.command) { flags |= cmdKey }
    if modifiers.contains(.option) { flags |= optionKey }
    if modifiers.contains(.control) { flags |= controlKey }
    if modifiers.contains(.shift) { flags |= shiftKey }
    return UInt32(flags)
  }
}

/// One application event handler, no system-wide keyboard monitor. The old
/// registration stays live until both the replacement and its layout are saved.
@MainActor
final class GlobalHotKey {
  enum Failure: Error { case unavailable }
  private var handler: EventHandlerRef?
  private var registration: EventHotKeyRef?
  private var serial: UInt32 = 0
  private let signature: OSType = 0x4D42_4152  // MBAR
  var onPress: (() -> Void)?

  private func installHandler() throws {
    if handler != nil { return }
    var type = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    let result = InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, context in
        guard let event, let context else { return OSStatus(eventNotHandledErr) }
        var key = EventHotKeyID()
        let status = GetEventParameter(
          event, EventParamName(kEventParamDirectObject),
          EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
        guard status == noErr else { return status }
        let owner = Unmanaged<GlobalHotKey>.fromOpaque(context).takeUnretainedValue()
        let received = key
        return MainActor.assumeIsolated {
          guard received.signature == owner.signature, received.id == owner.serial else {
            return OSStatus(eventNotHandledErr)
          }
          owner.onPress?()
          return noErr
        }
      }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    guard result == noErr else { throw Failure.unavailable }
  }

  func replace(with shortcut: Shortcut?, persist: () throws -> Void) throws {
    var next: EventHotKeyRef?
    let id = serial &+ 1
    if let shortcut {
      try installHandler()
      let result = RegisterEventHotKey(
        UInt32(shortcut.keyCode), shortcut.carbonFlags,
        EventHotKeyID(signature: signature, id: id), GetApplicationEventTarget(),
        UInt32(kEventHotKeyExclusive), &next)
      guard result == noErr, next != nil else { throw Failure.unavailable }
    }
    do {
      try persist()
    } catch {
      if let next { UnregisterEventHotKey(next) }
      throw error
    }
    if let registration { UnregisterEventHotKey(registration) }
    registration = next
    serial = id
  }

  func stop() {
    if let registration { UnregisterEventHotKey(registration) }
    if let handler { RemoveEventHandler(handler) }
    registration = nil
    handler = nil
  }

  isolated deinit { stop() }
}
