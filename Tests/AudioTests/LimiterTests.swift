import XCTest

@testable import AudioEngine

final class LimiterTests: XCTestCase {
  private let defaultCeiling = Float(linear(Settings.defaultCeilingDB))

  func testInterSamplePeaksStayBelowTheCeiling() throws {
    var settings = Settings()
    settings.boostDB = 12
    // A quarter-rate sine shifted 45 degrees, so the peaks fall between samples.
    let input = (0..<22050).flatMap { i -> [Float] in
      let sample: Float = i % 4 < 2 ? 1 : -1
      return [sample, -0.5 * sample]
    }
    let output = try render(settings, input)
    for i in stride(from: 0, to: output.count, by: 2) {
      XCTAssertEqual(output[i + 1], -0.5 * output[i], accuracy: 1e-6, "the channels stay linked")
    }
    let truePeak = Double(output.max()!) * 2.0.squareRoot()
    XCTAssertLessThan(truePeak, 0.902)
    XCTAssertGreaterThan(truePeak, 0.85)
    var transient = [Float](repeating: 0, count: 30000)
    transient[8000] = 1
    XCTAssertLessThan(try render(settings, transient).max()!, 0.89)
  }

  func testCeilingOnlyAppliesWhenLimiting() throws {
    let rate = 48000.0
    let loud = tone(1000, amplitude: linear(-0.5), sampleRate: rate)
    var settings = Settings()
    XCTAssertEqual(try render(settings, loud, sampleRate: rate), loud)
    settings.alwaysLimit = true
    XCTAssertEqual(
      try render(settings, loud, sampleRate: rate).max()!, defaultCeiling, accuracy: 0.001)
    settings.ceilingDB = -3
    XCTAssertEqual(
      try render(settings, loud, sampleRate: rate).max()!, Float(linear(-3)), accuracy: 0.001)
    settings.ceilingDB = 1
    XCTAssertThrowsError(try settings.plan(sampleRate: rate))
  }

  func testAnyBoostEngagesTheLimiter() throws {
    var settings = Settings()
    settings.boostDB = 1
    XCTAssertEqual(try settings.plan(sampleRate: 44100).limiterCeilingDB, Settings.defaultCeilingDB)
  }

  func testNearlyEqualPeakAtReleaseBoundary() throws {
    var settings = Settings()
    settings.boostDB = decibels(2)
    var input = [Float](repeating: 0, count: 2000)
    input[200] = 1
    input[590] = 0.999
    let output = try render(settings, input)
    XCTAssertEqual(output[200], defaultCeiling, accuracy: 0.0001)
    XCTAssertLessThanOrEqual(output[590], defaultCeiling + 0.0001)
    XCTAssertGreaterThan(output[590], defaultCeiling - 0.002)
  }

  func testFiveTimesBoost() throws {
    let rate = 48000.0
    var settings = Settings()
    try settings.setBoost(percent: 500)
    XCTAssertEqual(settings.boostDB, 13.979400086720377, accuracy: 1e-10)
    XCTAssertEqual(settings.boostPercent, 500)
    let quiet = try render(
      settings, tone(1000, amplitude: 0.05, sampleRate: rate), sampleRate: rate)
    XCTAssertEqual(quiet.max()!, 0.25, accuracy: 0.00001)
    let loud = try render(settings, tone(1000, amplitude: 1, sampleRate: rate), sampleRate: rate)
    XCTAssertLessThan(loud.max()!, 0.89)
    XCTAssertThrowsError(try settings.setBoost(percent: 501))
    XCTAssertThrowsError(try settings.setBoost(percent: 99))
    try settings.setBoost(percent: 100)
    XCTAssertEqual(settings.boostDB, 0)
    XCTAssertNil(try settings.plan(sampleRate: rate).limiterCeilingDB)
  }

  /// Reconstructs the output at 16× with a longer windowed sinc than the limiter's own.
  func testIndependentTruePeakMeasurement() throws {
    var settings = Settings(bands: [Band(.peak, frequency: 2200, gainDB: 6, q: 1)])
    settings.boostDB = 12
    settings.manualPreampDB = 0
    let input = (0..<4096).flatMap { i -> [Float] in
      let t = Double(i) * 2 * Double.pi / 44100
      let sample = Float(0.3 * cos(t * 2200) + 0.4 * sin(t * 10300) + 0.3 * sin(t * 7300))
      return [sample, sample]
    }
    let output = try render(settings, input)
    func sinc(_ x: Double) -> Double { x == 0 ? 1 : sin(.pi * x) / (.pi * x) }
    var maximum = 0.0
    for phase in 0..<16 {
      let kernel = (-47...48).map { i in
        let distance = Double(i) - Double(phase) / 16
        return sinc(distance) * sinc(distance / 48)
      }
      for i in 48..<4048 {
        var value = 0.0
        for j in kernel.indices { value += kernel[j] * Double(output[2 * (i + j - 47)]) }
        maximum = max(maximum, abs(value))
      }
    }
    XCTAssertGreaterThan(maximum, 0.8)
    XCTAssertLessThan(decibels(maximum), -0.9)
  }

  func testHeldPeakSpansCallbacks() throws {
    let renderer = try Renderer(sampleRate: 48000)
    renderer.load(try Settings().plan(sampleRate: 48000))
    let burst = (0..<1024).flatMap { i -> [Float] in
      let envelope = pow(sin(Double(i) * Double.pi / 1024), 2)
      let sample = Float(sin((Double(i) + 0.5) * Double.pi / 2) * envelope)
      return [sample, sample]
    }
    _ = renderer.render(burst)
    for _ in 0..<10 { _ = renderer.render([Float](repeating: 0, count: burst.count)) }
    XCTAssertEqual(renderer.stats.heldPeak, 1, accuracy: 0.002)
  }
}
