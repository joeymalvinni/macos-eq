extension Double {
  /// Rounds to a number of decimal places, as shown in the editor.
  func rounded(toPlaces places: Int) -> Double {
    let scale = (0..<places).reduce(1.0) { value, _ in value * 10 }
    return (self * scale).rounded() / scale
  }
}
