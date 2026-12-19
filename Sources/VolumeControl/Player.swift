import AppKit
import AudioEngine
import Combine

struct Source: Identifiable, Equatable {
  let id: String, name: String, clients: [UInt32], url: URL?
  static func current(previous: [Source]) throws -> [Source] {
    struct Entry { let key: String, name: String, client: AudioClient, url: URL? }
    let entries = try AudioClient.list().compactMap { client -> Entry? in
      let app = NSRunningApplication(processIdentifier: client.pid)
      let bundleURL = app?.bundleURL
      // Chromium audio runs in a helper nested under the top-level app.
      let url = bundleURL.flatMap { u -> URL? in
        guard let end = u.path.range(of: ".app/") else { return u }
        return URL(fileURLWithPath: String(u.path[..<end.upperBound]))
      }
      let key = url?.path ?? (client.bundle.isEmpty ? "pid-\(client.pid)" : client.bundle)
      let name =
        url?.deletingPathExtension().lastPathComponent ?? app?.localizedName ?? client.bundle
      guard !name.isEmpty else { return nil }
      return Entry(key: key, name: name, client: client, url: url)
    }
    return Dictionary(grouping: entries, by: { $0.key }).compactMap { key, items in
      guard let first = items.first,
        items.contains(where: { $0.client.playing }) || previous.contains(where: { $0.id == key })
      else { return nil }
      return Source(
        id: key, name: first.name, clients: items.map { $0.client.id }.sorted(), url: first.url)
    }.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
  }
}

struct Preset {
  let name: String
  let bands: [Band]
}

struct HeadphoneChoice {
  let title: String
  let profile: Profile?
}

@MainActor final class Player: ObservableObject {
  static let presets = [
    Preset(
      name: "Warm",
      bands: [
        Band(.peak, 40, 3.2, 0.65), Band(.peak, 155, 1.3, 1), Band(.peak, 665, -2, 1),
        Band(.peak, 2800, 2.2, 0.9), Band(.peak, 10800, -0.7, 1),
      ]),
    Preset(name: "Flat", bands: []),
    Preset(name: "Bass", bands: [Band(.lowShelf, 85, 4, 0.72), Band(.peak, 160, 0.9, 0.9)]),
    Preset(
      name: "Vocal",
      bands: [
        Band(.lowShelf, 120, -1.8, 0.75), Band(.peak, 1250, 2.5, 0.8), Band(.peak, 4300, 1, 1.4),
      ]),
    Preset(name: "Bright", bands: [Band(.lowShelf, 180, -1, 0.75), Band(.highShelf, 4300, 3, 0.7)]),
  ]
  /// The default curve for wired headphones on first launch.
  static let defaultWiredPreset = presets[0]
  static let noCorrectionTitle = "No correction"
  static let headphones =
    Profile.builtIns.map { HeadphoneChoice(title: $0.title, profile: $0.profile) }
    + [HeadphoneChoice(title: noCorrectionTitle, profile: nil)]
  /// Graph ranges in ±dB.
  static let scales: [Double] = [6, 12, 24]
  @Published private(set) var output: Output?
  @Published var volume: Float = 0
  @Published var muted = false
  @Published var canAdjust = false
  @Published var mixer = false { didSet { syncSpectrum() } }
  @Published var showSpectrum = true {
    didSet {
      defaults?.set(showSpectrum, forKey: "showSpectrum")
      syncSpectrum()
    }
  }
  @Published var sources: [Source] = []
  @Published var levels: [String: Float] = [:]
  @Published var mutedApps = Set<String>()
  @Published private(set) var active = false
  @Published var warning: String?
  @Published var selected: Int?
  @Published var span = 6.0
  @Published private(set) var settings = Settings()
  @Published private(set) var curve: Plan?
  @Published private(set) var eqEnabled = true
  @Published private(set) var iemEnabled = true
  private(set) var reference: Plan?
  private var route: Route?
  var analyzing: Bool { visible && !mixer && showSpectrum && active }
  private func syncSpectrum() { route?.showSpectrum(analyzing) }
  func spectrumLevels() -> [Float] { route?.spectrumLevels() ?? [] }
  private var routed: [Source] = []
  private var pending: Plan?
  private var retryScheduled = false
  private var seen: UInt64 = 0
  private var lastProgress = Date()
  private var lastScan = Date.distantPast
  private var lastSave = Date.distantPast
  private var needsSave = false
  @Published var visible = false { didSet { syncSpectrum() } }
  var onStateChange: (() -> Void)?
  var menuBarIcon: MenuBarIcon = .wave {
    didSet {
      guard oldValue != menuBarIcon else { return }
      defaults?.set(menuBarIcon.rawValue, forKey: "menuBarIcon")
      onStateChange?()
    }
  }
  var rate: Double { output?.rate ?? 44100 }
  var maxHz: Double { min(20000, rate / 2 - 1) }
  var preset: String { Self.presets.first { $0.bands == settings.bands }?.name ?? "Custom" }
  var profile: String {
    Self.headphones.first { $0.profile == settings.profile }?.title ?? settings.profile?.name
      ?? Self.noCorrectionTitle
  }
  var boost: Int { Int((100 * pow(10, settings.trim / 20)).rounded()) }
  /// Bands the user can still add alongside the current headphone profile.
  var capacity: Int { Settings.maximumBands - (settings.profile?.bands.count ?? 0) }
  /// Whether switching to `profile` keeps the total within the engine's band limit.
  func fits(_ profile: Profile?) -> Bool {
    (profile?.bands.count ?? 0) + settings.bands.count <= Settings.maximumBands
  }
  var selectedBand: Band? {
    guard let i = selected, settings.bands.indices.contains(i) else { return nil }
    return settings.bands[i]
  }
  var isWired: Bool {
    output?.isBuiltInHeadphones == true
      || (output?.uid == Output.eqMacCaptureUID && output?.name == "External Headphones (eqMac)")
  }
  private var key: String {
    "curve." + (isWired ? Output.builtInHeadphonesUID : (output?.uid ?? "unknown"))
  }

  private let defaults: UserDefaults?
  init(defaults: UserDefaults? = .standard) {
    self.defaults = defaults
    menuBarIcon =
      defaults?.string(forKey: "menuBarIcon").flatMap(MenuBarIcon.init(rawValue:)) ?? .wave
    showSpectrum = defaults?.object(forKey: "showSpectrum") as? Bool ?? true
    output = try? Output.current()
    warning = restore()
    refreshVolume()
  }
  func persist() {
    guard needsSave, output != nil else { return }
    var copy = settings
    copy.trim = 0
    if let data = try? JSONEncoder().encode(copy) { defaults?.set(data, forKey: key) }
    needsSave = false
  }
  /// Loads the saved curve for the current output. Returns a warning when a
  /// saved curve exists but cannot be used, so the reset is never silent.
  private func restore() -> String? {
    var value = Settings()
    var problem: String?
    var loaded = false
    if let data = defaults?.data(forKey: key) {
      do {
        let saved = try JSONDecoder().decode(Settings.self, from: data)
        _ = try saved.plan(rate: rate)
        value = saved
        loaded = true
      } catch {
        problem =
          "Couldn't load the saved EQ for this output (\(error)). Using defaults. Editing will replace the saved EQ."
      }
    }
    if !loaded && isWired {
      value.bands = Self.defaultWiredPreset.bands
      value.profile = .zero3
    }
    value.trim = 0
    settings = value
    selected = nil
    try? apply(value, eq: true, iem: true)
    fitCurve()
    return problem
  }
  func refreshVolume() {
    guard let output, output.isPhysical, let current = try? output.volume() else {
      if canAdjust { canAdjust = false }
      return
    }
    if !canAdjust { canAdjust = true }
    if abs(volume - current) > 0.0001 { volume = current }
    let silence = (try? output.muted()) ?? false
    if muted != silence { muted = silence }
  }
  func changeVolume(_ value: Float) {
    do {
      try output?.setVolume(value)
      volume = value
      if muted && value > 0 {
        try output?.setMuted(false)
        muted = false
      }
    } catch { warning = String(describing: error) }
  }
  func toggleMute() {
    do {
      try output?.setMuted(!muted)
      muted.toggle()
    } catch { warning = String(describing: error) }
  }
  // Both the graph and the renderer use this exact plan, including after mixer rebuilds.
  private func apply(_ value: Settings, eq: Bool, iem: Bool) throws {
    let full = try value.plan(rate: rate)
    var plan = full
    if !eq || !iem {
      var audition = value
      audition.manualPreamp = full.preamp
      if !eq { audition.bands = [] }
      if !iem { audition.profile = nil }
      plan = try audition.plan(rate: rate)
    }
    reference = eq && iem ? nil : full
    eqEnabled = eq
    iemEnabled = iem
    curve = plan
    if active {
      pending = plan
      flush()
    }
  }
  private func fitCurve() {
    guard let plan = reference ?? curve else { return }
    let maxDB =
      (0...256).map { abs(plan.response(20 * pow(maxHz / 20, Double($0) / 256))) }.max() ?? 0
    span = Self.scales.first { maxDB <= $0 } ?? Self.scales.last!
  }
  func compare(eq: Bool? = nil, iem: Bool? = nil) {
    do {
      try apply(settings, eq: eq ?? eqEnabled, iem: iem ?? iemEnabled)
    } catch { warning = String(describing: error) }
  }
  /// Applies an edit to a copy of the settings. On failure nothing changes,
  /// `warning` explains why and the result is false.
  @discardableResult private func change(
    enableEQ: Bool = false, enableIEM: Bool = false, _ block: (inout Settings) throws -> Void
  ) -> Bool {
    var value = settings
    do {
      try block(&value)
      try apply(value, eq: eqEnabled || enableEQ, iem: iemEnabled || enableIEM)
      settings = value
      needsSave = true
      lastSave = Date()
      warning = nil
      return true
    } catch {
      warning = String(describing: error)
      return false
    }
  }
  func setProfile(_ profile: Profile?) {
    if change(enableIEM: true, { $0.profile = profile }) { fitCurve() }
  }
  func setBoost(_ percent: Int) { change { try $0.setBoost(percent: percent) } }
  func setBands(_ bands: [Band], select: Int? = nil) {
    guard change(enableEQ: true, { $0.bands = bands }) else { return }
    selected = select.flatMap { bands.indices.contains($0) ? $0 : nil }
    fitCurve()
  }
  func edit(_ index: Int, _ update: (inout Band) -> Void) {
    guard settings.bands.indices.contains(index) else { return }
    change(enableEQ: true) { update(&$0.bands[index]) }
  }
  func add(hz: Double? = nil, level: Double? = nil) {
    guard settings.bands.count < capacity else { return }
    let frequencies = [20.0] + settings.bands.map { $0.hz }.sorted() + [maxHz]
    var gap = 0.0
    var mid = 1000.0
    for (a, b) in zip(frequencies, frequencies.dropFirst()) where b / a > gap {
      gap = b / a
      mid = sqrt(a * b)
    }
    let f = (hz ?? mid).rounded()
    if !eqEnabled { compare(eq: true) }
    let gain = level.map { $0 - (curve?.response(f) ?? 0) } ?? 0
    let new = Band(.peak, f, Band.gainRange.clamp((gain * 10).rounded() / 10), 1)
    let index = settings.bands.count
    if change(enableEQ: true, { $0.bands.append(new) }) { selected = index }
  }
  func remove() {
    guard let i = selected, selectedBand != nil else { return }
    if change(enableEQ: true, { $0.bands.remove(at: i) }) { selected = nil }
  }
  func setLevel(_ id: String, _ value: Float) {
    levels[id] = value
    mutedApps.remove(id)
    syncMixer()
  }
  func toggleApp(_ id: String) {
    if mutedApps.contains(id) {
      mutedApps.remove(id)
    } else if levels[id] == 0 {
      levels[id] = 1
    } else {
      mutedApps.insert(id)
    }
    syncMixer()
  }
  func level(_ id: String) -> Float { mutedApps.contains(id) ? 0 : levels[id] ?? 1 }
  private func syncMixer() {
    guard active else { return }
    let wanted = sources.filter { level($0.id) < 1 || routed.contains($0) }
    do {
      if wanted != routed {
        try connect(wanted)
      } else {
        for (i, app) in routed.enumerated() { try route?.setLevel(i, level(app.id)) }
      }
    } catch {
      stop()
      warning = String(describing: error)
    }
  }
  private func connect(_ wanted: [Source]) throws {
    guard let output, try Output.current() == output else { throw Failure("Output changed") }
    guard let curve else { throw Failure("Invalid playback settings") }
    route?.stop()
    route = nil
    route = try Route(
      output: output, plan: curve, groups: wanted.map { $0.clients },
      levels: wanted.map { level($0.id) })
    routed = wanted
    seen = 0
    lastProgress = Date()
    pending = nil
    active = true
    syncSpectrum()
    warning = nil
    onStateChange?()
  }
  func toggle() {
    if active {
      stop()
      return
    }
    poll()
    do {
      if !levels.isEmpty || !mutedApps.isEmpty { sources = try Source.current(previous: sources) }
      try connect(sources.filter { level($0.id) < 1 })
    } catch {
      stop()
      warning = String(describing: error)
    }
  }
  func stop() {
    persist()
    route?.stop()
    route = nil
    pending = nil
    routed = []
    active = false
    // Never re-enable session gain implicitly.
    if settings.trim != 0 {
      settings.trim = 0
      try? apply(settings, eq: eqEnabled, iem: iemEnabled)
    }
    onStateChange?()
  }
  func flush() {
    guard let pending, let route else { return }
    if route.submit(pending) {
      self.pending = nil
      return
    }
    guard !retryScheduled else { return }
    retryScheduled = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.016) { [weak self] in
      self?.retryScheduled = false
      self?.flush()
    }
  }
  func poll() {
    if needsSave && Date().timeIntervalSince(lastSave) > 0.35 { persist() }
    let new = try? Output.current()
    if output != new {
      let running = active
      stop()
      output = new
      levels = [:]
      mutedApps = []
      sources = []
      let notices = [running ? "Output changed. Processing stopped." : nil, restore()].compactMap {
        $0
      }
      warning = notices.isEmpty ? nil : notices.joined(separator: " ")
    }
    if visible { refreshVolume() }
    if let route {
      if route.frames != seen {
        lastProgress = Date()
        seen = route.frames
      }
      if route.errors > 0 || Date().timeIntervalSince(lastProgress) > 1.5 {
        stop()
        warning = "Playback stopped. Check audio capture permission."
        return
      }
      flush()
    }
    if ((visible && mixer)
      || (active && (!routed.isEmpty || !levels.isEmpty || !mutedApps.isEmpty)))
      && Date().timeIntervalSince(lastScan) > 0.9
    {
      lastScan = Date()
      if let list = try? Source.current(previous: sources), list != sources {
        sources = list
        syncMixer()
      }
    }
  }
}
