import AudioEngine
import SwiftUI

/// Preset menu, comparison toggles, the response graph and the band editor.
struct EqualizerSection: View {
  static let graphHeight: CGFloat = 171
  @ObservedObject var model: AppModel

  var body: some View {
    VStack(spacing: 5) {
      EQToolbar(model: model)
      ResponseGraph(model: model).frame(height: Self.graphHeight)
        .background { if model.isAnalyzingSpectrum { SpectrumTrace(model: model) } }
        .opacity(model.isProcessing ? 1 : 0.9)
      if let index = model.eq.selectedIndex, let band = model.eq.selectedBand {
        BandEditor(eq: model.eq, band: band, index: index)
      }
    }
  }
}

struct EQToolbar: View {
  @ObservedObject var model: AppModel
  private var eq: EQDocument { model.eq }

  var body: some View {
    HStack(spacing: 12) {
      Menu {
        ForEach(EQDocument.presets, id: \.name) { preset in
          Button(preset.name) { eq.setBands(preset.bands) }
        }
      } label: {
        Text(eq.presetName).font(.system(size: 13, weight: .medium))
      }
      .menuStyle(.borderlessButton).tint(.primary).menuIndicator(.visible).fixedSize()
      .help("EQ preset")
      HStack(spacing: 4) {
        LayerToggle(
          name: "EQ", isOn: eq.isAudible(.personalEQ), isAvailable: eq.hasPersonalEQ
        ) { eq.toggle(.personalEQ) }
        .help("Compare with and without your EQ")
        LayerToggle(
          name: "IEM", isOn: eq.isAudible(.headphoneCorrection),
          isAvailable: eq.hasHeadphoneCorrection
        ) { eq.toggle(.headphoneCorrection) }
        .help("Compare with and without headphone correction")
      }
      Spacer()
      IconButton(systemName: "plus", label: "Add band", size: 14) { eq.addBand() }
        .disabled(!eq.canAddBand)
      EQOptionsMenu(model: model)
    }
  }
}

/// The ••• menu: spectrum, scale, band list, reset and quit.
struct EQOptionsMenu: View {
  @ObservedObject var model: AppModel
  private var eq: EQDocument { model.eq }

  var body: some View {
    Menu {
      Toggle("Spectrum", isOn: $model.showsSpectrum)
      Menu("Scale") {
        Picker("Scale", selection: Binding(get: { eq.scaleDB }, set: { eq.scaleDB = $0 })) {
          ForEach(EQDocument.graphScales, id: \.self) { span in
            Text("±\(Int(span)) dB").tag(span)
          }
        }.pickerStyle(.inline).labelsHidden()
      }
      Menu("Select Band") {
        // Listed by frequency, numbered by position, for overlapping points.
        let bands = eq.settings.bands
        ForEach(bands.indices.sorted { bands[$0].frequency < bands[$1].frequency }, id: \.self) {
          i in
          let band = bands[i]
          Button("\(i + 1) · \(Int(band.frequency)) Hz\(band.isEnabled ? "" : " (off)")") {
            eq.selectedIndex = i
          }
        }
      }.disabled(eq.settings.bands.isEmpty)
      Divider()
      Button("Reset EQ") { eq.setBands([]) }.disabled(eq.settings.bands.isEmpty)
      Divider()
      Button("Quit Volume Control") { NSApp.terminate(nil) }.keyboardShortcut("q")
    } label: {
      Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold))
        .frame(width: 26, height: 28)
    }
    .menuStyle(.borderlessButton).tint(.primary).menuIndicator(.hidden).fixedSize()
    .help("Equalizer options").accessibilityLabel("Equalizer options")
  }
}

/// Exact values for the selected band.
struct BandEditor: View {
  @ObservedObject var eq: EQDocument
  let band: Band
  let index: Int
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    HStack(spacing: 5) {
      IconButton(
        systemName: band.isEnabled ? "checkmark.circle.fill" : "circle",
        label: band.isEnabled ? "Disable band" : "Enable band", size: 14
      ) { eq.editBand(at: index) { $0.isEnabled.toggle() } }
      .foregroundStyle(band.isEnabled ? Palette.accent(scheme) : .secondary)
      Menu {
        ForEach(Band.Kind.allCases, id: \.self) { kind in
          Button(kind.title) { eq.editBand(at: index) { $0.kind = kind } }
        }
      } label: {
        Text(band.kind.title)
      }
      .menuStyle(.borderlessButton).tint(.primary).frame(width: 85)
      Spacer(minLength: 2)
      NumberEntry(number: band.frequency, range: eq.frequencyRange, label: "Frequency", width: 52) {
        v in
        eq.editBand(at: index) { $0.frequency = v.rounded() }
      }
      Text("Hz").foregroundStyle(.secondary)
      Spacer(minLength: 2)
      if band.kind.hasGain {
        NumberEntry(number: band.gainDB, range: Band.gainRange, label: "Gain", width: 42) { v in
          eq.editBand(at: index) { $0.gainDB = v.rounded(toPlaces: 1) }
          eq.ensureVisible(gainDB: v)
        }
        Text("dB").foregroundStyle(.secondary)
        Spacer(minLength: 2)
      }
      Text("Q").foregroundStyle(.secondary)
      NumberEntry(number: band.q, range: Band.qRange, label: "Q", width: 37) { v in
        eq.editBand(at: index) { $0.q = v.rounded(toPlaces: 2) }
      }
      Spacer(minLength: 2)
      IconButton(systemName: "trash", label: "Delete band", size: 13) { eq.removeSelectedBand() }
    }
    .font(.system(size: 12, weight: .medium)).padding(.horizontal, 8).frame(height: 35)
    .background(
      Color.primary.opacity(scheme == .light ? 0.075 : 0.12),
      in: RoundedRectangle(cornerRadius: 13)
    )
    .id(index)
  }
}
