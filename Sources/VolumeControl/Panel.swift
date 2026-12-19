import AudioEngine
import SwiftUI
import UniformTypeIdentifiers

private struct NumberEntry: View {
  let number: Double
  let range: ClosedRange<Double>
  let label: String
  let width: CGFloat
  let apply: (Double) -> Void
  @State private var draft = ""
  @FocusState private var focused: Bool
  var body: some View {
    TextField(label, text: $draft)
      .textFieldStyle(.plain).multilineTextAlignment(.trailing).monospacedDigit()
      .focused($focused).frame(width: width, height: 25).background(
        focused ? Color.white.opacity(0.3) : .clear, in: RoundedRectangle(cornerRadius: 6)
      )
      .onAppear { reset() }.onChange(of: number) { if !focused { reset() } }
      .onSubmit { focused = false }
      .onChange(of: focused) { if !focused { commit() } }
      .onExitCommand {
        reset()
        focused = false
      }
      .accessibilityLabel(label)
  }
  func reset() {
    draft = number.formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
  }
  func commit() {
    if let value = Double(draft.replacingOccurrences(of: ",", with: ".")), value.isFinite {
      apply(max(range.lowerBound, min(range.upperBound, value)))
    }
    reset()
  }
}

struct Panel: View {
  static let width: CGFloat = 480
  @ObservedObject var model: Player
  @State private var boosting = false
  @Environment(\.colorScheme) var scheme
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.colorSchemeContrast) private var contrast
  private var accent: Color { Palette.accent(scheme) }
  private func symbol(
    _ name: String, _ label: String, size: CGFloat = 15, action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      Image(systemName: name).font(.system(size: size, weight: .medium)).frame(
        width: 26, height: 28
      ).contentShape(Rectangle())
    }.buttonStyle(.plain).help(label).accessibilityLabel(label)
  }
  private var header: some View {
    HStack(spacing: 14) {
      Menu {
        ForEach(Player.headphones, id: \.title) { choice in
          Button {
            model.setProfile(choice.profile)
          } label: {
            if model.settings.profile == choice.profile {
              Label(choice.title, systemImage: "checkmark")
            } else {
              Text(choice.title)
            }
          }.disabled(!model.fits(choice.profile))
        }
        Divider()
        Button("Import AutoEq…") { importProfile() }
      } label: {
        Label(model.profile, systemImage: "headphones")
          .font(.system(size: 13, weight: .medium)).lineLimit(1)
      }.menuStyle(.borderlessButton).tint(.primary).menuIndicator(.visible)
        .fixedSize(horizontal: true, vertical: false).frame(maxWidth: 265, alignment: .leading)
        .clipped()
        .help("Headphone correction")
      Spacer(minLength: 6)
      symbol("slider.horizontal.3", model.mixer ? "Show equalizer" : "App mixer", size: 16) {
        model.mixer.toggle()
        model.poll()
      }.foregroundStyle(model.mixer ? accent : Color.primary)
        .background(
          model.mixer
            ? (scheme == .dark ? Color.white.opacity(0.12) : accent.opacity(0.16)) : Color.clear,
          in: RoundedRectangle(cornerRadius: 8)
        )
        .accessibilityValue(model.mixer ? "Mixer" : "Equalizer")
      Button {
        model.toggle()
      } label: {
        Image(systemName: "power").font(.system(size: 15, weight: .semibold)).frame(
          width: 29, height: 29
        )
        .foregroundStyle(model.active ? Color.white : Color.primary)
        .background(
          model.active ? Palette.action : Color.primary.opacity(0.14),
          in: Circle()
        )
      }.buttonStyle(.plain).help(model.active ? "Stop processing" : "Start processing")
        .accessibilityLabel(model.active ? "Stop processing" : "Start processing")
    }
  }
  private func importProfile() {
    let picker = NSOpenPanel()
    picker.allowedContentTypes = [.plainText]
    guard picker.runModal() == .OK, let url = picker.url else { return }
    do {
      model.setProfile(
        try Profile.autoEQ(
          name: url.deletingPathExtension().lastPathComponent,
          text: String(contentsOf: url, encoding: .utf8)))
    } catch { model.warning = String(describing: error) }
  }
  private var master: some View {
    HStack(spacing: 12) {
      symbol(
        model.muted || model.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill",
        model.muted ? "Unmute" : "Mute", size: 16
      ) { model.toggleMute() }.disabled(!model.canAdjust)
      Slider(value: Binding(get: { model.volume }, set: { model.changeVolume($0) }), in: 0...1)
        .controlSize(.regular).tint(accent).opacity(model.muted ? 0.45 : 1).accessibilityLabel(
          "System volume"
        ).disabled(!model.canAdjust)
      Text(model.canAdjust ? "\(Int((model.volume*100).rounded()))%" : "—").font(
        .system(size: 12, weight: .medium)
      ).monospacedDigit().foregroundStyle(.primary).frame(width: 35, alignment: .trailing)
      Divider().frame(height: 15)
      Button {
        boosting.toggle()
      } label: {
        HStack(spacing: 3) {
          Image(systemName: "waveform.badge.plus")
            .symbolRenderingMode(.monochrome)
            .font(.system(size: 14, weight: .medium))
          if model.boost > 100 {
            Text("\(model.boost)%").font(.system(size: 12, weight: .semibold)).monospacedDigit()
          }
        }.foregroundStyle(model.boost == 100 ? Color.primary : accent)
          .frame(minWidth: 26, minHeight: 28).contentShape(Rectangle())
      }.buttonStyle(.plain).disabled(!model.active)
        .help("Boost · \(model.boost)%").accessibilityLabel("Boost").accessibilityValue(
          "\(model.boost)%"
        )
        .contextMenu {
          Button("Reset Boost to 100%") { model.setBoost(100) }.disabled(model.boost == 100)
        }
        .popover(isPresented: $boosting, arrowEdge: .bottom) {
          VStack(spacing: 8) {
            HStack {
              Text("Boost").fontWeight(.medium)
              Spacer()
              Text("\(model.boost)%").monospacedDigit().fontWeight(.semibold)
              Text(String(format: "%+.1f dB", model.settings.trim)).foregroundStyle(.secondary)
                .monospacedDigit()
            }
            Slider(
              value: Binding(
                get: { Double(model.boost) }, set: { model.setBoost(Int($0.rounded())) }),
              in: Double(Settings.boostRange.lowerBound)...Double(Settings.boostRange.upperBound),
              step: 1
            ).accessibilityLabel("Boost percentage")
            HStack {
              Button("\(Settings.boostRange.lowerBound)%") {
                model.setBoost(Settings.boostRange.lowerBound)
              }
              Spacer()
              Button("\(Settings.boostRange.upperBound)%") {
                model.setBoost(Settings.boostRange.upperBound)
              }
            }.buttonStyle(.plain).font(.system(size: 12))
          }.padding(16).frame(width: 236)
            .background(scheme == .dark ? Palette.surface(scheme) : Color.clear)
        }
    }
  }
  private func layer(
    _ name: String, _ enabled: Bool, _ available: Bool, action: @escaping () -> Void
  ) -> some View {
    let checked = enabled && available
    return Button(action: action) {
      Text(name).font(.system(size: 11, weight: .semibold))
        .foregroundStyle(checked ? Color.white : Color.primary)
        .frame(width: 39, height: 23)
        .background(
          checked ? Palette.action : Color.primary.opacity(0.035),
          in: RoundedRectangle(cornerRadius: 7)
        )
        .overlay(
          RoundedRectangle(cornerRadius: 7).stroke(
            Color.primary.opacity(checked ? 0 : 0.42), lineWidth: 0.9)
        )
        .contentShape(Rectangle())
    }.buttonStyle(.plain).disabled(!available)
      .accessibilityLabel(name).accessibilityValue(checked ? "On" : "Off")
  }

  private var options: some View {
    Menu {
      Toggle("Spectrum", isOn: $model.showSpectrum)
      Menu("Scale") {
        Picker("Scale", selection: $model.span) {
          ForEach(Player.scales, id: \.self) { span in
            Text("±\(Int(span)) dB").tag(span)
          }
        }.pickerStyle(.inline).labelsHidden()
      }
      Menu("Select Band") {
        ForEach(
          model.settings.bands.indices.sorted {
            model.settings.bands[$0].hz < model.settings.bands[$1].hz
          }, id: \.self
        ) { i in
          let band = model.settings.bands[i]
          Button("\(i+1) · \(Int(band.hz)) Hz\(band.enabled ? "":" (off)")") { model.selected = i }
        }
      }.disabled(model.settings.bands.isEmpty)
      Divider()
      Button("Reset EQ") { model.setBands([]) }.disabled(model.settings.bands.isEmpty)
      Divider()
      Button("Quit Volume Control") { NSApp.terminate(nil) }.keyboardShortcut("q")
    } label: {
      Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).frame(
        width: 26, height: 28)
    }.menuStyle(.borderlessButton).tint(.primary).menuIndicator(.hidden).fixedSize()
      .help("Equalizer options").accessibilityLabel("Equalizer options")
  }
  private var controls: some View {
    HStack(spacing: 12) {
      Menu {
        ForEach(Player.presets, id: \.name) { preset in
          Button(preset.name) { model.setBands(preset.bands) }
        }
      } label: {
        Text(model.preset).font(.system(size: 13, weight: .medium))
      }.menuStyle(.borderlessButton).tint(.primary).menuIndicator(.visible).fixedSize()
        .help("EQ preset")
      HStack(spacing: 4) {
        layer("EQ", model.eqEnabled, model.settings.bands.contains(where: \.enabled)) {
          model.compare(eq: !model.eqEnabled)
        }.help("Compare with and without your EQ")
        layer("IEM", model.iemEnabled, model.settings.profile != nil) {
          model.compare(iem: !model.iemEnabled)
        }.help("Compare with and without headphone correction")
      }
      Spacer()
      symbol("plus", "Add band", size: 14) { model.add() }.disabled(
        model.settings.bands.count >= model.capacity)
      options
    }
  }
  private func editor(_ band: Band, _ i: Int) -> some View {
    HStack(spacing: 5) {
      symbol(
        band.enabled ? "checkmark.circle.fill" : "circle",
        band.enabled ? "Disable band" : "Enable band", size: 14
      ) {
        model.edit(i) { $0.enabled.toggle() }
      }.foregroundStyle(band.enabled ? accent : .secondary)
      Menu {
        ForEach(Band.Kind.allCases, id: \.self) { kind in
          Button(kind.title) { model.edit(i) { $0.kind = kind } }
        }
      } label: {
        Text(band.kind.title)
      }
      .menuStyle(.borderlessButton).tint(.primary).frame(width: 85)
      Spacer(minLength: 2)
      NumberEntry(number: band.hz, range: 20...model.maxHz, label: "Frequency", width: 52) { v in
        model.edit(i) { $0.hz = v.rounded() }
      }
      Text("Hz").foregroundStyle(.secondary)
      Spacer(minLength: 2)
      if !band.isPass {
        NumberEntry(number: band.db, range: Band.gainRange, label: "Gain", width: 42) { v in
          model.edit(i) { $0.db = (v * 10).rounded() / 10 }
          if abs(v) > model.span {
            model.span = Player.scales.first { abs(v) <= $0 } ?? Player.scales.last!
          }
        }
        Text("dB").foregroundStyle(.secondary)
        Spacer(minLength: 2)
      }
      Text("Q").foregroundStyle(.secondary)
      NumberEntry(number: band.q, range: Band.qRange, label: "Q", width: 37) { v in
        model.edit(i) { $0.q = (v * 100).rounded() / 100 }
      }
      Spacer(minLength: 2)
      symbol("trash", "Delete band", size: 13) { model.remove() }
    }.font(.system(size: 12, weight: .medium)).padding(.horizontal, 8).frame(height: 35)
      .background(
        Color.primary.opacity(scheme == .light ? 0.075 : 0.12),
        in: RoundedRectangle(cornerRadius: 13)
      ).id(i)
  }
  private var equalizer: some View {
    VStack(spacing: 5) {
      controls
      Graph(model: model).frame(height: 171)
        .background { if model.analyzing { SpectrumTrace(model: model) } }
        .opacity(model.active ? 1 : 0.9)
      if let i = model.selected, let band = model.selectedBand { editor(band, i) }
    }
  }
  private var appMixer: some View {
    VStack(spacing: 0) {
      if model.sources.isEmpty {
        Text("No apps playing audio").font(.callout).foregroundStyle(.secondary).frame(height: 72)
      } else {
        ScrollView {
          VStack(spacing: 10) {
            ForEach(model.sources) { app in
              HStack(spacing: 10) {
                if let url = app.url {
                  Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(
                    width: 30, height: 30)
                }
                Text(app.name).lineLimit(1).frame(width: 98, alignment: .leading).help(app.name)
                let muted = model.mutedApps.contains(app.id)
                Slider(
                  value: Binding(
                    get: { model.levels[app.id] ?? 1 }, set: { model.setLevel(app.id, $0) }),
                  in: 0...1
                ).controlSize(.small).opacity(muted ? 0.4 : 1).accessibilityLabel(app.name)
                Text("\(Int(((model.levels[app.id] ?? 1)*100).rounded()))%").monospacedDigit()
                  .frame(width: 38, alignment: .trailing)
                symbol(
                  model.level(app.id) == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill",
                  muted ? "Unmute" : "Mute", size: 14
                ) { model.toggleApp(app.id) }
              }.frame(height: 34).contentShape(Rectangle())
                .contextMenu {
                  Button(model.level(app.id) == 0 ? "Unmute" : "Mute") { model.toggleApp(app.id) }
                  Button("Reset to 100%") { model.setLevel(app.id, 1) }
                }
            }
          }
        }.frame(height: min(260, CGFloat(model.sources.count) * 44)).disabled(!model.active)
      }
    }
  }
  var body: some View {
    VStack(spacing: 10) {
      header
      master
      Rectangle().fill(.primary.opacity(0.20)).frame(height: 0.7)
      if model.mixer { appMixer } else { equalizer }
      if model.output?.uid == Output.eqMacCaptureUID, model.warning == nil {
        Text("Quit eqMac to enable playback controls.").font(.caption).foregroundStyle(.secondary)
      }
      if let warning = model.warning {
        HStack {
          Text(warning).font(.caption).lineLimit(3)
          Spacer()
          symbol("xmark", "Dismiss", size: 11) { model.warning = nil }
        }
      }
    }.padding(.horizontal, 22).padding(.top, 16).padding(.bottom, 15).frame(width: Self.width)
      .background { glass }
      .tint(accent)
  }
  @ViewBuilder var glass: some View {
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
