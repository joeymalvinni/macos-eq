import Foundation

/// Watches a running route's statistics for a stalled renderer or persistent
/// render errors. A brief burst of errors, as during a device change, is tolerated.
public struct RouteHealth {
  public enum Problem: LocalizedError, Equatable {
    case stalled
    case renderErrors

    public var errorDescription: String? {
      switch self {
      case .stalled: "Playback stopped. Check audio capture permission."
      case .renderErrors: "Playback stopped. The output's stream layout is not supported."
      }
    }
  }

  public static let stallTimeout = Duration.milliseconds(1500)
  public static let errorTimeout = Duration.milliseconds(500)

  private var frames: UInt64 = 0
  private var errors: UInt64 = 0
  private var lastProgress: ContinuousClock.Instant
  private var failingSince: ContinuousClock.Instant?

  public init(now: ContinuousClock.Instant = .now) { lastProgress = now }

  public mutating func check(
    _ stats: RenderStats, now: ContinuousClock.Instant = .now
  ) -> Problem? {
    if stats.frames != frames {
      frames = stats.frames
      lastProgress = now
    }
    if stats.errors != errors {
      errors = stats.errors
      failingSince = failingSince ?? now
    } else {
      failingSince = nil
    }
    if let failingSince, now - failingSince >= Self.errorTimeout { return .renderErrors }
    if now - lastProgress > Self.stallTimeout { return .stalled }
    return nil
  }
}
