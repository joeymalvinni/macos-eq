import Foundation

/// A bundled headphone correction, with a short id for the CLI and a menu title.
public struct BuiltInProfile: Sendable {
  public let id: String
  public let title: String
  public let profile: Profile
}

extension Profile {
  /// Bundled corrections in menu order.
  public static let builtIns: [BuiltInProfile] = [
    BuiltInProfile(id: "zero3", title: "7Hz Zero:3", profile: .zero3),
    BuiltInProfile(id: "chu2", title: "Moondrop CHU II", profile: .chu2),
    BuiltInProfile(id: "chu3", title: "Moondrop CHU III", profile: .chu3),
  ]
  public static func builtIn(id: String) -> Profile? {
    builtIns.first { $0.id == id }?.profile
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
  // Passive 3.5 mm variants. See AUDIO.md for fit data and target selection.
  public static var chu2: Profile {
    Profile(
      name: "Moondrop CHU II",
      source: "Boizoff • Harman 2019 v2 approximation • https://freqgraph.com/moondrop/chu-ii",
      preamp: -1.6,
      bands: [
        Band(.lowShelf, 53, 0.55), Band(.peak, 164, -2.6, 0.61), Band(.peak, 760, 1.1, 1.1),
        Band(.peak, 2150, 0.35, 2), Band(.peak, 3230, -0.65, 2), Band(.peak, 5720, 1.5, 1.8),
      ])
  }
  public static var chu3: Profile {
    Profile(
      name: "Moondrop CHU III",
      source:
        "iemocean and Boizoff • Harman 2019 v2 approximation • https://freqgraph.com/moondrop/chu-3",
      preamp: -2.6,
      bands: [
        Band(.lowShelf, 50, 1.85), Band(.peak, 172, -3.6, 0.60), Band(.peak, 800, 1.7, 1.18),
        Band(.peak, 2240, 1.1, 1.7), Band(.peak, 4900, 2.35, 1.2),
      ])
  }

  /// Parses an AutoEq "ParametricEQ.txt" file. Filters are checked without a
  /// sample rate. Any above the output's Nyquist frequency are skipped at playback.
  public static func autoEQ(name: String, text: String) throws -> Profile {
    var preamp: Double?
    var bands = [Band]()
    let types: [String: Band.Kind] = [
      "PK": .peak, "LS": .lowShelf, "LSC": .lowShelf, "HS": .highShelf, "HSC": .highShelf,
      "LP": .lowPass, "HP": .highPass, "LPQ": .lowPass, "HPQ": .highPass,
    ]
    for line in text.split(whereSeparator: { $0.isNewline }) {
      let tokens = line.uppercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
      if tokens.isEmpty || tokens[0].hasPrefix("#") { continue }
      let error = Failure("Unsupported AutoEq line: \(line)")
      if tokens[0] == "PREAMP:" {
        guard preamp == nil, tokens.count == 3, tokens[2] == "DB", let db = Double(tokens[1]),
          Settings.preampRange.contains(db)
        else { throw error }
        preamp = db
        continue
      }
      guard tokens.count >= 7, tokens[0] == "FILTER", tokens[1].hasSuffix(":"),
        Int(tokens[1].dropLast()) != nil, ["ON", "OFF"].contains(tokens[2]),
        let kind = types[tokens[3]], tokens[4] == "FC", let hz = Double(tokens[5]),
        tokens[6] == "HZ"
      else { throw error }
      var db = 0.0
      var q = Band.butterworthQ
      var rest = tokens.dropFirst(7)
      if kind != .highPass && kind != .lowPass {
        guard rest.count >= 3, rest.first == "GAIN", let g = Double(rest.dropFirst().first ?? ""),
          rest.dropFirst(2).first == "DB"
        else {
          throw error
        }
        db = g
        rest = rest.dropFirst(3)
      }
      if !rest.isEmpty {
        guard rest.count == 2, rest.first == "Q", let value = Double(rest.last!) else {
          throw error
        }
        q = value
      } else if kind == .peak {
        throw error
      }
      let band = Band(kind, hz, db, q, enabled: tokens[2] == "ON")
      try band.validate()
      bands.append(band)
    }
    guard (1...Settings.maximumBands).contains(bands.count) else {
      throw Failure("Expected 1–\(Settings.maximumBands) filters")
    }
    return Profile(name: name, source: "AutoEq text", preamp: preamp ?? 0, bands: bands)
  }
}
public struct Presets: Codable {
  public private(set) var saved: [String: Settings] = [:]
  public private(set) var outputs: [String: String] = [:]
  public init() {}
  public mutating func save(_ settings: Settings, named name: String, outputUID: String? = nil)
    throws
  {
    guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw Failure("Missing preset name")
    }
    try settings.validate()
    var copy = settings
    copy.trim = 0
    copy.muted = false
    saved[name] = copy
    if let outputUID { outputs[outputUID] = name }
  }
  public func settings(for uid: String) -> Settings {
    outputs[uid].flatMap { saved[$0] } ?? Settings()
  }
  public func search(_ query: String) -> [Profile] {
    var catalog = Profile.builtIns.map(\.profile)
    for profile in saved.values.compactMap({ $0.profile }) where !catalog.contains(profile) {
      catalog.append(profile)
    }
    return catalog.filter { query.isEmpty || $0.name.localizedStandardContains(query) }.sorted {
      $0.name < $1.name
    }
  }
  public func write(to url: URL) throws {
    try JSONEncoder().encode(self).write(to: url, options: .atomic)
  }
  public init(fromFile url: URL) throws {
    self = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
  }
}
