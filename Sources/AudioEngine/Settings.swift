import DSP
import Foundation

public struct Band: Codable, Equatable, Sendable {
  public enum Kind: String, Codable, CaseIterable, Sendable {
    case peak, lowShelf, highShelf, lowPass, highPass
  }
  public static let frequencyRange = 10.0...24000
  public static let gainRange = -24.0...24
  public static let qRange = 0.1...20
  public static let butterworthQ = 0.70710678

  public var kind: Kind, hz: Double, db: Double, q: Double, enabled: Bool

  public init(
    _ kind: Kind, _ hz: Double, _ db: Double = 0, _ q: Double = Band.butterworthQ,
    enabled: Bool = true
  ) {
    self.kind = kind
    self.hz = hz
    self.db = db
    self.q = q
    self.enabled = enabled
  }

  public var isPass: Bool { kind == .lowPass || kind == .highPass }

  /// Checks the band independently of any sample rate.
  public func validate() throws {
    guard Self.frequencyRange.contains(hz) else {
      throw Failure("Filter frequency \(hz) Hz is outside 10 Hz to 24 kHz")
    }
    guard Self.gainRange.contains(db) else {
      throw Failure("Filter gain \(db) dB is outside ±24 dB")
    }
    guard Self.qRange.contains(q) else { throw Failure("Filter Q \(q) is outside 0.1 to 20") }
  }

  /// Whether the filter can be realized at this rate. Bands at or above
  /// Nyquist are skipped rather than rejected, so profiles stay portable.
  func isRealizable(rate: Double) -> Bool { hz < rate / 2 }

  /// RBJ Audio EQ Cookbook coefficients.
  func section(rate: Double) throws -> DSPBiquad {
    try validate()
    guard isRealizable(rate: rate) else {
      throw Failure("Filter at \(hz) Hz is above Nyquist for \(rate) Hz")
    }
    let w = 2 * Double.pi * hz / rate
    let c = cos(w)
    let alpha = sin(w) / (2 * q)
    let a = pow(10, db / 40)
    func normalized(
      _ b0: Double, _ b1: Double, _ b2: Double, _ a0: Double, _ a1: Double, _ a2: Double
    ) -> DSPBiquad {
      DSPBiquad(b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)
    }
    switch kind {
    case .peak:
      return normalized(1 + alpha * a, -2 * c, 1 - alpha * a, 1 + alpha / a, -2 * c, 1 - alpha / a)
    case .lowPass: return normalized((1 - c) / 2, 1 - c, (1 - c) / 2, 1 + alpha, -2 * c, 1 - alpha)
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

public struct Profile: Codable, Equatable, Sendable {
  public var name: String, source: String, preamp: Double, bands: [Band]
  public init(name: String, source: String, preamp: Double, bands: [Band]) {
    self.name = name
    self.source = source
    self.preamp = preamp
    self.bands = bands
  }
}

public struct Settings: Codable, Equatable {
  public var profile: Profile?
  public var bands: [Band] = []
  /// Session gain in dB, applied after the preamp. Positive values engage the limiter.
  public var trim = 0.0
  /// -1 is full left, 1 is full right.
  public var balance = 0.0
  public var muted = false
  public var bypassEQ = false
  /// Forces the limiter on even when the chain cannot clip.
  public var protection = false
  public var ceilingDB: Double?
  public var manualPreamp: Double?

  public init() {}

  public static let maximumBands = Int(DSPMaxBands)
  /// Software amplitude multiplier, independent of the Mac output volume.
  public static let maximumBoostPercent = 500
  public static let boostRange = 100...maximumBoostPercent
  public static let maximumTrimDB = 20 * log10(Double(maximumBoostPercent) / 100)
  public static let trimRange = -24.0...maximumTrimDB
  public static let preampRange = -96.0...12
  public static let ceilingRange = -6.0 ... -0.1
  public static let defaultCeilingDB = -1.1
  public static let supportedRates = 32000.0...384000

  public static var graphic: [Band] {
    [31.25, 62.5, 125, 250, 500, 1000, 2000, 4000, 8000, 16000].map { Band(.peak, $0, 0, 1.414) }
  }

  public mutating func setBoost(percent: Int) throws {
    guard Self.boostRange.contains(percent) else {
      throw Failure(
        "Boost must be between \(Self.boostRange.lowerBound)% and \(Self.boostRange.upperBound)%")
    }
    trim = 20 * log10(Double(percent) / 100)
  }

  /// Checks everything that does not depend on the sample rate.
  public func validate() throws {
    let all = (profile?.bands ?? []) + bands
    guard all.count <= Self.maximumBands else {
      throw Failure("Too many filters (\(all.count) of \(Self.maximumBands))")
    }
    for band in all { try band.validate() }
    guard Self.trimRange.contains(trim) else { throw Failure("Boost is out of range") }
    guard (-1...1).contains(balance) else { throw Failure("Balance is out of range") }
    guard Self.preampRange.contains(manualPreamp ?? 0),
      Self.preampRange.contains(profile?.preamp ?? 0)
    else { throw Failure("Preamp must be between -96 and +12 dB") }
    guard Self.ceilingRange.contains(ceilingDB ?? Self.defaultCeilingDB) else {
      throw Failure("Limiter ceiling must be between -6 and -0.1 dB")
    }
  }

  public func plan(rate: Double) throws -> Plan {
    guard Self.supportedRates.contains(rate) else {
      throw Failure("Unsupported sample rate \(rate) Hz")
    }
    try validate()
    let all = (profile?.bands ?? []) + bands
    let active = all.filter { $0.enabled && $0.isRealizable(rate: rate) }
    let sections = try active.map { try $0.section(rate: rate) }
    let curve = Plan(sections: sections, rate: rate)
    let peak = sections.isEmpty ? 0 : Self.maximumGain(of: curve, bands: active)
    guard peak < 96 else { throw Failure("Excessive combined filter gain") }
    // Bypass removes filter coloration but preserves the same headroom.
    let pre = manualPreamp ?? min(-peak, profile?.preamp ?? 0)
    let amp = muted ? 0 : pow(10, (pre + trim) / 20)
    return Plan(
      sections: bypassEQ ? [] : sections, rate: rate, preamp: pre, left: amp * min(1, 1 - balance),
      right: amp * min(1, 1 + balance),
      protected: protection || trim > 0 || (bypassEQ ? 0 : peak) + pre + trim > 0.00001,
      ceilingDB: ceilingDB ?? Self.defaultCeilingDB)
  }

  /// Highest gain of the chain in dB, never below 0: a log sweep from 10 Hz to Nyquist, plus
  /// a dense probe around each band center where narrow peaks live.
  private static func maximumGain(of curve: Plan, bands: [Band]) -> Double {
    let sweepPoints = 2048
    let probesPerSide = 32
    let nyquist = curve.rate / 2
    var peak = max(0, curve.response(0))
    for i in 0...sweepPoints {
      peak = max(peak, curve.response(10 * pow(nyquist / 10, Double(i) / Double(sweepPoints))))
    }
    for band in bands {
      for i in -probesPerSide...probesPerSide {
        let offset =
          Double(i) * min(band.hz, nyquist - band.hz) / (Double(2 * probesPerSide) * max(1, band.q))
        peak = max(peak, curve.response(band.hz + offset))
      }
    }
    return peak
  }
}

public struct Plan {
  let sections: [DSPBiquad], rate: Double
  public internal(set) var preamp = 0.0, left = 1.0, right = 1.0, protected = false,
    ceilingDB = Settings.defaultCeilingDB

  /// Linear limiter ceiling, or nil when the limiter is off. Protected plans
  /// limit at `ceilingDB`. Any active EQ also gets a 0 dBFS safety limiter.
  public var limiterCeiling: Double? {
    if protected { return pow(10, ceilingDB / 20) }
    return sections.isEmpty ? nil : 1
  }

  /// Magnitude response in dB, excluding preamp and trim.
  public func response(_ frequency: Double) -> Double {
    let w = 2 * Double.pi * frequency / rate
    let c = cos(w)
    let s = sin(w)
    func power(_ a: Double, _ b: Double, _ d: Double) -> Double {
      let re = (a + d) * c + b
      let im = (a - d) * s
      return max(1e-30, re * re + im * im)
    }
    return sections.reduce(0) { v, b in
      v + 10 * log10(power(b.b0, b.b1, b.b2) / power(1, b.a1, b.a2))
    }
  }

  /// Sends the plan to the engine. `limiter: false` renders without dynamics,
  /// for offline measurement.
  func apply(_ engine: OpaquePointer, limiter: Bool = true) throws {
    // The engine treats a ceiling of 0 as "limiter off".
    let ceiling = limiter ? limiterCeiling ?? 0 : 0
    guard configureEngine(engine, sections, Int32(sections.count), left, right, ceiling) else {
      throw Failure("Renderer busy, retry after the current transition")
    }
  }
}
