import AppKit
import AudioEngine
import SwiftUI

/// Command-line modes of the app binary, used for hardware checks and
/// screenshots. See AUDIO.md for how the checks are run.
@MainActor enum Diagnostics {
  /// Runs the mode named in `arguments`, if any. Returns true when one ran
  /// and the app should exit instead of launching.
  static func run(_ arguments: [String], app: NSApplication) -> Bool {
    #if DEBUG
      if arguments.contains("--snapshot") {
        snapshot(arguments, app: app)
        return true
      }
    #endif
    let check: (() throws -> Void)?
    if arguments.contains("--check-response") {
      check = { try verifyResponse(arguments) }
    } else if arguments.contains("--check-mixer") {
      check = { try verifyMixer(arguments) }
    } else {
      check = nil
    }
    guard let check else { return false }
    do {
      try check()
    } catch {
      print("Check failed: \(error)")
      exit(1)
    }
    return true
  }

  /// Plays nothing itself. `Tools/CheckRoute --tone` plays an 80 Hz, −80 dBFS
  /// sine, and only that PID is tapped. Compares the measured level change of
  /// each EQ and profile setting against the plan's predicted response.
  static func verifyResponse(_ arguments: [String]) throws {
    guard let pid = pid_t(arguments.last ?? ""),
      let source = try AudioClient.list().first(where: { $0.pid == pid })
    else { throw Failure("Missing tone player") }
    let player = Player()
    guard let output = player.output, output.isBuiltInHeadphones else {
      throw Failure("Expected wired output")
    }
    let lock = try SessionLock()
    defer { withExtendedLifetime(lock) {} }
    let initial = try AudioEngine.Settings().plan(rate: output.rate)
    let route = try Route(output: output, plan: initial, isolatedClient: source.id)
    defer { route.stop() }
    func measure() throws -> Double {
      Thread.sleep(forTimeInterval: 0.35)
      _ = route.takePeak()
      Thread.sleep(forTimeInterval: 0.15)
      let peak = Double(route.takePeak())
      guard peak > 0, try Output.current() == output else { throw Failure("No wired signal") }
      return 20 * log10(peak)
    }
    let flat = try measure()
    print(String(format: "Flat %.3f dBFS", flat))
    guard abs(flat + 80) < 0.2 else { throw Failure("Unexpected test signal") }
    func check(_ name: String) throws {
      guard let plan = player.eq.curve, player.warning == nil, route.submit(plan) else {
        throw Failure("Cannot apply \(name)")
      }
      let measured = try measure() - flat
      let expected = plan.preamp + plan.response(80)
      print(
        name,
        String(
          format: "measured %+.3f dB, expected %+.3f dB, preamp %+.3f dB", measured, expected,
          plan.preamp))
      guard abs(measured - expected) < 0.1 else { throw Failure("Unexpected response") }
    }
    // No polling, persistence or connection to other apps during this check.
    try check("Saved")
    player.eq.compare(eq: false)
    try check("IEM only")
    player.eq.compare(eq: true, iem: false)
    try check("EQ only")
    player.eq.compare(eq: false)
    try check("Bypass both")
    for choice in EQDocument.headphones where choice.profile != nil {
      player.eq.setProfile(choice.profile)
      try check(choice.title)
    }
    print("\(route.frames) frames, \(route.errors) errors, \(route.discontinuities) gaps")
    guard route.errors == 0, route.discontinuities == 0 else { throw Failure("Routing error") }
  }

  /// Takes the PID of the quiet `Tools/CheckRoute` test player and checks
  /// that the mixer reads it on its own bus at the expected level.
  static func verifyMixer(_ arguments: [String]) throws {
    guard let pid = pid_t(arguments.last ?? ""),
      let test = try AudioClient.list().first(where: { $0.pid == pid })
    else { throw Failure("Missing test player") }
    let output = try Output.current()
    guard output.isBuiltInHeadphones else {
      throw Failure("Expected wired output")
    }
    print(
      "Output volume readable: \((try? output.volume()) != nil), mute readable: \((try? output.muted()) != nil)"
    )
    let lock = try SessionLock()
    defer { withExtendedLifetime(lock) {} }
    let route = try Route(
      output: output, settings: AudioEngine.Settings(), groups: [[test.id]], levels: [0.5])
    defer { route.stop() }
    print("ready")
    fflush(nil)
    var high: Float = 0
    for _ in 0..<160 {
      Thread.sleep(forTimeInterval: 0.01)
      high = max(high, route.inputPeak(0))
    }
    print(
      "Input peak \(high), output peak \(route.peak), \(route.frames) frames, \(route.errors) errors, \(route.discontinuities) gaps"
    )
    // The test stimulus peaks near 0.00025. Bus peaks are measured before the bus gain.
    guard high > 0.0002, high < 0.00026, route.errors == 0, route.frames > UInt64(output.rate)
    else { throw Failure("Unexpected mixer input") }
  }

  #if DEBUG
    /// Renders the panel to the PNG path given as the last argument.
    static func snapshot(_ arguments: [String], app: NSApplication) {
      if arguments.contains("--dark") {
        app.appearance = NSAppearance(named: .darkAqua)
      }
      let player = Player()
      player.eq.setBands(
        EQDocument.defaultWiredPreset.bands, select: arguments.contains("--editor") ? 1 : nil)
      player.volume.level = 0.64
      player.volume.canAdjust = true
      let host = NSHostingView(rootView: Panel(model: player).fixedSize())
      let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: .borderless,
        backing: .buffered, defer: false)
      window.contentView = host
      window.backgroundColor = NSColor(srgbRed: 0.7, green: 0.84, blue: 1, alpha: 1)
      window.layoutIfNeeded()
      if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
        host.cacheDisplay(in: host.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(
          to: URL(fileURLWithPath: arguments.last!))
      }
    }
  #endif
}
