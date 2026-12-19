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
    player.eq.selected = nil
    player.eq.save()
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
    if Diagnostics.run(CommandLine.arguments, app: app) { return }
    let delegate = Delegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
  }
}
