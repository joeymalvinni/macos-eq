import AVFAudio
import XCTest

@testable import AudioEngine

final class MixerTests: XCTestCase {
  private func stereoBuffer(frames: Int, rate: Double = 48000, interleaved: Bool = false)
    -> AVAudioPCMBuffer
  {
    let format = AVAudioFormat(
      commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 2, interleaved: interleaved)!
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
    buffer.frameLength = AVAudioFrameCount(frames)
    return buffer
  }

  func testBusesAreSummedAndMuteRamps() throws {
    let renderer = try Renderer(sampleRate: 48000, busCount: 3)
    renderer.setGain(0.5, ofBus: 1)
    renderer.setGain(0, ofBus: 2)
    renderer.load(try Settings().plan(sampleRate: 48000))
    let frames = 2048
    let input = AudioBufferList.allocate(maximumBuffers: 6)
    defer { input.unsafeMutablePointer.deallocate() }
    let output = stereoBuffer(frames: frames)
    var samples = [Float](repeating: 0, count: frames * 6)
    let channelLevels: [Float] = [0.125, -0.125, 0.5, 0.25, 1, 1]
    samples.withUnsafeMutableBufferPointer { storage in
      for (channel, level) in channelLevels.enumerated() {
        let start = storage.baseAddress!.advanced(by: frames * channel)
        start.update(repeating: level, count: frames)
        input[channel] = AudioBuffer(
          mNumberChannels: 1, mDataByteSize: UInt32(4 * frames), mData: start)
      }
      XCTAssertTrue(renderer.mix(input.unsafePointer, into: output.mutableAudioBufferList))
      XCTAssertEqual(output.floatChannelData![0][frames - 1], 0.375)
      XCTAssertEqual(output.floatChannelData![1][frames - 1], 0)
      XCTAssertEqual(renderer.inputPeak(ofBus: 1), 0.5)
      renderer.setGain(0, ofBus: 1)
      XCTAssertTrue(renderer.mix(input.unsafePointer, into: output.mutableAudioBufferList))
      let left = output.floatChannelData![0]
      XCTAssertEqual(left[0], 0.375)
      XCTAssertEqual(left[frames - 1], 0.125)
      for i in 1..<frames { XCTAssertLessThan(abs(left[i] - left[i - 1]), 0.0004) }
    }
  }

  func testInterleavedStereoPairs() throws {
    let renderer = try Renderer(sampleRate: 44100, busCount: 2)
    renderer.setGain(0.25, ofBus: 1)
    let frames = 512
    let input = AudioBufferList.allocate(maximumBuffers: 2)
    defer { input.unsafeMutablePointer.deallocate() }
    var samples = [Float](repeating: 0, count: 4 * frames)
    for i in 0..<frames {
      samples[2 * i + 1] = 0.25
      samples[2 * frames + 2 * i] = 0.5
      samples[2 * frames + 2 * i + 1] = 0.75
    }
    let output = stereoBuffer(frames: frames, rate: 44100, interleaved: true)
    samples.withUnsafeMutableBufferPointer { storage in
      for bus in 0..<2 {
        input[bus] = AudioBuffer(
          mNumberChannels: 2, mDataByteSize: UInt32(8 * frames),
          mData: storage.baseAddress!.advanced(by: bus * frames * 2))
      }
      XCTAssertTrue(renderer.mix(input.unsafePointer, into: output.mutableAudioBufferList))
    }
    XCTAssertEqual(output.floatChannelData![0][frames * 2 - 2], 0.125)
    XCTAssertEqual(output.floatChannelData![0][frames * 2 - 1], 0.4375)
  }

  func testMalformedBuffersAreRejected() throws {
    let frames = 256
    let output = stereoBuffer(frames: frames)
    let mixer = try Renderer(sampleRate: 48000, busCount: 2)
    XCTAssertFalse(
      mixer.mix(output.audioBufferList, into: output.mutableAudioBufferList),
      "two channels where the mixer expects four")

    let single = try Renderer(sampleRate: 48000)
    let short = stereoBuffer(frames: frames / 2)
    XCTAssertFalse(single.mix(short.audioBufferList, into: output.mutableAudioBufferList))
    let mono = AVAudioPCMBuffer(
      pcmFormat: AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!,
      frameCapacity: AVAudioFrameCount(frames))!
    mono.frameLength = AVAudioFrameCount(frames)
    XCTAssertFalse(single.mix(mono.audioBufferList, into: output.mutableAudioBufferList))
    XCTAssertEqual(single.stats.frames, 0)
  }
}
