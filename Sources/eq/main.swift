import AudioEngine
import Darwin
import Foundation
import OSLog

private let usage = """
  Usage:
    eq [status]                  Show the default output
    eq probe                     Process for three seconds, then report
    eq run [settings.json]       Process until interrupted, reloading the file when it changes
    eq flat | graphic | \(Profile.builtIns.map(\.id).joined(separator: " | "))
                                 Print settings JSON to start from
    eq import ParametricEQ.txt   Print settings JSON for an AutoEq profile
  """

private struct UsageError: Error {}

private enum Command {
  case status
  case probe
  case run(settingsFile: URL?)
  case printSettings(Settings)

  init(_ arguments: [String]) throws {
    let name = arguments.first ?? "status"
    let argument = arguments.dropFirst().first
    guard arguments.count <= (["run", "import"].contains(name) ? 2 : 1) else {
      throw UsageError()
    }
    switch (name, argument) {
    case ("status", nil): self = .status
    case ("probe", nil): self = .probe
    case ("run", let path): self = .run(settingsFile: path.map { URL(fileURLWithPath: $0) })
    case ("flat", nil): self = .printSettings(Settings())
    case ("graphic", nil): self = .printSettings(Settings(bands: graphicEQ))
    case ("import", let path?):
      let url = URL(fileURLWithPath: path)
      let profile = try AutoEQ.profile(
        named: url.deletingPathExtension().lastPathComponent,
        from: String(contentsOf: url, encoding: .utf8))
      self = .printSettings(Settings(profile: profile))
    case (let id, nil):
      guard let profile = Profile.builtIn(id: id) else { throw UsageError() }
      self = .printSettings(Settings(profile: profile))
    default: throw UsageError()
    }
  }
}

/// Ten octave-spaced bells, flat until edited.
private let graphicEQ = [31.25, 62.5, 125, 250, 500, 1000, 2000, 4000, 8000, 16000].map {
  Band(.peak, frequency: $0, q: 1.414)
}

private let log = Logger(subsystem: "local.macos-eq.engine", category: "routing")
private let pollInterval: TimeInterval = 0.1
private let probeSeconds = 3.0

private func printError(_ message: String) {
  FileHandle.standardError.write(Data((message + "\n").utf8))
}

private func printJSON(_ settings: Settings) throws {
  let encoder = JSONEncoder()
  encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
  print(String(decoding: try encoder.encode(settings), as: UTF8.self))
}

private func loadSettings(from url: URL?) throws -> Settings {
  guard let url else { return Settings() }
  return try JSONDecoder().decode(Settings.self, from: Data(contentsOf: url))
}

/// Stops processing cleanly on Ctrl-C or `kill`.
private func handleTermination(stopping route: Route) -> [DispatchSourceSignal] {
  [SIGINT, SIGTERM].map { signalNumber in
    signal(signalNumber, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: .main)
    source.setEventHandler {
      route.stop()
      exit(0)
    }
    source.resume()
    return source
  }
}

/// Processes until interrupted, or for `frameLimit` frames. Reloads
/// `settingsFile` on every poll and keeps the previous settings when it is invalid.
private func process(output: Output, settingsFile: URL?, frameLimit: UInt64? = nil) throws {
  var settings = try loadSettings(from: settingsFile)
  let lock = try SessionLock()
  let route = try Route(output: output, plan: settings.plan(sampleRate: output.sampleRate))
  defer {
    route.stop()
    withExtendedLifetime(lock) {}
  }
  let signalSources = handleTermination(stopping: route)
  defer {
    for source in signalSources { source.cancel() }
  }
  print("Running")
  fflush(stdout)

  var health = RouteHealth()
  var reportedGaps: UInt64 = 0
  var lastSettingsError: String?
  var finished = false
  defer {
    if !finished {
      let notice = "Volume Control stopped. Audio may resume without EQ or preamp attenuation."
      log.error("\(notice, privacy: .public)")
      printError((isatty(STDERR_FILENO) != 0 ? "\u{7}" : "") + notice)
    }
  }

  while frameLimit.map({ route.stats.frames < $0 }) ?? true {
    RunLoop.current.run(until: Date(timeIntervalSinceNow: pollInterval))
    guard try Output.current() == output else {
      throw AudioError("Output changed. Processing stopped.")
    }
    let stats = route.stats
    if let problem = health.check(stats) { throw problem }
    if stats.discontinuities != reportedGaps {
      reportedGaps = stats.discontinuities
      log.warning("Audio timestamps discontinuous (\(reportedGaps) events)")
      printError("Volume Control detected a timing gap (\(reportedGaps) total).")
    }
    route.applyPendingPlan()
    guard settingsFile != nil else { continue }
    do {
      let updated = try loadSettings(from: settingsFile)
      if updated != settings {
        try route.play(updated.plan(sampleRate: output.sampleRate))
        settings = updated
      }
      lastSettingsError = nil
    } catch {
      let message = "Keeping previous settings. \(error.localizedDescription)"
      if message != lastSettingsError { printError(message) }
      lastSettingsError = message
    }
  }
  finished = true
  let stats = route.stats
  print("\(stats.frames) frames, held 4× output peak \(stats.heldPeak), \(stats.errors) errors")
}

private func run(_ command: Command) throws {
  if case .printSettings(let settings) = command { return try printJSON(settings) }
  let output = try Output.current()
  print(output)
  fflush(stdout)
  switch command {
  case .status, .printSettings: return
  case .probe:
    try process(
      output: output, settingsFile: nil, frameLimit: UInt64(output.sampleRate * probeSeconds))
  case .run(let settingsFile):
    try process(output: output, settingsFile: settingsFile)
  }
}

do {
  try run(Command(Array(CommandLine.arguments.dropFirst())))
} catch is UsageError {
  printError(usage)
  exit(EX_USAGE)
} catch {
  printError("Volume Control error. \(error.localizedDescription)")
  exit(1)
}
