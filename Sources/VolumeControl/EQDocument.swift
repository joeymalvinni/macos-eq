import AudioEngine
import Combine
import Foundation

struct EQPreset {
  let name: String
  let bands: [Band]
}

struct HeadphoneChoice {
  let title: String
  let profile: Profile?
}

/// The EQ for the current output: its settings, which layers are audible for
/// comparison, the plan shared by the graph and the renderer, and per-output
/// persistence.
@MainActor final class EQDocument: ObservableObject {
  static let presets = [
    EQPreset(
      name: "Warm",
      bands: [
        Band(.peak, frequency: 40, gainDB: 3.2, q: 0.65),
        Band(.peak, frequency: 155, gainDB: 1.3, q: 1),
        Band(.peak, frequency: 665, gainDB: -2, q: 1),
        Band(.peak, frequency: 2800, gainDB: 2.2, q: 0.9),
        Band(.peak, frequency: 10800, gainDB: -0.7, q: 1),
      ]),
    EQPreset(name: "Flat", bands: []),
    EQPreset(
      name: "Bass",
      bands: [
        Band(.lowShelf, frequency: 85, gainDB: 4, q: 0.72),
        Band(.peak, frequency: 160, gainDB: 0.9, q: 0.9),
      ]),
    EQPreset(
      name: "Vocal",
      bands: [
        Band(.lowShelf, frequency: 120, gainDB: -1.8, q: 0.75),
        Band(.peak, frequency: 1250, gainDB: 2.5, q: 0.8),
        Band(.peak, frequency: 4300, gainDB: 1, q: 1.4),
      ]),
    EQPreset(
      name: "Bright",
      bands: [
        Band(.lowShelf, frequency: 180, gainDB: -1, q: 0.75),
        Band(.highShelf, frequency: 4300, gainDB: 3, q: 0.7),
      ]),
  ]
  static let defaultWiredPreset = presets[0]
  static let customPresetName = "Custom"
  static let noCorrectionTitle = "No correction"
  static let headphoneChoices =
    Profile.builtIns.map { HeadphoneChoice(title: $0.title, profile: $0.profile) }
    + [HeadphoneChoice(title: noCorrectionTitle, profile: nil)]
  static let graphScales: [Double] = [6, 12, 24]
  static let saveDelay = Duration.milliseconds(350)
  static let fallbackSampleRate = 44100.0
  static let newBandQ = 1.0

  @Published private(set) var settings = Settings()
  /// What the renderer plays and the graph draws. Nil when the output's sample
  /// rate is unsupported.
  @Published private(set) var curve: Plan?
  /// The full curve, drawn dashed while a layer is muted for comparison.
  @Published private(set) var reference: Plan?
  @Published private(set) var audibleLayers = Settings.Layers.all
  @Published var selectedIndex: Int?
  /// The graph shows ± this many dB.
  @Published var scaleDB = graphScales[0]
  private(set) var sampleRate = fallbackSampleRate

  var onPlanChange: ((Plan) -> Void)?
  /// Receives nil after a successful edit, or what went wrong.
  var onWarning: ((String?) -> Void)?

  private let defaults: UserDefaults?
  private var storageKey: String?
  private var editedAt: ContinuousClock.Instant?

  init(defaults: UserDefaults?) {
    self.defaults = defaults
  }

  // MARK: Derived values

  var frequencyRange: ClosedRange<Double> { AudibleRange.frequencies(at: sampleRate) }

  var presetName: String {
    Self.presets.first { $0.bands == settings.bands }?.name ?? Self.customPresetName
  }

  var profileTitle: String {
    Self.headphoneChoices.first { $0.profile == settings.profile }?.title
      ?? settings.profile?.name ?? Self.noCorrectionTitle
  }

  var boostPercent: Int { settings.boostPercent }

  /// Personal bands that fit alongside the headphone profile.
  var bandCapacity: Int { Settings.maximumBands - (settings.profile?.bands.count ?? 0) }
  var canAddBand: Bool { settings.bands.count < bandCapacity }

  func canUse(_ profile: Profile?) -> Bool {
    (profile?.bands.count ?? 0) + settings.bands.count <= Settings.maximumBands
  }

  var hasPersonalEQ: Bool { settings.bands.contains(where: \.isEnabled) }
  var hasHeadphoneCorrection: Bool { settings.profile != nil }

  func isAudible(_ layer: Settings.Layers) -> Bool { audibleLayers.contains(layer) }

  var selectedBand: Band? {
    guard let index = selectedIndex, settings.bands.indices.contains(index) else { return nil }
    return settings.bands[index]
  }

  /// The plan to play, or the reason there is none.
  func playbackPlan() throws -> Plan {
    if let curve { return curve }
    return try settings.plan(sampleRate: sampleRate, layers: audibleLayers)
  }

  // MARK: Persistence

  private static func storageKey(for output: Output) -> String { "curve.\(output.uid)" }

  /// Loads the saved EQ for `output`. Returns a warning when the saved EQ or the
  /// output's sample rate can't be used, so a reset is never silent.
  func load(for output: Output?) -> String? {
    sampleRate = output?.sampleRate ?? Self.fallbackSampleRate
    storageKey = output.map(Self.storageKey(for:))
    editedAt = nil
    selectedIndex = nil
    var problems: [String] = []
    var value: Settings?
    do {
      value = try savedSettings()
    } catch {
      problems.append(
        "Couldn't load the saved EQ for this output (\(error.localizedDescription)). Using defaults. Editing will replace the saved EQ."
      )
    }
    if value == nil, output?.isBuiltInHeadphones == true {
      value = Settings(profile: .zero3, bands: Self.defaultWiredPreset.bands)
    }
    settings = value ?? Settings()
    do {
      try apply(settings, layers: .all)
    } catch {
      curve = nil
      reference = nil
      audibleLayers = .all
      problems.append(error.localizedDescription)
    }
    fitScale()
    return problems.isEmpty ? nil : problems.joined(separator: " ")
  }

  private func savedSettings() throws -> Settings? {
    guard let storageKey, let data = defaults?.data(forKey: storageKey) else { return nil }
    var saved = try JSONDecoder().decode(Settings.self, from: data)
    try saved.validate()
    saved.boostDB = 0
    return saved
  }

  /// Saves pending edits. Boost lasts only for the session and is never saved.
  func save() {
    guard editedAt != nil, let storageKey else { return }
    var copy = settings
    copy.boostDB = 0
    if let data = try? JSONEncoder().encode(copy) { defaults?.set(data, forKey: storageKey) }
    editedAt = nil
  }

  func saveIfIdle(now: ContinuousClock.Instant = .now) {
    if let editedAt, now - editedAt > Self.saveDelay { save() }
  }

  // MARK: Layers and scale

  /// Builds the plan for `layers`. The graph and the renderer share it.
  private func apply(_ value: Settings, layers: Settings.Layers) throws {
    let plan = try value.plan(sampleRate: sampleRate, layers: layers)
    reference = layers == .all ? nil : try value.plan(sampleRate: sampleRate)
    audibleLayers = layers
    curve = plan
    onPlanChange?(plan)
  }

  func setAudibleLayers(_ layers: Settings.Layers) {
    do {
      try apply(settings, layers: layers)
    } catch { onWarning?(error.localizedDescription) }
  }

  func toggle(_ layer: Settings.Layers) {
    setAudibleLayers(audibleLayers.symmetricDifference(layer))
  }

  /// Picks the smallest scale that shows the whole curve.
  private func fitScale() {
    guard let plan = reference ?? curve else { return }
    let range = frequencyRange
    let samples = 256
    let largest =
      (0...samples).map { i in
        let frequency =
          range.lowerBound * pow(range.upperBound / range.lowerBound, Double(i) / Double(samples))
        return abs(plan.responseDB(at: frequency))
      }.max() ?? 0
    scaleDB = Self.graphScales.first { largest <= $0 } ?? Self.graphScales.last!
  }

  /// Widens the scale if needed to show `gainDB`.
  func ensureVisible(gainDB: Double) {
    guard abs(gainDB) > scaleDB else { return }
    scaleDB = Self.graphScales.first { abs(gainDB) <= $0 } ?? Self.graphScales.last!
  }

  // MARK: Edits

  /// Drops boost back to 100%. Called whenever processing stops.
  func resetBoost() {
    guard settings.boostDB != 0 else { return }
    settings.boostDB = 0
    try? apply(settings, layers: audibleLayers)
  }

  /// Applies an edit to a copy of the settings. On failure nothing changes and
  /// `onWarning` explains why. Editing a muted layer makes it audible again.
  @discardableResult private func change(
    revealing layer: Settings.Layers = [], _ edit: (inout Settings) throws -> Void
  ) -> Bool {
    var value = settings
    do {
      try edit(&value)
      try apply(value, layers: audibleLayers.union(layer))
      settings = value
      editedAt = .now
      onWarning?(nil)
      return true
    } catch {
      onWarning?(error.localizedDescription)
      return false
    }
  }

  func setProfile(_ profile: Profile?) {
    if change(revealing: .headphoneCorrection, { $0.profile = profile }) { fitScale() }
  }

  func setBoost(percent: Int) { change { try $0.setBoost(percent: percent) } }

  func setBands(_ bands: [Band], select index: Int? = nil) {
    guard change(revealing: .personalEQ, { $0.bands = bands }) else { return }
    selectedIndex = index.flatMap { bands.indices.contains($0) ? $0 : nil }
    fitScale()
  }

  func editBand(at index: Int, _ edit: (inout Band) -> Void) {
    guard settings.bands.indices.contains(index) else { return }
    change(revealing: .personalEQ) { edit(&$0.bands[index]) }
  }

  /// Adds a bell at `frequency`, or in the widest free gap. With `levelDB`, the
  /// gain is chosen so the audible curve passes through that point.
  func addBand(at frequency: Double? = nil, levelDB: Double? = nil) {
    guard canAddBand else { return }
    let center = (frequency ?? widestGapCenter()).rounded()
    if !isAudible(.personalEQ) { setAudibleLayers(audibleLayers.union(.personalEQ)) }
    let gain = levelDB.map { $0 - (curve?.responseDB(at: center) ?? 0) } ?? 0
    let band = Band(
      .peak, frequency: center, gainDB: Band.gainRange.clamp(gain.rounded(toPlaces: 1)),
      q: Self.newBandQ)
    let index = settings.bands.count
    if change(revealing: .personalEQ, { $0.bands.append(band) }) { selectedIndex = index }
  }

  private func widestGapCenter() -> Double {
    let range = frequencyRange
    let edges = [range.lowerBound] + settings.bands.map(\.frequency).sorted() + [range.upperBound]
    let widest = zip(edges, edges.dropFirst()).max { $0.1 / $0.0 < $1.1 / $1.0 }
    return widest.map { ($0.0 * $0.1).squareRoot() } ?? 1000
  }

  func removeSelectedBand() {
    guard let index = selectedIndex, selectedBand != nil else { return }
    if change(revealing: .personalEQ, { $0.bands.remove(at: index) }) { selectedIndex = nil }
  }
}
