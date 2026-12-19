import SwiftUI

/// Per-app volume sliders. Disabled while processing is off.
struct MixerSection: View {
  @ObservedObject var model: AppModel
  private static let rowHeight: CGFloat = 44
  private static let maxHeight: CGFloat = 260

  var body: some View {
    VStack(spacing: 0) {
      if model.apps.sources.isEmpty {
        Text("No apps playing audio").font(.callout).foregroundStyle(.secondary).frame(height: 72)
      } else {
        ScrollView {
          VStack(spacing: 10) {
            ForEach(model.apps.sources) { source in
              AppRow(apps: model.apps, source: source)
            }
          }
        }
        .frame(height: min(Self.maxHeight, CGFloat(model.apps.sources.count) * Self.rowHeight))
        .disabled(!model.isProcessing)
      }
    }
  }
}

struct AppRow: View {
  @ObservedObject var apps: AppMixer
  let source: Source

  var body: some View {
    let id = source.id
    let muted = apps.isMuted(id)
    let silent = apps.level(of: id) == 0
    HStack(spacing: 10) {
      if let url = source.url {
        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
          .frame(width: 30, height: 30)
      }
      Text(source.name).lineLimit(1).frame(width: 98, alignment: .leading).help(source.name)
      Slider(
        value: Binding(get: { apps.sliderLevel(of: id) }, set: { apps.setLevel($0, of: id) }),
        in: 0...1
      )
      .controlSize(.small).opacity(muted ? 0.4 : 1).accessibilityLabel(source.name)
      Text("\(Int((apps.sliderLevel(of: id) * 100).rounded()))%").monospacedDigit()
        .frame(width: 38, alignment: .trailing)
      IconButton(
        systemName: silent ? "speaker.slash.fill" : "speaker.wave.2.fill",
        label: muted ? "Unmute" : "Mute", size: 14
      ) { apps.toggleMute(id) }
    }
    .frame(height: 34).contentShape(Rectangle())
    .contextMenu {
      Button(silent ? "Unmute" : "Mute") { apps.toggleMute(id) }
      Button("Reset to 100%") { apps.setLevel(1, of: id) }
    }
  }
}
