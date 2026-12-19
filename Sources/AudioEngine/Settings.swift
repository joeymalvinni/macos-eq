import DSP
import Foundation

/// Everything that shapes playback: headphone correction, personal EQ, boost,
/// balance and limiting. Independent of any sample rate until it becomes a `Plan`.
public struct Settings: Codable, Equatable, Sendable {
  public struct Layers: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let personalEQ = Layers(rawValue: 1 << 0)
    public static let headphoneCorrection = Layers(rawValue: 1 << 1)
    public static let all: Layers = [.personalEQ, .headphoneCorrection]
  }

  public static let maximumBands = Int(DSPMaxBands)
  public static let supportedSampleRates = Double(DSPMinSampleRate)...Double(DSPMaxSampleRate)
  public static let boostPercentRange = 100...500
  public static let boostRange = 0...decibels(fromPercent: boostPercentRange.upperBound)
  public static let preampRange = -96.0...12
  public static let ceilingRange = -6.0 ... -0.1
  public static let balanceRange = -1.0...1
  public static let defaultCeilingDB = -1.1

  public var profile: Profile?
  public var bands: [Band] = []
  /// Gain after the preamp. Any boost engages the limiter.
  public var boostDB = 0.0
  /// -1 is full left, 1 is full right.
  public var balance = 0.0
  public var isMuted = false
  /// Keeps the limiter at `ceilingDB` even when the chain cannot clip.
  public var alwaysLimit = false
  public var ceilingDB = Settings.defaultCeilingDB
  /// Replaces the automatic headroom preamp.
  public var manualPreampDB: Double?

  public init(profile: Profile? = nil, bands: [Band] = []) {
    self.profile = profile
    self.bands = bands
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    profile = try container.decodeIfPresent(Profile.self, forKey: .profile)
    bands = try container.decodeIfPresent([Band].self, forKey: .bands) ?? []
    boostDB = try container.decodeIfPresent(Double.self, forKey: .boostDB) ?? 0
    balance = try container.decodeIfPresent(Double.self, forKey: .balance) ?? 0
    isMuted = try container.decodeIfPresent(Bool.self, forKey: .isMuted) ?? false
    alwaysLimit = try container.decodeIfPresent(Bool.self, forKey: .alwaysLimit) ?? false
    ceilingDB =
      try container.decodeIfPresent(Double.self, forKey: .ceilingDB) ?? Self.defaultCeilingDB
    manualPreampDB = try container.decodeIfPresent(Double.self, forKey: .manualPreampDB)
  }

  public var boostPercent: Int { Int((100 * pow(10, boostDB / 20)).rounded()) }

  public mutating func setBoost(percent: Int) throws {
    guard Self.boostPercentRange.contains(percent) else {
      throw AudioError(
        "Boost must be between \(Self.boostPercentRange.lowerBound)% and \(Self.boostPercentRange.upperBound)%"
      )
    }
    boostDB = Self.decibels(fromPercent: percent)
  }

  private static func decibels(fromPercent percent: Int) -> Double {
    20 * log10(Double(percent) / 100)
  }

  private var allBands: [Band] { (profile?.bands ?? []) + bands }

  public func validate() throws {
    guard allBands.count <= Self.maximumBands else {
      throw AudioError("Too many filters (\(allBands.count) of \(Self.maximumBands))")
    }
    for band in allBands { try band.validate() }
    guard Self.boostRange.contains(boostDB) else { throw AudioError("Boost is out of range") }
    guard Self.balanceRange.contains(balance) else { throw AudioError("Balance is out of range") }
    guard Self.preampRange.contains(manualPreampDB ?? 0),
      Self.preampRange.contains(profile?.preampDB ?? 0)
    else { throw AudioError("Preamp must be between -96 and +12 dB") }
    guard Self.ceilingRange.contains(ceilingDB) else {
      throw AudioError("Limiter ceiling must be between -6 and -0.1 dB")
    }
  }

  /// Builds the filter chain for `sampleRate`. Headroom is always computed from
  /// the full chain, so muting a layer for comparison doesn't change the level.
  public func plan(sampleRate: Double, layers: Layers = .all) throws -> Plan {
    guard Self.supportedSampleRates.contains(sampleRate) else {
      throw AudioError(
        "The output runs at \(Self.format(sampleRate)). Equalization needs \(Self.format(Self.supportedSampleRates.lowerBound)) to \(Self.format(Self.supportedSampleRates.upperBound))."
      )
    }
    try validate()
    let layered =
      (profile?.bands ?? []).map { ($0, Layers.headphoneCorrection) }
      + bands.map { ($0, Layers.personalEQ) }
    var full = Plan(sampleRate: sampleRate)
    var audible = Plan(sampleRate: sampleRate)
    var fullBands: [Band] = []
    var audibleBands: [Band] = []
    for (band, layer) in layered where band.isEnabled {
      guard let section = band.coefficients(at: sampleRate) else { continue }
      guard DSPBiquadIsUsable(section) else {
        throw AudioError(
          "The filter at \(band.frequency) Hz is unstable at \(Self.format(sampleRate))")
      }
      full.sections.append(section)
      fullBands.append(band)
      if layers.contains(layer) {
        audible.sections.append(section)
        audibleBands.append(band)
      }
    }
    let fullPeak = full.maximumGainDB(probing: fullBands)
    guard fullPeak < -Self.preampRange.lowerBound else {
      throw AudioError("The combined filters boost more than the preamp can offset")
    }
    let audiblePeak = layers == .all ? fullPeak : audible.maximumGainDB(probing: audibleBands)

    let preamp = manualPreampDB ?? min(-fullPeak, profile?.preampDB ?? 0)
    let gain = isMuted ? 0 : pow(10, (preamp + boostDB) / 20)
    audible.preampDB = preamp
    audible.leftGain = gain * min(1, 1 - balance)
    audible.rightGain = gain * min(1, 1 + balance)
    audible.limiterCeilingDB = limiterCeilingDB(
      peakDB: audiblePeak + preamp, hasFilters: !audible.isFlat)
    return audible
  }

  /// Limits at `ceilingDB` whenever the output could exceed full scale, and
  /// keeps a 0 dBFS guard on any filtering for overshoot the response misses.
  private func limiterCeilingDB(peakDB: Double, hasFilters: Bool) -> Double? {
    let canClip = peakDB + boostDB > Plan.clippingTolerance
    if alwaysLimit || boostDB > 0 || canClip { return ceilingDB }
    return hasFilters ? 0 : nil
  }

  private static func format(_ sampleRate: Double) -> String {
    "\((sampleRate / 1000).formatted(.number.precision(.fractionLength(0...2)))) kHz"
  }
}
