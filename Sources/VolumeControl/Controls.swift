import SwiftUI

/// A plain SF Symbol button with a tooltip and accessibility label.
struct IconButton: View {
  let systemName: String
  let label: String
  var size: CGFloat = 15
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Image(systemName: systemName).font(.system(size: size, weight: .medium))
        .frame(width: 26, height: 28).contentShape(Rectangle())
    }.buttonStyle(.plain).help(label).accessibilityLabel(label)
  }
}

/// A numeric text field that commits on Return or focus loss, clamps to
/// `range` and reverts on Escape or invalid input.
struct NumberEntry: View {
  let number: Double
  let range: ClosedRange<Double>
  let label: String
  let width: CGFloat
  let apply: (Double) -> Void
  @State private var draft = ""
  @FocusState private var focused: Bool

  var body: some View {
    TextField(label, text: $draft)
      .textFieldStyle(.plain).multilineTextAlignment(.trailing).monospacedDigit()
      .focused($focused).frame(width: width, height: 25)
      .background(
        focused ? Color.white.opacity(0.3) : .clear, in: RoundedRectangle(cornerRadius: 6)
      )
      .onAppear { reset() }
      .onChange(of: number) { if !focused { reset() } }
      .onSubmit { focused = false }
      .onChange(of: focused) { if !focused { commit() } }
      .onExitCommand {
        reset()
        focused = false
      }
      .accessibilityLabel(label)
  }

  private func reset() {
    draft = number.formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
  }

  private func commit() {
    if let value = Double(draft.replacingOccurrences(of: ",", with: ".")), value.isFinite {
      apply(range.clamp(value))
    }
    reset()
  }
}

/// A small on/off pill used for the EQ and IEM comparison toggles.
struct LayerToggle: View {
  let name: String
  let enabled: Bool
  let available: Bool
  let action: () -> Void

  var body: some View {
    let checked = enabled && available
    Button(action: action) {
      Text(name).font(.system(size: 11, weight: .semibold))
        .foregroundStyle(checked ? Color.white : Color.primary)
        .frame(width: 39, height: 23)
        .background(
          checked ? Palette.action : Color.primary.opacity(0.035),
          in: RoundedRectangle(cornerRadius: 7)
        )
        .overlay(
          RoundedRectangle(cornerRadius: 7).stroke(
            Color.primary.opacity(checked ? 0 : 0.42), lineWidth: 0.9)
        )
        .contentShape(Rectangle())
    }.buttonStyle(.plain).disabled(!available)
      .accessibilityLabel(name).accessibilityValue(checked ? "On" : "Off")
  }
}
