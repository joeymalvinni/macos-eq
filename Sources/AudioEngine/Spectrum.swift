import Accelerate
import DSP
import Foundation

/// The display reads the renderer's output on the UI thread. No FFT work in the callback.
final class Spectrum {
  static let count = 97
  private let setup: FFTSetup
  private let exponent: vDSP_Length
  private let size: Int
  private let window: [Float]
  private let bins: [Double]
  private var real: [Float], imaginary: [Float], power: [Float]
  private var envelope = [Float](repeating: 0, count: count)

  init?(rate: Double) {
    let logSize = vDSP_Length(min(15, max(12, (log2(rate / 12)).rounded(.up))))
    guard let fft = vDSP_create_fftsetup(logSize, FFTRadix(kFFTRadix2)) else { return nil }
    setup = fft
    exponent = logSize
    let n = 1 << logSize
    size = n
    real = [Float](repeating: 0, count: n)
    imaginary = real
    power = real
    window = vDSP.window(
      ofType: Float.self, usingSequence: .hanningDenormalized, count: n, isHalfWindow: false)
    let ratio = min(20000, rate / 2 - 1) / 20
    bins = (0..<Self.count).map { i in
      20 * pow(ratio, Double(i) / Double(Self.count - 1)) * Double(n) / rate
    }
  }

  deinit { vDSP_destroy_fftsetup(setup) }

  func read(_ engine: OpaquePointer) -> [Float] {
    guard readSpectrumWindow(engine, &real, &imaginary, Int32(size)) else { return [] }
    // Pack L and R as real and imaginary input. Combine mirrored bin powers
    // instead of summing channels, so opposite-phase signals remain visible.
    real.withUnsafeMutableBufferPointer { l in
      imaginary.withUnsafeMutableBufferPointer { r in
        vDSP_vmul(l.baseAddress!, 1, window, 1, l.baseAddress!, 1, vDSP_Length(size))
        vDSP_vmul(r.baseAddress!, 1, window, 1, r.baseAddress!, 1, vDSP_Length(size))
        var split = DSPSplitComplex(realp: l.baseAddress!, imagp: r.baseAddress!)
        vDSP_fft_zip(setup, &split, 1, exponent, FFTDirection(FFT_FORWARD))
        vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(size))
      }
    }
    let scale = 4 / Float(size * size)
    for k in 1..<(size / 2) {
      power[k] = (power[k] + power[size - k]) * scale
    }
    for i in bins.indices {
      let center = bins[i]
      let lower = i == 0 ? center : (bins[i - 1] + center) / 2
      let upper = i == bins.count - 1 ? center : (bins[i + 1] + center) / 2
      let a = max(1, Int(lower.rounded(.up)))
      let b = min(size / 2 - 1, Int(upper))
      var value: Float = 0
      if a <= b {
        for k in a...b { value += power[k] }
      } else {
        let k = min(size / 2 - 2, max(1, Int(center)))
        value = power[k] + Float(center - Double(k)) * (power[k + 1] - power[k])
      }
      let level = min(1, max(0, 1 + 10 * log10(max(value, 1e-12)) / 84))
      let speed: Float = level > envelope[i] ? 0.68 : 0.16
      envelope[i] += speed * (level - envelope[i])
      if envelope[i] < 0.002 { envelope[i] = 0 }
    }
    return envelope
  }
}
