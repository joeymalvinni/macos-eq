import DSP
import Foundation

/// A rate-specific filter chain with its gains, ready for the renderer.
public struct Plan: Sendable {
  static let clippingTolerance = 0.00001

  public let sampleRate: Double
  var sections: [DSPBiquad] = []
  public internal(set) var preampDB = 0.0
  public internal(set) var leftGain = 1.0
  public internal(set) var rightGain = 1.0
  /// The true-peak limiter ceiling, or nil when the limiter is off. Any active
  /// filter gets at least a 0 dBFS safety limiter.
  public internal(set) var limiterCeilingDB: Double?

  init(sampleRate: Double) { self.sampleRate = sampleRate }

  public var isFlat: Bool { sections.isEmpty }

  var linearCeiling: Double { limiterCeilingDB.map { pow(10, $0 / 20) } ?? 0 }

  /// Magnitude response of the filters alone, excluding preamp and boost.
  public func responseDB(at frequency: Double) -> Double {
    let w = 2 * Double.pi * frequency / sampleRate
    let c = cos(w)
    let s = sin(w)
    func power(_ a: Double, _ b: Double, _ d: Double) -> Double {
      let re = (a + d) * c + b
      let im = (a - d) * s
      return max(1e-30, re * re + im * im)
    }
    return sections.reduce(0) { total, section in
      total + 10
        * log10(power(section.b0, section.b1, section.b2) / power(1, section.a1, section.a2))
    }
  }

  /// Highest gain of the chain in dB, never below 0: a log sweep from 10 Hz to
  /// Nyquist plus dense probes around each band, where narrow peaks live.
  func maximumGainDB(probing bands: [Band]) -> Double {
    guard !sections.isEmpty else { return 0 }
    let sweepPoints = 2048
    let probesPerSide = 32
    let lowest = 10.0
    let nyquist = sampleRate / 2
    var peak = max(0, responseDB(at: 0))
    for i in 0...sweepPoints {
      let frequency = lowest * pow(nyquist / lowest, Double(i) / Double(sweepPoints))
      peak = max(peak, responseDB(at: frequency))
    }
    for band in bands {
      let reach = min(band.frequency, nyquist - band.frequency)
      let divisions = Double(2 * probesPerSide) * max(1, band.q)
      for i in -probesPerSide...probesPerSide {
        peak = max(peak, responseDB(at: band.frequency + Double(i) * reach / divisions))
      }
    }
    return peak
  }
}
