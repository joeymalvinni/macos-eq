import AppKit
import AudioEngine
import Combine

/// Coordinates the app: tracks the output device, starts and stops
/// processing, and keeps the EQ, mixer and renderer in step. Views observe
/// this object. Changes in its parts are forwarded to it.
@MainActor final class Player: ObservableObject {
  let eq: EQDocument
  let volume = OutputVolume()
  let apps = AppMixer()

  @Published private(set) var output: Output?
  @Published private(set) var session: ProcessingSession?
  @Published var warning: String?
  /// Whether the panel shows the app mixer instead of the equalizer.
  @Published var mixer = false { didSet { syncSpectrum() } }
  @Published var visible = false { didSet { syncSpectrum() } }
  @Published var showSpectrum = true {
    didSet {
      defaults?.set(showSpectrum, forKey: DefaultsKey.showSpectrum)
      syncSpectrum()
    }
  }
  var menuBarIcon: MenuBarIcon = .wave {
    didSet {
      guard oldValue != menuBarIcon else { return }
      defaults?.set(menuBarIcon.rawValue, forKey: DefaultsKey.menuBarIcon)
      onStateChange?()
    }
  }
  /// Called when processing starts or stops, or the menu bar icon changes.
  var onStateChange: (() -> Void)?

  var active: Bool { session != nil }
  /// Whether the spectrum should be captured right now.
  var analyzing: Bool { visible && !mixer && showSpectrum && active }

  private enum DefaultsKey {
    static let showSpectrum = "showSpectrum"
    static let menuBarIcon = "menuBarIcon"
  }
  private let defaults: UserDefaults?
  private var forwarding = Set<AnyCancellable>()

  init(defaults: UserDefaults? = .standard) {
    self.defaults = defaults
    eq = EQDocument(defaults: defaults)
    menuBarIcon =
      defaults?.string(forKey: DefaultsKey.menuBarIcon).flatMap(MenuBarIcon.init(rawValue:))
      ?? .wave
    showSpectrum = defaults?.object(forKey: DefaultsKey.showSpectrum) as? Bool ?? true
    for part in [eq.objectWillChange, volume.objectWillChange, apps.objectWillChange] {
      part.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &forwarding)
    }
    eq.onPlanChange = { [weak self] plan in self?.session?.submit(plan) }
    eq.onWarning = { [weak self] message in self?.warning = message }
    volume.onWarning = { [weak self] message in self?.warning = message }
    apps.onChange = { [weak self] in self?.syncMixer() }
    output = try? Output.current()
    volume.output = output
    warning = eq.load(for: output)
    volume.refresh()
  }

  func spectrumLevels() -> [Float] { session?.spectrumLevels() ?? [] }
  private func syncSpectrum() { session?.showSpectrum(analyzing) }

  // MARK: Processing

  func toggle() {
    if active {
      stop()
      return
    }
    poll()
    do {
      if apps.hasAdjustments { try apps.refreshSources() }
      try connect(apps.adjusted)
    } catch {
      stop()
      warning = String(describing: error)
    }
  }

  func stop() {
    eq.save()
    session?.stop()
    session = nil
    // Never re-enable session gain implicitly.
    eq.resetBoost()
    onStateChange?()
  }

  /// Starts processing, or rebuilds the route so `wanted` get their own buses.
  private func connect(_ wanted: [Source]) throws {
    guard let output, try Output.current() == output else { throw Failure("Output changed") }
    guard let plan = eq.curve else { throw Failure("Invalid playback settings") }
    let levels = wanted.map { apps.level($0.id) }
    if let session {
      try session.reroute(wanted, levels: levels, plan: plan)
    } else {
      session = try ProcessingSession(output: output, plan: plan, sources: wanted, levels: levels)
    }
    syncSpectrum()
    warning = nil
    onStateChange?()
  }

  /// Routes apps whose level is below 100%. Once routed, an app keeps its bus
  /// until processing stops, so returning it to 100% doesn't rebuild the route.
  private func syncMixer() {
    guard let session else { return }
    let wanted = apps.sources.filter { apps.level($0.id) < 1 || session.routed.contains($0) }
    do {
      if wanted != session.routed {
        try connect(wanted)
      } else {
        try session.setLevels(session.routed.map { apps.level($0.id) })
      }
    } catch {
      stop()
      warning = String(describing: error)
    }
  }

  // MARK: Polling

  /// Called every 250 ms and when the panel opens.
  func poll() {
    eq.saveIfIdle()
    let current = try? Output.current()
    if output != current { outputChanged(to: current) }
    if visible { volume.refresh() }
    if let session {
      guard session.isHealthy() else {
        stop()
        warning = "Playback stopped. Check audio capture permission."
        return
      }
      session.flush()
    }
    let routing = !(session?.routed.isEmpty ?? true) || apps.hasAdjustments
    if (visible && mixer) || (active && routing) { apps.rescanIfDue() }
  }

  private func outputChanged(to new: Output?) {
    let wasActive = active
    stop()
    output = new
    volume.output = new
    apps.reset()
    let notices = [wasActive ? "Output changed. Processing stopped." : nil, eq.load(for: new)]
      .compactMap { $0 }
    warning = notices.isEmpty ? nil : notices.joined(separator: " ")
  }
}
