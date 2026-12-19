import AppKit
import AudioEngine
import Combine

/// Coordinates the app: follows the output device, starts and stops
/// processing, and keeps the EQ, mixer and renderer in step. Views observe
/// this object, which forwards changes from its parts.
@MainActor final class AppModel: ObservableObject {
  let eq: EQDocument
  let volume: OutputVolume
  let apps: AppMixer

  @Published private(set) var output: Output?
  @Published private(set) var session: ProcessingSession?
  @Published var warning: String?
  @Published var showsMixer = false { didSet { updateSpectrumCapture() } }
  @Published var isPanelVisible = false { didSet { updateSpectrumCapture() } }
  @Published var showsSpectrum = true {
    didSet {
      defaults?.set(showsSpectrum, forKey: DefaultsKey.showsSpectrum)
      updateSpectrumCapture()
    }
  }
  var menuBarIcon = MenuBarIcon.wave {
    didSet {
      guard oldValue != menuBarIcon else { return }
      defaults?.set(menuBarIcon.rawValue, forKey: DefaultsKey.menuBarIcon)
      onStatusChange?()
    }
  }
  /// Called when processing starts or stops, or the menu bar icon changes.
  var onStatusChange: (() -> Void)?

  var isProcessing: Bool { session != nil }
  var isAnalyzingSpectrum: Bool { isPanelVisible && !showsMixer && showsSpectrum && isProcessing }

  private enum DefaultsKey {
    static let showsSpectrum = "showSpectrum"
    static let menuBarIcon = "menuBarIcon"
  }
  private let audio: AudioSystem
  private let defaults: UserDefaults?
  private var forwarding = Set<AnyCancellable>()

  init(audio: AudioSystem = SystemAudio(), defaults: UserDefaults? = .standard) {
    self.audio = audio
    self.defaults = defaults
    eq = EQDocument(defaults: defaults)
    volume = OutputVolume(audio: audio)
    apps = AppMixer(audio: audio)
    menuBarIcon =
      defaults?.string(forKey: DefaultsKey.menuBarIcon).flatMap(MenuBarIcon.init(rawValue:))
      ?? .wave
    showsSpectrum = defaults?.object(forKey: DefaultsKey.showsSpectrum) as? Bool ?? true
    for part in [eq.objectWillChange, volume.objectWillChange, apps.objectWillChange] {
      part.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &forwarding)
    }
    eq.onPlanChange = { [weak self] plan in self?.play(plan) }
    eq.onWarning = { [weak self] message in self?.warning = message }
    volume.onWarning = { [weak self] message in self?.warning = message }
    apps.onChange = { [weak self] in self?.updateMixer() }
    output = audio.defaultOutput()
    volume.output = output
    warning = eq.load(for: output)
  }

  func spectrumLevels() -> [Float] { session?.spectrumLevels() ?? [] }

  private func updateSpectrumCapture() { session?.isSpectrumEnabled = isAnalyzingSpectrum }

  // MARK: Processing

  func toggleProcessing() {
    if isProcessing {
      stopProcessing()
      return
    }
    poll()
    do {
      if apps.hasAdjustments { try apps.refreshSources() }
      let routing = apps.routing(replacing: []) ?? AppMixer.Routing(separated: [])
      try start(separating: routing)
    } catch {
      stopProcessing()
      warning = error.localizedDescription
    }
  }

  func stopProcessing() {
    eq.save()
    session?.stop()
    session = nil
    // Boost is never re-enabled implicitly.
    eq.resetBoost()
    onStatusChange?()
  }

  /// Starts processing, or rebuilds the route to mix `routing.separated` apart.
  private func start(separating routing: AppMixer.Routing) throws {
    guard let output, audio.defaultOutput() == output else { throw AudioError("Output changed") }
    let plan = try eq.playbackPlan()
    let levels = routing.separated.map { apps.level(of: $0.id) }
    if let session {
      try session.reroute(separating: routing.separated, levels: levels, plan: plan)
    } else {
      session = try ProcessingSession(
        output: output, plan: plan, separated: routing.separated, levels: levels)
    }
    updateSpectrumCapture()
    warning = routing.overflow.isEmpty ? nil : Self.overflowWarning(routing.overflow)
    onStatusChange?()
  }

  private static func overflowWarning(_ sources: [Source]) -> String {
    let names = sources.map(\.name).formatted(.list(type: .and))
    return
      "\(names) can't be adjusted. At most \(Route.maximumSeparateGroups) apps can be mixed separately."
  }

  private func play(_ plan: Plan) {
    do {
      try session?.play(plan)
    } catch {
      stopProcessing()
      warning = error.localizedDescription
    }
  }

  private func updateMixer() {
    guard let session else { return }
    do {
      if let routing = apps.routing(replacing: session.separated) {
        try start(separating: routing)
      } else {
        try session.setLevels(session.separated.map { apps.level(of: $0.id) })
      }
    } catch {
      stopProcessing()
      warning = error.localizedDescription
    }
  }

  // MARK: Polling

  /// Called every 250 ms and when the panel opens.
  func poll() {
    eq.saveIfIdle()
    let current = audio.defaultOutput()
    if output != current { outputChanged(to: current) }
    if isPanelVisible { volume.refresh() }
    if let problem = session?.checkHealth() {
      stopProcessing()
      warning = problem.localizedDescription
      return
    }
    let needsSources = (isPanelVisible && showsMixer) || (isProcessing && apps.hasAdjustments)
    if needsSources { apps.rescanIfDue() }
  }

  private func outputChanged(to newOutput: Output?) {
    let wasProcessing = isProcessing
    stopProcessing()
    output = newOutput
    volume.output = newOutput
    apps.reset()
    let notices = [
      wasProcessing ? "Output changed. Processing stopped." : nil, eq.load(for: newOutput),
    ]
    warning = notices.compactMap { $0 }.joined(separator: " ").nilIfEmpty
  }
}

extension String {
  var nilIfEmpty: String? { isEmpty ? nil : self }
}
