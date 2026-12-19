import DSP
import Foundation

// Stereo BS.1770 integrated loudness. The rate-dependent K-weighting parameters
// reproduce the ITU 48 kHz coefficients (see the independent references in AUDIO.md).
enum Loudness {
  private struct Stage {
    let b0, b1, b2, a1, a2: Double
    var z1 = 0.0, z2 = 0.0
    mutating func run(_ x: Double) -> Double {
      let y = x * b0 + z1
      z1 = x * b1 - y * a1 + z2
      z2 = x * b2 - y * a2
      return y
    }
  }

  static func integrated(_ stereo: ArraySlice<Float>, rate: Double) throws -> Double {
    let k = tan(.pi * 1681.974450955533 / rate)
    let q = 0.7071752369554196
    let h = pow(10.0, 3.999843853973347 / 20)
    let b = pow(h, 0.4996667741545416)
    let a = 1 + k / q + k * k
    let shelf = Stage(
      b0: (h + b * k / q + k * k) / a, b1: 2 * (k * k - h) / a, b2: (h - b * k / q + k * k) / a,
      a1: 2 * (k * k - 1) / a, a2: (1 - k / q + k * k) / a)
    let t = tan(.pi * 38.13547087602444 / rate)
    let r = 0.5003270373238773
    let d = 1 + t / r + t * t
    let highPass = Stage(b0: 1, b1: -2, b2: 1, a1: 2 * (t * t - 1) / d, a2: (1 - t / r + t * t) / d)
    var l = shelf
    var right = shelf
    var lp = highPass
    var rp = highPass
    let hop = Int((rate / 10).rounded())
    guard stereo.count >= hop * 8 else { throw Failure("Loudness matching needs at least 400 ms") }
    var blocks = [Double]()
    var history = [Double](repeating: 0, count: 4)
    var i = stereo.startIndex
    for n in 0..<(stereo.count / (2 * hop)) {
      var energy = 0.0
      for _ in 0..<hop {
        let x = lp.run(l.run(Double(stereo[i])))
        let y = rp.run(right.run(Double(stereo[i + 1])))
        energy += x * x + y * y
        i += 2
      }
      history[n % 4] = energy
      if n >= 3 { blocks.append(history.reduce(0, +) / Double(4 * hop)) }
    }
    let floor = pow(10.0, (-70 + 0.691) / 10)
    let absolute = blocks.filter { $0 > floor }
    guard !absolute.isEmpty else { throw Failure("No passage above the loudness gate") }
    let relative = absolute.reduce(0, +) / Double(absolute.count) * 0.1
    let gated = absolute.filter { $0 > relative }
    guard !gated.isEmpty else { throw Failure("Invalid loudness measurement") }
    return -0.691 + 10 * log10(gated.reduce(0, +) / Double(gated.count))
  }
}

extension Settings {
  /// Offline comparison of the same passage. Measure before dynamics and
  /// attenuate the louder chain only. Playback protection stays enabled on boost.
  public func matched(to other: Settings, stereo: [Float], rate: Double) throws -> (
    Settings, Settings
  ) {
    guard stereo.count.isMultiple(of: 2), stereo.count >= 2, stereo.count <= 24_000_000,
      stereo.allSatisfy({ $0.isFinite })
    else { throw Failure("Invalid stereo passage") }
    func measure(_ settings: Settings) throws -> Double {
      let plan = try settings.plan(rate: rate)
      let engine = engineCreate(rate)!
      defer { engineDelete(engine) }
      guard
        configureEngine(engine, plan.sections, Int32(plan.sections.count), plan.left, plan.right, 0)
      else { throw Failure("Unable to prepare comparison") }
      let offset = 2 * Int(latencyFrames(engine))
      let source = stereo + Array(repeating: Float.zero, count: offset)
      var output = source
      renderStereo(engine, source, &output, Int32(source.count / 2))
      return try Loudness.integrated(output.dropFirst(offset), rate: rate)
    }
    var a = self
    var b = other
    let difference = try measure(a) - measure(b)
    a.trim -= max(0, difference)
    b.trim += min(0, difference)
    guard min(a.trim, b.trim) >= -24 else { throw Failure("Match exceeds trim range") }
    return (a, b)
  }
}
