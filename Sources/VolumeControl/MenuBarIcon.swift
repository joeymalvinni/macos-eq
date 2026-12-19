import AppKit

enum MenuBarIcon: String, CaseIterable {
  case wave = "Wave"
  case equalizer = "Equalizer"

  @MainActor func image() -> NSImage? {
    let symbol = self == .wave ? "waveform.mid" : "slider.vertical.3"
    let size: CGFloat = self == .wave ? 18 : 16.5
    let original =
      NSImage(systemSymbolName: symbol, accessibilityDescription: "Volume Control")
      ?? NSImage(systemSymbolName: "waveform", accessibilityDescription: "Volume Control")
    let icon = original?.withSymbolConfiguration(
      .init(pointSize: size, weight: .medium).applying(.preferringMonochrome()))
    icon?.isTemplate = true
    return icon
  }
}
