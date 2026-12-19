import AudioEngine
import Combine
import XCTest

@testable import VolumeControl

@MainActor final class AppModelTests: XCTestCase {
  func testPartsForwardChanges() {
    let model = AppModel(audio: FakeAudioSystem(), defaults: nil)
    var changes = 0
    let subscription = model.objectWillChange.sink { changes += 1 }
    defer { subscription.cancel() }
    model.eq.scaleDB = 24
    XCTAssertGreaterThan(changes, 0)
    changes = 0
    model.apps.setLevel(0.5, of: "app")
    XCTAssertGreaterThan(changes, 0)
    changes = 0
    model.volume.setLevel(0.3)
    XCTAssertGreaterThan(changes, 0)
  }

  func testStoppingDropsBoost() {
    let model = AppModel(audio: FakeAudioSystem(), defaults: nil)
    model.eq.setBoost(percent: Settings.boostPercentRange.upperBound + 1)
    XCTAssertNotNil(model.warning)
    model.eq.setBoost(percent: 150)
    XCTAssertNil(model.warning)
    XCTAssertEqual(model.eq.boostPercent, 150)
    model.stopProcessing()
    XCTAssertEqual(model.eq.boostPercent, 100)
  }

  func testOutputChangeLoadsThatOutputsCurve() {
    let audio = FakeAudioSystem()
    let model = AppModel(audio: audio, defaults: nil)
    model.eq.setProfile(.zero3)
    XCTAssertEqual(model.eq.settings.profile, .zero3)
    model.apps.setLevel(0.5, of: "app")
    audio.output = .speakers
    model.poll()
    XCTAssertEqual(model.output, .speakers)
    XCTAssertEqual(model.eq.settings, Settings())
    XCTAssertEqual(model.eq.sampleRate, 44100)
    XCTAssertFalse(model.apps.hasAdjustments, "app levels belong to the previous output")
    XCTAssertNil(model.warning)
  }

  func testVolumeFollowsTheDevice() {
    let audio = FakeAudioSystem()
    let model = AppModel(audio: audio, defaults: nil)
    XCTAssertEqual(model.volume.level, 0.5)
    model.volume.toggleMute()
    XCTAssertEqual(audio.volumeState?.isMuted, true)
    model.volume.setLevel(0.7)
    XCTAssertEqual(
      audio.volumeState, OutputVolume.State(level: 0.7, isMuted: false), "raising unmutes")
    audio.volumeState = nil
    model.volume.refresh()
    XCTAssertFalse(model.volume.canAdjust)
  }
}
