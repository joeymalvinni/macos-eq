import AVFAudio
import DSP
import XCTest

@testable import AudioEngine

extension AudioTests {
  func testMixerCombinesStereoAndRampsMute() throws {
    let e = engineCreate(48000)!
    defer { engineDelete(e) }
    XCTAssertTrue(setBusCount(e, 3))
    XCTAssertTrue(setBusGain(e, 1, 0.5))
    XCTAssertTrue(setBusGain(e, 2, 0))
    XCTAssertFalse(setBusGain(e, 3, 1))
    XCTAssertFalse(setBusGain(e, 1, .nan))
    try Settings().plan(rate: 48000).apply(e)
    let n = 2048
    func buffer() -> AVAudioPCMBuffer {
      let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
      let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(n))!
      b.frameLength = UInt32(n)
      return b
    }
    let input = AudioBufferList.allocate(maximumBuffers: 6)
    let output = buffer()
    defer { input.unsafeMutablePointer.deallocate() }
    var data = [Float](repeating: 0, count: n * 6)
    let channels: [Float] = [0.125, -0.125, 0.5, 0.25, 1, 1]
    data.withUnsafeMutableBufferPointer { samples in
      for (i, x) in channels.enumerated() {
        let start = samples.baseAddress!.advanced(by: n * i)
        start.update(repeating: x, count: n)
        input[i] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(4 * n), mData: start)
      }
      XCTAssertTrue(mixBuffers(e, input.unsafePointer, output.mutableAudioBufferList))
      XCTAssertEqual(output.floatChannelData![0][n - 1], 0.375)
      XCTAssertEqual(output.floatChannelData![1][n - 1], 0)
      XCTAssertEqual(busPeak(e, 1), 0.5)
      XCTAssertFalse(setBusCount(e, 1))
      XCTAssertTrue(setBusGain(e, 1, 0))
      XCTAssertTrue(mixBuffers(e, input.unsafePointer, output.mutableAudioBufferList))
      let left = output.floatChannelData![0]
      XCTAssertEqual(left[0], 0.375)
      XCTAssertEqual(left[n - 1], 0.125)
      for i in 1..<n { XCTAssertLessThan(abs(left[i] - left[i - 1]), 0.0004) }
    }
    XCTAssertFalse(mixBuffers(e, output.audioBufferList, output.mutableAudioBufferList))
  }
  func testMixerInterleavedStereoPairs() throws {
    let e = engineCreate(44100)!
    defer { engineDelete(e) }
    XCTAssertTrue(setBusCount(e, 2))
    XCTAssertTrue(setBusGain(e, 1, 0.25))
    let n = 512
    let input = AudioBufferList.allocate(maximumBuffers: 2)
    defer { input.unsafeMutablePointer.deallocate() }
    var data = [Float](repeating: 0, count: 4 * n)
    let output = AVAudioPCMBuffer(
      pcmFormat: AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: 44100, channels: 2, interleaved: true)!,
      frameCapacity: UInt32(n))!
    output.frameLength = UInt32(n)
    for i in 0..<n {
      data[2 * i + 1] = 0.25
      data[2 * n + 2 * i] = 0.5
      data[2 * n + 2 * i + 1] = 0.75
    }
    data.withUnsafeMutableBufferPointer { samples in
      for i in 0..<2 {
        input[i] = AudioBuffer(
          mNumberChannels: 2, mDataByteSize: UInt32(8 * n),
          mData: samples.baseAddress!.advanced(by: i * n * 2))
      }
      XCTAssertTrue(mixBuffers(e, input.unsafePointer, output.mutableAudioBufferList))
    }
    XCTAssertEqual(output.floatChannelData![0][n * 2 - 2], 0.125)
    XCTAssertEqual(output.floatChannelData![0][n * 2 - 1], 0.4375)
  }
}
