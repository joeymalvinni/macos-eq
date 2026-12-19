import AudioEngine
import Combine
import Foundation

struct Preset {
  let name: String
  let bands: [Band]
}

struct HeadphoneChoice {
  let title: String
  let profile: Profile?
}

/// The EQ for the current output: settings, A/B comparison state, the plan
/// shared by the graph and the renderer, and per-output persistence.
@MainActor final class EQDocument: ObservableObject {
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
  /// Edits are saved once they pause for this long.
  static let saveDelay: TimeInterval = 0.35

  @Published private(set) var settings = Settings()
  /// The plan the renderer plays and the graph draws, including comparisons.
  @Published private(set) var curve: Plan?
  /// The full plan, drawn dashed while a comparison hides part of it.
  @Published private(set) var reference: Plan?
  @Published private(set) var eqEnabled = true
  @Published private(set) var iemEnabled = true
  @Published var selected: Int?
  @Published var span = 6.0
  private(set) var rate = 44100.0

  /// Receives every new plan, for the renderer.
  var onPlanChange: ((Plan) -> Void)?
  /// Receives nil after a successful edit, or a description of what failed.
  var onWarning: ((String?) -> Void)?

  private let defaults: UserDefaults?
  private var storageKey = EQDocument.storageKey(for: nil)
  private var canSave = false
  private var needsSave = false
  private var lastEdit = Date.distantPast

  init(defaults: UserDefaults?) {
    self.defaults = defaults
  }

  // MARK: Derived values

  var maxHz: Double { min(20000, rate / 2 - 1) }
  var preset: String { Self.presets.first { $0.bands == settings.bands }?.name ?? "Custom" }
  var profileTitle: String {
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

  // MARK: Persistence

  private static func isWired(_ output: Output?) -> Bool {
    output?.isBuiltInHeadphones == true
      || (output?.uid == Output.eqMacCaptureUID && output?.name == "External Headphones (eqMac)")
  }

  private static func storageKey(for output: Output?) -> String {
    "curve." + (isWired(output) ? Output.builtInHeadphonesUID : (output?.uid ?? "unknown"))
  }

  /// Loads the saved curve for `output`. Returns a warning when a saved curve
  /// exists but cannot be used, so the reset is never silent.
  func load(for output: Output?) -> String? {
    rate = output?.rate ?? 44100
    storageKey = Self.storageKey(for: output)
    canSave = output != nil
    needsSave = false
    var value = Settings()
    var problem: String?
    var loaded = false
    if let data = defaults?.data(forKey: storageKey) {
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
    if !loaded && Self.isWired(output) {
      value.bands = Self.defaultWiredPreset.bands
      value.profile = .zero3
    }
    value.trim = 0
    settings = value
    selected = nil
    try? apply(value, eq: true, iem: true)
    fitSpan()
    return problem
  }

  /// Saves pending edits. Session boost is never saved.
  func save() {
    guard needsSave, canSave else { return }
    var copy = settings
    copy.trim = 0
    if let data = try? JSONEncoder().encode(copy) { defaults?.set(data, forKey: storageKey) }
    needsSave = false
  }

  func saveIfIdle() {
    if needsSave && Date().timeIntervalSince(lastEdit) > Self.saveDelay { save() }
  }

  // MARK: Comparison

  /// Builds the plan for the current comparison. Both the graph and the
  /// renderer use this exact plan, including after mixer rebuilds.
  private func apply(_ value: Settings, eq: Bool, iem: Bool) throws {
    let full = try value.plan(rate: rate)
    var plan = full
    if !eq || !iem {
      // Keep the full chain's preamp so the comparison is level-fair.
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
    onPlanChange?(plan)
  }

  /// Picks the smallest graph scale that shows the whole curve.
  private func fitSpan() {
    guard let plan = reference ?? curve else { return }
    let maxDB =
      (0...256).map { abs(plan.response(20 * pow(maxHz / 20, Double($0) / 256))) }.max() ?? 0
    span = Self.scales.first { maxDB <= $0 } ?? Self.scales.last!
  }

  /// Widens the graph scale if needed to show `db`.
  func ensureVisible(db: Double) {
    if abs(db) > span { span = Self.scales.first { abs(db) <= $0 } ?? Self.scales.last! }
  }

  func compare(eq: Bool? = nil, iem: Bool? = nil) {
    do {
      try apply(settings, eq: eq ?? eqEnabled, iem: iem ?? iemEnabled)
    } catch { onWarning?(String(describing: error)) }
  }

  /// Drops session boost back to 100%. Called whenever processing stops.
  func resetBoost() {
    guard settings.trim != 0 else { return }
    settings.trim = 0
    try? apply(settings, eq: eqEnabled, iem: iemEnabled)
  }

  // MARK: Edits

  /// Applies an edit to a copy of the settings. On failure nothing changes,
  /// `onWarning` explains why and the result is false.
  @discardableResult private func change(
    enableEQ: Bool = false, enableIEM: Bool = false, _ block: (inout Settings) throws -> Void
  ) -> Bool {
    var value = settings
    do {
      try block(&value)
      try apply(value, eq: eqEnabled || enableEQ, iem: iemEnabled || enableIEM)
      settings = value
      needsSave = true
      lastEdit = Date()
      onWarning?(nil)
      return true
    } catch {
      onWarning?(String(describing: error))
      return false
    }
  }

  func setProfile(_ profile: Profile?) {
    if change(enableIEM: true, { $0.profile = profile }) { fitSpan() }
  }

  func setBoost(_ percent: Int) { change { try $0.setBoost(percent: percent) } }

  func setBands(_ bands: [Band], select: Int? = nil) {
    guard change(enableEQ: true, { $0.bands = bands }) else { return }
    selected = select.flatMap { bands.indices.contains($0) ? $0 : nil }
    fitSpan()
  }

  func edit(_ index: Int, _ update: (inout Band) -> Void) {
    guard settings.bands.indices.contains(index) else { return }
    change(enableEQ: true) { update(&$0.bands[index]) }
  }

  /// Adds a bell at `hz`, or in the widest free gap. With `level`, the gain
  /// is chosen so the curve passes through that point.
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
    // Measure the target against the curve with the EQ audible.
    if !eqEnabled { compare(eq: true) }
    let gain = level.map { $0 - (curve?.response(f) ?? 0) } ?? 0
    let new = Band(.peak, f, Band.gainRange.clamp((gain * 10).rounded() / 10), 1)
    let index = settings.bands.count
    if change(enableEQ: true, { $0.bands.append(new) }) { selected = index }
  }

  func removeSelected() {
    guard let i = selected, selectedBand != nil else { return }
    if change(enableEQ: true, { $0.bands.remove(at: i) }) { selected = nil }
  }
}
