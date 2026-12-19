import DSP
import XCTest

@testable import AudioEngine

final class RendererTests: XCTestCase {
  func testEngineRejectsInvalidConfiguration() throws {
    for rate in [0, -48000, 100, .nan, .infinity, 1e7, 31999, 384001] {
      XCTAssertNil(DSPEngineCreate(rate, 1), "rate \(rate)")
    }
    XCTAssertNil(DSPEngineCreate(48000, 0))
    XCTAssertNil(DSPEngineCreate(48000, Int32(DSPMaxBuses) + 1))
    let engine = try XCTUnwrap(DSPEngineCreate(48000, 2))
    defer { DSPEngineDestroy(engine) }
    var section = DSPBiquad(b0: 1, b1: 0, b2: 0, a1: 0, a2: 0)
    XCTAssertEqual(DSPEngineLoad(engine, &section, 1, .nan, 1, 0), .invalid)
    XCTAssertEqual(DSPEngineLoad(engine, &section, 1, 1, 1, -1), .invalid)
    XCTAssertEqual(DSPEngineLoad(engine, nil, 1, 1, 1, 0), .invalid)
    XCTAssertEqual(DSPEngineLoad(engine, &section, Int32(DSPMaxBands) + 1, 1, 1, 0), .invalid)
    section.a1 = .infinity
    XCTAssertEqual(DSPEngineLoad(engine, &section, 1, 1, 1, 0), .invalid)
    section.a1 = 0
    section.a2 = 1
    XCTAssertEqual(DSPEngineLoad(engine, &section, 1, 1, 1, 0), .invalid, "pole on the unit circle")
    section.a2 = 0
    XCTAssertEqual(DSPEngineLoad(engine, &section, 1, 1, 1, 0), .accepted)
    XCTAssertEqual(
      DSPEngineLoad(engine, &section, 1, 1, 1, 0), .busy, "until the renderer takes it")
    XCTAssertFalse(DSPEngineSetBusGain(engine, 2, 1))
    XCTAssertFalse(DSPEngineSetBusGain(engine, 1, .nan))
    XCTAssertFalse(DSPEngineSetBusGain(engine, 1, 1.5))
    XCTAssertTrue(DSPEngineSetBusGain(engine, 1, 0.5))
  }

  func testStabilityCheck() {
    XCTAssertTrue(DSPBiquadIsUsable(DSPBiquad(b0: 1, b1: 0, b2: 0, a1: -1.9, a2: 0.95)))
    XCTAssertFalse(DSPBiquadIsUsable(DSPBiquad(b0: 1, b1: 0, b2: 0, a1: -2.1, a2: 0.95)))
    XCTAssertFalse(DSPBiquadIsUsable(DSPBiquad(b0: .nan, b1: 0, b2: 0, a1: 0, a2: 0)))
  }

  func testLiveChangeRampsSmoothly() throws {
    let renderer = try Renderer(sampleRate: 48000)
    var settings = Settings()
    renderer.load(try settings.plan(sampleRate: 48000))
    let input = [Float](repeating: 0.2, count: 4096)
    _ = renderer.render(input)
    settings.isMuted = true
    XCTAssertTrue(renderer.load(try settings.plan(sampleRate: 48000)))
    let output = renderer.render(input)
    XCTAssertEqual(output.first, 0.2)
    XCTAssertEqual(output.last, 0)
    for i in 2..<output.count {
      XCTAssertLessThanOrEqual(output[i], output[i - 2])
      XCTAssertLessThan(output[i - 2] - output[i], 0.00043)
    }
    XCTAssertEqual(renderer.stats.frames, 4096)
  }

  /// A new filter settles silently before it is crossfaded in, so the output
  /// always stays between the old and new results.
  func testBassEditSettlesBeforeTheCrossfade() throws {
    let rate = 48000.0
    let input = tone(40, amplitude: linear(-12), sampleRate: rate)
    var settings = Settings()
    let renderer = try Renderer(sampleRate: rate)
    renderer.load(try settings.plan(sampleRate: rate))
    let half = input.count / 2
    _ = renderer.render(Array(input.prefix(half)))
    settings.bands = [Band(.highPass, frequency: 30)]
    renderer.load(try settings.plan(sampleRate: rate))
    let second = renderer.render(Array(input.suffix(half)))
    let reference = try render(settings, input, sampleRate: rate)
    let delay = renderer.latency * 2
    var worst: Float = 0
    for i in stride(from: delay, to: second.count, by: 2) {
      let j = half + i - delay
      let low = min(reference[j], input[j])
      let high = max(reference[j], input[j])
      worst = max(worst, second[i] - high, low - second[i])
      if i > 12000 { worst = max(worst, abs(second[i] - reference[j])) }
    }
    XCTAssertLessThan(worst, 0.00005)
  }

  func testIntervalPeakUsesRenderedSamplesAndResets() throws {
    let renderer = try Renderer(sampleRate: 44100)
    var settings = Settings()
    settings.manualPreampDB = -6
    renderer.load(try settings.plan(sampleRate: 44100))
    let high = try XCTUnwrap(renderer.render(tone(80, amplitude: 0.8)).map(abs).max())
    XCTAssertEqual(high, Float(0.8 * linear(-6)), accuracy: 0.0001)
    _ = renderer.render(tone(80, amplitude: 0.02))
    XCTAssertEqual(renderer.takeIntervalPeak(), high)
    XCTAssertEqual(renderer.takeIntervalPeak(), 0)
    _ = renderer.render(tone(80, amplitude: 0.02))
    XCTAssertLessThan(renderer.takeIntervalPeak(), 0.02)
    XCTAssertGreaterThanOrEqual(renderer.stats.heldPeak, high)
  }

  func testNonFiniteInputIsSilencedWithoutPoisoningFilters() throws {
    let renderer = try Renderer(sampleRate: 48000)
    let settings = Settings(bands: [Band(.peak, frequency: 1000, gainDB: 6, q: 1)])
    renderer.load(try settings.plan(sampleRate: 48000))
    var input = tone(1000, amplitude: 0.1, sampleRate: 48000)
    input[1000] = .nan
    input[1001] = .infinity
    let output = renderer.render(input)
    XCTAssertTrue(output.allSatisfy(\.isFinite))
    XCTAssertGreaterThan(output.suffix(2000).map(abs).max()!, 0.05)
  }
}
