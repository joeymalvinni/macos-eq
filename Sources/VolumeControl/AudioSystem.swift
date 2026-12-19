import AppKit
import AudioEngine

/// The hardware the app reads and controls, so tests can run without it.
@MainActor protocol AudioSystem: AnyObject {
  func defaultOutput() -> Output?
  func volume(of output: Output) -> OutputVolume.State?
  func setVolume(_ level: Float, of output: Output) throws
  func setMuted(_ muted: Bool, of output: Output) throws
  /// Apps playing audio, plus any in `previous` that still have a client process.
  func sources(keeping previous: [Source]) throws -> [Source]
}

@MainActor final class SystemAudio: AudioSystem {
  func defaultOutput() -> Output? { try? Output.current() }

  func volume(of output: Output) -> OutputVolume.State? {
    guard output.isPhysical, let level = try? output.volume() else { return nil }
    return OutputVolume.State(level: level, isMuted: (try? output.isMuted()) ?? false)
  }

  func setVolume(_ level: Float, of output: Output) throws { try output.setVolume(level) }

  func setMuted(_ muted: Bool, of output: Output) throws { try output.setMuted(muted) }

  func sources(keeping previous: [Source]) throws -> [Source] {
    let clients = try AudioClient.all().map { client in
      (client, NSRunningApplication(processIdentifier: client.pid))
    }
    return Source.group(
      clients.map { client, app in
        Source.Client(
          client: client, bundleURL: app?.bundleURL, localizedName: app?.localizedName)
      },
      keeping: previous)
  }
}
