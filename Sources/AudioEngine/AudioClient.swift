import CoreAudio
import Foundation

/// A process that Core Audio knows as an audio client.
public struct AudioClient: Equatable, Sendable {
  public let id: AudioObjectID
  public let pid: pid_t
  public let bundleID: String
  public let isPlaying: Bool

  public init(id: AudioObjectID, pid: pid_t, bundleID: String, isPlaying: Bool) {
    self.id = id
    self.pid = pid
    self.bundleID = bundleID
    self.isPlaying = isPlaying
  }

  /// Every client except this process.
  public static func all() throws -> [AudioClient] {
    try HAL.readObjects(kAudioHardwarePropertyProcessObjectList, of: HAL.system).compactMap { id in
      guard let pid = try? HAL.read(kAudioProcessPropertyPID, of: id, as: pid_t(0)), pid > 0,
        pid != getpid()
      else { return nil }
      return AudioClient(
        id: id, pid: pid,
        bundleID: (try? HAL.readString(kAudioProcessPropertyBundleID, of: id)) ?? "",
        isPlaying: (try? HAL.read(kAudioProcessPropertyIsRunningOutput, of: id, as: UInt32(0))) == 1
      )
    }
  }

  static func processObject(for pid: pid_t) throws -> AudioObjectID {
    var address = HAL.address(kAudioHardwarePropertyTranslatePIDToProcessObject)
    var pid = pid
    var object = AudioObjectID(0)
    var size = UInt32(MemoryLayout<AudioObjectID>.size)
    try HAL.check(
      AudioObjectGetPropertyData(
        HAL.system, &address, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object),
      "Finding the audio process for pid \(pid)")
    guard object != 0 else { throw AudioError("Process \(pid) is not an audio client") }
    return object
  }
}
