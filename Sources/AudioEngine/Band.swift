import DSP
import Foundation

public struct Band: Codable, Equatable, Sendable {
  public enum Kind: String, Codable, CaseIterable, Sendable {
    case peak, lowShelf, highShelf, lowPass, highPass

    public var hasGain: Bool { self != .lowPass && self != .highPass }
  }

  public static let frequencyRange = 10.0...24000
  public static let gainRange = -24.0...24
  public static let qRange = 0.1...20
  public static let butterworthQ = 1 / 2.0.squareRoot()

  public var kind: Kind
  public var frequency: Double
  public var gainDB: Double
  public var q: Double
  public var isEnabled: Bool

  public init(
    _ kind: Kind, frequency: Double, gainDB: Double = 0, q: Double = Band.butterworthQ,
    isEnabled: Bool = true
  ) {
    self.kind = kind
    self.frequency = frequency
    self.gainDB = gainDB
    self.q = q
    self.isEnabled = isEnabled
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.init(
      try container.decode(Kind.self, forKey: .kind),
      frequency: try container.decode(Double.self, forKey: .frequency),
      gainDB: try container.decodeIfPresent(Double.self, forKey: .gainDB) ?? 0,
      q: try container.decodeIfPresent(Double.self, forKey: .q) ?? Band.butterworthQ,
      isEnabled: try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true)
  }

  public func validate() throws {
    guard Self.frequencyRange.contains(frequency) else {
      throw AudioError("Filter frequency \(frequency) Hz is outside 10 Hz to 24 kHz")
    }
    guard Self.gainRange.contains(gainDB) else {
      throw AudioError("Filter gain \(gainDB) dB is outside ±24 dB")
    }
    guard Self.qRange.contains(q) else { throw AudioError("Filter Q \(q) is outside 0.1 to 20") }
  }

  /// RBJ Audio EQ Cookbook coefficients, or nil at or above Nyquist. Such bands
  /// are skipped rather than rejected, so a profile works at every sample rate.
  func coefficients(at sampleRate: Double) -> DSPBiquad? {
    guard frequency < sampleRate / 2 else { return nil }
    let w = 2 * Double.pi * frequency / sampleRate
    let c = cos(w)
    let alpha = sin(w) / (2 * q)
    let a = pow(10, gainDB / 40)
    func normalized(
      _ b0: Double, _ b1: Double, _ b2: Double, _ a0: Double, _ a1: Double, _ a2: Double
    ) -> DSPBiquad {
      DSPBiquad(b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)
    }
    switch kind {
    case .peak:
      return normalized(
        1 + alpha * a, -2 * c, 1 - alpha * a, 1 + alpha / a, -2 * c, 1 - alpha / a)
    case .lowPass:
      return normalized((1 - c) / 2, 1 - c, (1 - c) / 2, 1 + alpha, -2 * c, 1 - alpha)
    case .highPass:
      return normalized((1 + c) / 2, -1 - c, (1 + c) / 2, 1 + alpha, -2 * c, 1 - alpha)
    case .lowShelf, .highShelf:
      let d: Double = kind == .lowShelf ? 1 : -1
      let p = a + 1
      let m = a - 1
      let t = 2 * sqrt(a) * alpha
      let u = p - d * m * c
      let v = p + d * m * c
      return normalized(
        a * (u + t), 2 * a * (d * m - p * c), a * (u - t), v + t, -2 * (d * m + p * c), v - t)
    }
  }
}
