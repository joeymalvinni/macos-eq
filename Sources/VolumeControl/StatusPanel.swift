import AppKit

/// The borderless panel that drops down from the status item.
final class StatusPanel: NSPanel {
  /// Called when the user presses Escape.
  var onCancel: (() -> Void)?

  init(width: CGFloat, height: CGFloat) {
    super.init(
      contentRect: NSRect(x: 0, y: 0, width: width, height: height),
      styleMask: [.borderless, .fullSizeContentView], backing: .buffered, defer: false)
    isOpaque = false
    backgroundColor = .clear
    hasShadow = true
    isReleasedWhenClosed = false
    level = .popUpMenu
    hidesOnDeactivate = false
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
  }

  override var canBecomeKey: Bool { true }
  override func cancelOperation(_ sender: Any?) { onCancel?() }
}
