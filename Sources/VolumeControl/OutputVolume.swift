import AudioEngine
import Combine

/// System volume and mute of the current output device.
@MainActor final class OutputVolume: ObservableObject {
  struct State: Equatable {
    var level: Float
    var isMuted: Bool
  }

  /// Nil for virtual devices and outputs without a software volume.
  @Published private(set) var state: State?
  var output: Output? {
    didSet { refresh() }
  }
  var onWarning: ((String) -> Void)?
  private let audio: AudioSystem

  init(audio: AudioSystem) {
    self.audio = audio
  }

  var canAdjust: Bool { state != nil }
  var level: Float { state?.level ?? 0 }
  var isMuted: Bool { state?.isMuted ?? false }

  func refresh() {
    let current = output.flatMap(audio.volume(of:))
    if current != state { state = current }
  }

  /// Raising the level above zero also unmutes.
  func setLevel(_ level: Float) {
    guard let output, var state else { return }
    do {
      try audio.setVolume(level, of: output)
      state.level = level
      if state.isMuted && level > 0 {
        try audio.setMuted(false, of: output)
        state.isMuted = false
      }
      self.state = state
    } catch { onWarning?(error.localizedDescription) }
  }

  func toggleMute() {
    guard let output, var state else { return }
    do {
      try audio.setMuted(!state.isMuted, of: output)
      state.isMuted.toggle()
      self.state = state
    } catch { onWarning?(error.localizedDescription) }
  }
}
