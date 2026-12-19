/// Parser for AutoEq "ParametricEQ.txt" files.
public enum AutoEQ {
  private static let kinds: [String: Band.Kind] = [
    "PK": .peak, "LS": .lowShelf, "LSC": .lowShelf, "HS": .highShelf, "HSC": .highShelf,
    "LP": .lowPass, "LPQ": .lowPass, "HP": .highPass, "HPQ": .highPass,
  ]

  public static func profile(named name: String, from text: String) throws -> Profile {
    var preamp: Double?
    var bands: [Band] = []
    for line in text.split(whereSeparator: \.isNewline) {
      let tokens = line.uppercased().split(whereSeparator: \.isWhitespace).map(String.init)
      guard let first = tokens.first, !first.hasPrefix("#") else { continue }
      let unsupported = AudioError("Unsupported AutoEq line: \(line)")
      if first == "PREAMP:" {
        guard preamp == nil, let value = parsePreamp(tokens) else { throw unsupported }
        preamp = value
      } else {
        guard let band = parseFilter(tokens) else { throw unsupported }
        try band.validate()
        bands.append(band)
      }
    }
    guard (1...Settings.maximumBands).contains(bands.count) else {
      throw AudioError("Expected 1 to \(Settings.maximumBands) filters, found \(bands.count)")
    }
    return Profile(name: name, source: "AutoEq", preampDB: preamp ?? 0, bands: bands)
  }

  /// `Preamp: -6.2 dB`
  private static func parsePreamp(_ tokens: [String]) -> Double? {
    guard tokens.count == 3, tokens[2] == "DB", let value = Double(tokens[1]),
      Settings.preampRange.contains(value)
    else { return nil }
    return value
  }

  /// `Filter 1: ON PK Fc 105 Hz Gain -2.3 dB Q 0.70`
  private static func parseFilter(_ tokens: [String]) -> Band? {
    guard tokens.count >= 7, tokens[0] == "FILTER", tokens[1].hasSuffix(":"),
      Int(tokens[1].dropLast()) != nil, let isEnabled = ["ON": true, "OFF": false][tokens[2]],
      let kind = kinds[tokens[3]], tokens[4] == "FC", let frequency = Double(tokens[5]),
      tokens[6] == "HZ"
    else { return nil }

    var rest = tokens.dropFirst(7)
    var gain: Double?
    var q: Double?
    if rest.first == "GAIN" {
      let field = Array(rest.prefix(3))
      guard field.count == 3, let value = Double(field[1]), field[2] == "DB" else { return nil }
      gain = value
      rest = rest.dropFirst(3)
    }
    if rest.first == "Q" {
      guard rest.count == 2, let value = Double(rest.last!) else { return nil }
      q = value
      rest = rest.dropFirst(2)
    }
    guard rest.isEmpty, kind.hasGain == (gain != nil), kind != .peak || q != nil else {
      return nil
    }
    return Band(
      kind, frequency: frequency, gainDB: gain ?? 0, q: q ?? Band.butterworthQ,
      isEnabled: isEnabled)
  }
}
