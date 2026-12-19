import AppKit
import AudioEngine

extension Band.Kind {
  var title: String {
    switch self {
    case .peak: "Bell"
    case .lowShelf: "Low shelf"
    case .highShelf: "High shelf"
    case .lowPass: "Low pass"
    case .highPass: "High pass"
    }
  }
}

@MainActor extension AppModel {
  /// The status item's right-click menu.
  func quickMenu(openMixer: @escaping () -> Void) -> NSMenu {
    let menu = NSMenu()
    let eq = self.eq
    menu.addCommand(isProcessing ? "Stop Processing" : "Start Processing") {
      self.toggleProcessing()
    }
    menu.addCommand("App Mixer…", action: openMixer)
    if eq.boostPercent > Settings.boostPercentRange.lowerBound {
      menu.addCommand("Reset Boost to 100%") { eq.setBoost(percent: 100) }
    }
    menu.addItem(.separator())
    menu.addCommand(
      "Equalizer", isEnabled: eq.hasPersonalEQ,
      isChecked: eq.hasPersonalEQ && eq.isAudible(.personalEQ)
    ) { eq.toggle(.personalEQ) }
    menu.addCommand(
      "IEM Correction", isEnabled: eq.hasHeadphoneCorrection,
      isChecked: eq.hasHeadphoneCorrection && eq.isAudible(.headphoneCorrection)
    ) { eq.toggle(.headphoneCorrection) }
    menu.addSubmenu("Headphones") { list in
      for choice in EQDocument.headphoneChoices {
        list.addCommand(
          choice.title, isEnabled: eq.canUse(choice.profile),
          isChecked: eq.settings.profile == choice.profile
        ) { eq.setProfile(choice.profile) }
      }
    }
    menu.addItem(.separator())
    menu.addSubmenu("Menu Bar Icon") { list in
      for icon in MenuBarIcon.allCases {
        let item = list.addCommand(icon.rawValue, isChecked: menuBarIcon == icon) {
          self.menuBarIcon = icon
        }
        item.image = icon.image()
      }
    }
    let quit = menu.addItem(
      withTitle: "Quit Volume Control", action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q")
    quit.target = NSApp
    return menu
  }

  /// The context menu of the band at `index` on the graph. Opening it doesn't
  /// select the band. Each action first checks that the band is unchanged.
  func bandMenu(at index: Int) -> NSMenu {
    let menu = NSMenu()
    let eq = self.eq
    let band = eq.settings.bands[index]
    func onThisBand(_ action: @escaping () -> Void) -> () -> Void {
      {
        guard eq.settings.bands.indices.contains(index), eq.settings.bands[index] == band else {
          return
        }
        eq.selectedIndex = index
        action()
      }
    }
    menu.addCommand("Edit \(Int(band.frequency)) Hz", action: onThisBand {})
    menu.addCommand(
      band.isEnabled ? "Disable Band" : "Enable Band",
      action: onThisBand { eq.editBand(at: index) { $0.isEnabled.toggle() } })
    menu.addSubmenu("Filter Type") { list in
      for kind in Band.Kind.allCases {
        list.addCommand(
          kind.title, isChecked: band.kind == kind,
          action: onThisBand { eq.editBand(at: index) { $0.kind = kind } })
      }
    }
    if band.kind.hasGain {
      menu.addCommand(
        "Reset Gain to 0 dB", isEnabled: band.gainDB != 0,
        action: onThisBand { eq.editBand(at: index) { $0.gainDB = 0 } })
    }
    menu.addItem(.separator())
    menu.addCommand("Delete Band", action: onThisBand { eq.removeSelectedBand() })
    return menu
  }

  /// The context menu of empty graph space at `frequency` and `levelDB`.
  func graphMenu(frequency: Double, levelDB: Double) -> NSMenu {
    let menu = NSMenu()
    let eq = self.eq
    menu.addCommand("Add Band at \(Int(frequency)) Hz", isEnabled: eq.canAddBand) {
      eq.addBand(at: frequency, levelDB: levelDB)
    }
    menu.addItem(.separator())
    menu.addCommand("Spectrum", isChecked: showsSpectrum) { self.showsSpectrum.toggle() }
    menu.addSubmenu("Scale") { list in
      for scale in EQDocument.graphScales {
        list.addCommand("±\(Int(scale)) dB", isChecked: eq.scaleDB == scale) { eq.scaleDB = scale }
      }
    }
    return menu
  }
}
