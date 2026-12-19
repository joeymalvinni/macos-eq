import AppKit
import AudioEngine
import XCTest

@testable import VolumeControl

final class ContextTests: XCTestCase {
  func testMenuBarIconChangeIsImmediateAndPersistsWithoutEditingAudio() async throws {
    try await MainActor.run {
      _ = NSApplication.shared
      let suite = "VolumeControlTests.\(UUID().uuidString)"
      let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
      defer { defaults.removePersistentDomain(forName: suite) }
      defaults.set("Signal", forKey: "menuBarIcon")
      let player = Player(defaults: defaults)
      let original = player.eq.settings
      XCTAssertEqual(player.menuBarIcon, .wave)
      var changes = 0
      player.onStateChange = { changes += 1 }
      let menu = try XCTUnwrap(player.quickMenu {}.item(withTitle: "Menu Bar Icon")?.submenu)
      XCTAssertEqual(menu.item(withTitle: "Wave")?.state, .on)
      XCTAssertNil(menu.item(withTitle: "Signal"))
      for item in menu.items {
        let image = try XCTUnwrap(item.image)
        XCTAssertTrue(image.isTemplate)
        XCTAssertLessThanOrEqual(image.size.height, 22)
      }
      menu.performActionForItem(at: menu.indexOfItem(withTitle: "Equalizer"))
      XCTAssertEqual(changes, 1)
      XCTAssertEqual(player.menuBarIcon, .equalizer)
      XCTAssertEqual(player.eq.settings, original)
      let restored = Player(defaults: defaults)
      XCTAssertEqual(restored.menuBarIcon, .equalizer)
      let updated = try XCTUnwrap(restored.quickMenu {}.item(withTitle: "Menu Bar Icon")?.submenu)
      XCTAssertEqual(updated.item(withTitle: "Equalizer")?.state, .on)
      updated.performActionForItem(at: updated.indexOfItem(withTitle: "Wave"))
      XCTAssertEqual(defaults.string(forKey: "menuBarIcon"), "Wave")
      XCTAssertEqual(Player(defaults: defaults).menuBarIcon, .wave)
    }
  }

  func testBandMenuEditsOnlyTheTarget() async throws {
    try await MainActor.run {
      _ = NSApplication.shared
      let player = Player(defaults: nil)
      let first = Band(.peak, 250, 3, 1)
      let second = Band(.peak, 3000, -2, 1)
      player.eq.setBands([first, second], select: 0)
      let menu = player.bandMenu(at: 1)
      XCTAssertEqual(player.eq.selected, 0)
      menu.performActionForItem(at: menu.indexOfItem(withTitle: "Disable Band"))
      XCTAssertEqual(player.eq.selected, 1)
      XCTAssertEqual(player.eq.settings.bands.first, first)
      XCTAssertFalse(player.eq.settings.bands[1].enabled)
      let reset = player.bandMenu(at: 1)
      reset.performActionForItem(at: reset.indexOfItem(withTitle: "Reset Gain to 0 dB"))
      XCTAssertEqual(player.eq.settings.bands[1].db, 0)
      let types = try XCTUnwrap(player.bandMenu(at: 1).item(withTitle: "Filter Type")?.submenu)
      types.performActionForItem(at: types.indexOfItem(withTitle: "Low pass"))
      XCTAssertEqual(player.eq.settings.bands[1].kind, .lowPass)
      let delete = player.bandMenu(at: 1)
      XCTAssertNil(delete.item(withTitle: "Reset Gain to 0 dB"))
      delete.performActionForItem(at: delete.indexOfItem(withTitle: "Delete Band"))
      XCTAssertEqual(player.eq.settings.bands, [first])
    }
  }

  func testGraphAndQuickMenu() async throws {
    try await MainActor.run {
      _ = NSApplication.shared
      let player = Player(defaults: nil)
      player.eq.setProfile(.zero3)
      player.eq.setBands([])
      let menu = player.graphMenu(hz: 850, level: 2)
      menu.performActionForItem(at: 0)
      XCTAssertEqual(player.eq.selectedBand?.hz, 850)
      XCTAssertEqual(try XCTUnwrap(player.eq.curve).response(850), 2, accuracy: 0.06)
      menu.performActionForItem(at: menu.indexOfItem(withTitle: "Spectrum"))
      XCTAssertFalse(player.showSpectrum)
      let scale = try XCTUnwrap(menu.item(withTitle: "Scale")?.submenu)
      scale.performActionForItem(at: 2)
      XCTAssertEqual(player.eq.span, 24)
      player.eq.setBoost(125)
      let quick = player.quickMenu { player.mixer = true }
      quick.performActionForItem(at: quick.indexOfItem(withTitle: "Reset Boost to 100%"))
      XCTAssertEqual(player.eq.boost, 100)
      quick.performActionForItem(at: quick.indexOfItem(withTitle: "IEM Correction"))
      XCTAssertFalse(player.eq.iemEnabled)
      quick.performActionForItem(at: quick.indexOfItem(withTitle: "App Mixer…"))
      XCTAssertTrue(player.mixer)
      let profiles = try XCTUnwrap(quick.item(withTitle: "Headphones")?.submenu)
      profiles.performActionForItem(at: 1)
      XCTAssertEqual(player.eq.settings.profile, .chu2)
      XCTAssertTrue(player.eq.iemEnabled)
    }
  }
}
