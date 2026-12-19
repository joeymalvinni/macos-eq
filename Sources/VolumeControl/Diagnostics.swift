import AppKit
import AudioEngine
import SwiftUI

/// Command-line modes of the app binary for hardware checks and screenshots.
/// AUDIO.md describes how the checks are run.
@MainActor enum Diagnostics {
  enum Mode {
    static let checkResponse = "--check-response"
    static let checkMixer = "--check-mixer"
    static let snapshot = "--snapshot"
  }

  /// Runs the mode named in `arguments`, if any. Returns true when one ran and
  /// the app should exit instead of launching.
  static func run(_ arguments: [String], app: NSApplication) -> Bool {
    #if DEBUG
      if arguments.contains(Mode.snapshot) {
        snapshot(arguments, app: app)
        return true
      }
    #endif
    let check: () throws -> Void
    if arguments.contains(Mode.checkResponse) {
      check = { try checkResponse(arguments) }
    } else if arguments.contains(Mode.checkMixer) {
      check = { try checkMixer(arguments) }
    } else {
      return false
    }
    do {
      try check()
    } catch {
      print("Check failed: \(error.localizedDescription)")
      exit(1)
    }
    return true
  }

  /// The client of the test player whose PID is the last argument.
  private static func testClient(_ arguments: [String]) throws -> AudioClient {
    guard let pid = pid_t(arguments.last ?? ""),
      let client = try AudioClient.all().first(where: { $0.pid == pid })
    else { throw AudioError("Missing test player") }
    return client
  }

  private static func wiredOutput() throws -> Output {
    let output = try Output.current()
    guard output.isBuiltInHeadphones else { throw AudioError("Expected wired output") }
    return output
  }

  /// `Tools/CheckRoute --tone` plays an 80 Hz, −80 dBFS sine, and only that
  /// process is tapped. Compares the measured level change of each EQ layer
  /// and profile against the plan's predicted response.
  static func checkResponse(_ arguments: [String]) throws {
    let source = try testClient(arguments)
    let output = try wiredOutput()
    let model = AppModel()
    let lock = try SessionLock()
    defer { withExtendedLifetime(lock) {} }
    let route = try Route(
      output: output, plan: Settings().plan(sampleRate: output.sampleRate),
      layout: .isolated(source.id))
    defer { route.stop() }

    func measureDB() throws -> Double {
      Thread.sleep(forTimeInterval: 0.35)
      _ = route.takeIntervalPeak()
      Thread.sleep(forTimeInterval: 0.15)
      let peak = Double(route.takeIntervalPeak())
      guard peak > 0, try Output.current() == output else { throw AudioError("No wired signal") }
      return 20 * log10(peak)
    }
    let flat = try measureDB()
    print(String(format: "Flat %.3f dBFS", flat))
    guard abs(flat + 80) < 0.2 else { throw AudioError("Unexpected test signal") }

    func check(_ name: String) throws {
      guard model.warning == nil, let plan = model.eq.curve else {
        throw AudioError("Cannot apply \(name)")
      }
      try route.play(plan)
      while route.hasPendingPlan {
        Thread.sleep(forTimeInterval: 0.016)
        route.applyPendingPlan()
      }
      let measured = try measureDB() - flat
      let expected = plan.preampDB + plan.responseDB(at: 80)
      print(
        name,
        String(
          format: "measured %+.3f dB, expected %+.3f dB, preamp %+.3f dB", measured, expected,
          plan.preampDB))
      guard abs(measured - expected) < 0.1 else { throw AudioError("Unexpected response") }
    }
    try check("Saved")
    model.eq.setAudibleLayers(.headphoneCorrection)
    try check("IEM only")
    model.eq.setAudibleLayers(.personalEQ)
    try check("EQ only")
    model.eq.setAudibleLayers([])
    try check("Bypass both")
    for choice in EQDocument.headphoneChoices where choice.profile != nil {
      model.eq.setProfile(choice.profile)
      try check(choice.title)
    }
    let stats = route.stats
    print("\(stats.frames) frames, \(stats.errors) errors, \(stats.discontinuities) gaps")
    guard stats.errors == 0, stats.discontinuities == 0 else { throw AudioError("Routing error") }
  }

  /// Checks that the mixer reads the quiet `Tools/CheckRoute` test player on
  /// its own bus at the expected level.
  static func checkMixer(_ arguments: [String]) throws {
    let test = try testClient(arguments)
    let output = try wiredOutput()
    print(
      "Output volume readable: \((try? output.volume()) != nil), mute readable: \((try? output.isMuted()) != nil)"
    )
    let lock = try SessionLock()
    defer { withExtendedLifetime(lock) {} }
    let route = try Route(
      output: output, plan: Settings().plan(sampleRate: output.sampleRate),
      layout: .system(separating: [Route.MixGroup(clients: [test.id], level: 0.5)]))
    defer { route.stop() }
    print("ready")
    fflush(stdout)
    var inputPeak: Float = 0
    for _ in 0..<160 {
      Thread.sleep(forTimeInterval: 0.01)
      inputPeak = max(inputPeak, route.inputPeak(ofGroup: 0))
    }
    let stats = route.stats
    print(
      "Input peak \(inputPeak), output peak \(stats.heldPeak), \(stats.frames) frames, \(stats.errors) errors, \(stats.discontinuities) gaps"
    )
    // The stimulus peaks near 0.00025, and bus peaks are measured before the bus gain.
    guard inputPeak > 0.0002, inputPeak < 0.00026, stats.errors == 0,
      stats.frames > UInt64(output.sampleRate)
    else { throw AudioError("Unexpected mixer input") }
  }

  #if DEBUG
    /// Renders the panel to the PNG path given as the last argument. `--dark`
    /// uses the dark appearance and `--editor` opens the band editor.
    static func snapshot(_ arguments: [String], app: NSApplication) {
      if arguments.contains("--dark") {
        app.appearance = NSAppearance(named: .darkAqua)
      }
      let model = AppModel(audio: SnapshotAudio(), defaults: nil)
      model.eq.setBands(
        EQDocument.defaultWiredPreset.bands, select: arguments.contains("--editor") ? 1 : nil)
      let host = NSHostingView(rootView: Panel(model: model).fixedSize())
      let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: .borderless,
        backing: .buffered, defer: false)
      window.contentView = host
      window.backgroundColor = NSColor(srgbRed: 0.7, green: 0.84, blue: 1, alpha: 1)
      window.layoutIfNeeded()
      guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
      host.cacheDisplay(in: host.bounds, to: bitmap)
      do {
        try bitmap.representation(using: .png, properties: [:])?.write(
          to: URL(fileURLWithPath: arguments.last!))
      } catch {
        print("Snapshot failed: \(error.localizedDescription)")
        exit(1)
      }
    }

    /// Wired headphones at 48 kHz and 64% volume, with nothing playing.
    private final class SnapshotAudio: AudioSystem {
      private let output = Output(
        id: 1, uid: Output.builtInHeadphonesUID, name: "External Headphones", sampleRate: 48000,
        transport: 0)

      func defaultOutput() -> Output? { output }
      func volume(of output: Output) -> OutputVolume.State? { .init(level: 0.64, isMuted: false) }
      func setVolume(_ level: Float, of output: Output) throws {}
      func setMuted(_ muted: Bool, of output: Output) throws {}
      func sources(keeping previous: [Source]) throws -> [Source] { [] }
    }
  #endif
}
