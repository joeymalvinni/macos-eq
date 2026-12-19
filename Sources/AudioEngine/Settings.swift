import DSP
import Foundation

public struct Band: Codable, Equatable {
  public enum Kind: String, Codable { case peak, lowShelf, highShelf, lowPass, highPass }
  public var kind: Kind, hz: Double, db: Double, q: Double, enabled: Bool
  public init(
    _ kind: Kind, _ hz: Double, _ db: Double = 0, _ q: Double = 0.70710678, enabled: Bool = true
  ) {
    self.kind = kind
    self.hz = hz
    self.db = db
    self.q = q
    self.enabled = enabled
  }
  func section(rate: Double) throws -> Section {
    guard (10...24000).contains(hz), hz < rate / 2, (-24...24).contains(db), (0.1...20).contains(q)
    else { throw Failure("Invalid filter at \(hz) Hz for \(rate) Hz") }
    let w = 2 * Double.pi * hz / rate
    let c = cos(w)
    let alpha = sin(w) / (2 * q)
    let a = pow(10, db / 40)
    func normalized(
      _ b0: Double, _ b1: Double, _ b2: Double, _ a0: Double, _ a1: Double, _ a2: Double
    ) -> Section {
      Section(b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)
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
public struct Profile: Codable, Equatable {
  public var name: String, source: String, preamp: Double, bands: [Band]
  public init(name: String, source: String, preamp: Double, bands: [Band]) {
    self.name = name
    self.source = source
    self.preamp = preamp
    self.bands = bands
  }
  // Broad approximation to the three 711 traces below 5 kHz. No canal resonance correction.
  public static var zero3: Profile {
    Profile(
      name: "7Hz × Crinacle Zero:3",
      source: "Boizoff, Harman 2019 v2 approximation • https://freqgraph.com/7hz/zero-3",
      preamp: -1.4,
      bands: [
        Band(.lowShelf, 310, -2.4), Band(.lowShelf, 31, -1.1), Band(.peak, 800, 0.8, 1),
        Band(.peak, 2200, 1.2, 1.8), Band(.peak, 3450, -1.35, 2),
      ])
  }
}
public struct Settings: Codable, Equatable {
  public var profile: Profile?
  public var bands: [Band] = []
  /// Software amplitude multiplier, independent of the Mac output volume.
  public static let maximumBoostPercent = 500
  public static let maximumTrimDB = 20 * log10(Double(maximumBoostPercent) / 100)
  public mutating func setBoost(percent: Int) throws {
    guard (100...Self.maximumBoostPercent).contains(percent) else {
      throw Failure("Boost must be between 100% and 500%")
    }
    trim = 20 * log10(Double(percent) / 100)
  }
  public var trim = 0.0, balance = 0.0, muted = false, bypassEQ = false, protection = false
  public var ceilingDB: Double?
  public var manualPreamp: Double?
  public init() {}
  public static var graphic: [Band] {
    [31.25, 62.5, 125, 250, 500, 1000, 2000, 4000, 8000, 16000].map { Band(.peak, $0, 0, 1.414) }
  }
  public func plan(rate: Double) throws -> Plan {
    let all = (profile?.bands ?? []) + bands
    guard (32000...384000).contains(rate), all.count <= 64,
      (-24...Self.maximumTrimDB).contains(trim),
      (-1...1).contains(balance), (-96...12).contains(manualPreamp ?? 0),
      (-96...12).contains(profile?.preamp ?? 0), (-6 ... -0.1).contains(ceilingDB ?? -1.1)
    else { throw Failure("Invalid settings or unsupported sample rate") }
    let active = all.filter { $0.enabled }
    let sections = try active.map { try $0.section(rate: rate) }
    let curve = Plan(sections: sections, rate: rate)
    var peak = 0.0
    if !sections.isEmpty {
      for i in 0...2048 { peak = max(peak, curve.response(10 * pow(rate / 20, Double(i) / 2048))) }
      for band in active {
        for i in -32...32 {
          let f = band.hz + Double(i) * min(band.hz, rate / 2 - band.hz) / (64 * max(1, band.q))
          peak = max(peak, curve.response(f))
        }
      }
      peak = max(peak, curve.response(0))
    }
    guard peak < 96 else { throw Failure("Excessive combined filter gain") }
    // Bypass removes filter coloration but preserves the same headroom.
    let pre = manualPreamp ?? min(-peak, profile?.preamp ?? 0)
    let amp = muted ? 0 : pow(10, (pre + trim) / 20)
    return Plan(
      sections: bypassEQ ? [] : sections, rate: rate, preamp: pre, left: amp * min(1, 1 - balance),
      right: amp * min(1, 1 + balance),
      protected: protection || trim > 0 || (bypassEQ ? 0 : peak) + pre + trim > 0.00001,
      ceilingDB: ceilingDB ?? -1.1)
  }
}
public struct Plan {
  let sections: [Section], rate: Double
  public internal(set) var preamp = 0.0, left = 1.0, right = 1.0, protected = false,
    ceilingDB = -1.1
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
  func apply(_ engine: OpaquePointer) throws {
    guard
      configureEngine(
        engine, sections, Int32(sections.count), left, right,
        protected ? pow(10, ceilingDB / 20) : (sections.isEmpty ? 0 : 1))
    else {
      throw Failure("Renderer busy, retry after the current transition")
    }
  }
}
