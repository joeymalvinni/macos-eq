import DSP
import Foundation
import XCTest

@testable import AudioEngine

final class AudioTests: XCTestCase {
  func render(_ s: Settings, _ input: [Float], rate: Double = 44100) throws -> [Float] {
    let e = engineCreate(rate)!
    defer { engineDelete(e) }
    try s.plan(rate: rate).apply(e)
    let pad = 2 * Int(latencyFrames(e))
    let source = input + Array(repeating: Float.zero, count: pad)
    var output = source
    renderStereo(e, source, &output, Int32(source.count / 2))
    return Array(output.dropFirst(pad))
  }
  func tone(_ hz: Double, _ amplitude: Double, _ rate: Double = 44100) -> [Float] {
    (0..<Int(rate / 2)).flatMap { i -> [Float] in
      let a = Float(amplitude * sin(2 * Double.pi * hz * Double(i) / rate))
      return [a, a * -0.5]
    }
  }
  func testIntervalPeakUsesRenderedSamplesAndResets() throws {
    let engine = engineCreate(44100)!
    defer { engineDelete(engine) }
    var settings = Settings()
    settings.trim = -6
    try settings.plan(rate: 44100).apply(engine)
    let signal = tone(80, 0.8)
    var output = signal
    renderStereo(engine, signal, &output, Int32(signal.count / 2))
    let high = try XCTUnwrap(output.map(abs).max())
    XCTAssertEqual(high, 0.8 * pow(10.0, -6.0 / 20.0), accuracy: 0.0001)
    let quiet = tone(80, 0.02)
    renderStereo(engine, quiet, &output, Int32(quiet.count / 2))
    XCTAssertEqual(takeOutputPeak(engine), high)
    XCTAssertEqual(takeOutputPeak(engine), 0)
    renderStereo(engine, quiet, &output, Int32(quiet.count / 2))
    XCTAssertLessThan(takeOutputPeak(engine), 0.02)
    XCTAssertGreaterThanOrEqual(readStats(engine).peak, high)
  }
  func testIdentity() throws {
    let s = Settings()
    for rate in [44100.0, 48000, 96000] {
      let input = tone(1234, 1, rate)
      XCTAssertEqual(try render(s, input, rate: rate), input)
    }
  }
  func testGainAndBalance() throws {
    var s = Settings()
    s.trim = 6
    s.balance = 0.5
    let y = try render(s, tone(441, 0.1))
    XCTAssertEqual(y[50], 0.099763, accuracy: 0.00001)
    XCTAssertEqual(y[51], -y[50])
    s.muted = true
    XCTAssertEqual(try render(s, y).max(), 0)
  }
  func testSweep() throws {
    var settings = Settings()
    settings.profile = .zero3
    settings.bands = [
      Band(.highPass, 30), Band(.lowPass, 13500), Band(.highShelf, 4000, 2),
      Band(.peak, 1200, 5, 3),
    ]
    for rate in [44100.0, 48000, 96000] {
      let plan = try settings.plan(rate: rate)
      var impulse = [Float](repeating: 0, count: 32768)
      impulse[0] = 0.1
      let result = try render(settings, impulse, rate: rate)
      for hz in [30.0, 50, 100, 200, 430, 800, 1200, 2200, 3500, 6000, 12000, 16000] {
        var re = 0.0
        var im = 0.0
        for i in 0..<result.count / 2 {
          let w = 2 * Double.pi * hz * Double(i) / rate
          re += Double(result[i * 2]) * cos(w)
          im += Double(result[i * 2]) * sin(w)
        }
        XCTAssertEqual(
          20 * log10(hypot(re, im) * 10), plan.response(hz) + plan.preamp, accuracy: 0.01)
      }
    }
  }
  func testHeadroom() throws {
    var s = Settings()
    s.bands = [Band(.peak, 1000, 5, 2), Band(.peak, 1000, 4, 3)]
    XCTAssertEqual(try s.plan(rate: 44100).preamp, -9, accuracy: 0.0001)
    s.profile = .zero3
    let engaged = try s.plan(rate: 44100)
    s.bypassEQ = true
    XCTAssertEqual(try s.plan(rate: 44100).preamp, engaged.preamp)
    s.protection = false
    s.trim = 1
    XCTAssertTrue(try s.plan(rate: 44100).protected)
  }
  func testLimiter() throws {
    // Quarter-rate sine shifted 45 degrees. Peaks are between samples.
    var s = Settings()
    s.trim = 12
    let x = (0..<22050).flatMap { i -> [Float] in
      let a: Float = i % 4 < 2 ? 1 : -1
      return [a, -0.5 * a]
    }
    let y = try render(s, x)
    for i in stride(from: 0, to: y.count, by: 2) {
      XCTAssertEqual(y[i + 1], -0.5 * y[i], accuracy: 1e-6)
    }
    let peak = Double(y.max()!) * sqrt(2)
    XCTAssertLessThan(peak, 0.902)
    XCTAssertGreaterThan(peak, 0.85)
    var transient = [Float](repeating: 0, count: 30000)
    transient[8000] = 1
    XCTAssertLessThan(try render(s, transient).max()!, 0.89)
  }
  func testImportAndStorage() throws {
    let text =
      "Preamp: -3.2 dB\nFilter 1: ON PK Fc 100 Hz Gain 3 dB Q 1.2\nFilter 2: OFF HSC Fc 8000 Hz Gain -2 dB Q 0.7"
    var s = Settings()
    s.profile = try Profile.autoEQ(name: "Test", text: text)
    s.trim = 8
    XCTAssertEqual(try s.plan(rate: 48000).preamp, -3.2)
    XCTAssertThrowsError(try Profile.autoEQ(name: "Bad", text: text + "\ninvalid"))
    var presets = Presets()
    try presets.save(s, named: "Example", outputUID: "jack")
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    try presets.write(to: url)
    let loaded = try Presets(fromFile: url)
    XCTAssertEqual(loaded.settings(for: "jack").profile, s.profile)
    XCTAssertEqual(loaded.settings(for: "jack").trim, 0)
    XCTAssertEqual(loaded.settings(for: "other"), Settings())
    XCTAssertEqual(loaded.search("zero:3"), [.zero3])
  }
  func testInvalid() throws {
    var s = Settings()
    for band in [
      Band(.peak, 24001), Band(.peak, 30, 0, 0), Band(.peak, 30, .nan), Band(.peak, -1),
      Band(.peak, .nan), Band(.peak, 30, 25),
    ] {
      s.bands = [band]
      XCTAssertThrowsError(try s.plan(rate: 44100))
      XCTAssertThrowsError(try s.validate())
    }
  }
  func testBandsAboveNyquistAreSkipped() throws {
    // AutoEq files may include filters that only exist at high sample rates.
    let text = "Preamp: -1 dB\nFilter 1: ON PK Fc 1000 Hz Gain 3 dB Q 1\nFilter 2: ON PK Fc 22500 Hz Gain 6 dB Q 1"
    var s = Settings()
    s.profile = try Profile.autoEQ(name: "Wide", text: text)
    var presets = Presets()
    XCTAssertNoThrow(try presets.save(s, named: "Wide"))
    var audible = Settings()
    audible.profile = s.profile
    audible.profile?.bands.removeLast()
    // 22.5 kHz is above Nyquist at 44.1 kHz, so the band is skipped there.
    let plan = try s.plan(rate: 44100)
    let reference = try audible.plan(rate: 44100)
    XCTAssertEqual(plan.preamp, reference.preamp)
    XCTAssertEqual(plan.response(1000), reference.response(1000))
    // At 48 kHz and above it is realizable and applied.
    for rate in [48000.0, 96000] {
      XCTAssertNotEqual(
        try s.plan(rate: rate).response(15000), try audible.plan(rate: rate).response(15000))
    }
  }
  func testEngineRejectsInvalidInput() throws {
    for rate in [0, -48000, 100, .nan, .infinity, 1e7] { XCTAssertNil(engineCreate(rate)) }
    let e = try XCTUnwrap(engineCreate(48000))
    defer { engineDelete(e) }
    var section = DSPBiquad(b0: 1, b1: 0, b2: 0, a1: 0, a2: 0)
    XCTAssertFalse(configureEngine(e, &section, 1, .nan, 1, 0))
    XCTAssertFalse(configureEngine(e, &section, 1, 1, 1, -1))
    XCTAssertFalse(configureEngine(e, nil, 1, 1, 1, 0))
    XCTAssertFalse(configureEngine(e, &section, Int32(DSPMaxBands + 1), 1, 1, 0))
    section.a1 = .infinity
    XCTAssertFalse(configureEngine(e, &section, 1, 1, 1, 0))
    section.a1 = 0
    XCTAssertTrue(configureEngine(e, &section, 1, 1, 1, 0))
    XCTAssertFalse(configureEngine(e, &section, 1, 1, 1, 0), "busy until the renderer takes it")
  }
  func testLiveChange() throws {
    let engine = engineCreate(48000)!
    defer { engineDelete(engine) }
    var settings = Settings()
    try settings.plan(rate: 48000).apply(engine)
    let x = [Float](repeating: 0.2, count: 4096)
    var y = x
    renderStereo(engine, x, &y, 2048)
    settings.muted = true
    try settings.plan(rate: 48000).apply(engine)
    renderStereo(engine, x, &y, 2048)
    XCTAssertEqual(y.first, 0.2)
    XCTAssertEqual(y.last, 0)
    for i in 2..<y.count {
      XCTAssertLessThanOrEqual(y[i], y[i - 2])
      XCTAssertLessThan(y[i - 2] - y[i], 0.00043)
    }
    XCTAssertEqual(readStats(engine).frames, 4096)
  }
  func testIndependentPeakMeter() throws {
    // Independently reconstruct the output at 16x with a longer Lanczos interpolator.
    var s = Settings()
    s.trim = 12
    s.manualPreamp = 0
    s.bands = [Band(.peak, 2200, 6, 1)]
    let x = (0..<4096).flatMap { i -> [Float] in
      let t = Double(i) * 2 * Double.pi / 44100
      let a = Float(0.3 * cos(t * 2200) + 0.4 * sin(t * 10300) + 0.3 * sin(t * 7300))
      return [a, a]
    }
    let y = try render(s, x)
    func sinc(_ x: Double) -> Double { x == 0 ? 1 : sin(.pi * x) / (.pi * x) }
    var maximum = 0.0
    for phase in 0..<16 {
      let kernel = (-47...48).map { i in
        let d = Double(i) - Double(phase) / 16
        return sinc(d) * sinc(d / 48)
      }
      for i in 48..<4048 {
        var v = 0.0
        for j in kernel.indices { v += kernel[j] * Double(y[2 * (i + j - 47)]) }
        maximum = max(maximum, abs(v))
      }
    }
    XCTAssertGreaterThan(maximum, 0.8)
    XCTAssertLessThan(20 * log10(maximum), -0.9)
  }

  func testComparison() throws {
    var a = Settings()
    a.trim = 6
    let (first, second) = try a.matched(to: Settings(), stereo: tone(500, 0.1), rate: 44100)
    XCTAssertEqual(first.trim, 0, accuracy: 0.001)
    XCTAssertEqual(second.trim, 0, accuracy: 0.001)
    XCTAssertThrowsError(try a.matched(to: Settings(), stereo: [0, 0], rate: 44100))
  }
}
