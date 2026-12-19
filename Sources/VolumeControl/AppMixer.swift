import AudioEngine
import Combine
import Foundation

/// Per-app levels and mutes, kept until the output changes.
@MainActor final class AppMixer: ObservableObject {
  static let scanInterval = Duration.milliseconds(900)

  @Published private(set) var sources: [Source] = []
  /// Slider positions by source id. Missing means 100%.
  @Published private(set) var sliderLevels: [String: Float] = [:]
  @Published private(set) var mutedIDs = Set<String>()
  /// Called after a level, mute or source list change, so routing can follow.
  var onChange: (() -> Void)?
  private let audio: AudioSystem
  private var lastScan: ContinuousClock.Instant?

  init(audio: AudioSystem) {
    self.audio = audio
  }

  /// The gain actually applied, including mute.
  func level(of id: String) -> Float { mutedIDs.contains(id) ? 0 : sliderLevel(of: id) }
  func sliderLevel(of id: String) -> Float { sliderLevels[id] ?? 1 }
  func isMuted(_ id: String) -> Bool { mutedIDs.contains(id) }
  var hasAdjustments: Bool { !sliderLevels.isEmpty || !mutedIDs.isEmpty }

  func setLevel(_ level: Float, of id: String) {
    sliderLevels[id] = level
    mutedIDs.remove(id)
    onChange?()
  }

  /// Unmuting a source whose slider sits at zero restores it to 100%.
  func toggleMute(_ id: String) {
    if mutedIDs.contains(id) {
      mutedIDs.remove(id)
    } else if sliderLevels[id] == 0 {
      sliderLevels[id] = 1
    } else {
      mutedIDs.insert(id)
    }
    onChange?()
  }

  func refreshSources() throws {
    sources = try audio.sources(keeping: sources)
    lastScan = .now
  }

  /// Rescans at most every `scanInterval` and reports a changed list.
  func rescanIfDue(now: ContinuousClock.Instant = .now) {
    if let lastScan, now - lastScan < Self.scanInterval { return }
    lastScan = now
    guard let list = try? audio.sources(keeping: sources), list != sources else { return }
    sources = list
    onChange?()
  }

  func reset() {
    sliderLevels = [:]
    mutedIDs = []
    sources = []
    lastScan = nil
  }

  struct Routing: Equatable {
    var separated: [Source]
    /// Adjusted sources left at full level because the engine has no bus for them.
    var overflow: [Source] = []
  }

  /// The sources the route should mix separately, or nil when `routed` already
  /// covers every adjusted source. Rebuilding a route briefly interrupts
  /// processing, so routed sources keep their bus until processing stops and
  /// sources that merely stop playing never trigger a rebuild.
  func routing(replacing routed: [Source]) -> Routing? {
    let adjusted = sources.filter { level(of: $0.id) < 1 }
    let isCovered = { (source: Source) in
      routed.contains { $0.id == source.id && Set(source.clients).isSubset(of: $0.clients) }
    }
    guard !adjusted.allSatisfy(isCovered) else { return nil }
    let latest = Dictionary(sources.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    var wanted = routed.map { latest[$0.id] ?? $0 }
    for source in adjusted where !wanted.contains(where: { $0.id == source.id }) {
      wanted.append(source)
    }
    let limit = Route.maximumSeparateGroups
    return Routing(
      separated: Array(wanted.prefix(limit)),
      overflow: wanted.dropFirst(limit).filter { level(of: $0.id) < 1 })
  }
}
