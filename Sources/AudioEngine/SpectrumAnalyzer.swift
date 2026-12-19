import Accelerate
import DSP
import Foundation

/// Turns the renderer's latest output into smoothed, log-spaced display levels
/// from 0 to 1. Runs on the UI thread, so the render callback does no FFT work.
final class SpectrumAnalyzer {
  static let bandCount = 97
  /// Levels span this many decibels below full scale.
  private static let dynamicRangeDB: Float = 84
  /// The FFT window covers at least this long, for low-frequency resolution.
  private static let minimumWindowSeconds = 1.0 / 12
  private static let minimumFFTExponent = 12
  private static let maximumFFTExponent = Int(log2(Double(DSPMaxSpectrumFrames)))
  private static let attack: Float = 0.68
  private static let release: Float = 0.16
  private static let silenceLevel: Float = 0.002

  private let setup: FFTSetup
  private let exponent: vDSP_Length
  private let size: Int
  private let window: [Float]
  /// Fractional FFT bin of each display band center.
  private let bandBins: [Double]
  private var left: [Float]
  private var right: [Float]
  private var power: [Float]
  private var levels = [Float](repeating: 0, count: bandCount)

  init?(sampleRate: Double) {
    let wanted = Int(log2(sampleRate * Self.minimumWindowSeconds).rounded(.up))
    let exponent = (Self.minimumFFTExponent...Self.maximumFFTExponent).clamp(wanted)
    guard let setup = vDSP_create_fftsetup(vDSP_Length(exponent), FFTRadix(kFFTRadix2)) else {
      return nil
    }
    self.setup = setup
    self.exponent = vDSP_Length(exponent)
    size = 1 << exponent
    left = [Float](repeating: 0, count: size)
    right = left
    power = left
    window = vDSP.window(
      ofType: Float.self, usingSequence: .hanningDenormalized, count: size, isHalfWindow: false)
    let range = AudibleRange.frequencies(at: sampleRate)
    let ratio = range.upperBound / range.lowerBound
    let binsPerHertz = Double(size) / sampleRate
    bandBins = (0..<Self.bandCount).map { i in
      range.lowerBound * pow(ratio, Double(i) / Double(Self.bandCount - 1)) * binsPerHertz
    }
  }

  deinit { vDSP_destroy_fftsetup(setup) }

  /// Returns the updated levels, or an empty array until the renderer has a
  /// full window of new audio.
  func levels(from renderer: Renderer) -> [Float] {
    guard renderer.readSpectrum(left: &left, right: &right) else { return [] }
    computePower()
    for band in bandBins.indices {
      let target = Self.displayLevel(power: bandPower(band))
      let speed = target > levels[band] ? Self.attack : Self.release
      levels[band] += speed * (target - levels[band])
      if levels[band] < Self.silenceLevel { levels[band] = 0 }
    }
    return levels
  }

  /// Packs left and right as the real and imaginary FFT input, then combines
  /// mirrored bins instead of summing channels, so out-of-phase signals stay visible.
  private func computePower() {
    left.withUnsafeMutableBufferPointer { l in
      right.withUnsafeMutableBufferPointer { r in
        vDSP_vmul(l.baseAddress!, 1, window, 1, l.baseAddress!, 1, vDSP_Length(size))
        vDSP_vmul(r.baseAddress!, 1, window, 1, r.baseAddress!, 1, vDSP_Length(size))
        var split = DSPSplitComplex(realp: l.baseAddress!, imagp: r.baseAddress!)
        vDSP_fft_zip(setup, &split, 1, exponent, FFTDirection(FFT_FORWARD))
        vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(size))
      }
    }
    let scale = 4 / Float(size * size)
    for bin in 1..<(size / 2) {
      power[bin] = (power[bin] + power[size - bin]) * scale
    }
  }

  /// Sums the bins between neighboring band centers, or interpolates when a
  /// band is narrower than one bin.
  private func bandPower(_ band: Int) -> Float {
    let center = bandBins[band]
    let lower = band == 0 ? center : (bandBins[band - 1] + center) / 2
    let upper = band == bandBins.count - 1 ? center : (bandBins[band + 1] + center) / 2
    let first = max(1, Int(lower.rounded(.up)))
    let last = min(size / 2 - 1, Int(upper))
    if first <= last {
      return power[first...last].reduce(0, +)
    }
    let bin = (1...(size / 2 - 2)).clamp(Int(center))
    return power[bin] + Float(center - Double(bin)) * (power[bin + 1] - power[bin])
  }

  private static func displayLevel(power: Float) -> Float {
    (0...1).clamp(1 + 10 * log10(max(power, 1e-12)) / dynamicRangeDB)
  }
}
