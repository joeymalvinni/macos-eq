import AppKit
import AudioEngine
import Combine

/// An app playing audio, grouping all of its Core Audio client processes.
struct Source: Identifiable, Equatable {
  let id: String, name: String, clients: [UInt32], url: URL?

  /// Lists apps that are playing, plus any in `previous` that still have a
  /// client process, so a paused app keeps its row.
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

/// Per-app volume levels and mutes. Levels are kept until the output changes.
@MainActor final class AppMixer: ObservableObject {
  static let scanInterval: TimeInterval = 0.9

  @Published private(set) var sources: [Source] = []
  /// Slider positions by source id. Missing means 100%.
  @Published private(set) var levels: [String: Float] = [:]
  @Published private(set) var muted = Set<String>()
  /// Called after a level, mute or source list change, so routing can follow.
  var onChange: (() -> Void)?
  private var lastScan = Date.distantPast

  /// The gain actually applied, including mute.
  func level(_ id: String) -> Float { muted.contains(id) ? 0 : sliderLevel(id) }
  func sliderLevel(_ id: String) -> Float { levels[id] ?? 1 }
  var hasAdjustments: Bool { !levels.isEmpty || !muted.isEmpty }
  /// Sources that need their own mixer bus.
  var adjusted: [Source] { sources.filter { level($0.id) < 1 } }

  func setLevel(_ id: String, _ value: Float) {
    levels[id] = value
    muted.remove(id)
    onChange?()
  }

  /// Mutes, unmutes, or restores a source whose slider is at zero.
  func toggleMute(_ id: String) {
    if muted.contains(id) {
      muted.remove(id)
    } else if levels[id] == 0 {
      levels[id] = 1
    } else {
      muted.insert(id)
    }
    onChange?()
  }

  func refreshSources() throws { sources = try Source.current(previous: sources) }

  /// Rescans at most every `scanInterval` and reports a changed list.
  func rescanIfDue() {
    guard Date().timeIntervalSince(lastScan) > Self.scanInterval else { return }
    lastScan = Date()
    if let list = try? Source.current(previous: sources), list != sources {
      sources = list
      onChange?()
    }
  }

  func reset() {
    levels = [:]
    muted = []
    sources = []
  }
}
