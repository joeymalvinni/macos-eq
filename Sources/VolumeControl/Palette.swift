import AppKit
import SwiftUI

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
}
