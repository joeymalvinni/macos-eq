import DSP
import Foundation
import XCTest

@testable import AudioEngine

extension AudioTests {
  func testLoudDefaultPlayback() throws {
    let x = tone(1000, pow(10, -0.5 / 20), 48000)
    var s = Settings()
    XCTAssertEqual(try render(s, x, rate: 48000), x)
    s.protection = true
    XCTAssertEqual(
      try render(s, x, rate: 48000).max()!, Float(pow(10.0, -1.1 / 20)), accuracy: 0.001)
    s.ceilingDB = -3
    XCTAssertEqual(try render(s, x, rate: 48000).max()!, Float(pow(10.0, -3 / 20)), accuracy: 0.001)
    s.ceilingDB = 1
    XCTAssertThrowsError(try s.plan(rate: 48000))
  }
  func testBuiltIns() throws {
    XCTAssertEqual(Presets().search("").count, 3)
    for builtIn in Profile.builtIns {
      let name = builtIn.id
      let profile = builtIn.profile
      var s = Settings()
      s.profile = profile
      for rate in [44100.0, 48000, 96000] {
        let plan = try s.plan(rate: rate)
        XCTAssertFalse(plan.protected)
        XCTAssertLessThanOrEqual(plan.preamp, profile.preamp)
        if name == "chu2" || name == "chu3" {
          let targets: [Double] =
            name == "chu2"
            ? [0.13, -1.85, -2.45, 0, 0.53, 0.65] : [1.5, -2.34, -3.41, 0, 1.19, 1.56]
          for (f, target) in zip([20.0, 100, 200, 500, 1000, 2000], targets) {
            XCTAssertEqual(plan.response(f), target, accuracy: 0.55, "\(name) at \(f)")
          }
        }
        var off = s
        off.bypassEQ = true
        let bypass = try off.plan(rate: rate)
        XCTAssertEqual(bypass.left, plan.left)
        XCTAssertEqual(bypass.response(200), 0)
      }
    }
  }
  func testHeldPeakAcrossCallbacks() throws {
    let e = engineCreate(48000)!
    defer { engineDelete(e) }
    try Settings().plan(rate: 48000).apply(e)
    let burst = (0..<1024).flatMap { i -> [Float] in
      let a = Float(
        sin((Double(i) + 0.5) * Double.pi / 2) * pow(sin(Double(i) * Double.pi / 1024), 2))
      return [a, a]
    }
    var y = burst
    renderStereo(e, burst, &y, 1024)
    let silence = [Float](repeating: 0, count: y.count)
    for _ in 0..<10 { renderStereo(e, silence, &y, 1024) }
    XCTAssertEqual(readStats(e).peak, 1, accuracy: 0.002)
  }
  func testBassEditSettlesBeforeMix() throws {
    let rate = 48000.0
    let x = tone(40, pow(10, -12.0 / 20), rate)
    var settings = Settings()
    let e = engineCreate(rate)!
    defer { engineDelete(e) }
    try settings.plan(rate: rate).apply(e)
    let half = x.count / 2
    var first = Array(x.prefix(half))
    var second = Array(x.suffix(half))
    renderStereo(e, Array(x.prefix(half)), &first, Int32(half / 2))
    settings.bands = [Band(.highPass, 30)]
    try settings.plan(rate: rate).apply(e)
    renderStereo(e, Array(x.suffix(half)), &second, Int32(half / 2))
    let reference = try render(settings, x, rate: rate)
    let delay = Int(latencyFrames(e)) * 2
    var worst: Float = 0
    for i in stride(from: delay, to: second.count, by: 2) {
      let j = half + i - delay
      // During the transition the output must stay between the settled alternatives.
      let low = min(reference[j], x[j])
      let high = max(reference[j], x[j])
      worst = max(worst, second[i] - high, low - second[i])
      if i > 12000 { worst = max(worst, abs(second[i] - reference[j])) }
    }
    XCTAssertLessThan(worst, 0.00005)
  }
  func testKWeightingAgainstFFmpeg() throws {
    for (rate, expected) in [(44100, -17.1), (48000, -17.1), (96000, -17.2)] {
      var passage = [Float]()
      for i in 0..<(2 * rate) {
        let phase = 2 * Double.pi * Double(i) / Double(rate)
        passage.append(Float(0.2 * sin(60 * phase)))
        passage.append(Float(0.1 * sin(4000 * phase)))
      }
      XCTAssertEqual(
        try Loudness.integrated(passage[...], rate: Double(rate)), expected, accuracy: 0.055)
    }
  }
  func testGatingAndUnlimitedComparison() throws {
    let loud = tone(1000, 0.93, 48000)
    let quiet = tone(1000, 0.001, 48000)
    let mixed = loud + loud + quiet + quiet + quiet + quiet
    let measured = try Loudness.integrated(mixed[...], rate: 48000)
    XCTAssertEqual(measured, try Loudness.integrated(loud[...], rate: 48000), accuracy: 1)
    var boosted = Settings()
    boosted.trim = 9
    let pair = try boosted.matched(to: Settings(), stereo: loud, rate: 48000)
    XCTAssertEqual(pair.0.trim, 0, accuracy: 0.001)
    XCTAssertThrowsError(
      try boosted.matched(to: Settings(), stereo: Array(repeating: 0, count: 48000), rate: 48000))
  }

  func testNearEqualPeakAtReleaseBoundary() throws {
    var s = Settings()
    s.trim = 20 * log10(2.0)
    var input = [Float](repeating: 0, count: 2000)
    input[200] = 1
    input[590] = 0.999
    let y = try render(s, input)
    let ceiling = Float(pow(10.0, -1.1 / 20))
    XCTAssertEqual(y[200], ceiling, accuracy: 0.0001)
    XCTAssertLessThanOrEqual(y[590], ceiling + 0.0001)
    XCTAssertGreaterThan(y[590], ceiling - 0.002)
  }

  func testFiveTimesBoost() throws {
    var s = Settings()
    try s.setBoost(percent: 500)
    XCTAssertEqual(s.trim, 13.979400086720377, accuracy: 1e-10)
    XCTAssertTrue(try s.plan(rate: 48000).protected)
    let quiet = try render(s, tone(1000, 0.05, 48000), rate: 48000)
    XCTAssertEqual(quiet.max()!, 0.25, accuracy: 0.00001)
    let loud = try render(s, tone(1000, 1, 48000), rate: 48000)
    XCTAssertLessThan(loud.max()!, 0.89)
    XCTAssertThrowsError(try s.setBoost(percent: 501))
    try s.setBoost(percent: 100)
    XCTAssertEqual(s.trim, 0)
    XCTAssertFalse(try s.plan(rate: 48000).protected)
  }
}
