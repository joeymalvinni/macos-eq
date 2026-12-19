// Standalone integration check. Compile with the embedded audio usage description (see docs/audio.md).
import AVFoundation
import CoreAudio
import Foundation

struct Problem: Error {
  let detail: String
  init(_ message: String) { detail = message }
}
func check(_ status: OSStatus) throws { if status != 0 { throw Problem("Core Audio \(status)") } }
func read<T>(
  _ device: AudioObjectID, _ key: UInt32, _ initial: T,
  scope: UInt32 = kAudioObjectPropertyScopeGlobal
) throws -> T {
  var address = AudioObjectPropertyAddress(mSelector: key, mScope: scope, mElement: 0)
  var value = initial
  var size = UInt32(MemoryLayout<T>.size)
  try withUnsafeMutablePointer(to: &value) {
    try check(AudioObjectGetPropertyData(device, &address, 0, nil, &size, $0))
  }
  return value
}
func uid(_ device: AudioObjectID, _ key: UInt32) throws -> String {
  guard let value = try read(device, key, nil as Unmanaged<CFString>?) else {
    throw Problem("Missing UID")
  }
  return value.takeRetainedValue() as String
}
let system = AudioObjectID(kAudioObjectSystemObject)
func output() throws -> AudioObjectID {
  try read(system, kAudioHardwarePropertyDefaultOutputDevice, UInt32(0))
}
// Independent, reproducible low-level stimulus for each channel.
func stimulus(_ count: Int) -> [Float] {
  var state: UInt32 = 42
  return (0..<count).map { _ in
    state = 1_664_525 &* state &+ 1_013_904_223
    return Float(Int32(bitPattern: state)) / Float(Int32.max) * 0.00025
  }
}
func play(_ rate: Double, tone: Bool) throws {
  let engine = AVAudioEngine()
  let player = AVAudioPlayerNode()
  let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
  let n = Int(rate) * 2
  let data: [Float]
  if tone {
    data = (0..<(2 * n)).map { Float(0.0001 * sin(2 * Double.pi * 80 * Double($0 / 2) / rate)) }
  } else {
    data = stimulus(2 * n)
  }
  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(n))!
  buffer.frameLength = UInt32(n)
  for i in 0..<n { for c in 0..<2 { buffer.floatChannelData![c][i] = data[2 * i + c] } }
  engine.attach(player)
  engine.connect(player, to: engine.mainMixerNode, format: format)
  try engine.start()
  if tone {
    player.scheduleBuffer(buffer, at: nil, options: .loops)
    player.play()
  }
  print("ready")
  fflush(stdout)
  while readLine() != nil && !tone {
    player.scheduleBuffer(buffer)
    player.play()
  }
  engine.stop()
}
func measure(
  _ device: AudioObjectID, _ rate: Double, _ pid: pid_t, _ trigger: FileHandle, drift: Bool
) throws {
  var pid = pid
  var id: UInt32 = 0
  var size: UInt32 = 4
  var address = AudioObjectPropertyAddress(
    mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
    mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
  try check(AudioObjectGetPropertyData(system, &address, 4, &pid, &size, &id))
  guard id != 0 else { throw Problem("Missing player") }
  let physical = try uid(device, kAudioDevicePropertyDeviceUID)
  let desc = CATapDescription(processes: [id], deviceUID: physical, stream: 0)
  desc.name = "Volume Control isolated check"
  desc.isPrivate = true
  desc.muteBehavior = .mutedWhenTapped
  var tap: UInt32 = 0
  var aggregate: UInt32 = 0
  try check(AudioHardwareCreateProcessTap(desc, &tap))
  defer { AudioHardwareDestroyProcessTap(tap) }
  let config: [String: Any] = [
    kAudioAggregateDeviceNameKey: "Volume Control Check",
    kAudioAggregateDeviceUIDKey: UUID().uuidString,
    kAudioAggregateDeviceIsPrivateKey: true, kAudioAggregateDeviceMainSubDeviceKey: physical,
    kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: physical]],
    kAudioAggregateDeviceTapListKey: [
      [
        kAudioSubTapUIDKey: try uid(tap, kAudioTapPropertyUID),
        kAudioSubTapDriftCompensationKey: drift,
      ]
    ],
  ]
  try check(AudioHardwareCreateAggregateDevice(config as CFDictionary, &aggregate))
  defer { AudioHardwareDestroyAggregateDevice(aggregate) }
  let f = try read(
    aggregate, kAudioDevicePropertyStreamFormat, AudioStreamBasicDescription(),
    scope: kAudioDevicePropertyScopeInput)
  guard f.mSampleRate == rate, f.mChannelsPerFrame == 2, f.mBitsPerChannel == 32,
    f.mFormatFlags & kAudioFormatFlagIsFloat != 0
  else { throw Problem("Wrong stream format") }
  let capacity = Int(rate) * 6
  let data = UnsafeMutablePointer<Float>.allocate(capacity: capacity)
  data.initialize(repeating: 0, count: capacity)
  defer { data.deallocate() }
  var io: AudioDeviceIOProcID?
  var index = 0
  try check(
    AudioDeviceCreateIOProcIDWithBlock(&io, aggregate, nil) { _, input, _, output, _ in
      for buffer in UnsafeMutableAudioBufferListPointer(output) {
        if let p = buffer.mData { memset(p, 0, Int(buffer.mDataByteSize)) }
      }
      let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
      guard let a = buffers.first, let l = a.mData?.assumingMemoryBound(to: Float.self),
        let r = buffers.last?.mData?.assumingMemoryBound(to: Float.self), a.mNumberChannels > 0
      else { return }
      let stride = Int(a.mNumberChannels)
      guard
        (stride == 2 && buffers.count == 1)
          || (stride == 1 && buffers.count == 2 && buffers[1].mNumberChannels == 1
            && buffers[1].mDataByteSize == a.mDataByteSize)
      else { return }
      for i in 0..<min(Int(a.mDataByteSize) / 4 / stride, (capacity - index) / 2) {
        data[index] = l[i * stride]
        data[index + 1] = r[i * stride + stride - 1]
        index += 2
      }
    })
  guard let io else { throw Problem("Missing callback") }
  defer { AudioDeviceDestroyIOProcID(aggregate, io) }
  guard try output() == device else { throw Problem("Output changed") }
  try check(AudioDeviceStart(aggregate, io))
  Thread.sleep(forTimeInterval: 0.15)
  trigger.write(Data("go\n".utf8))
  Thread.sleep(forTimeInterval: 2.35)
  try check(AudioDeviceStop(aggregate, io))
  let source = stimulus(Int(rate) * 4)
  let offset = Int(rate) / 2
  var best = 0.0
  var start = 0
  for i in stride(from: 0, to: index - source.count, by: 2) {
    var dot = 0.0
    for j in 0..<128 { dot += Double(source[offset + j] * data[i + offset + j]) }
    if dot > best {
      best = dot
      start = i
    }
  }
  guard best > 1e-8 else { throw Problem("No correlated signal. Check audio capture permission.") }
  var xy = 0.0
  var xx = 0.0
  var err = 0.0
  var different = 0
  for i in source.indices {
    let x = Double(source[i])
    let y = Double(data[start + i])
    xy += x * y
    xx += x * x
    err += (x - y) * (x - y)
    if x != y { different += 1 }
  }
  print(
    "drift requested \(drift), \(rate) Hz, \(source.count/2) frames, projection \(xy/xx), residual \(10*log10(err/xx)) dB, differing samples \(different)"
  )
  fflush(stdout)
  if !drift && different > 0 { throw Problem("Wired capture failed the null test") }
}
func run() throws {
  let device = try output()
  guard try uid(device, kAudioDevicePropertyDeviceUID) == "BuiltInHeadphoneOutputDevice" else {
    throw Problem("Select wired headphones first")
  }
  let rate = try read(device, kAudioDevicePropertyNominalSampleRate, 0.0)
  let tone = CommandLine.arguments.last == "--tone"
  if CommandLine.arguments.last == "--player" || tone {
    try play(rate, tone: tone)
    return
  }
  let player = Process()
  let commands = Pipe()
  let ready = Pipe()
  player.executableURL = Bundle.main.executableURL
  player.arguments = ["--player"]
  player.standardInput = commands
  player.standardOutput = ready
  try player.run()
  defer {
    commands.fileHandleForWriting.closeFile()
    player.waitUntilExit()
  }
  guard !ready.fileHandleForReading.availableData.isEmpty else {
    throw Problem("Player startup failed")
  }
  for drift in [true, false] {
    try measure(device, rate, player.processIdentifier, commands.fileHandleForWriting, drift: drift)
  }
}
do { try run() } catch {
  print(error)
  exit(1)
}
