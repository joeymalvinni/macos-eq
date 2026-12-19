import AppKit
import AudioEngine
import SwiftUI

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
  static let pollInterval: TimeInterval = 0.25
  static let initialShowDelay: TimeInterval = 0.25

  /// Launch arguments used by the login item.
  enum LaunchOption {
    /// Start without showing the panel.
    static let background = "--background"
    /// Start processing right away when wired headphones are connected.
    static let resume = "--resume"
  }

  let model = AppModel()
  private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
  private let panel = StatusPanel(width: Panel.width, height: PanelPlacement.initialHeight)
  private var contentHeight = PanelPlacement.initialHeight
  private var outsideClickMonitor: Any?
  private var pollTimer: Timer?

  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.accessory)
    guard let button = item.button else { return }
    button.target = self
    button.action = #selector(statusItemClicked)
    button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    model.onStatusChange = { [weak self] in self?.updateStatusItem() }
    updateStatusItem()
    setUpPanel()
    startPolling()
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(systemWillSleep), name: NSWorkspace.willSleepNotification,
      object: nil)

    let arguments = CommandLine.arguments
    if arguments.contains(LaunchOption.resume), model.output?.isBuiltInHeadphones == true {
      model.toggleProcessing()
    }
    if !arguments.contains(LaunchOption.background) {
      DispatchQueue.main.asyncAfter(deadline: .now() + Self.initialShowDelay) { self.showPanel() }
    }
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    showPanel()
    return true
  }

  func applicationWillTerminate(_ notification: Notification) { model.stopProcessing() }

  private func setUpPanel() {
    panel.onCancel = { [weak self] in self?.hidePanel() }
    let content = Panel(model: model).fixedSize().onGeometryChange(
      for: CGFloat.self, of: { $0.size.height },
      action: { [weak self] height in self?.contentHeightChanged(to: height) })
    let host = NSHostingView(rootView: content)
    contentHeight = host.fittingSize.height
    panel.contentView = host
  }

  /// Keeps the panel's top edge under the menu bar as its content grows or shrinks.
  private func contentHeightChanged(to height: CGFloat) {
    guard height > 0, contentHeight != height else { return }
    contentHeight = height
    DispatchQueue.main.async { self.positionPanel() }
  }

  private func startPolling() {
    let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.model.poll() }
    }
    RunLoop.main.add(timer, forMode: .common)
    pollTimer = timer
  }

  @objc private func systemWillSleep() {
    guard model.isProcessing else { return }
    model.stopProcessing()
    model.warning = "Processing paused for sleep."
  }

  private func updateStatusItem() {
    item.button?.image = model.menuBarIcon.image()
    item.button?.alphaValue = model.isProcessing ? 1 : 0.62
    item.button?.toolTip = model.isProcessing ? "Volume Control · On" : "Volume Control · Off"
  }

  private func positionPanel() {
    guard let window = item.button?.window, let screen = window.screen ?? NSScreen.main else {
      return
    }
    let frame = PanelPlacement.frame(
      size: CGSize(width: Panel.width, height: contentHeight), itemFrame: window.frame,
      screenFrame: screen.frame, visibleFrame: screen.visibleFrame)
    panel.setFrame(frame, display: true)
    panel.invalidateShadow()
  }

  private func showPanel() {
    model.isPanelVisible = true
    model.poll()
    positionPanel()
    NSApp.activate(ignoringOtherApps: true)
    panel.makeKeyAndOrderFront(nil)
    if outsideClickMonitor == nil {
      outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
        matching: [.leftMouseDown, .rightMouseDown]
      ) { [weak self] _ in self?.hidePanel() }
    }
  }

  private func hidePanel() {
    panel.makeFirstResponder(nil)
    panel.orderOut(nil)
    model.isPanelVisible = false
    model.eq.selectedIndex = nil
    model.eq.save()
    if let outsideClickMonitor {
      NSEvent.removeMonitor(outsideClickMonitor)
      self.outsideClickMonitor = nil
    }
  }

  @objc private func statusItemClicked() {
    let event = NSApp.currentEvent
    if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
      showQuickMenu()
    } else if panel.isVisible {
      hidePanel()
    } else {
      showPanel()
    }
  }

  /// Shows the menu once. A permanent `item.menu` would also capture left clicks.
  private func showQuickMenu() {
    hidePanel()
    item.menu = model.quickMenu { [weak self] in
      self?.model.showsMixer = true
      self?.showPanel()
    }
    item.button?.performClick(nil)
    item.menu = nil
  }
}

@main enum VolumeControlApp {
  @MainActor static func main() {
    let app = NSApplication.shared
    if Diagnostics.run(CommandLine.arguments, app: app) { return }
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
  }
}
