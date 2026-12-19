import CoreGraphics
import Foundation

/// Maps frequency and gain to points in the plot area: a log frequency axis
/// and a linear ±`scaleDB` gain axis centered on 0 dB.
struct GraphGeometry {
  /// Margins around the plot. The bottom one holds the frequency labels.
  static let horizontalInset: CGFloat = 9
  static let topInset: CGFloat = 10
  static let bottomInset: CGFloat = 26

  let plot: CGRect
  let frequencies: ClosedRange<Double>
  let scaleDB: Double

  init(size: CGSize, frequencies: ClosedRange<Double>, scaleDB: Double) {
    plot = Self.plotRect(in: size)
    self.frequencies = frequencies
    self.scaleDB = scaleDB
  }

  static func plotRect(in size: CGSize) -> CGRect {
    CGRect(
      x: horizontalInset, y: topInset, width: max(1, size.width - 2 * horizontalInset),
      height: max(1, size.height - topInset - bottomInset))
  }

  private var octaves: Double { log2(frequencies.upperBound / frequencies.lowerBound) }

  func x(frequency: Double) -> CGFloat {
    plot.minX + plot.width * log2(frequency / frequencies.lowerBound) / octaves
  }

  /// The whole-hertz frequency at `x`, within the axis.
  func frequency(x: CGFloat) -> Double {
    frequencies.clamp(frequencies.lowerBound * pow(2, octaves * (x - plot.minX) / plot.width))
      .rounded()
  }

  /// The frequency a fraction of the way along the axis.
  func frequency(atFraction fraction: Double) -> Double {
    frequencies.lowerBound * pow(2, octaves * fraction)
  }

  func y(gainDB: Double) -> CGFloat { plot.midY - gainDB * plot.height / (2 * scaleDB) }

  func gainDB(y: CGFloat) -> Double { (plot.midY - y) * 2 * scaleDB / plot.height }
}
