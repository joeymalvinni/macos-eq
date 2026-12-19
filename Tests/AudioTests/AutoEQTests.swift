import XCTest

@testable import AudioEngine

final class AutoEQTests: XCTestCase {
  func testParsesPreampAndFilters() throws {
    let text = """
      # Exported by AutoEq
      Preamp: -3.2 dB
      Filter 1: ON PK Fc 100 Hz Gain 3 dB Q 1.2
      Filter 2: OFF HSC Fc 8000 Hz Gain -2 dB Q 0.7
      Filter 3: ON LS Fc 105 Hz Gain 1.5 dB
      Filter 4: ON HP Fc 20 Hz
      """
    let profile = try AutoEQ.profile(named: "Test", from: text)
    XCTAssertEqual(profile.name, "Test")
    XCTAssertEqual(profile.preampDB, -3.2)
    XCTAssertEqual(
      profile.bands,
      [
        Band(.peak, frequency: 100, gainDB: 3, q: 1.2),
        Band(.highShelf, frequency: 8000, gainDB: -2, q: 0.7, isEnabled: false),
        Band(.lowShelf, frequency: 105, gainDB: 1.5),
        Band(.highPass, frequency: 20),
      ])
    let plan = try Settings(profile: profile).plan(sampleRate: 48000)
    XCTAssertLessThan(plan.preampDB, -3.2, "the filters need more headroom than the file's preamp")
  }

  func testRejectsMalformedFiles() {
    let filter = "Filter 1: ON PK Fc 100 Hz Gain 3 dB Q 1"
    for text in [
      filter + "\ninvalid",
      "Preamp: -1 dB\nPreamp: -2 dB\n" + filter,
      "Preamp: -100 dB\n" + filter,
      "Filter 1: ON PK Fc 100 Hz Gain 3 dB",
      "Filter 1: ON LP Fc 100 Hz Gain 3 dB",
      "Filter 1: ON XX Fc 100 Hz Gain 3 dB Q 1",
      "Filter 1: ON PK Fc 100 Hz Gain 30 dB Q 1",
      "Filter 1: ON PK Fc 100 Hz Gain 3 dB Q 1 extra",
      "Preamp: -1 dB",
      Array(repeating: filter, count: Settings.maximumBands + 1).joined(separator: "\n"),
    ] {
      XCTAssertThrowsError(try AutoEQ.profile(named: "Bad", from: text), text)
    }
  }
}
