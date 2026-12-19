import AudioEngine
import Foundation

/// One continuous run of live processing, from power on to power off. Holds
/// the session lock throughout and rebuilds the route when the set of
/// separately mixed apps changes.
@MainActor final class ProcessingSession {
  /// Processing stops if the renderer makes no progress for this long.
  static let stallTimeout: TimeInterval = 1.5
  /// The renderer accepts a new plan once its current crossfade finishes.
  static let retryDelay: TimeInterval = 0.016

  private var lock: SessionLock?
  private var route: Route
  /// Sources with their own mixer bus, in bus order.
  private(set) var routed: [Source]
  private var pending: Plan?
  private var retryScheduled = false
  private var seenFrames: UInt64 = 0
  private var lastProgress = Date()

  init(output: Output, plan: Plan, sources: [Source], levels: [Float]) throws {
    let lock = try SessionLock()
    route = try Route(
      output: output, plan: plan, groups: sources.map { $0.clients }, levels: levels)
    routed = sources
    self.lock = lock
  }

  /// Replaces the route with one that mixes `sources` separately.
  func reroute(_ sources: [Source], levels: [Float], plan: Plan) throws {
    let output = route.output
    route.stop()
    route = try Route(
      output: output, plan: plan, groups: sources.map { $0.clients }, levels: levels)
    routed = sources
    pending = nil
    seenFrames = 0
    lastProgress = Date()
  }

  /// Applies levels to the routed sources, in the same order.
  func setLevels(_ levels: [Float]) throws {
    for (index, level) in levels.enumerated() { try route.setLevel(index, level) }
  }

  /// Sends a plan to the renderer, retrying while it is mid-transition.
  func submit(_ plan: Plan) {
    pending = plan
    flush()
  }

  func flush() {
    guard let plan = pending else { return }
    if route.submit(plan) {
      pending = nil
      return
    }
    guard !retryScheduled else { return }
    retryScheduled = true
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.retryDelay) { [weak self] in
      self?.retryScheduled = false
      self?.flush()
    }
  }

  /// False after a render error or when the renderer has stalled.
  func isHealthy() -> Bool {
    let frames = route.frames
    if frames != seenFrames {
      lastProgress = Date()
      seenFrames = frames
    }
    return route.errors == 0 && Date().timeIntervalSince(lastProgress) <= Self.stallTimeout
  }

  func showSpectrum(_ enabled: Bool) { route.showSpectrum(enabled) }
  func spectrumLevels() -> [Float] { route.spectrumLevels() }

  func stop() {
    route.stop()
    pending = nil
    lock = nil
  }
}
