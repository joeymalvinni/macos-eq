import Foundation

/// Ensures only one process, the app or the `eq` command-line host, processes
/// audio at a time. Hold it for the whole processing session. The lock is
/// released when this object is deallocated or the process exits.
public final class SessionLock {
  /// The lock shared by the app and the command-line host.
  public static let sharedURL = FileManager.default.temporaryDirectory.appendingPathComponent(
    "local.macos-eq.lock")

  private let descriptor: Int32

  public init(url: URL = sharedURL) throws {
    let descriptor = open(url.path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
    guard descriptor >= 0 else { throw Failure("Cannot create the session lock at \(url.path)") }
    guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
      close(descriptor)
      throw Failure("Volume Control is already running")
    }
    self.descriptor = descriptor
  }

  deinit { close(descriptor) }
}
