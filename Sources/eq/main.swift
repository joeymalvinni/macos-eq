import AudioEngine
import Darwin
import Foundation
import OSLog

private let log = Logger(subsystem: "local.macos-eq.engine", category: "routing")

func run() throws {
  let args = Array(CommandLine.arguments.dropFirst())
  if let command = args.first,
    ["flat", "graphic", "import"].contains(command) || Profile.builtIn(id: command) != nil
  {
    var value = Settings()
    value.profile = Profile.builtIn(id: command)
    if command == "graphic" { value.bands = Settings.graphic }
    if command == "import" {
      guard args.count == 2 else { throw Failure("Use import path.txt") }
      let url = URL(fileURLWithPath: args[1])
      value.profile = try Profile.autoEQ(
        name: url.deletingPathExtension().lastPathComponent,
        text: String(contentsOf: url, encoding: .utf8))
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    print(String(decoding: try encoder.encode(value), as: UTF8.self))
    return
  }
  let output = try Output.current()
  print(output)
  fflush(nil)
  if args.isEmpty || args == ["status"] { return }
  guard args == ["probe"] || args.first == "run" else {
    throw Failure("Use status, probe or run [settings.json]")
  }
  let probe = args.first == "probe"
  let path = args.count > 1 ? URL(fileURLWithPath: args[1]) : nil
  func load() throws -> Settings {
    if let path { return try JSONDecoder().decode(Settings.self, from: Data(contentsOf: path)) }
    return Settings()
  }
  var settings = try load()
  let lock = try SessionLock()
  defer { withExtendedLifetime(lock) {} }
  let route = try Route(output: output, settings: settings)
  defer { route.stop() }
  print("Running")
  fflush(nil)
  let signals = [SIGINT, SIGTERM].map { n in
    signal(n, SIG_IGN)
    let src = DispatchSource.makeSignalSource(signal: n, queue: .main)
    src.setEventHandler {
      route.stop()
      exit(0)
    }
    src.resume()
    return src
  }
  defer { signals.forEach { $0.cancel() } }
  var last: UInt64 = 0
  var previousGaps: UInt64 = 0
  var stalled = 0
  var lastWarning: String?
  var unexpectedStop = true
  defer {
    if unexpectedStop {
      let notice = "Volume Control stopped. Audio may resume without EQ or preamp attenuation."
      log.error("\(notice, privacy:.public)")
      let bell = isatty(STDERR_FILENO) != 0 ? "\u{7}" : ""
      FileHandle.standardError.write(Data((bell + notice + "\n").utf8))
    }
  }

  while !probe || route.frames < UInt64(output.rate * 3) {
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
    guard try Output.current() == output else {
      throw Failure("Output changed. Processing stopped.")
    }
    let frames = route.frames
    stalled = frames == last ? stalled + 1 : 0
    last = frames
    guard route.errors == 0 && stalled < 15 else {
      throw Failure(
        "Unexpected stream layout or stalled audio (\(frames) frames, \(route.errors) errors)")
    }

    let gaps = route.discontinuities
    if gaps != previousGaps {
      previousGaps = gaps
      log.warning("Audio timestamps discontinuous (\(gaps) events)")
      FileHandle.standardError.write(Data("Volume Control detected a timing gap (\(gaps) total).\n".utf8))
    }
    if path != nil {
      do {
        let updated = try load()
        if updated != settings {
          try route.update(updated)
          settings = updated
        }
        lastWarning = nil
      } catch {
        let message = "Keeping previous settings. \(error)"
        if message != lastWarning { FileHandle.standardError.write(Data((message + "\n").utf8)) }
        lastWarning = message
      }
    }
  }
  unexpectedStop = false
  print("\(last) frames, held 4× output peak \(route.peak), \(route.errors) errors")
}
do { try run() } catch {
  FileHandle.standardError.write(
    Data("Volume Control error. \(error)\n".utf8))
  exit(1)
}
