import AudioEngine
import XCTest

@testable import VolumeControl

final class CurveTests: XCTestCase {
  func testEditorOnlyOpensForExplicitSelection() async throws {
    try await MainActor.run {
      let player = Player(defaults: nil)
      XCTAssertNil(player.eq.selected)
      player.eq.setBands(EQDocument.presets[0].bands)
      XCTAssertNil(player.eq.selected)
      player.eq.add(hz: 850, level: 2)
      XCTAssertEqual(player.eq.selectedBand?.hz, 850)
      XCTAssertEqual(try XCTUnwrap(player.eq.curve).response(850), 2, accuracy: 0.06)
      player.eq.removeSelected()
      XCTAssertNil(player.eq.selected)
      XCTAssertEqual(player.eq.settings.bands, EQDocument.presets[0].bands)
    }
  }

  func testIEMSelectionChangesDisplayedResponse() async throws {
    try await MainActor.run {
      let player = Player(defaults: nil)
      player.eq.setBands([Band(.lowShelf, 104, -5.1, 1)])
      player.eq.setProfile(nil)
      let before = try XCTUnwrap(player.eq.curve).response(80)
      for profile in [Profile.zero3, .chu2, .chu3] {
        player.eq.setProfile(profile)
        let change = try XCTUnwrap(player.eq.curve).response(80) - before
        let expected = try player.eq.settings.plan(rate: player.eq.rate).response(80) - before
        XCTAssertEqual(change, expected, accuracy: 0.01, profile.name)
      }
    }
  }

  func testIndependentComparisonsKeepPreampAndEdits() async throws {
    try await MainActor.run {
      let player = Player(defaults: nil)
      player.eq.setProfile(.zero3)
      player.eq.setBands([Band(.lowShelf, 104, -5.1, 1)])
      player.eq.setBoost(125)
      let original = player.eq.settings
      let full = try XCTUnwrap(player.eq.curve)
      var personal = Settings()
      personal.bands = original.bands
      let eq = try personal.plan(rate: player.eq.rate)
      for (e, i) in [(true, false), (false, true), (false, false), (true, true)] {
        player.eq.compare(eq: e, iem: i)
        let curve = try XCTUnwrap(player.eq.curve)
        XCTAssertEqual(curve.preamp, full.preamp)
        XCTAssertEqual(curve.left, full.left)
        XCTAssertEqual(player.eq.settings, original)
        for hz in [40.0, 80, 104, 800, 2200, 10000] {
          let expected = (e ? eq.response(hz) : 0) + (i ? full.response(hz) - eq.response(hz) : 0)
          XCTAssertEqual(curve.response(hz), expected, accuracy: 0.001)
        }
      }
      XCTAssertEqual(player.eq.span, 12)
      player.eq.compare(eq: false, iem: false)
      player.eq.edit(0) { $0.db = -4 }
      XCTAssertTrue(player.eq.eqEnabled)
      XCTAssertFalse(player.eq.iemEnabled)
      player.eq.setProfile(.chu2)
      XCTAssertTrue(player.eq.iemEnabled)
      player.stop()
      XCTAssertEqual(player.eq.boost, 100)
      XCTAssertEqual(
        try XCTUnwrap(player.eq.curve).left, try player.eq.settings.plan(rate: player.eq.rate).left)
    }
  }
}

final class PlayerFailureTests: XCTestCase {
  func testFailedEditKeepsSelectionAndReportsWarning() async throws {
    try await MainActor.run {
      let player = Player(defaults: nil)
      player.eq.setProfile(nil)
      player.eq.setBands([Band(.peak, 1000, 3, 1)], select: 0)
      // An edit the engine cannot accept must not change the bands or selection.
      player.eq.setBands([Band(.peak, 1000, 99, 1)], select: nil)
      XCTAssertEqual(player.eq.selected, 0)
      XCTAssertEqual(player.eq.settings.bands, [Band(.peak, 1000, 3, 1)])
      XCTAssertNotNil(player.warning)
    }
  }

  func testUnreadableSavedCurveWarnsInsteadOfSilentlyResetting() async throws {
    try await MainActor.run {
      let suite = "VolumeControlTests.\(UUID().uuidString)"
      let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
      defer { defaults.removePersistentDomain(forName: suite) }
      let probe = Player(defaults: defaults)
      XCTAssertNil(probe.warning)
      // Write a curve with an out-of-range gain under every key the player might use.
      var broken = Settings()
      broken.bands = [Band(.peak, 1000, 99, 1)]
      let data = try JSONEncoder().encode(broken)
      for key in ["curve.\(probe.output?.uid ?? "unknown")", "curve.\(Output.builtInHeadphonesUID)"] {
        defaults.set(data, forKey: key)
      }
      let player = Player(defaults: defaults)
      XCTAssertTrue(player.warning?.contains("Couldn't load the saved EQ") == true)
      XCTAssertNotEqual(player.eq.settings.bands, broken.bands)
    }
  }
}
