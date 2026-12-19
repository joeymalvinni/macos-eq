import AudioEngine
import SwiftUI

/// The menu bar panel.
struct Panel: View {
  static let width: CGFloat = 480
  @ObservedObject var model: AppModel
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    VStack(spacing: 10) {
      HeaderBar(model: model)
      VolumeRow(model: model)
      Rectangle().fill(.primary.opacity(0.20)).frame(height: 0.7)
      if model.showsMixer {
        MixerSection(model: model)
      } else {
        EqualizerSection(model: model)
      }
      if model.output?.uid == Output.eqMacCaptureUID, model.warning == nil {
        Text("Quit eqMac to enable playback controls.").font(.caption).foregroundStyle(.secondary)
      }
      if let warning = model.warning {
        HStack {
          Text(warning).font(.caption).lineLimit(3)
          Spacer()
          IconButton(systemName: "xmark", label: "Dismiss", size: 11) { model.warning = nil }
        }
      }
    }
    .padding(.horizontal, 22).padding(.top, 16).padding(.bottom, 15).frame(width: Self.width)
    .background { PanelBackground() }
    .tint(Palette.accent(scheme))
  }
}

/// Liquid Glass on macOS 26, material before that, and an opaque surface when
/// Reduce Transparency or Increase Contrast is on.
struct PanelBackground: View {
  @Environment(\.colorScheme) private var scheme
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.colorSchemeContrast) private var contrast

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 32, style: .continuous)
    let surface = Palette.surface(scheme)
    if reduceTransparency || contrast == .increased {
      shape.fill(surface).overlay(shape.strokeBorder(.primary.opacity(0.30)))
    } else {
      ZStack {
        if #available(macOS 26.0, *) {
          Color.clear.glassEffect(.regular, in: shape)
        } else {
          shape.fill(.regularMaterial)
        }
        shape.fill(surface.opacity(scheme == .dark ? 0.91 : 0.78))
        shape.strokeBorder(.white.opacity(scheme == .dark ? 0.22 : 0.74), lineWidth: 0.9)
      }
    }
  }
}
