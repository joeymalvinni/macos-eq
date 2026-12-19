import XCTest

@testable import AudioEngine

final class SpectrumTests: XCTestCase {
  private func peakFrequency(_ levels: [Float], sampleRate: Double) throws -> (Double, Float) {
    let highest = try XCTUnwrap(levels.max())
    let index = try XCTUnwrap(levels.firstIndex(of: highest))
    let range = AudibleRange.frequencies(at: sampleRate)
    let fraction = Double(index) / Double(levels.count - 1)
    return (range.lowerBound * pow(range.upperBound / range.lowerBound, fraction), highest)
  }

  func testPeakFollowsFrequencyAcrossRatesAndStereoPhase() throws {
    for rate in [32000.0, 44100, 48000, 96000, 192000, 384000] {
      let renderer = try Renderer(sampleRate: rate)
      renderer.load(try Settings().plan(sampleRate: rate))
      let analyzer = try XCTUnwrap(SpectrumAnalyzer(sampleRate: rate))
      renderer.setSpectrumCapture(true)
      let frames = Int(rate * 0.14)
      for frequency in [80.0, 1000, 12000] {
        var input = [Float](repeating: 0, count: frames * 2)
        for i in 0..<frames {
          input[i * 2] = Float(0.2 * sin(2 * Double.pi * frequency * Double(i) / rate))
          input[i * 2 + 1] = -input[i * 2]
        }
        _ = renderer.render(input)
        let (measured, level) = try peakFrequency(analyzer.levels(from: renderer), sampleRate: rate)
        XCTAssertEqual(measured, frequency, accuracy: max(12, frequency * 0.055), "at \(rate) Hz")
        XCTAssertGreaterThan(level, 0.4)
      }
    }
  }

  func testReflectsFilteringWithoutChangingOutput() throws {
    let rate = 44100.0
    func measure(_ settings: Settings) throws -> Float {
      let renderer = try Renderer(sampleRate: rate)
      let analyzer = try XCTUnwrap(SpectrumAnalyzer(sampleRate: rate))
      renderer.load(try settings.plan(sampleRate: rate))
      let input = tone(1000, amplitude: 0.5)
      let expected = try render(settings, input)
      XCTAssertTrue(analyzer.levels(from: renderer).isEmpty)
      renderer.setSpectrumCapture(true)
      let output = renderer.render(input)
      let latency = 2 * renderer.latency
      XCTAssertTrue(output.dropFirst(latency).elementsEqual(expected.dropLast(latency)))
      let peak = try XCTUnwrap(analyzer.levels(from: renderer).max())
      _ = renderer.render([Float](repeating: 0, count: input.count))
      for _ in 0..<40 { _ = analyzer.levels(from: renderer) }
      XCTAssertEqual(analyzer.levels(from: renderer).max(), 0)
      renderer.setSpectrumCapture(false)
      XCTAssertTrue(analyzer.levels(from: renderer).isEmpty)
      renderer.setSpectrumCapture(true)
      XCTAssertTrue(analyzer.levels(from: renderer).isEmpty, "nothing new since capture resumed")
      return peak
    }
    let cut = Settings(bands: [Band(.peak, frequency: 1000, gainDB: -18, q: 1)])
    XCTAssertGreaterThan(try measure(Settings()) - measure(cut), 0.1)
  }

  func testReadsTheLatestWindowAfterTheBufferWraps() throws {
    let rate = 48000.0
    let renderer = try Renderer(sampleRate: rate)
    renderer.load(try Settings().plan(sampleRate: rate))
    let analyzer = try XCTUnwrap(SpectrumAnalyzer(sampleRate: rate))
    renderer.setSpectrumCapture(true)
    _ = renderer.render(
      Array(repeating: tone(200, amplitude: 0.2, sampleRate: rate), count: 6).flatMap { $0 })
    _ = renderer.render(tone(5000, amplitude: 0.2, sampleRate: rate))
    let (measured, _) = try peakFrequency(analyzer.levels(from: renderer), sampleRate: rate)
    XCTAssertEqual(measured, 5000, accuracy: 5000 * 0.055)
  }
}
