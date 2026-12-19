import Foundation

/// A headphone correction curve.
public struct Profile: Codable, Equatable, Sendable {
  public var name: String
  public var source: String
  public var preampDB: Double
  public var bands: [Band]

  public init(name: String, source: String = "", preampDB: Double = 0, bands: [Band]) {
    self.name = name
    self.source = source
    self.preampDB = preampDB
    self.bands = bands
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.init(
      name: try container.decode(String.self, forKey: .name),
      source: try container.decodeIfPresent(String.self, forKey: .source) ?? "",
      preampDB: try container.decodeIfPresent(Double.self, forKey: .preampDB) ?? 0,
      bands: try container.decodeIfPresent([Band].self, forKey: .bands) ?? [])
  }
}

public struct BuiltInProfile: Sendable {
  public let id: String
  public let title: String
  public let profile: Profile
}

extension Profile {
  public static let builtIns = [
    BuiltInProfile(id: "zero3", title: "7Hz Zero:3", profile: .zero3),
    BuiltInProfile(id: "chu2", title: "Moondrop CHU II", profile: .chu2),
    BuiltInProfile(id: "chu3", title: "Moondrop CHU III", profile: .chu3),
  ]

  public static func builtIn(id: String) -> Profile? {
    builtIns.first { $0.id == id }?.profile
  }

  // See docs/audio.md for the measurements, targets and fit behind these curves.
  public static let zero3 = Profile(
    name: "7Hz × Crinacle Zero:3",
    source: "Boizoff, Harman 2019 v2 approximation • https://freqgraph.com/7hz/zero-3",
    preampDB: -1.4,
    bands: [
      Band(.lowShelf, frequency: 310, gainDB: -2.4),
      Band(.lowShelf, frequency: 31, gainDB: -1.1),
      Band(.peak, frequency: 800, gainDB: 0.8, q: 1),
      Band(.peak, frequency: 2200, gainDB: 1.2, q: 1.8),
      Band(.peak, frequency: 3450, gainDB: -1.35, q: 2),
    ])

  public static let chu2 = Profile(
    name: "Moondrop CHU II",
    source: "Boizoff • Harman 2019 v2 approximation • https://freqgraph.com/moondrop/chu-ii",
    preampDB: -1.6,
    bands: [
      Band(.lowShelf, frequency: 53, gainDB: 0.55),
      Band(.peak, frequency: 164, gainDB: -2.6, q: 0.61),
      Band(.peak, frequency: 760, gainDB: 1.1, q: 1.1),
      Band(.peak, frequency: 2150, gainDB: 0.35, q: 2),
      Band(.peak, frequency: 3230, gainDB: -0.65, q: 2),
      Band(.peak, frequency: 5720, gainDB: 1.5, q: 1.8),
    ])

  public static let chu3 = Profile(
    name: "Moondrop CHU III",
    source:
      "iemocean and Boizoff • Harman 2019 v2 approximation • https://freqgraph.com/moondrop/chu-3",
    preampDB: -2.6,
    bands: [
      Band(.lowShelf, frequency: 50, gainDB: 1.85),
      Band(.peak, frequency: 172, gainDB: -3.6, q: 0.60),
      Band(.peak, frequency: 800, gainDB: 1.7, q: 1.18),
      Band(.peak, frequency: 2240, gainDB: 1.1, q: 1.7),
      Band(.peak, frequency: 4900, gainDB: 2.35, q: 1.2),
    ])
}
