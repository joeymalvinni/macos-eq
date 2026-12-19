import AppKit
import AudioEngine

// NSMenuItem targets are weak. Keep the action on the item for the menu's lifetime.
@MainActor private final class ActionItem: NSMenuItem {
  private let run: () -> Void

  init(_ title: String, action: @escaping () -> Void) {
    run = action
    super.init(title: title, action: #selector(invoke), keyEquivalent: "")
    target = self
  }
  required init(coder: NSCoder) { fatalError("Menu items are created in code") }
  @objc private func invoke() { run() }
}

@MainActor extension NSMenu {
  func command(
    _ title: String, enabled: Bool = true, checked: Bool = false,
    action: @escaping () -> Void
  ) {
    autoenablesItems = false
    let item = ActionItem(title, action: action)
    item.isEnabled = enabled
    item.state = checked ? .on : .off
    addItem(item)
  }

  func group(_ title: String, build: (NSMenu) -> Void) {
    let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
    let submenu = NSMenu(title: title)
    build(submenu)
    item.submenu = submenu
    addItem(item)
  }
}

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

@MainActor extension Player {
  func quickMenu(openMixer: @escaping () -> Void) -> NSMenu {
    let menu = NSMenu()
    menu.command(active ? "Stop Processing" : "Start Processing") { self.toggle() }
    menu.command("App Mixer…", action: openMixer)
    if boost > 100 {
      menu.command("Reset Boost to 100%") { self.setBoost(100) }
    }
    menu.addItem(.separator())
    let hasEQ = settings.bands.contains(where: \.enabled)
    menu.command("Equalizer", enabled: hasEQ, checked: hasEQ && eqEnabled) {
      self.compare(eq: !self.eqEnabled)
    }
    menu.command(
      "IEM Correction", enabled: settings.profile != nil,
      checked: settings.profile != nil && iemEnabled
    ) {
      self.compare(iem: !self.iemEnabled)
    }
    menu.group("Headphones") { list in
      for choice in Self.headphones {
        list.command(
          choice.title, enabled: fits(choice.profile), checked: settings.profile == choice.profile
        ) { self.setProfile(choice.profile) }
      }
    }
    menu.addItem(.separator())
    menu.group("Menu Bar Icon") { list in
      for icon in MenuBarIcon.allCases {
        list.command(icon.rawValue, checked: menuBarIcon == icon) { self.menuBarIcon = icon }
        list.items.last?.image = icon.image()
      }
    }
    let quit = menu.addItem(
      withTitle: "Quit Volume Control", action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q")
    quit.target = NSApp
    return menu
  }

  func bandMenu(at index: Int) -> NSMenu {
    let menu = NSMenu()
    let band = settings.bands[index]
    // Opening a menu alone shouldn't resize the panel or change the current selection.
    func withBand(_ action: @escaping () -> Void) -> () -> Void {
      { [self] in
        guard settings.bands.indices.contains(index), settings.bands[index] == band else { return }
        selected = index
        action()
      }
    }
    menu.command("Edit \(Int(band.hz)) Hz", action: withBand {})
    menu.command(
      band.enabled ? "Disable Band" : "Enable Band",
      action: withBand {
        self.edit(index) { $0.enabled.toggle() }
      })
    menu.group("Filter Type") { list in
      for kind in Band.Kind.allCases {
        list.command(
          kind.title, checked: band.kind == kind,
          action: withBand {
            self.edit(index) { $0.kind = kind }
          })
      }
    }
    if !band.isPass {
      menu.command(
        "Reset Gain to 0 dB", enabled: band.db != 0,
        action: withBand {
          self.edit(index) { $0.db = 0 }
        })
    }
    menu.addItem(.separator())
    menu.command("Delete Band", action: withBand { self.remove() })
    return menu
  }

  func graphMenu(hz: Double, level: Double) -> NSMenu {
    let menu = NSMenu()
    menu.command("Add Band at \(Int(hz)) Hz", enabled: settings.bands.count < capacity) {
      self.add(hz: hz, level: level)
    }
    menu.addItem(.separator())
    menu.command("Spectrum", checked: showSpectrum) { self.showSpectrum.toggle() }
    menu.group("Scale") { list in
      for range in Self.scales {
        list.command("±\(Int(range)) dB", checked: span == range) { self.span = range }
      }
    }
    return menu
  }
}
