import AudioToolbox
import CoreAudio
import DSP
import Foundation

public struct Failure: Error, CustomStringConvertible {
  public let description: String
  public init(_ message: String) { description = message }
}
private let system = AudioObjectID(kAudioObjectSystemObject)
private func check(_ status: OSStatus, _ operation: String) throws {
  if status != noErr { throw Failure("\(operation) failed (Core Audio \(status))") }
}
private func get<T>(
  _ id: AudioObjectID, _ key: AudioObjectPropertySelector, _ initial: T,
  _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
) throws -> T {
  var address = AudioObjectPropertyAddress(mSelector: key, mScope: scope, mElement: 0)
  var value = initial
  var size = UInt32(MemoryLayout<T>.size)
  try withUnsafeMutablePointer(to: &value) {
    try check(AudioObjectGetPropertyData(id, &address, 0, nil, &size, $0), "Read \(key) on \(id)")
  }
  return value
}
private func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) throws -> String {
  guard let value = try get(id, selector, nil as Unmanaged<CFString>?) else {
    throw Failure("Missing device identifier")
  }
  return value.takeRetainedValue() as String
}
public struct Output: Equatable {
  public static let builtInHeadphonesUID = "BuiltInHeadphoneOutputDevice"
  /// eqMac's virtual capture device.
  public static let eqMacCaptureUID = "EQMOutputCapture"

  public let id: AudioObjectID, uid: String, name: String, rate: Double, transport: UInt32
  public var isBuiltInHeadphones: Bool { uid == Self.builtInHeadphonesUID }
  public static func current() throws -> Output {
    let id = try get(system, kAudioHardwarePropertyDefaultOutputDevice, UInt32(0))
    return try Output(
      id: id, uid: string(id, kAudioDevicePropertyDeviceUID),
      name: string(id, kAudioObjectPropertyName),
      rate: get(id, kAudioDevicePropertyNominalSampleRate, 0.0),
      transport: get(id, kAudioDevicePropertyTransportType, UInt32(0)))
  }
}
private func ownProcess() throws -> AudioObjectID {
  var address = AudioObjectPropertyAddress(
    mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
    mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
  var pid = getpid()
  var id: UInt32 = 0
  var size: UInt32 = 4
  try check(
    AudioObjectGetPropertyData(system, &address, 4, &pid, &size, &id), "Find renderer process")
  guard id != 0 else { throw Failure("Cannot exclude renderer") }
  return id
}
public final class Route {
  public let output: Output
  private var device: UInt32 = 0, callback: AudioDeviceIOProcID?
  private var taps: [UInt32] = []
  private var session: Int32 = -1
  public let groups: [[UInt32]]
  private let engine: OpaquePointer
  public var frames: UInt64 { readStats(engine).frames }
  public var errors: UInt64 { readStats(engine).errors }
  public var discontinuities: UInt64 { readStats(engine).discontinuities }
  /// Session maximum of post-DSP 4× reconstructed peaks, in linear units.
  public var peak: Float { readStats(engine).peak }
  public var reductionDB: Float { -20 * log10(max(0.000001, 1 - readStats(engine).reduction)) }
  /// Maximum absolute output sample since the previous read. Single consumer.
  public func takePeak() -> Float { takeOutputPeak(engine) }

  private var spectrum: Spectrum?
  public func showSpectrum(_ enabled: Bool) {
    guard enabled != (spectrum != nil) else { return }
    spectrum = enabled ? Spectrum(rate: output.rate) : nil
    enableSpectrum(engine, spectrum != nil)
  }
  public func spectrumLevels() -> [Float] { spectrum?.read(engine) ?? [] }

  public convenience init(
    output: Output, settings: Settings, groups: [[UInt32]] = [], levels: [Float] = []
  )
    throws
  {
    try self.init(
      output: output, plan: settings.plan(rate: output.rate), groups: groups, levels: levels)
  }
  public init(
    output: Output, plan: Plan, groups: [[UInt32]] = [], levels: [Float] = [],
    isolatedClient: UInt32? = nil
  ) throws {
    guard plan.rate == output.rate else { throw Failure("Sample rate changed") }
    let ids = groups.flatMap { $0 }
    guard groups.count < Int(DSPMaxMixBuses), groups.count == levels.count,
      !groups.contains(where: { $0.isEmpty }), Set(ids).count == ids.count, !ids.contains(0),
      levels.allSatisfy({ (0...1).contains($0) })
    else { throw Failure("Invalid mixer configuration") }
    self.groups = groups
    self.output = output
    guard output.isPhysical else {
      throw Failure("Quit eqMac and select a physical stereo output first.")
    }
    guard let engine = engineCreate(output.rate) else {
      throw Failure("Unsupported sample rate \(output.rate) Hz")
    }
    self.engine = engine
    do {
      let lock = FileManager.default.temporaryDirectory.appendingPathComponent(
        "local.macos-eq.lock")
      session = open(lock.path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
      guard session >= 0, flock(session, LOCK_EX | LOCK_NB) == 0 else {
        throw Failure("Volume Control is already running")
      }
      try plan.apply(engine)
      guard setBusCount(engine, Int32(groups.count + 1)) else {
        throw Failure("Invalid mixer configuration")
      }
      for (index, gain) in levels.enumerated() { try setLevel(index, gain) }
      try start(isolatedClient: isolatedClient)
    } catch {
      stop()
      throw error
    }
  }
  public func submit(_ plan: Plan) -> Bool {
    guard plan.rate == output.rate else { return false }
    do {
      try plan.apply(engine)
      return true
    } catch { return false }
  }
  public func update(_ settings: Settings) throws {
    try settings.plan(rate: output.rate).apply(engine)
  }
  public func setLevel(_ index: Int, _ gain: Float) throws {
    guard groups.indices.contains(index), setBusGain(engine, Int32(index + 1), gain) else {
      throw Failure("Invalid app level")
    }
  }
  public func inputPeak(_ index: Int) -> Float { busPeak(engine, Int32(index + 1)) }
  private func start(isolatedClient: UInt32?) throws {
    let own = try ownProcess()
    let excluded = groups.flatMap { $0 }
    guard !excluded.contains(own) else { throw Failure("Cannot capture the renderer") }
    let rest: CATapDescription
    if let isolatedClient {
      guard isolatedClient != own, isolatedClient != 0, groups.isEmpty else {
        throw Failure("Invalid isolated audio source")
      }
      rest = CATapDescription(processes: [isolatedClient], deviceUID: output.uid, stream: 0)
    } else {
      rest = CATapDescription(
        excludingProcesses: [own] + excluded, deviceUID: output.uid, stream: 0)
    }
    let descriptions =
      [rest] + groups.map { CATapDescription(processes: $0, deviceUID: output.uid, stream: 0) }
    var subTaps = [[String: Any]]()
    for desc in descriptions {
      desc.name = "Volume Control \(taps.count)"
      desc.isPrivate = true
      desc.muteBehavior = .mutedWhenTapped
      var tap: UInt32 = 0
      try check(AudioHardwareCreateProcessTap(desc, &tap), "Create process tap")
      taps.append(tap)
      let format = try get(tap, kAudioTapPropertyFormat, AudioStreamBasicDescription())
      guard format.mSampleRate == output.rate, format.mChannelsPerFrame == 2 else {
        throw Failure("Tap and stereo output formats disagree")
      }
      subTaps.append([
        kAudioSubTapUIDKey: try string(tap, kAudioTapPropertyUID),
        kAudioSubTapDriftCompensationKey: output.transport != kAudioDeviceTransportTypeBuiltIn,
      ])
    }
    let config: [String: Any] = [
      kAudioAggregateDeviceNameKey: "Volume Control Private",
      kAudioAggregateDeviceUIDKey: UUID().uuidString,
      kAudioAggregateDeviceIsPrivateKey: true,
      kAudioAggregateDeviceMainSubDeviceKey: output.uid,
      kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: output.uid]],
      kAudioAggregateDeviceTapListKey: subTaps,
    ]
    try check(
      AudioHardwareCreateAggregateDevice(config as CFDictionary, &device),
      "Create private aggregate")
    for scope in [kAudioDevicePropertyScopeInput, kAudioDevicePropertyScopeOutput] {
      // kAudioDevicePropertyStreamFormat describes only the first stream.
      // Validate every stream before interpreting the aggregate's buffers.
      var address = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyStreams, mScope: scope, mElement: 0)
      var size: UInt32 = 0
      try check(
        AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size), "Read stream count")
      guard size > 0 else { throw Failure("Audio device has no streams") }
      var streams = [UInt32](repeating: 0, count: Int(size) / 4)
      try check(
        AudioObjectGetPropertyData(device, &address, 0, nil, &size, &streams), "Read streams")
      var channels = 0
      for stream in streams.prefix(Int(size) / 4) {
        let f = try get(stream, kAudioStreamPropertyVirtualFormat, AudioStreamBasicDescription())
        guard f.mFormatID == kAudioFormatLinearPCM, f.mFormatFlags & kAudioFormatFlagIsFloat != 0,
          f.mBitsPerChannel == 32, f.mSampleRate == output.rate
        else { throw Failure("Expected Float32 at \(output.rate) Hz, got \(f)") }
        channels += Int(f.mChannelsPerFrame)
      }
      let expected = scope == kAudioDevicePropertyScopeInput ? 2 * taps.count : 2
      guard channels == expected else {
        throw Failure("Expected \(expected) channels, found \(channels)")
      }
    }
    try check(installRenderer(device, engine, &callback), "Register render callback")
    guard try Output.current() == output else { throw Failure("Output changed") }
    try check(AudioDeviceStart(device, callback), "Start playback")
  }
  public func stop() {
    if let callback {
      AudioDeviceStop(device, callback)
      AudioDeviceDestroyIOProcID(device, callback)
      self.callback = nil
    }
    if device != 0 {
      AudioHardwareDestroyAggregateDevice(device)
      device = 0
    }
    for tap in taps.reversed() { AudioHardwareDestroyProcessTap(tap) }
    taps.removeAll()
    if session >= 0 {
      close(session)
      session = -1
    }
  }
  deinit {
    stop()
    engineDelete(engine)
  }
}

extension Output {
  static let volumeKey = kAudioHardwareServiceDeviceProperty_VirtualMainVolume
  public var isPhysical: Bool {
    transport != kAudioDeviceTransportTypeVirtual && transport != kAudioDeviceTransportTypeAggregate
      && !name.lowercased().contains("eqmac")
  }
  public func volume() throws -> Float {
    try get(id, Self.volumeKey, Float(0), kAudioDevicePropertyScopeOutput)
  }
  public func muted() throws -> Bool {
    try get(id, kAudioDevicePropertyMute, UInt32(0), kAudioDevicePropertyScopeOutput) != 0
  }
  private func write<T>(_ key: UInt32, _ value: T) throws {
    guard try Self.current().uid == uid else { throw Failure("Output changed") }
    var a = AudioObjectPropertyAddress(
      mSelector: key, mScope: kAudioDevicePropertyScopeOutput, mElement: 0)
    var copy = value
    try withUnsafePointer(to: &copy) {
      try check(
        AudioObjectSetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<T>.size), $0),
        "Adjust volume")
    }
  }
  public func setVolume(_ level: Float) throws { try write(Self.volumeKey, min(1, max(0, level))) }
  public func setMuted(_ muted: Bool) throws {
    try write(kAudioDevicePropertyMute, UInt32(muted ? 1 : 0))
  }
}
public struct AudioClient: Equatable {
  public let id: UInt32, pid: pid_t, bundle: String, playing: Bool
  public static func list() throws -> [AudioClient] {
    var a = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal,
      mElement: 0)
    var size: UInt32 = 0
    try check(AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size), "Find audio clients")
    var ids = [UInt32](repeating: 0, count: Int(size) / 4)
    guard !ids.isEmpty else { return [] }
    try check(AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids), "Read audio clients")
    return ids.prefix(Int(size) / 4).compactMap { id in
      guard let pid = try? get(id, kAudioProcessPropertyPID, pid_t(0)), pid > 0, pid != getpid()
      else { return nil }
      return AudioClient(
        id: id, pid: pid, bundle: (try? string(id, kAudioProcessPropertyBundleID)) ?? "",
        playing: (try? get(id, kAudioProcessPropertyIsRunningOutput, UInt32(0))) == 1)
    }
  }
}
