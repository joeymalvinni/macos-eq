import CoreAudio
import Foundation

/// Typed access to Core Audio object properties.
enum HAL {
  static let system = AudioObjectID(kAudioObjectSystemObject)

  static func check(_ status: OSStatus, _ operation: @autoclosure () -> String) throws {
    guard status != noErr else { return }
    throw AudioError("\(operation()) failed (Core Audio error \(status))")
  }

  static func address(
    _ selector: AudioObjectPropertySelector,
    scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
  ) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(
      mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
  }

  static func read<Value>(
    _ selector: AudioObjectPropertySelector, of object: AudioObjectID,
    scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, as initial: Value
  ) throws -> Value {
    var address = address(selector, scope: scope)
    var value = initial
    var size = UInt32(MemoryLayout<Value>.size)
    try withUnsafeMutablePointer(to: &value) {
      try check(
        AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0),
        "Reading \(name(of: selector)) of object \(object)")
    }
    return value
  }

  static func readString(
    _ selector: AudioObjectPropertySelector, of object: AudioObjectID
  ) throws -> String {
    guard let value = try read(selector, of: object, as: nil as Unmanaged<CFString>?) else {
      throw AudioError("Object \(object) has no \(name(of: selector))")
    }
    return value.takeRetainedValue() as String
  }

  static func readObjects(
    _ selector: AudioObjectPropertySelector, of object: AudioObjectID,
    scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
  ) throws -> [AudioObjectID] {
    var address = address(selector, scope: scope)
    var size: UInt32 = 0
    try check(
      AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size),
      "Sizing \(name(of: selector))")
    var objects = [AudioObjectID](
      repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    guard !objects.isEmpty else { return [] }
    try check(
      AudioObjectGetPropertyData(object, &address, 0, nil, &size, &objects),
      "Reading \(name(of: selector))")
    return Array(objects.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
  }

  static func write<Value>(
    _ value: Value, to selector: AudioObjectPropertySelector, of object: AudioObjectID,
    scope: AudioObjectPropertyScope
  ) throws {
    var address = address(selector, scope: scope)
    var copy = value
    try withUnsafePointer(to: &copy) {
      try check(
        AudioObjectSetPropertyData(
          object, &address, 0, nil, UInt32(MemoryLayout<Value>.size), $0),
        "Writing \(name(of: selector))")
    }
  }

  /// Renders a selector as its four-character code, as Core Audio documents it.
  private static func name(of selector: AudioObjectPropertySelector) -> String {
    let bytes = withUnsafeBytes(of: selector.bigEndian) { Array($0) }
    let text = String(bytes: bytes, encoding: .ascii) ?? ""
    return text.allSatisfy({ $0.isLetter || $0.isNumber || $0 == " " })
      ? "'\(text)'" : "\(selector)"
  }
}
