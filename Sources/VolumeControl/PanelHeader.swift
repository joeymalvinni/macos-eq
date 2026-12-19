import AudioEngine
import SwiftUI
import UniformTypeIdentifiers

/// Headphone profile menu, mixer toggle and power button.
struct HeaderBar: View {
  @ObservedObject var model: AppModel
  @Environment(\.colorScheme) private var scheme
  private var accent: Color { Palette.accent(scheme) }

  var body: some View {
    HStack(spacing: 14) {
      profileMenu
      Spacer(minLength: 6)
      IconButton(
        systemName: "slider.horizontal.3", label: model.showsMixer ? "Show equalizer" : "App mixer",
        size: 16
      ) {
        model.showsMixer.toggle()
        model.poll()
      }
      .foregroundStyle(model.showsMixer ? accent : Color.primary)
      .background(
        model.showsMixer
          ? (scheme == .dark ? Color.white.opacity(0.12) : accent.opacity(0.16)) : Color.clear,
        in: RoundedRectangle(cornerRadius: 8)
      )
      .accessibilityValue(model.showsMixer ? "Mixer" : "Equalizer")
      powerButton
    }
  }

  private var profileMenu: some View {
    Menu {
      ForEach(EQDocument.headphoneChoices, id: \.title) { choice in
        Button {
          model.eq.setProfile(choice.profile)
        } label: {
          if model.eq.settings.profile == choice.profile {
            Label(choice.title, systemImage: "checkmark")
          } else {
            Text(choice.title)
          }
        }.disabled(!model.eq.canUse(choice.profile))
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
    let label = model.isProcessing ? "Stop processing" : "Start processing"
    return Button {
      model.toggleProcessing()
    } label: {
      Image(systemName: "power").font(.system(size: 15, weight: .semibold))
        .frame(width: 29, height: 29)
        .foregroundStyle(model.isProcessing ? Color.white : Color.primary)
        .background(model.isProcessing ? Palette.action : Color.primary.opacity(0.14), in: Circle())
    }.buttonStyle(.plain).help(label).accessibilityLabel(label)
  }

  private func importProfile() {
    let picker = NSOpenPanel()
    picker.allowedContentTypes = [.plainText]
    guard picker.runModal() == .OK, let url = picker.url else { return }
    do {
      model.eq.setProfile(
        try AutoEQ.profile(
          named: url.deletingPathExtension().lastPathComponent,
          from: String(contentsOf: url, encoding: .utf8)))
    } catch { model.warning = error.localizedDescription }
  }
}

/// Mute button, system volume slider and the boost control.
struct VolumeRow: View {
  @ObservedObject var model: AppModel
  @Environment(\.colorScheme) private var scheme
  private var volume: OutputVolume { model.volume }

  var body: some View {
    HStack(spacing: 12) {
      IconButton(
        systemName: volume.isMuted || volume.level == 0
          ? "speaker.slash.fill" : "speaker.wave.2.fill",
        label: volume.isMuted ? "Unmute" : "Mute", size: 16
      ) { volume.toggleMute() }
      .disabled(!volume.canAdjust)
      Slider(value: Binding(get: { volume.level }, set: { volume.setLevel($0) }), in: 0...1)
        .controlSize(.regular).tint(Palette.accent(scheme)).opacity(volume.isMuted ? 0.45 : 1)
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
  @ObservedObject var model: AppModel
  @State private var editing = false
  @Environment(\.colorScheme) private var scheme
  private var eq: EQDocument { model.eq }
  private static let range = Settings.boostPercentRange
  private var isBoosted: Bool { eq.boostPercent > Self.range.lowerBound }

  var body: some View {
    Button {
      editing.toggle()
    } label: {
      HStack(spacing: 3) {
        Image(systemName: "waveform.badge.plus")
          .symbolRenderingMode(.monochrome)
          .font(.system(size: 14, weight: .medium))
        if isBoosted {
          Text("\(eq.boostPercent)%").font(.system(size: 12, weight: .semibold)).monospacedDigit()
        }
      }
      .foregroundStyle(isBoosted ? Palette.accent(scheme) : Color.primary)
      .frame(minWidth: 26, minHeight: 28).contentShape(Rectangle())
    }
    .buttonStyle(.plain).disabled(!model.isProcessing)
    .help("Boost · \(eq.boostPercent)%").accessibilityLabel("Boost").accessibilityValue(
      "\(eq.boostPercent)%"
    )
    .contextMenu {
      Button("Reset Boost to \(Self.range.lowerBound)%") {
        eq.setBoost(percent: Self.range.lowerBound)
      }
      .disabled(!isBoosted)
    }
    .popover(isPresented: $editing, arrowEdge: .bottom) { popover }
  }

  var popover: some View {
    VStack(spacing: 8) {
      HStack {
        Text("Boost").fontWeight(.medium)
        Spacer()
        Text("\(eq.boostPercent)%").monospacedDigit().fontWeight(.semibold)
        Text(String(format: "%+.1f dB", eq.settings.boostDB)).foregroundStyle(.secondary)
          .monospacedDigit()
      }
      // Round in the binding. A stepped slider draws 401 overlapping tick marks.
      Slider(
        value: Binding(
          get: { Double(eq.boostPercent) }, set: { eq.setBoost(percent: Int($0.rounded())) }),
        in: Double(Self.range.lowerBound)...Double(Self.range.upperBound)
      ).accessibilityLabel("Boost percentage")
      HStack {
        Button("\(Self.range.lowerBound)%") { eq.setBoost(percent: Self.range.lowerBound) }
        Spacer()
        Button("\(Self.range.upperBound)%") { eq.setBoost(percent: Self.range.upperBound) }
      }.buttonStyle(.plain).font(.system(size: 12))
    }
    .padding(16).frame(width: 236)
    .background(scheme == .dark ? Palette.surface(scheme) : Color.clear)
  }
}
