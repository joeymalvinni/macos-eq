import Foundation

/// Ensures only one process, the app or the `eq` command-line host, processes
/// audio at a time. Hold it for the whole processing session. The lock is
/// released when this object is deallocated or the process exits.
public final class SessionLock {
  /// In the per-user temporary directory, which unlike `$TMPDIR` is the same
  /// for every process of this user.
  public static let sharedURL = userTemporaryDirectory.appendingPathComponent("local.macos-eq.lock")

  private static var userTemporaryDirectory: URL {
    var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
    guard confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, buffer.count) > 0 else {
      return FileManager.default.temporaryDirectory
    }
    let path = buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
    return URL(fileURLWithPath: path, isDirectory: true)
  }

  private let descriptor: Int32

  public init(url: URL = sharedURL) throws {
    let descriptor = open(url.path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
    guard descriptor >= 0 else {
      throw AudioError("Cannot create the session lock at \(url.path)")
    }
    guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
      close(descriptor)
      throw AudioError("Volume Control is already processing audio")
    }
    self.descriptor = descriptor
  }

  deinit { close(descriptor) }
}
