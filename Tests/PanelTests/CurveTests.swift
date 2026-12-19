import AudioEngine
import XCTest

@testable import VolumeControl

final class CurveTests: XCTestCase {
  func testEditorOnlyOpensForExplicitSelection() async throws {
    try await MainActor.run {
      let player = Player(defaults: nil)
      XCTAssertNil(player.selected)
      player.setBands(Player.presets[0].1)
      XCTAssertNil(player.selected)
      player.add(hz: 850, level: 2)
      XCTAssertEqual(player.selectedBand?.hz, 850)
      XCTAssertEqual(try XCTUnwrap(player.curve).response(850), 2, accuracy: 0.06)
      player.remove()
      XCTAssertNil(player.selected)
      XCTAssertEqual(player.settings.bands, Player.presets[0].1)
    }
  }

  func testIEMSelectionChangesDisplayedResponse() async throws {
    try await MainActor.run {
      let player = Player(defaults: nil)
      player.setBands([Band(.lowShelf, 104, -5.1, 1)])
      player.setProfile(nil)
      let before = try XCTUnwrap(player.curve).response(80)
      for profile in [Profile.zero3, .chu2, .chu3] {
        player.setProfile(profile)
        let change = try XCTUnwrap(player.curve).response(80) - before
        let expected = try player.settings.plan(rate: player.rate).response(80) - before
        XCTAssertEqual(change, expected, accuracy: 0.01, profile.name)
      }
    }
  }

  func testIndependentComparisonsKeepPreampAndEdits() async throws {
    try await MainActor.run {
      let player = Player(defaults: nil)
      player.setProfile(.zero3)
      player.setBands([Band(.lowShelf, 104, -5.1, 1)])
      player.setBoost(125)
      let original = player.settings
      let full = try XCTUnwrap(player.curve)
      var personal = Settings()
      personal.bands = original.bands
      let eq = try personal.plan(rate: player.rate)
      for (e, i) in [(true, false), (false, true), (false, false), (true, true)] {
        player.compare(eq: e, iem: i)
        let curve = try XCTUnwrap(player.curve)
        XCTAssertEqual(curve.preamp, full.preamp)
        XCTAssertEqual(curve.left, full.left)
        XCTAssertEqual(player.settings, original)
        for hz in [40.0, 80, 104, 800, 2200, 10000] {
          let expected = (e ? eq.response(hz) : 0) + (i ? full.response(hz) - eq.response(hz) : 0)
          XCTAssertEqual(curve.response(hz), expected, accuracy: 0.001)
        }
      }
      XCTAssertEqual(player.span, 12)
      player.compare(eq: false, iem: false)
      player.edit(0) { $0.db = -4 }
      XCTAssertTrue(player.eqEnabled)
      XCTAssertFalse(player.iemEnabled)
      player.setProfile(.chu2)
      XCTAssertTrue(player.iemEnabled)
      player.stop()
      XCTAssertEqual(player.boost, 100)
      XCTAssertEqual(
        try XCTUnwrap(player.curve).left, try player.settings.plan(rate: player.rate).left)
    }
  }
}
