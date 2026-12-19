import CoreAudio
import DSP

public struct RenderStats: Equatable, Sendable {
  public let frames: UInt64
  public let errors: UInt64
  public let discontinuities: UInt64
  /// Highest 4× oversampled output peak so far, in linear units.
  public let heldPeak: Float

  public init(
    frames: UInt64 = 0, errors: UInt64 = 0, discontinuities: UInt64 = 0, heldPeak: Float = 0
  ) {
    self.frames = frames
    self.errors = errors
    self.discontinuities = discontinuities
    self.heldPeak = heldPeak
  }
}

/// Owns one DSP engine. Bus 0 carries the system mix, and each further bus
/// one separately mixed group of apps.
public final class Renderer {
  public let sampleRate: Double
  public let busCount: Int
  private let engine: OpaquePointer

  public init(sampleRate: Double, busCount: Int = 1) throws {
    guard let engine = DSPEngineCreate(sampleRate, Int32(busCount)) else {
      throw AudioError("The renderer cannot run at \(sampleRate) Hz with \(busCount) buses")
    }
    self.engine = engine
    self.sampleRate = sampleRate
    self.busCount = busCount
  }

  deinit { DSPEngineDestroy(engine) }

  /// Frames of look-ahead delay added by the limiter.
  public var latency: Int { Int(DSPEngineLatency(engine)) }

  /// Returns false while the previous plan is still crossfading in.
  @discardableResult public func load(_ plan: Plan) -> Bool {
    precondition(plan.sampleRate == sampleRate, "Plan built for another sample rate")
    let result = DSPEngineLoad(
      engine, plan.sections, Int32(plan.sections.count), plan.leftGain, plan.rightGain,
      plan.linearCeiling)
    switch result {
    case .accepted: return true
    case .busy: return false
    case .invalid: preconditionFailure("The engine rejected a validated plan")
    @unknown default: preconditionFailure("Unknown load result \(result)")
    }
  }

  public func setGain(_ gain: Float, ofBus bus: Int) {
    precondition(
      DSPEngineSetBusGain(engine, Int32(bus), gain), "Invalid gain \(gain) for bus \(bus)")
  }

  /// Highest input level of `bus` before its gain, for metering.
  public func inputPeak(ofBus bus: Int) -> Float { DSPEngineBusPeak(engine, Int32(bus)) }

  /// Processes interleaved stereo samples.
  public func render(_ input: [Float]) -> [Float] {
    precondition(input.count.isMultiple(of: 2), "Expected interleaved stereo")
    var output = [Float](repeating: 0, count: input.count)
    DSPEngineRenderInterleaved(engine, input, &output, Int32(input.count / 2))
    return output
  }

  func mix(
    _ input: UnsafePointer<AudioBufferList>, into output: UnsafeMutablePointer<AudioBufferList>
  ) -> Bool {
    DSPEngineMix(engine, input, output)
  }

  func install(on device: AudioDeviceID) throws -> AudioDeviceIOProcID {
    var procID: AudioDeviceIOProcID?
    try HAL.check(DSPEngineInstall(engine, device, &procID), "Registering the render callback")
    guard let procID else { throw AudioError("Core Audio returned no render callback") }
    return procID
  }

  public var stats: RenderStats {
    let stats = DSPEngineStats(engine)
    return RenderStats(
      frames: stats.frames, errors: stats.errors, discontinuities: stats.discontinuities,
      heldPeak: stats.heldPeak)
  }

  /// Highest output sample since the previous call. Use from one thread only.
  public func takeIntervalPeak() -> Float { DSPEngineTakeIntervalPeak(engine) }

  func setSpectrumCapture(_ enabled: Bool) { DSPEngineEnableSpectrum(engine, enabled) }

  /// Copies the latest `left.count` output frames, or returns false until enough are new.
  func readSpectrum(left: inout [Float], right: inout [Float]) -> Bool {
    precondition(left.count == right.count)
    return DSPEngineReadSpectrum(engine, &left, &right, Int32(left.count))
  }
}
