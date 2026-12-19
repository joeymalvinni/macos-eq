import AppKit
import AudioEngine
import SwiftUI

final class GlassWindow: NSPanel {
  override var canBecomeKey: Bool { true }
  override func cancelOperation(_ sender: Any?) { (delegate as? Delegate)?.hide() }
}

/// Where the panel sits relative to the status item and the screen edges.
private enum PanelPlacement {
  static let initialHeight: CGFloat = 400
  /// Space between the menu bar and the top of the panel.
  static let gap: CGFloat = 7
  static let screenMargin: CGFloat = 10
  /// Right inset used when the status item's position is unknown.
  static let fallbackRightInset: CGFloat = 15
  /// The panel never starts higher than this below the top of the screen.
  static let maxMenuBarHeight: CGFloat = 25
}

@MainActor final class Delegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
  let player = Player()
  let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
  let panel = GlassWindow(
    contentRect: NSRect(x: 0, y: 0, width: Panel.width, height: PanelPlacement.initialHeight),
    styleMask: [.borderless, .fullSizeContentView], backing: .buffered, defer: false)
  private var contentHeight = PanelPlacement.initialHeight
  private var monitor: Any?
  private var timer: Timer?
  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.accessory)
    guard let button = item.button else { return }
    button.target = self
    button.action = #selector(clicked)
    button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    player.onStateChange = { [weak self] in self?.refreshIcon() }
    refreshIcon()
    panel.delegate = self
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.isReleasedWhenClosed = false
    panel.level = .popUpMenu
    panel.hidesOnDeactivate = false
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    let view = Panel(model: player).fixedSize().onGeometryChange(
      for: CGFloat.self, of: { $0.size.height }
    ) { [weak self] h in
      guard let self, h > 0, self.contentHeight != h else { return }
      self.contentHeight = h
      DispatchQueue.main.async { self.position() }
    }
    let host = NSHostingView(rootView: view)
    contentHeight = host.fittingSize.height
    panel.contentView = host
    let poll = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.player.poll() }
    }
    RunLoop.main.add(poll, forMode: .common)
    timer = poll
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(sleeping), name: NSWorkspace.willSleepNotification, object: nil)
    if CommandLine.arguments.contains("--resume"), player.output?.isBuiltInHeadphones == true {
      player.toggle()
    }
    if !CommandLine.arguments.contains("--background") {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.show() }
    }
  }
  @objc func sleeping() {
    if player.active {
      player.stop()
      player.warning = "Processing paused for sleep."
    }
  }
  func refreshIcon() {
    item.button?.image = player.menuBarIcon.image()
    item.button?.alphaValue = player.active ? 1 : 0.62
    item.button?.toolTip = player.active ? "Volume Control · On" : "Volume Control · Off"
  }
  func position() {
    guard let window = item.button?.window, let screen = window.screen ?? NSScreen.main else {
      return
    }
    typealias P = PanelPlacement
    let frame = screen.visibleFrame
    let width = Panel.width
    // The status item's window is usable when it is on this screen's menu bar.
    let anchored =
      window.frame.width > 1 && window.frame.minY > frame.midY
      && screen.frame.intersects(window.frame)
    let x =
      anchored
      ? min(
        frame.maxX - width - P.screenMargin,
        max(frame.minX + P.screenMargin, window.frame.midX - width / 2))
      : frame.maxX - width - P.fallbackRightInset
    let top =
      anchored ? min(screen.frame.maxY - P.maxMenuBarHeight, window.frame.minY) : frame.maxY
    let y = top - P.gap
    panel.setFrame(
      NSRect(x: x.rounded(), y: y - contentHeight, width: width, height: contentHeight),
      display: true)
    panel.invalidateShadow()
  }
  func show() {
    player.visible = true
    player.poll()
    position()
    NSApp.activate(ignoringOtherApps: true)
    panel.makeKeyAndOrderFront(nil)
    if monitor == nil {
      monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) {
        [weak self] _ in self?.hide()
      }
    }
  }
  func hide() {
    panel.makeFirstResponder(nil)
    panel.orderOut(nil)
    player.visible = false
    player.selected = nil
    player.persist()
    if let monitor {
      NSEvent.removeMonitor(monitor)
      self.monitor = nil
    }
  }
  @objc func clicked() {
    if NSApp.currentEvent?.type == .rightMouseUp
      || NSApp.currentEvent?.modifierFlags.contains(.control) == true
    {
      hide()
      item.menu = player.quickMenu { [weak self] in
        self?.player.mixer = true
        self?.show()
      }
      item.button?.performClick(nil)
      item.menu = nil
    } else if panel.isVisible {
      hide()
    } else {
      show()
    }
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    show()
    return true
  }
  func applicationWillTerminate(_ notification: Notification) { player.stop() }
}

@main enum VolumeControlApp {
  @MainActor static func main() {
    let app = NSApplication.shared
    #if DEBUG
      if CommandLine.arguments.contains("--snapshot") {
        if CommandLine.arguments.contains("--dark") {
          app.appearance = NSAppearance(named: .darkAqua)
        }
        let player = Player()
        player.setBands(
          Player.defaultWiredPreset.bands,
          select: CommandLine.arguments.contains("--editor") ? 1 : nil)
        player.volume = 0.64
        player.canAdjust = true
        let host = NSHostingView(rootView: Panel(model: player).fixedSize())
        let win = NSWindow(
          contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: .borderless,
          backing: .buffered, defer: false)
        win.contentView = host
        win.backgroundColor = NSColor(srgbRed: 0.7, green: 0.84, blue: 1, alpha: 1)
        win.layoutIfNeeded()
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
          host.cacheDisplay(in: host.bounds, to: rep)
          try! rep.representation(using: .png, properties: [:])!.write(
            to: URL(fileURLWithPath: CommandLine.arguments.last!))
        }
        return
      }
    #endif
    if CommandLine.arguments.contains("--check-mixer")
      || CommandLine.arguments.contains("--check-response")
    {
      do {
        if CommandLine.arguments.contains("--check-response") {
          try verifyResponse()
        } else {
          try verifyMixer()
        }
      } catch {
        print("Check failed: \(error)")
        exit(1)
      }
      return
    }
    let delegate = Delegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
  }
  // Tools/CheckRoute --tone plays an 80 Hz, −80 dBFS sine. Only that PID is tapped.
  @MainActor static func verifyResponse() throws {
    guard let pid = pid_t(CommandLine.arguments.last ?? ""),
      let source = try AudioClient.list().first(where: { $0.pid == pid })
    else { throw Failure("Missing tone player") }
    let player = Player()
    guard let output = player.output, output.isBuiltInHeadphones else {
      throw Failure("Expected wired output")
    }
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
      guard let plan = player.curve, player.warning == nil, route.submit(plan) else {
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
    player.compare(eq: false)
    try check("IEM only")
    player.compare(eq: true, iem: false)
    try check("EQ only")
    player.compare(eq: false)
    try check("Bypass both")
    for choice in Player.headphones where choice.profile != nil {
      player.setProfile(choice.profile)
      try check(choice.title)
    }
    print("\(route.frames) frames, \(route.errors) errors, \(route.discontinuities) gaps")
    guard route.errors == 0, route.discontinuities == 0 else { throw Failure("Routing error") }
  }
  // Diagnostic accepts the PID of the quiet Tools/CheckRoute test player.
  @MainActor static func verifyMixer() throws {
    guard let pid = pid_t(CommandLine.arguments.last ?? ""),
      let test = try AudioClient.list().first(where: { $0.pid == pid })
    else { throw Failure("Missing test player") }
    let output = try Output.current()
    guard output.isBuiltInHeadphones else {
      throw Failure("Expected wired output")
    }
    print(
      "Output volume readable: \((try? output.volume()) != nil), mute readable: \((try? output.muted()) != nil)"
    )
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
    guard high > 0.0002, high < 0.00026, route.errors == 0, route.frames > UInt64(output.rate)
    else { throw Failure("Unexpected mixer input") }
  }
}
