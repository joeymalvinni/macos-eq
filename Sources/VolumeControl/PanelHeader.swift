import AudioEngine
import SwiftUI
import UniformTypeIdentifiers

/// Headphone profile menu, mixer toggle and power button.
struct HeaderBar: View {
  @ObservedObject var model: Player
  @Environment(\.colorScheme) private var scheme
  private var accent: Color { Palette.accent(scheme) }

  var body: some View {
    HStack(spacing: 14) {
      profileMenu
      Spacer(minLength: 6)
      IconButton(
        systemName: "slider.horizontal.3", label: model.mixer ? "Show equalizer" : "App mixer",
        size: 16
      ) {
        model.mixer.toggle()
        model.poll()
      }
      .foregroundStyle(model.mixer ? accent : Color.primary)
      .background(
        model.mixer
          ? (scheme == .dark ? Color.white.opacity(0.12) : accent.opacity(0.16)) : Color.clear,
        in: RoundedRectangle(cornerRadius: 8)
      )
      .accessibilityValue(model.mixer ? "Mixer" : "Equalizer")
      powerButton
    }
  }

  private var profileMenu: some View {
    Menu {
      ForEach(EQDocument.headphones, id: \.title) { choice in
        Button {
          model.eq.setProfile(choice.profile)
        } label: {
          if model.eq.settings.profile == choice.profile {
            Label(choice.title, systemImage: "checkmark")
          } else {
            Text(choice.title)
          }
        }.disabled(!model.eq.fits(choice.profile))
      }
      Divider()
      Button("Import AutoEq…") { importProfile() }
    } label: {
      Label(model.eq.profileTitle, systemImage: "headphones")
        .font(.system(size: 13, weight: .medium)).lineLimit(1)
    }
    .menuStyle(.borderlessButton).tint(.primary).menuIndicator(.visible)
    .fixedSize(horizontal: true, vertical: false).frame(maxWidth: 265, alignment: .leading)
    .clipped()
    .help("Headphone correction")
  }

  private var powerButton: some View {
    let label = model.active ? "Stop processing" : "Start processing"
    return Button {
      model.toggle()
    } label: {
      Image(systemName: "power").font(.system(size: 15, weight: .semibold))
        .frame(width: 29, height: 29)
        .foregroundStyle(model.active ? Color.white : Color.primary)
        .background(model.active ? Palette.action : Color.primary.opacity(0.14), in: Circle())
    }.buttonStyle(.plain).help(label).accessibilityLabel(label)
  }

  private func importProfile() {
    let picker = NSOpenPanel()
    picker.allowedContentTypes = [.plainText]
    guard picker.runModal() == .OK, let url = picker.url else { return }
    do {
      model.eq.setProfile(
        try Profile.autoEQ(
          name: url.deletingPathExtension().lastPathComponent,
          text: String(contentsOf: url, encoding: .utf8)))
    } catch { model.warning = String(describing: error) }
  }
}

/// Mute button, system volume slider and the boost control.
struct VolumeRow: View {
  @ObservedObject var model: Player
  @Environment(\.colorScheme) private var scheme
  private var volume: OutputVolume { model.volume }

  var body: some View {
    HStack(spacing: 12) {
      IconButton(
        systemName: volume.muted || volume.level == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill",
        label: volume.muted ? "Unmute" : "Mute", size: 16
      ) { volume.toggleMute() }
      .disabled(!volume.canAdjust)
      Slider(value: Binding(get: { volume.level }, set: { volume.set($0) }), in: 0...1)
        .controlSize(.regular).tint(Palette.accent(scheme)).opacity(volume.muted ? 0.45 : 1)
        .accessibilityLabel("System volume")
        .disabled(!volume.canAdjust)
      Text(volume.canAdjust ? "\(Int((volume.level * 100).rounded()))%" : "—")
        .font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(.primary)
        .frame(width: 35, alignment: .trailing)
      Divider().frame(height: 15)
      BoostControl(model: model)
    }
  }
}

/// The Wave + button, showing the current boost and opening a slider popover.
struct BoostControl: View {
  @ObservedObject var model: Player
  @State private var editing = false
  @Environment(\.colorScheme) private var scheme
  private var eq: EQDocument { model.eq }
  private static let range = Settings.boostRange

  var body: some View {
    Button {
      editing.toggle()
    } label: {
      HStack(spacing: 3) {
        Image(systemName: "waveform.badge.plus")
          .symbolRenderingMode(.monochrome)
          .font(.system(size: 14, weight: .medium))
        if eq.boost > 100 {
          Text("\(eq.boost)%").font(.system(size: 12, weight: .semibold)).monospacedDigit()
        }
      }
      .foregroundStyle(eq.boost == 100 ? Color.primary : Palette.accent(scheme))
      .frame(minWidth: 26, minHeight: 28).contentShape(Rectangle())
    }
    .buttonStyle(.plain).disabled(!model.active)
    .help("Boost · \(eq.boost)%").accessibilityLabel("Boost").accessibilityValue("\(eq.boost)%")
    .contextMenu {
      Button("Reset Boost to 100%") { eq.setBoost(100) }.disabled(eq.boost == 100)
    }
    .popover(isPresented: $editing, arrowEdge: .bottom) { popover }
  }

  private var popover: some View {
    VStack(spacing: 8) {
      HStack {
        Text("Boost").fontWeight(.medium)
        Spacer()
        Text("\(eq.boost)%").monospacedDigit().fontWeight(.semibold)
        Text(String(format: "%+.1f dB", eq.settings.trim)).foregroundStyle(.secondary)
          .monospacedDigit()
      }
      Slider(
        value: Binding(get: { Double(eq.boost) }, set: { eq.setBoost(Int($0.rounded())) }),
        in: Double(Self.range.lowerBound)...Double(Self.range.upperBound), step: 1
      ).accessibilityLabel("Boost percentage")
      HStack {
        Button("\(Self.range.lowerBound)%") { eq.setBoost(Self.range.lowerBound) }
        Spacer()
        Button("\(Self.range.upperBound)%") { eq.setBoost(Self.range.upperBound) }
      }.buttonStyle(.plain).font(.system(size: 12))
    }
    .padding(16).frame(width: 236)
    .background(scheme == .dark ? Palette.surface(scheme) : Color.clear)
  }
}
