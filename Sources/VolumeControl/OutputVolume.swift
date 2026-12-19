import AudioEngine
import Combine

/// System volume and mute of the current output device.
@MainActor final class OutputVolume: ObservableObject {
  @Published var level: Float = 0
  @Published var muted = false
  /// False for virtual devices and outputs without a software volume.
  @Published var canAdjust = false
  var output: Output?
  var onWarning: ((String) -> Void)?

  /// Reads the device state, publishing only actual changes.
  func refresh() {
    guard let output, output.isPhysical, let current = try? output.volume() else {
      if canAdjust { canAdjust = false }
      return
    }
    if !canAdjust { canAdjust = true }
    if abs(level - current) > 0.0001 { level = current }
    let silent = (try? output.muted()) ?? false
    if muted != silent { muted = silent }
  }

  /// Sets the device volume. Raising it above zero also unmutes.
  func set(_ value: Float) {
    do {
      try output?.setVolume(value)
      level = value
      if muted && value > 0 {
        try output?.setMuted(false)
        muted = false
      }
    } catch { onWarning?(String(describing: error)) }
  }

  func toggleMute() {
    do {
      try output?.setMuted(!muted)
      muted.toggle()
    } catch { onWarning?(String(describing: error)) }
  }
}
