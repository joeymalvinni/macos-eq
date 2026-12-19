import CoreAudio
import XCTest

@testable import AudioEngine

final class RouteTests: XCTestCase {
  func testHealthToleratesBriefErrorsButNotPersistentOnes() {
    let start = ContinuousClock.now
    var health = RouteHealth(now: start)
    XCTAssertNil(health.check(RenderStats(frames: 100), now: start + .milliseconds(100)))
    XCTAssertNil(health.check(RenderStats(frames: 200, errors: 3), now: start + .milliseconds(200)))
    XCTAssertNil(health.check(RenderStats(frames: 300, errors: 3), now: start + .milliseconds(300)))
    XCTAssertNil(health.check(RenderStats(frames: 400, errors: 5), now: start + .milliseconds(400)))
    XCTAssertNil(health.check(RenderStats(frames: 500, errors: 9), now: start + .milliseconds(800)))
    XCTAssertEqual(
      health.check(RenderStats(frames: 600, errors: 12), now: start + .milliseconds(900)),
      .renderErrors)
  }

  func testHealthDetectsStall() {
    let start = ContinuousClock.now
    var health = RouteHealth(now: start)
    XCTAssertNil(health.check(RenderStats(frames: 100), now: start + .milliseconds(500)))
    XCTAssertNil(health.check(RenderStats(frames: 100), now: start + .milliseconds(1900)))
    XCTAssertEqual(
      health.check(RenderStats(frames: 100), now: start + .milliseconds(2100)), .stalled)
  }

  func testLayoutValidation() {
    func group(_ clients: [AudioObjectID], level: Float = 0.5) -> Route.MixGroup {
      Route.MixGroup(clients: clients, level: level)
    }
    XCTAssertNoThrow(try Route.validate(.system(separating: [group([1, 2]), group([3])])))
    XCTAssertThrowsError(try Route.validate(.system(separating: [group([1]), group([1])])))
    XCTAssertThrowsError(try Route.validate(.system(separating: [group([])])))
    XCTAssertThrowsError(try Route.validate(.system(separating: [group([0])])))
    XCTAssertThrowsError(try Route.validate(.system(separating: [group([1], level: 2)])))
    let tooMany = (1...Route.maximumSeparateGroups + 1).map { group([AudioObjectID($0)]) }
    XCTAssertThrowsError(try Route.validate(.system(separating: tooMany)))
    XCTAssertThrowsError(try Route.validate(.isolated(0)))
  }

  func testVirtualOutputsAreRefusedBeforeTouchingHardware() throws {
    let virtual = Output(
      id: 1, uid: Output.eqMacCaptureUID, name: "eqMac", sampleRate: 48000,
      transport: kAudioDeviceTransportTypeVirtual)
    XCTAssertFalse(virtual.isPhysical)
    XCTAssertThrowsError(try Route(output: virtual, plan: Settings().plan(sampleRate: 48000)))
  }

  func testSessionLockIsExclusiveUntilReleased() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    var first: SessionLock? = try SessionLock(url: url)
    XCTAssertThrowsError(try SessionLock(url: url))
    withExtendedLifetime(first) {}
    first = nil
    XCTAssertNoThrow(try SessionLock(url: url))
  }
}
