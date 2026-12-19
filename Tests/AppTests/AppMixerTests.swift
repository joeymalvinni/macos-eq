import AudioEngine
import CoreAudio
import XCTest

@testable import VolumeControl

@MainActor final class AppMixerTests: XCTestCase {
  func testMuteCycleKeepsSliderPosition() {
    let apps = AppMixer(audio: FakeAudioSystem())
    var changes = 0
    apps.onChange = { changes += 1 }
    XCTAssertEqual(apps.level(of: "a"), 1)
    apps.setLevel(0.4, of: "a")
    apps.toggleMute("a")
    XCTAssertEqual(apps.level(of: "a"), 0)
    XCTAssertEqual(apps.sliderLevel(of: "a"), 0.4)
    apps.toggleMute("a")
    XCTAssertEqual(apps.level(of: "a"), 0.4)
    apps.setLevel(0, of: "a")
    apps.toggleMute("a")
    XCTAssertEqual(apps.level(of: "a"), 1, "unmuting from zero restores full level")
    XCTAssertEqual(changes, 5)
    XCTAssertTrue(apps.hasAdjustments)
    apps.reset()
    XCTAssertFalse(apps.hasAdjustments)
  }

  func testRoutingOnlyRebuildsForUncoveredAdjustments() throws {
    let audio = FakeAudioSystem()
    let music = Source.app("Music", clients: [1])
    let browser = Source.app("Browser", clients: [2, 3])
    audio.playing = [music, browser]
    let apps = AppMixer(audio: audio)
    try apps.refreshSources()
    XCTAssertNil(apps.routing(replacing: []), "nothing adjusted")

    apps.setLevel(0.5, of: music.id)
    let first = try XCTUnwrap(apps.routing(replacing: []))
    XCTAssertEqual(first.separated, [music])
    XCTAssertNil(apps.routing(replacing: first.separated))

    apps.setLevel(1, of: music.id)
    XCTAssertNil(apps.routing(replacing: first.separated), "a routed app keeps its bus")

    audio.playing = [browser]
    try apps.refreshSources()
    XCTAssertNil(apps.routing(replacing: first.separated), "an app that stops doesn't rebuild")

    let grown = Source.app("Browser", clients: [2, 3, 4])
    audio.playing = [music, grown]
    try apps.refreshSources()
    apps.setLevel(0.3, of: browser.id)
    XCTAssertEqual(apps.routing(replacing: first.separated)?.separated, [music, grown])
    XCTAssertNil(apps.routing(replacing: [music, grown]))
    XCTAssertNil(apps.routing(replacing: [music, Source.app("Browser", clients: [2, 3, 4, 5])]))
  }

  func testRoutingCapsSeparateGroups() throws {
    let audio = FakeAudioSystem()
    let count = Route.maximumSeparateGroups + 2
    audio.playing = (1...count).map { Source.app("App \($0)", clients: [AudioObjectID($0)]) }
    let apps = AppMixer(audio: audio)
    try apps.refreshSources()
    for source in audio.playing { apps.setLevel(0.5, of: source.id) }
    let routing = try XCTUnwrap(apps.routing(replacing: []))
    XCTAssertEqual(routing.separated.count, Route.maximumSeparateGroups)
    XCTAssertEqual(routing.overflow.count, 2)
  }

  func testSourcesGroupClientsByApp() {
    func client(_ id: AudioObjectID, pid: pid_t, path: String?, playing: Bool, bundle: String = "")
      -> Source.Client
    {
      Source.Client(
        client: AudioClient(id: id, pid: pid, bundleID: bundle, isPlaying: playing),
        bundleURL: path.map { URL(fileURLWithPath: $0) }, localizedName: nil)
    }
    let clients = [
      client(5, pid: 50, path: "/Applications/Browser.app", playing: false),
      client(
        6, pid: 51, path: "/Applications/Browser.app/Contents/Frameworks/Helper.app", playing: true),
      client(7, pid: 52, path: "/Applications/Paused.app", playing: false),
      client(8, pid: 53, path: nil, playing: true, bundle: "com.example.daemon"),
    ]
    let sources = Source.group(clients, keeping: [])
    XCTAssertEqual(sources.map(\.name), ["Browser", "com.example.daemon"])
    XCTAssertEqual(sources.first?.clients, [5, 6])
    let kept = Source.group(clients, keeping: [Source.app("Paused", clients: [7])])
    XCTAssertEqual(kept.map(\.name), ["Browser", "Paused", "com.example.daemon"])
  }
}
