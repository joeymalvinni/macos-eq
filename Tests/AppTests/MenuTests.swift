import AppKit
import AudioEngine
import XCTest

@testable import VolumeControl

@MainActor final class MenuTests: XCTestCase {
  override func setUp() async throws {
    await MainActor.run { _ = NSApplication.shared }
  }

  private func submenu(_ title: String, of menu: NSMenu) throws -> NSMenu {
    try XCTUnwrap(menu.item(withTitle: title)?.submenu)
  }

  private func choose(_ title: String, in menu: NSMenu) {
    menu.performActionForItem(at: menu.indexOfItem(withTitle: title))
  }

  func testMenuBarIconChangesImmediatelyAndPersists() throws {
    let defaults = try temporaryDefaults(self)
    defaults.set("Signal", forKey: "menuBarIcon")
    let model = AppModel(audio: FakeAudioSystem(), defaults: defaults)
    let original = model.eq.settings
    XCTAssertEqual(model.menuBarIcon, .wave, "unknown icons fall back to the default")
    var changes = 0
    model.onStatusChange = { changes += 1 }
    let icons = try submenu("Menu Bar Icon", of: model.quickMenu {})
    XCTAssertEqual(icons.item(withTitle: "Wave")?.state, .on)
    for item in icons.items {
      let image = try XCTUnwrap(item.image)
      XCTAssertTrue(image.isTemplate)
      XCTAssertLessThanOrEqual(image.size.height, 22)
    }
    choose("Equalizer", in: icons)
    XCTAssertEqual(changes, 1)
    XCTAssertEqual(model.menuBarIcon, .equalizer)
    XCTAssertEqual(model.eq.settings, original)
    let restored = AppModel(audio: FakeAudioSystem(), defaults: defaults)
    XCTAssertEqual(restored.menuBarIcon, .equalizer)
    XCTAssertEqual(
      try submenu("Menu Bar Icon", of: restored.quickMenu {}).item(withTitle: "Equalizer")?.state,
      .on)
  }

  func testBandMenuEditsOnlyItsBand() throws {
    let model = AppModel(audio: FakeAudioSystem(), defaults: nil)
    let first = Band(.peak, frequency: 250, gainDB: 3, q: 1)
    let second = Band(.peak, frequency: 3000, gainDB: -2, q: 1)
    model.eq.setBands([first, second], select: 0)
    let menu = model.bandMenu(at: 1)
    XCTAssertEqual(model.eq.selectedIndex, 0, "opening the menu doesn't select")
    choose("Disable Band", in: menu)
    XCTAssertEqual(model.eq.selectedIndex, 1)
    XCTAssertEqual(model.eq.settings.bands.first, first)
    XCTAssertFalse(model.eq.settings.bands[1].isEnabled)
    choose("Reset Gain to 0 dB", in: model.bandMenu(at: 1))
    XCTAssertEqual(model.eq.settings.bands[1].gainDB, 0)
    choose("Low pass", in: try submenu("Filter Type", of: model.bandMenu(at: 1)))
    XCTAssertEqual(model.eq.settings.bands[1].kind, .lowPass)
    let passMenu = model.bandMenu(at: 1)
    XCTAssertNil(passMenu.item(withTitle: "Reset Gain to 0 dB"))
    choose("Delete Band", in: passMenu)
    XCTAssertEqual(model.eq.settings.bands, [first])
  }

  func testStaleBandMenuDoesNothing() {
    let model = AppModel(audio: FakeAudioSystem(), defaults: nil)
    model.eq.setBands([Band(.peak, frequency: 250, gainDB: 3, q: 1)])
    let menu = model.bandMenu(at: 0)
    model.eq.editBand(at: 0) { $0.gainDB = 5 }
    choose("Delete Band", in: menu)
    XCTAssertEqual(model.eq.settings.bands.count, 1)
  }

  func testGraphMenu() throws {
    let model = AppModel(audio: FakeAudioSystem(), defaults: nil)
    model.eq.setProfile(.zero3)
    model.eq.setBands([])
    let menu = model.graphMenu(frequency: 850, levelDB: 2)
    menu.performActionForItem(at: 0)
    XCTAssertEqual(model.eq.selectedBand?.frequency, 850)
    XCTAssertEqual(try XCTUnwrap(model.eq.curve).responseDB(at: 850), 2, accuracy: 0.06)
    choose("Spectrum", in: menu)
    XCTAssertFalse(model.showsSpectrum)
    choose("±24 dB", in: try submenu("Scale", of: menu))
    XCTAssertEqual(model.eq.scaleDB, 24)
  }

  func testQuickMenu() throws {
    let model = AppModel(audio: FakeAudioSystem(), defaults: nil)
    XCTAssertEqual(model.quickMenu {}.item(withTitle: "IEM Correction")?.isEnabled, false)
    model.eq.setProfile(.zero3)
    model.eq.setBoost(percent: 125)
    let menu = model.quickMenu { model.showsMixer = true }
    choose("Reset Boost to 100%", in: menu)
    XCTAssertEqual(model.eq.boostPercent, 100)
    XCTAssertNil(model.quickMenu {}.item(withTitle: "Reset Boost to 100%"))
    choose("IEM Correction", in: menu)
    XCTAssertFalse(model.eq.isAudible(.headphoneCorrection))
    choose("App Mixer…", in: menu)
    XCTAssertTrue(model.showsMixer)
    choose("Moondrop CHU II", in: try submenu("Headphones", of: menu))
    XCTAssertEqual(model.eq.settings.profile, .chu2)
    XCTAssertTrue(model.eq.isAudible(.headphoneCorrection))
  }
}
