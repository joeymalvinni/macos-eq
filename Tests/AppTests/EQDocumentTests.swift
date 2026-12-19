import AudioEngine
import XCTest

@testable import VolumeControl

@MainActor final class EQDocumentTests: XCTestCase {
  private func makeModel(
    _ audio: FakeAudioSystem = FakeAudioSystem(), defaults: UserDefaults? = nil
  ) -> AppModel {
    AppModel(audio: audio, defaults: defaults)
  }

  func testNewWiredHeadphonesStartFlatWithoutCorrection() throws {
    let model = makeModel(defaults: try temporaryDefaults(self))
    XCTAssertFalse(model.isProcessing)
    XCTAssertEqual(model.eq.settings, Settings())
    XCTAssertEqual(model.eq.presetName, "Flat")
    XCTAssertEqual(model.eq.profileTitle, "No correction")
    XCTAssertEqual(model.eq.boostPercent, 100)
    XCTAssertEqual(try model.eq.playbackPlan().preampDB, 0)
  }

  func testEditorOnlyOpensForExplicitSelection() throws {
    let eq = makeModel().eq
    XCTAssertNil(eq.selectedIndex)
    eq.setBands(EQDocument.presets[0].bands)
    XCTAssertNil(eq.selectedIndex)
    eq.addBand(at: 850, levelDB: 2)
    XCTAssertEqual(eq.selectedBand?.frequency, 850)
    XCTAssertEqual(try XCTUnwrap(eq.curve).responseDB(at: 850), 2, accuracy: 0.06)
    eq.removeSelectedBand()
    XCTAssertNil(eq.selectedIndex)
    XCTAssertEqual(eq.settings.bands, EQDocument.presets[0].bands)
  }

  func testNewBandsFillTheWidestGap() {
    let eq = makeModel().eq
    eq.setBands([])
    eq.addBand()
    let range = eq.frequencyRange
    XCTAssertEqual(
      eq.selectedBand?.frequency, (range.lowerBound * range.upperBound).squareRoot().rounded())
  }

  func testProfileChangesTheDisplayedResponse() throws {
    let eq = makeModel().eq
    eq.setBands([Band(.lowShelf, frequency: 104, gainDB: -5.1, q: 1)])
    eq.setProfile(nil)
    let before = try XCTUnwrap(eq.curve).responseDB(at: 80)
    for profile in [Profile.zero3, .chu2, .chu3] {
      eq.setProfile(profile)
      let change = try XCTUnwrap(eq.curve).responseDB(at: 80) - before
      let expected = try eq.settings.plan(sampleRate: eq.sampleRate).responseDB(at: 80) - before
      XCTAssertEqual(change, expected, accuracy: 0.01, profile.name)
    }
  }

  func testComparisonsKeepPreampAndEdits() throws {
    let model = makeModel()
    let eq = model.eq
    eq.setProfile(.zero3)
    eq.setBands([Band(.lowShelf, frequency: 104, gainDB: -5.1, q: 1)])
    eq.setBoost(percent: 125)
    let original = eq.settings
    let full = try XCTUnwrap(eq.curve)
    let personal = try Settings(bands: original.bands).plan(sampleRate: eq.sampleRate)
    for layers: Settings.Layers in [.personalEQ, .headphoneCorrection, [], .all] {
      eq.setAudibleLayers(layers)
      let curve = try XCTUnwrap(eq.curve)
      XCTAssertEqual(curve.preampDB, full.preampDB)
      XCTAssertEqual(curve.leftGain, full.leftGain)
      XCTAssertEqual(eq.settings, original)
      XCTAssertEqual(eq.reference == nil, layers == .all)
      for frequency in [40.0, 80, 104, 800, 2200, 10000] {
        let personalPart = layers.contains(.personalEQ) ? personal.responseDB(at: frequency) : 0
        let correctionPart =
          layers.contains(.headphoneCorrection)
          ? full.responseDB(at: frequency) - personal.responseDB(at: frequency) : 0
        XCTAssertEqual(
          curve.responseDB(at: frequency), personalPart + correctionPart, accuracy: 0.001)
      }
    }
    XCTAssertEqual(eq.scaleDB, 12)
    eq.setAudibleLayers([])
    eq.editBand(at: 0) { $0.gainDB = -4 }
    XCTAssertEqual(eq.audibleLayers, .personalEQ, "editing reveals the edited layer")
    eq.setProfile(.chu2)
    XCTAssertEqual(eq.audibleLayers, .all)
    model.stopProcessing()
    XCTAssertEqual(eq.boostPercent, 100)
    XCTAssertEqual(
      try XCTUnwrap(eq.curve).leftGain, try eq.settings.plan(sampleRate: eq.sampleRate).leftGain)
  }

  func testFailedEditChangesNothingAndWarns() {
    let model = makeModel()
    model.eq.setProfile(nil)
    model.eq.setBands([Band(.peak, frequency: 1000, gainDB: 3, q: 1)], select: 0)
    model.eq.setBands([Band(.peak, frequency: 1000, gainDB: 99, q: 1)], select: nil)
    XCTAssertEqual(model.eq.selectedIndex, 0)
    XCTAssertEqual(model.eq.settings.bands, [Band(.peak, frequency: 1000, gainDB: 3, q: 1)])
    XCTAssertNotNil(model.warning)
    model.eq.setBoost(percent: 150)
    XCTAssertNil(model.warning)
  }

  func testEditsAreSavedPerOutputWithoutBoost() throws {
    let defaults = try temporaryDefaults(self)
    let audio = FakeAudioSystem()
    let model = makeModel(audio, defaults: defaults)
    let bands = [Band(.peak, frequency: 3000, gainDB: -2, q: 2)]
    model.eq.setBands(bands)
    model.eq.setProfile(.chu2)
    model.eq.setBoost(percent: 200)
    model.eq.saveIfIdle()
    XCTAssertNil(defaults.data(forKey: "curve.\(Output.builtInHeadphonesUID)"), "waits for a pause")
    model.eq.saveIfIdle(now: .now + .seconds(1))

    let restored = makeModel(audio, defaults: defaults).eq
    XCTAssertEqual(restored.settings.bands, bands)
    XCTAssertEqual(restored.settings.profile, .chu2)
    XCTAssertEqual(restored.boostPercent, 100)

    audio.output = .speakers
    let speakers = makeModel(audio, defaults: defaults).eq
    XCTAssertEqual(speakers.settings, Settings(), "other outputs keep their own curve")
  }

  func testUnreadableSaveWarnsInsteadOfSilentlyResetting() throws {
    let defaults = try temporaryDefaults(self)
    defaults.set(
      Data(#"{"bands": [{"kind": "peak", "frequency": 1000, "gainDB": 99}]}"#.utf8),
      forKey: "curve.\(Output.builtInHeadphonesUID)")
    let model = makeModel(defaults: defaults)
    XCTAssertTrue(model.warning?.contains("Couldn't load the saved EQ") == true)
    XCTAssertEqual(model.eq.settings, Settings())
    XCTAssertNotNil(model.eq.curve)
  }

  func testUnsupportedSampleRateExplainsWhy() {
    let audio = FakeAudioSystem()
    audio.output = .wiredHeadphones(sampleRate: 22050)
    let model = makeModel(audio)
    XCTAssertNil(model.eq.curve)
    XCTAssertEqual(model.warning?.contains("22.05 kHz"), true, model.warning ?? "")
    XCTAssertFalse(model.warning?.contains("Couldn't load") ?? true)
    XCTAssertThrowsError(try model.eq.playbackPlan())
    model.eq.setBoost(percent: 150)
    XCTAssertNotNil(model.warning)
  }
}
