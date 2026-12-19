import XCTest

@testable import AudioEngine

final class FilterTests: XCTestCase {
  func testFlatSettingsPassAudioUnchanged() throws {
    for rate in [44100.0, 48000, 96000] {
      let input = tone(1234, amplitude: 1, sampleRate: rate)
      XCTAssertEqual(try render(Settings(), input, sampleRate: rate), input)
    }
  }

  func testRenderedResponseMatchesPlan() throws {
    let settings = Settings(
      profile: .zero3,
      bands: [
        Band(.highPass, frequency: 30), Band(.lowPass, frequency: 13500),
        Band(.highShelf, frequency: 4000, gainDB: 2), Band(.peak, frequency: 1200, gainDB: 5, q: 3),
      ])
    for rate in [44100.0, 48000, 96000] {
      let plan = try settings.plan(sampleRate: rate)
      var impulse = [Float](repeating: 0, count: 32768)
      impulse[0] = 0.1
      let result = try render(settings, impulse, sampleRate: rate)
      for frequency in [30.0, 50, 100, 200, 430, 800, 1200, 2200, 3500, 6000, 12000, 16000] {
        var real = 0.0
        var imaginary = 0.0
        for i in 0..<result.count / 2 {
          let phase = 2 * Double.pi * frequency * Double(i) / rate
          real += Double(result[i * 2]) * cos(phase)
          imaginary += Double(result[i * 2]) * sin(phase)
        }
        XCTAssertEqual(
          decibels(hypot(real, imaginary) * 10), plan.responseDB(at: frequency) + plan.preampDB,
          accuracy: 0.01)
      }
    }
  }

  func testBoostAndBalance() throws {
    var settings = Settings()
    settings.boostDB = 6
    settings.balance = 0.5
    let output = try render(settings, tone(441, amplitude: 0.1))
    XCTAssertEqual(output[50], 0.099763, accuracy: 0.00001)
    XCTAssertEqual(output[51], -output[50])
    settings.isMuted = true
    XCTAssertEqual(try render(settings, output).max(), 0)
  }

  func testPreampOffsetsTheCombinedPeak() throws {
    var settings = Settings(bands: [
      Band(.peak, frequency: 1000, gainDB: 5, q: 2), Band(.peak, frequency: 1000, gainDB: 4, q: 3),
    ])
    XCTAssertEqual(try settings.plan(sampleRate: 44100).preampDB, -9, accuracy: 0.0001)
    settings.profile = .zero3
    let full = try settings.plan(sampleRate: 44100)
    let bypassed = try settings.plan(sampleRate: 44100, layers: [])
    XCTAssertEqual(bypassed.preampDB, full.preampDB, "muting layers keeps the headroom")
    XCTAssertTrue(bypassed.isFlat)
    XCTAssertNil(bypassed.limiterCeilingDB)
  }

  func testLayersSelectWhichFiltersPlay() throws {
    let settings = Settings(profile: .chu2, bands: [Band(.peak, frequency: 3000, gainDB: 4, q: 1)])
    let rate = 48000.0
    let full = try settings.plan(sampleRate: rate)
    let personal = try Settings(bands: settings.bands).plan(sampleRate: rate)
    let correction = try settings.plan(sampleRate: rate, layers: .headphoneCorrection)
    let eqOnly = try settings.plan(sampleRate: rate, layers: .personalEQ)
    for frequency in [100.0, 1000, 3000, 8000] {
      XCTAssertEqual(
        eqOnly.responseDB(at: frequency), personal.responseDB(at: frequency), accuracy: 1e-9)
      XCTAssertEqual(
        correction.responseDB(at: frequency) + eqOnly.responseDB(at: frequency),
        full.responseDB(at: frequency), accuracy: 1e-9)
    }
    XCTAssertEqual(correction.preampDB, full.preampDB)
    XCTAssertEqual(eqOnly.leftGain, full.leftGain)
  }

  func testOutOfRangeBandsAreRejected() {
    for band in [
      Band(.peak, frequency: 24001), Band(.peak, frequency: 30, q: 0),
      Band(.peak, frequency: 30, gainDB: .nan), Band(.peak, frequency: -1),
      Band(.peak, frequency: .nan), Band(.peak, frequency: 30, gainDB: 25),
    ] {
      let settings = Settings(bands: [band])
      XCTAssertThrowsError(try settings.plan(sampleRate: 44100))
      XCTAssertThrowsError(try settings.validate())
    }
  }

  func testBandsAboveNyquistAreSkipped() throws {
    let audible = Band(.peak, frequency: 1000, gainDB: 3, q: 1)
    let wide = Settings(bands: [audible, Band(.peak, frequency: 22500, gainDB: 6, q: 1)])
    let reference = Settings(bands: [audible])
    let low = try wide.plan(sampleRate: 44100)
    XCTAssertEqual(low.preampDB, try reference.plan(sampleRate: 44100).preampDB)
    XCTAssertEqual(
      low.responseDB(at: 1000), try reference.plan(sampleRate: 44100).responseDB(at: 1000))
    for rate in [48000.0, 96000] {
      XCTAssertNotEqual(
        try wide.plan(sampleRate: rate).responseDB(at: 15000),
        try reference.plan(sampleRate: rate).responseDB(at: 15000))
    }
  }

  func testUnsupportedSampleRatesExplainTheLimit() {
    for rate in [22050.0, 16000, 768000] {
      XCTAssertThrowsError(try Settings().plan(sampleRate: rate)) { error in
        XCTAssertTrue(error.localizedDescription.contains("kHz"), error.localizedDescription)
      }
    }
    XCTAssertNoThrow(try Settings().plan(sampleRate: 32000))
    XCTAssertNoThrow(try Settings().plan(sampleRate: 384000))
  }

  func testBuiltInProfilesMatchTheirTargets() throws {
    XCTAssertEqual(Profile.builtIns.map(\.id), ["zero3", "chu2", "chu3"])
    let targets: [String: [Double]] = [
      "chu2": [0.13, -1.85, -2.45, 0, 0.53, 0.65],
      "chu3": [1.5, -2.34, -3.41, 0, 1.19, 1.56],
    ]
    for builtIn in Profile.builtIns {
      let settings = Settings(profile: builtIn.profile)
      for rate in [44100.0, 48000, 96000] {
        let plan = try settings.plan(sampleRate: rate)
        XCTAssertEqual(plan.limiterCeilingDB, 0, "only the safety limiter")
        XCTAssertLessThanOrEqual(plan.preampDB, builtIn.profile.preampDB)
        for (frequency, target) in zip(
          [20.0, 100, 200, 500, 1000, 2000], targets[builtIn.id] ?? [])
        {
          XCTAssertEqual(
            plan.responseDB(at: frequency), target, accuracy: 0.55, "\(builtIn.id) at \(frequency)")
        }
        let bypassed = try settings.plan(sampleRate: rate, layers: [])
        XCTAssertEqual(bypassed.leftGain, plan.leftGain)
        XCTAssertEqual(bypassed.responseDB(at: 200), 0)
      }
    }
  }
}
