import AppKit

/// Where the panel sits below the status item, kept inside the screen.
enum PanelPlacement {
  static let initialHeight: CGFloat = 400
  /// Space between the menu bar and the top of the panel.
  static let gap: CGFloat = 7
  static let screenMargin: CGFloat = 10
  /// Right inset used when the status item's position is unknown.
  static let fallbackRightInset: CGFloat = 15
  /// The panel never starts higher than this below the top of the screen.
  static let maximumMenuBarHeight: CGFloat = 25

  /// `itemFrame` is the status item's window frame, when it is known.
  static func frame(
    size: CGSize, itemFrame: CGRect?, screenFrame: CGRect, visibleFrame: CGRect
  ) -> CGRect {
    let anchor = itemFrame.flatMap { item in
      isOnMenuBar(item, screenFrame: screenFrame, visibleFrame: visibleFrame) ? item : nil
    }
    let x: CGFloat
    let top: CGFloat
    if let anchor {
      let centered = anchor.midX - size.width / 2
      x = min(
        visibleFrame.maxX - size.width - screenMargin,
        max(visibleFrame.minX + screenMargin, centered))
      top = min(screenFrame.maxY - maximumMenuBarHeight, anchor.minY)
    } else {
      x = visibleFrame.maxX - size.width - fallbackRightInset
      top = visibleFrame.maxY
    }
    return CGRect(
      x: x.rounded(), y: top - gap - size.height, width: size.width, height: size.height)
  }

  private static func isOnMenuBar(_ item: CGRect, screenFrame: CGRect, visibleFrame: CGRect) -> Bool
  {
    item.width > 1 && item.minY > visibleFrame.midY && screenFrame.intersects(item)
  }
}
