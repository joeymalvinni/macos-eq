import AudioToolbox
import CoreAudio
import DSP
import Foundation

/// Live processing of the default output: private process taps feed a private
/// aggregate device whose render callback runs the DSP engine. The caller
/// holds a `SessionLock` for as long as any route exists.
public final class Route {
  public struct MixGroup: Equatable, Sendable {
    public let clients: [AudioObjectID]
    public let level: Float

    public init(clients: [AudioObjectID], level: Float) {
      self.clients = clients
      self.level = level
    }
  }

  public enum TapLayout: Equatable, Sendable {
    /// Taps every app except this one. Each group gets its own tap and level,
    /// and the rest of the system plays at full level.
    case system(separating: [MixGroup])
    /// Taps one client and nothing else, for measurements.
    case isolated(AudioObjectID)

    var groups: [MixGroup] {
      if case .system(let groups) = self { groups } else { [] }
    }
  }

  public static let maximumSeparateGroups = Int(DSPMaxBuses) - 1

  public let output: Output
  public let layout: TapLayout
  private let renderer: Renderer
  private var pendingPlan: Plan?
  private var spectrum: SpectrumAnalyzer?
  private var taps: [AudioObjectID] = []
  private var device = AudioObjectID(0)
  private var procID: AudioDeviceIOProcID?

  public init(output: Output, plan: Plan, layout: TapLayout = .system(separating: [])) throws {
    guard output.isPhysical else {
      throw AudioError("Quit eqMac and select a physical stereo output first.")
    }
    guard plan.sampleRate == output.sampleRate else { throw AudioError("Sample rate changed") }
    try Self.validate(layout)
    self.output = output
    self.layout = layout
    renderer = try Renderer(sampleRate: output.sampleRate, busCount: layout.groups.count + 1)
    renderer.load(plan)
    for (index, group) in layout.groups.enumerated() {
      renderer.setGain(group.level, ofBus: index + 1)
    }
    do {
      try start()
    } catch {
      stop()
      throw error
    }
  }

  deinit { stop() }

  static func validate(_ layout: TapLayout) throws {
    switch layout {
    case .system(let groups):
      let clients = groups.flatMap(\.clients)
      guard groups.count <= maximumSeparateGroups else {
        throw AudioError("At most \(maximumSeparateGroups) apps can be mixed separately")
      }
      guard groups.allSatisfy({ !$0.clients.isEmpty && (0...1).contains($0.level) }),
        Set(clients).count == clients.count, !clients.contains(0)
      else { throw AudioError("Invalid mixer configuration") }
    case .isolated(let client):
      guard client != 0 else { throw AudioError("Invalid isolated audio source") }
    }
  }

  // MARK: Control

  /// Sends a plan to the renderer. While the previous plan is still fading in,
  /// the newest plan waits until `applyPendingPlan()` succeeds.
  public func play(_ plan: Plan) throws {
    guard plan.sampleRate == output.sampleRate else { throw AudioError("Sample rate changed") }
    pendingPlan = plan
    applyPendingPlan()
  }

  public var hasPendingPlan: Bool { pendingPlan != nil }

  public func applyPendingPlan() {
    if let plan = pendingPlan, renderer.load(plan) { pendingPlan = nil }
  }

  /// Sets the level of the separately mixed group at `index`.
  public func setLevel(_ level: Float, ofGroup index: Int) throws {
    guard layout.groups.indices.contains(index), (0...1).contains(level) else {
      throw AudioError("Invalid app level")
    }
    renderer.setGain(level, ofBus: index + 1)
  }

  public func inputPeak(ofGroup index: Int) -> Float { renderer.inputPeak(ofBus: index + 1) }

  public var stats: RenderStats { renderer.stats }

  /// Highest output sample since the previous call.
  public func takeIntervalPeak() -> Float { renderer.takeIntervalPeak() }

  public var isSpectrumEnabled: Bool {
    get { spectrum != nil }
    set {
      guard newValue != isSpectrumEnabled else { return }
      spectrum = newValue ? SpectrumAnalyzer(sampleRate: output.sampleRate) : nil
      renderer.setSpectrumCapture(spectrum != nil)
    }
  }

  /// Display levels from 0 to 1, or empty when nothing new has played.
  public func spectrumLevels() -> [Float] { spectrum?.levels(from: renderer) ?? [] }

  // MARK: Device lifecycle

  private func start() throws {
    let ownProcess = try AudioClient.processObject(for: getpid())
    for description in try tapDescriptions(excluding: ownProcess) {
      try addTap(description)
    }
    device = try createAggregate()
    try verifyStreams()
    procID = try renderer.install(on: device)
    guard try Output.current() == output else { throw AudioError("Output changed") }
    try HAL.check(AudioDeviceStart(device, procID), "Starting playback")
  }

  /// The first tap feeds bus 0. Each separated group follows in bus order.
  private func tapDescriptions(excluding ownProcess: AudioObjectID) throws -> [CATapDescription] {
    switch layout {
    case .isolated(let client):
      guard client != ownProcess else { throw AudioError("Cannot capture the renderer itself") }
      return [CATapDescription(processes: [client], deviceUID: output.uid, stream: 0)]
    case .system(let groups):
      let separated = groups.flatMap(\.clients)
      guard !separated.contains(ownProcess) else {
        throw AudioError("Cannot capture the renderer itself")
      }
      let rest = CATapDescription(
        excludingProcesses: [ownProcess] + separated, deviceUID: output.uid, stream: 0)
      return [rest]
        + groups.map { CATapDescription(processes: $0.clients, deviceUID: output.uid, stream: 0) }
    }
  }

  /// Records the tap before checking it, so `stop()` destroys it if the check fails.
  private func addTap(_ description: CATapDescription) throws {
    description.name = "Volume Control \(taps.count)"
    description.isPrivate = true
    description.muteBehavior = .mutedWhenTapped
    var tap = AudioObjectID(0)
    try HAL.check(AudioHardwareCreateProcessTap(description, &tap), "Creating a process tap")
    taps.append(tap)
    let format = try HAL.read(kAudioTapPropertyFormat, of: tap, as: AudioStreamBasicDescription())
    guard format.mSampleRate == output.sampleRate, format.mChannelsPerFrame == 2 else {
      throw AudioError("Tap and stereo output formats disagree")
    }
  }

  private func createAggregate() throws -> AudioObjectID {
    let driftCompensated = output.transport != kAudioDeviceTransportTypeBuiltIn
    let subTaps = try taps.map { tap -> [String: Any] in
      [
        kAudioSubTapUIDKey: try HAL.readString(kAudioTapPropertyUID, of: tap),
        kAudioSubTapDriftCompensationKey: driftCompensated,
      ]
    }
    let configuration: [String: Any] = [
      kAudioAggregateDeviceNameKey: "Volume Control Private",
      kAudioAggregateDeviceUIDKey: UUID().uuidString,
      kAudioAggregateDeviceIsPrivateKey: true,
      kAudioAggregateDeviceMainSubDeviceKey: output.uid,
      kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: output.uid]],
      kAudioAggregateDeviceTapListKey: subTaps,
    ]
    var device = AudioObjectID(0)
    try HAL.check(
      AudioHardwareCreateAggregateDevice(configuration as CFDictionary, &device),
      "Creating the private aggregate device")
    return device
  }

  /// The render callback assumes Float32 stereo pairs: one per tap in, one out.
  /// The device-level stream format describes only the first stream, so check each.
  private func verifyStreams() throws {
    let expectations = [
      (kAudioDevicePropertyScopeInput, 2 * taps.count),
      (kAudioDevicePropertyScopeOutput, 2),
    ]
    for (scope, expectedChannels) in expectations {
      let streams = try HAL.readObjects(kAudioDevicePropertyStreams, of: device, scope: scope)
      guard !streams.isEmpty else { throw AudioError("The audio device has no streams") }
      var channels = 0
      for stream in streams {
        let format = try HAL.read(
          kAudioStreamPropertyVirtualFormat, of: stream, as: AudioStreamBasicDescription())
        guard format.mFormatID == kAudioFormatLinearPCM,
          format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mBitsPerChannel == 32,
          format.mSampleRate == output.sampleRate
        else { throw AudioError("Expected Float32 at \(output.sampleRate) Hz, got \(format)") }
        channels += Int(format.mChannelsPerFrame)
      }
      guard channels == expectedChannels else {
        throw AudioError("Expected \(expectedChannels) channels, found \(channels)")
      }
    }
  }

  /// Tears down the device and taps. The renderer keeps its statistics.
  public func stop() {
    if let procID {
      AudioDeviceStop(device, procID)
      AudioDeviceDestroyIOProcID(device, procID)
      self.procID = nil
    }
    if device != 0 {
      AudioHardwareDestroyAggregateDevice(device)
      device = 0
    }
    for tap in taps.reversed() { AudioHardwareDestroyProcessTap(tap) }
    taps.removeAll()
  }
}
