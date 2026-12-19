import XCTest

@testable import AudioEngine

final class SettingsTests: XCTestCase {
  func testRoundTripsThroughJSON() throws {
    var settings = Settings(
      profile: .chu3, bands: [Band(.highShelf, frequency: 6000, gainDB: -2, q: 0.8)])
    settings.balance = -0.25
    settings.alwaysLimit = true
    settings.ceilingDB = -2
    settings.manualPreampDB = -4
    let decoded = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings))
    XCTAssertEqual(decoded, settings)
  }

  func testMissingFieldsTakeDefaults() throws {
    let json = #"{"bands": [{"kind": "peak", "frequency": 1000}], "profile": {"name": "Mine"}}"#
    let settings = try JSONDecoder().decode(Settings.self, from: Data(json.utf8))
    XCTAssertEqual(settings.bands, [Band(.peak, frequency: 1000)])
    XCTAssertEqual(settings.profile, Profile(name: "Mine", bands: []))
    XCTAssertEqual(settings.ceilingDB, Settings.defaultCeilingDB)
    XCTAssertEqual(try JSONDecoder().decode(Settings.self, from: Data("{}".utf8)), Settings())
  }

  func testBandsNeedKindAndFrequency() {
    for json in [#"{"bands": [{"frequency": 1000}]}"#, #"{"bands": [{"kind": "peak"}]}"#] {
      XCTAssertThrowsError(try JSONDecoder().decode(Settings.self, from: Data(json.utf8)))
    }
  }

  func testValidationLimits() {
    var settings = Settings()
    settings.balance = 1.5
    XCTAssertThrowsError(try settings.validate())
    settings = Settings()
    settings.boostDB = -1
    XCTAssertThrowsError(try settings.validate())
    settings = Settings()
    settings.manualPreampDB = 13
    XCTAssertThrowsError(try settings.validate())
    settings = Settings(
      bands: Array(repeating: Band(.peak, frequency: 100), count: Settings.maximumBands + 1))
    XCTAssertThrowsError(try settings.validate())
  }

  func testExcessiveCombinedGainIsRejected() {
    let stacked = Array(repeating: Band(.peak, frequency: 1000, gainDB: 24, q: 1), count: 5)
    XCTAssertThrowsError(try Settings(bands: stacked).plan(sampleRate: 48000))
  }
}
