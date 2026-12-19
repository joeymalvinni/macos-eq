import AudioEngine
import Foundation

/// One continuous run of live processing, from power on to power off. Holds
/// the session lock throughout and rebuilds the route when the set of
/// separately mixed apps changes.
@MainActor final class ProcessingSession {
  /// A renderer accepts the next plan once its current crossfade ends.
  static let planRetryDelay = Duration.milliseconds(16)

  private(set) var separated: [Source]
  private var lock: SessionLock?
  private var route: Route
  private var health = RouteHealth()
  private var retry: Task<Void, Never>?

  init(output: Output, plan: Plan, separated: [Source], levels: [Float]) throws {
    let lock = try SessionLock()
    route = try Route(output: output, plan: plan, layout: Self.layout(separated, levels))
    self.separated = separated
    self.lock = lock
  }

  private static func layout(_ sources: [Source], _ levels: [Float]) -> Route.TapLayout {
    .system(separating: zip(sources, levels).map { Route.MixGroup(clients: $0.clients, level: $1) })
  }

  /// Replaces the route with one that mixes `sources` separately.
  func reroute(separating sources: [Source], levels: [Float], plan: Plan) throws {
    let output = route.output
    let showsSpectrum = route.isSpectrumEnabled
    retry?.cancel()
    retry = nil
    route.stop()
    route = try Route(output: output, plan: plan, layout: Self.layout(sources, levels))
    route.isSpectrumEnabled = showsSpectrum
    separated = sources
    health = RouteHealth()
  }

  /// Applies levels to the separated sources, in the same order.
  func setLevels(_ levels: [Float]) throws {
    for (index, level) in levels.enumerated() { try route.setLevel(level, ofGroup: index) }
  }

  func play(_ plan: Plan) throws {
    try route.play(plan)
    scheduleRetryIfNeeded()
  }

  private func scheduleRetryIfNeeded() {
    guard route.hasPendingPlan, retry == nil else { return }
    retry = Task { [weak self] in
      try? await Task.sleep(for: Self.planRetryDelay)
      guard let self, !Task.isCancelled else { return }
      self.retry = nil
      self.route.applyPendingPlan()
      self.scheduleRetryIfNeeded()
    }
  }

  func checkHealth() -> RouteHealth.Problem? { health.check(route.stats) }

  var isSpectrumEnabled: Bool {
    get { route.isSpectrumEnabled }
    set { route.isSpectrumEnabled = newValue }
  }

  func spectrumLevels() -> [Float] { route.spectrumLevels() }

  func stop() {
    retry?.cancel()
    retry = nil
    route.stop()
    lock = nil
  }
}
