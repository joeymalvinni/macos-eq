import XCTest

@testable import AudioEngine

/// Renders interleaved stereo through a fresh renderer, compensating for its latency.
func render(_ settings: Settings, _ input: [Float], sampleRate: Double = 44100) throws -> [Float] {
  let renderer = try Renderer(sampleRate: sampleRate)
  XCTAssertTrue(renderer.load(try settings.plan(sampleRate: sampleRate)))
  let padding = 2 * renderer.latency
  let output = renderer.render(input + [Float](repeating: 0, count: padding))
  return Array(output.dropFirst(padding))
}

/// Half a second of a sine on the left, inverted at half level on the right.
func tone(_ frequency: Double, amplitude: Double, sampleRate: Double = 44100) -> [Float] {
  (0..<Int(sampleRate / 2)).flatMap { i -> [Float] in
    let sample = Float(amplitude * sin(2 * Double.pi * frequency * Double(i) / sampleRate))
    return [sample, sample * -0.5]
  }
}

func decibels(_ linear: Double) -> Double { 20 * log10(linear) }
func linear(_ decibels: Double) -> Double { pow(10, decibels / 20) }
