import Foundation

public struct Shortcut: Codable, Equatable, Sendable {
  public struct Modifiers: OptionSet, Codable, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let command = Self(rawValue: 1)
    public static let option = Self(rawValue: 2)
    public static let control = Self(rawValue: 4)
    public static let shift = Self(rawValue: 8)
  }

  public let keyCode: UInt16
  public let modifiers: Modifiers
  public let keyName: String

  public init?(keyCode: UInt16, modifiers: Modifiers, keyName: String) {
    guard keyCode < 128, keyCode != 53, !(54...63).contains(keyCode),
      !modifiers.isEmpty, modifiers.isSubset(of: [.command, .option, .control, .shift]),
      !keyName.isEmpty
    else { return nil }
    self.keyCode = keyCode
    self.modifiers = modifiers
    self.keyName = keyName
  }

  public init(from decoder: Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    guard
      let valid = try Self(
        keyCode: values.decode(UInt16.self, forKey: .keyCode),
        modifiers: values.decode(Modifiers.self, forKey: .modifiers),
        keyName: values.decode(String.self, forKey: .keyName))
    else {
      throw DecodingError.dataCorruptedError(
        forKey: .keyCode, in: values, debugDescription: "Invalid shortcut")
    }
    self = valid
  }

  public var display: String {
    var result = ""
    if modifiers.contains(.control) { result += "⌃" }
    if modifiers.contains(.option) { result += "⌥" }
    if modifiers.contains(.shift) { result += "⇧" }
    if modifiers.contains(.command) { result += "⌘" }
    return result + keyName
  }
}
