import AudioEngine
import CoreAudio
import Foundation

/// An app playing audio, grouping all of its Core Audio client processes.
struct Source: Identifiable, Equatable {
  struct Client {
    let client: AudioClient
    let bundleURL: URL?
    let localizedName: String?
  }

  let id: String
  let name: String
  let clients: [AudioObjectID]
  let url: URL?

  /// Groups clients by app. Keeps apps that are playing, and apps in `previous`
  /// that are paused, so a row doesn't vanish between songs.
  static func group(_ clients: [Client], keeping previous: [Source]) -> [Source] {
    let previousIDs = Set(previous.map(\.id))
    let identified = clients.compactMap {
      client -> (id: String, name: String, url: URL?, client: AudioClient)? in
      let url = client.bundleURL.map(topLevelApp)
      let name =
        url?.deletingPathExtension().lastPathComponent ?? client.localizedName
        ?? client.client.bundleID
      guard !name.isEmpty else { return nil }
      let id =
        url?.path
        ?? (client.client.bundleID.isEmpty ? "pid-\(client.client.pid)" : client.client.bundleID)
      return (id, name, url, client.client)
    }
    return Dictionary(grouping: identified, by: \.id).compactMap { id, members in
      guard members.contains(where: \.client.isPlaying) || previousIDs.contains(id) else {
        return nil
      }
      return Source(
        id: id, name: members[0].name, clients: members.map(\.client.id).sorted(),
        url: members[0].url)
    }.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
  }

  /// Browser audio runs in helper apps nested inside the main app bundle.
  private static func topLevelApp(_ url: URL) -> URL {
    guard let end = url.path.range(of: ".app/") else { return url }
    return URL(fileURLWithPath: String(url.path[..<end.upperBound]))
  }
}
