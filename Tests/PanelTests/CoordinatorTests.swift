import AudioEngine
import Combine
import XCTest

@testable import VolumeControl

final class CoordinatorTests: XCTestCase {
  func testSessionLockIsExclusiveUntilReleased() throws {
    // A private lock file, so a running copy of the app doesn't interfere.
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    var first: SessionLock? = try SessionLock(url: url)
    XCTAssertThrowsError(try SessionLock(url: url))
    withExtendedLifetime(first) {}
    first = nil
    XCTAssertNoThrow(try SessionLock(url: url))
  }

  func testPartsForwardChangesToPlayer() async throws {
    try await MainActor.run {
      let player = Player(defaults: nil)
      var changes = 0
      let subscription = player.objectWillChange.sink { changes += 1 }
      defer { subscription.cancel() }
      player.eq.span = 24
      XCTAssertGreaterThan(changes, 0)
      changes = 0
      player.apps.setLevel("app", 0.5)
      XCTAssertGreaterThan(changes, 0)
      changes = 0
      player.volume.level = 0.3
      XCTAssertGreaterThan(changes, 0)
    }
  }

  func testEditWarningsReachPlayer() async throws {
    try await MainActor.run {
      let player = Player(defaults: nil)
      player.eq.setBoost(Settings.maximumBoostPercent + 1)
      XCTAssertNotNil(player.warning)
      player.eq.setBoost(150)
      XCTAssertNil(player.warning)
      XCTAssertEqual(player.eq.boost, 150)
      player.stop()
      XCTAssertEqual(player.eq.boost, 100, "stopping always drops session boost")
    }
  }

  func testAppMuteCycle() async throws {
    try await MainActor.run {
      let apps = AppMixer()
      var changes = 0
      apps.onChange = { changes += 1 }
      XCTAssertEqual(apps.level("a"), 1)
      apps.setLevel("a", 0.4)
      apps.toggleMute("a")
      XCTAssertEqual(apps.level("a"), 0)
      XCTAssertEqual(apps.sliderLevel("a"), 0.4, "mute keeps the slider position")
      apps.toggleMute("a")
      XCTAssertEqual(apps.level("a"), 0.4)
      // Unmuting a source whose slider is at zero restores it to 100%.
      apps.setLevel("a", 0)
      apps.toggleMute("a")
      XCTAssertEqual(apps.level("a"), 1)
      XCTAssertEqual(changes, 5)
      XCTAssertTrue(apps.hasAdjustments)
      apps.reset()
      XCTAssertFalse(apps.hasAdjustments)
    }
  }
}
