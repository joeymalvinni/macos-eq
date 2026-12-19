import DSP
import XCTest

@testable import AudioEngine

extension AudioTests {
  func testSpectrumFollowsFrequencyAcrossRatesAndStereoPhase() throws {
    for rate in [32000.0, 44100, 48000, 96000, 192000, 384000] {
      let engine = engineCreate(rate)!
      defer { engineDelete(engine) }
      try Settings().plan(rate: rate).apply(engine)
      let meter = try XCTUnwrap(Spectrum(rate: rate))
      enableSpectrum(engine, true)
      let count = Int(rate * 0.14)
      for hz in [80.0, 1000, 12000] {
        var input = [Float](repeating: 0, count: count * 2)
        for i in 0..<count {
          input[i * 2] = Float(0.2 * sin(2 * Double.pi * hz * Double(i) / rate))
          input[i * 2 + 1] = -input[i * 2]
        }
        var output = input
        renderStereo(engine, input, &output, Int32(count))
        let levels = meter.read(engine)
        let highest = try XCTUnwrap(levels.max())
        let index = try XCTUnwrap(levels.firstIndex(of: highest))
        let frequency =
          20 * pow(min(20000, rate / 2 - 1) / 20, Double(index) / Double(levels.count - 1))
        XCTAssertEqual(frequency, hz, accuracy: max(12, hz * 0.055), "at \\(rate) Hz")
        XCTAssertGreaterThan(highest, 0.4)
      }
    }
  }

  func testSpectrumReflectsFilteringWithoutChangingOutput() throws {
    let rate = 44100.0
    var settings = Settings()
    settings.bands = [Band(.peak, 1000, -18, 1)]
    func measure(_ s: Settings) throws -> Float {
      let engine = engineCreate(rate)!
      defer { engineDelete(engine) }
      let spectrum = try XCTUnwrap(Spectrum(rate: rate))
      try s.plan(rate: rate).apply(engine)
      let input = tone(1000, 0.5)
      let expected = try render(s, input)
      var output = input
      XCTAssertTrue(spectrum.read(engine).isEmpty)
      enableSpectrum(engine, true)
      renderStereo(engine, input, &output, Int32(input.count / 2))
      let latency = 2 * Int(latencyFrames(engine))
      XCTAssertTrue(output.dropFirst(latency).elementsEqual(expected.dropLast(latency)))
      let peak = try XCTUnwrap(spectrum.read(engine).max())
      let silent = [Float](repeating: 0, count: input.count)
      renderStereo(engine, silent, &output, Int32(input.count / 2))
      for _ in 0..<40 { _ = spectrum.read(engine) }
      XCTAssertEqual(spectrum.read(engine).max(), 0)
      enableSpectrum(engine, false)
      XCTAssertTrue(spectrum.read(engine).isEmpty)
      enableSpectrum(engine, true)
      XCTAssertTrue(spectrum.read(engine).isEmpty)
      return peak
    }
    XCTAssertGreaterThan(try measure(Settings()) - measure(settings), 0.1)
  }
}
