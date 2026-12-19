import AppKit
import SwiftUI

extension ClosedRange {
  func clamp(_ value: Bound) -> Bound { Swift.min(Swift.max(value, lowerBound), upperBound) }
}

enum Palette {
  static let action = Color(red: 0, green: 0.48, blue: 1)
  static func accent(_ scheme: ColorScheme) -> Color {
    scheme == .dark ? Color(red: 0.39, green: 0.75, blue: 1) : action
  }
  static func surface(_ scheme: ColorScheme) -> Color {
    scheme == .dark
      ? Color(white: 0.13)
      : Color(red: 0.98, green: 0.987, blue: 1)
  }
  /// Response curve colors. The stroke blends from `curveStart` to `curveEnd`.
  static func curveStart(dark: Bool) -> NSColor {
    dark
      ? NSColor(srgbRed: 0.34, green: 0.75, blue: 1, alpha: 1)
      : NSColor(srgbRed: 0, green: 0.48, blue: 1, alpha: 1)
  }
  static func curveEnd(dark: Bool) -> NSColor {
    dark
      ? NSColor(srgbRed: 0.64, green: 0.65, blue: 1, alpha: 1)
      : NSColor(srgbRed: 0.37, green: 0.33, blue: 1, alpha: 1)
  }
}
