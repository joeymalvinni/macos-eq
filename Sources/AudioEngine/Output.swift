import AudioToolbox
import CoreAudio

/// The system default output device.
public struct Output: Equatable, Sendable {
  public static let builtInHeadphonesUID = "BuiltInHeadphoneOutputDevice"
  public static let eqMacCaptureUID = "EQMOutputCapture"

  public let id: AudioObjectID
  public let uid: String
  public let name: String
  public let sampleRate: Double
  public let transport: UInt32

  public init(id: AudioObjectID, uid: String, name: String, sampleRate: Double, transport: UInt32) {
    self.id = id
    self.uid = uid
    self.name = name
    self.sampleRate = sampleRate
    self.transport = transport
  }

  public static func current() throws -> Output {
    let id = try HAL.read(
      kAudioHardwarePropertyDefaultOutputDevice, of: HAL.system, as: AudioObjectID(0))
    return Output(
      id: id,
      uid: try HAL.readString(kAudioDevicePropertyDeviceUID, of: id),
      name: try HAL.readString(kAudioObjectPropertyName, of: id),
      sampleRate: try HAL.read(kAudioDevicePropertyNominalSampleRate, of: id, as: 0.0),
      transport: try HAL.read(kAudioDevicePropertyTransportType, of: id, as: UInt32(0)))
  }

  public var isBuiltInHeadphones: Bool { uid == Self.builtInHeadphonesUID }

  /// Virtual and aggregate devices, including eqMac, would feed processed audio back into a tap.
  public var isPhysical: Bool {
    transport != kAudioDeviceTransportTypeVirtual
      && transport != kAudioDeviceTransportTypeAggregate
      && !name.localizedCaseInsensitiveContains("eqmac")
  }
}

extension Output {
  private static let volumeSelector = kAudioHardwareServiceDeviceProperty_VirtualMainVolume

  public func volume() throws -> Float {
    try HAL.read(Self.volumeSelector, of: id, scope: kAudioDevicePropertyScopeOutput, as: Float(0))
  }

  public func isMuted() throws -> Bool {
    try HAL.read(
      kAudioDevicePropertyMute, of: id, scope: kAudioDevicePropertyScopeOutput, as: UInt32(0))
      != 0
  }

  public func setVolume(_ level: Float) throws {
    try writeIfStillDefault((0...1).clamp(level), to: Self.volumeSelector)
  }

  public func setMuted(_ muted: Bool) throws {
    try writeIfStillDefault(UInt32(muted ? 1 : 0), to: kAudioDevicePropertyMute)
  }

  private func writeIfStillDefault<Value>(_ value: Value, to selector: AudioObjectPropertySelector)
    throws
  {
    guard try Self.current().uid == uid else { throw AudioError("Output changed") }
    try HAL.write(value, to: selector, of: id, scope: kAudioDevicePropertyScopeOutput)
  }
}
