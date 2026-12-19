import AudioEngine
import CoreAudio
import XCTest

@testable import VolumeControl

@MainActor final class FakeAudioSystem: AudioSystem {
  var output: Output? = .wiredHeadphones()
  var volumeState: OutputVolume.State? = OutputVolume.State(level: 0.5, isMuted: false)
  var playing: [Source] = []

  func defaultOutput() -> Output? { output }
  func volume(of output: Output) -> OutputVolume.State? { volumeState }

  func setVolume(_ level: Float, of output: Output) throws {
    volumeState?.level = level
  }

  func setMuted(_ muted: Bool, of output: Output) throws {
    volumeState?.isMuted = muted
  }

  func sources(keeping previous: [Source]) throws -> [Source] { playing }
}

extension Output {
  static func wiredHeadphones(sampleRate: Double = 48000) -> Output {
    Output(
      id: 10, uid: builtInHeadphonesUID, name: "External Headphones", sampleRate: sampleRate,
      transport: 0)
  }

  static let speakers = Output(
    id: 11, uid: "BuiltInSpeakerDevice", name: "MacBook Pro Speakers", sampleRate: 44100,
    transport: 0)
}

extension Source {
  static func app(_ name: String, clients: [AudioObjectID]) -> Source {
    Source(id: "/Applications/\(name).app", name: name, clients: clients, url: nil)
  }
}

/// A throwaway defaults domain, removed when the test ends.
@MainActor func temporaryDefaults(_ test: XCTestCase) throws -> UserDefaults {
  let suite = "VolumeControlTests.\(UUID().uuidString)"
  let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
  test.addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
  return defaults
}
