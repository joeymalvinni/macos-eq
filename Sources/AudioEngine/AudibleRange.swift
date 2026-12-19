/// The frequency span the response graph and the spectrum both display.
public enum AudibleRange {
  public static let lowest = 20.0
  public static let highest = 20000.0

  /// Stops just below Nyquist at low sample rates.
  public static func frequencies(at sampleRate: Double) -> ClosedRange<Double> {
    lowest...min(highest, sampleRate / 2 - 1)
  }
}
