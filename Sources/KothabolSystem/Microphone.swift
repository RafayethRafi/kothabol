import AudioToolbox
import CSampleRing
import CoreAudio
import Foundation
import KothabolCore

public struct InputDevice: Equatable, Identifiable, Sendable {
  public var id: String  // stays the same between starts of the Mac
  public var name: String
  public var isBluetooth: Bool
  public var isBuiltIn: Bool
  var object: AudioDeviceID
}

public enum MicrophoneError: Error, Equatable { case none, failed(OSStatus) }

/// The microphone, through an audio unit that is kept prepared: from the key press to the first sound that takes about
/// 60 ms, where AVAudioEngine takes 250. Prepared it does not record: macOS shows its recording sign only between
/// `start` and `stop`. All calls on one queue, never the main one: the system can take its time.
public final class Microphone: @unchecked Sendable {
  public let ring = SampleRing(capacity: 1 << 20)  // over 20 s at 48 kHz, more than any model takes to load

  private final class Context {
    var unit: AudioUnit?
    var channels = 1
    let ring: OpaquePointer
    let buffers = AudioBufferList.allocate(maximumBuffers: 8)
    let memory = UnsafeMutablePointer<Float>.allocate(capacity: 8 * Context.frames)
    static let frames = 8192
    init(ring: OpaquePointer) { self.ring = ring }
    deinit {
      free(buffers.unsafeMutablePointer)
      memory.deallocate()
    }
  }

  private let context: Context
  private var device: AudioDeviceID = 0
  private var rate = 0.0

  public init() { context = Context(ring: ring.pointer) }
  deinit { release() }

  /// Sets everything up for `device` (nil: the system's input) without recording. Cheap if nothing has changed.
  @discardableResult public func prepare(_ device: InputDevice?) throws -> Double {
    let wanted = device?.object ?? Self.systemInput()
    guard wanted != 0 else { throw MicrophoneError.none }
    let nominal = property(wanted, kAudioDevicePropertyNominalSampleRate, Float64(0)) ?? 0
    if context.unit != nil, wanted == self.device, nominal == rate { return rate }
    release()

    var description = AudioComponentDescription(
      componentType: kAudioUnitType_Output, componentSubType: kAudioUnitSubType_HALOutput, componentManufacturer: kAudioUnitManufacturer_Apple,
      componentFlags: 0, componentFlagsMask: 0)
    guard let component = AudioComponentFindNext(nil, &description) else { throw MicrophoneError.none }
    var made: AudioUnit?
    try check(AudioComponentInstanceNew(component, &made))
    guard let unit = made else { throw MicrophoneError.none }
    do {
      try set(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, UInt32(1))
      try set(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, UInt32(0))
      try set(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, wanted)
      var format = AudioStreamBasicDescription(), size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
      try check(AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 1, &format, &size))
      guard format.mSampleRate > 0, format.mChannelsPerFrame > 0 else { throw MicrophoneError.none }
      context.channels = min(Int(format.mChannelsPerFrame), 8)
      try set(
        unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1,
        AudioStreamBasicDescription(
          mSampleRate: format.mSampleRate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved,
          mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: UInt32(context.channels), mBitsPerChannel: 32, mReserved: 0))
      try set(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, UInt32(Context.frames))
      try set(
        unit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0,
        AURenderCallbackStruct(inputProc: received, inputProcRefCon: Unmanaged.passUnretained(context).toOpaque()))
      try check(AudioUnitInitialize(unit))
      (context.unit, self.device, rate) = (unit, wanted, format.mSampleRate)
      return rate
    } catch {
      AudioComponentInstanceDispose(unit)
      throw error
    }
  }

  /// Starts recording into the ring, and returns the rate.
  public func start(_ device: InputDevice?) throws -> Double {
    let rate = try prepare(device)
    ring.clear()
    guard let unit = context.unit else { throw MicrophoneError.none }
    let status = AudioOutputUnitStart(unit)
    if status != noErr {
      release()  // set up anew the next time
      throw MicrophoneError.failed(status)
    }
    return rate
  }

  /// After this no more samples come.
  public func stop() { if let unit = context.unit { AudioOutputUnitStop(unit) } }

  public func release() {
    guard let unit = context.unit else { return }
    AudioOutputUnitStop(unit)
    AudioUnitUninitialize(unit)
    AudioComponentInstanceDispose(unit)
    (context.unit, device, rate) = (nil, 0, 0)
  }

  /// Runs on the audio system's thread: no waiting, no memory, no Swift objects but the prepared one.
  private let received: AURenderCallback = { reference, flags, time, bus, count, _ in
    let context = Unmanaged<Context>.fromOpaque(reference).takeUnretainedValue()
    let frames = Int(count), channels = context.channels, memory = context.memory
    guard let unit = context.unit, frames <= Context.frames else { return noErr }
    context.buffers.count = channels
    for channel in 0..<channels {
      context.buffers[channel] = AudioBuffer(mNumberChannels: 1, mDataByteSize: count * 4, mData: memory + channel * Context.frames)
    }
    let status = AudioUnitRender(unit, flags, time, bus, count, context.buffers.unsafeMutablePointer)
    guard status == noErr else { return status }
    if channels > 1 {
      // the sum, not the average: many interfaces have the microphone on one channel only
      for channel in 1..<channels { for frame in 0..<frames { memory[frame] += memory[channel * Context.frames + frame] } }
    }
    sample_ring_write(context.ring, memory, frames, 1)
    return noErr
  }

  // MARK: devices

  static func systemInput() -> AudioDeviceID { property(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice, AudioDeviceID(0)) ?? 0 }

  public static func devices() -> [InputDevice] {
    var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
    let system = AudioObjectID(kAudioObjectSystemObject)
    var size = UInt32(0)
    guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
    var objects = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
    guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &objects) == noErr else { return [] }
    return objects.compactMap(describe)
  }

  private static func describe(_ object: AudioDeviceID) -> InputDevice? {
    var streams = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioObjectPropertyScopeInput, mElement: 0)
    var size = UInt32(0)
    guard AudioObjectGetPropertyDataSize(object, &streams, 0, nil, &size) == noErr, size > 0 else { return nil }
    let transport = property(object, kAudioDevicePropertyTransportType, UInt32(0)) ?? 0
    // devices other apps put together for themselves are nothing to choose from
    guard transport != kAudioDeviceTransportTypeAggregate, property(object, kAudioDevicePropertyIsHidden, UInt32(0)) != 1 else { return nil }
    guard let id = property(object, kAudioDevicePropertyDeviceUID, "" as CFString), let name = property(object, kAudioObjectPropertyName, "" as CFString) else { return nil }
    return InputDevice(
      id: id as String, name: name as String, isBluetooth: transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE,
      isBuiltIn: transport == kAudioDeviceTransportTypeBuiltIn, object: object)
  }

  /// The device to use. `chosen`: its id, or nil for automatic: the system's input, but the built-in microphone rather
  /// than a Bluetooth headset, whose sound gets worse for everything while its microphone is open.
  public static func pick(_ chosen: String?) -> InputDevice? {
    let all = devices()
    if let chosen, let device = all.first(where: { $0.id == chosen }) { return device }
    let system = systemInput(), device = all.first { $0.object == system }
    if device?.isBluetooth == true, let own = all.first(where: \.isBuiltIn) { return own }
    return device
  }

  /// Calls `changed` on `queue` when devices come, go or the system's input changes.
  public static func watch(on queue: DispatchQueue, _ changed: @escaping @Sendable () -> Void) {
    for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice] {
      var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
      AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue) { _, _ in changed() }
    }
  }
}

private func property<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ start: T) -> T? {
  var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
  var value = start, size = UInt32(MemoryLayout<T>.size)
  let status = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) }
  return status == noErr ? value : nil
}

private func set<T>(_ unit: AudioUnit, _ property: AudioUnitPropertyID, _ scope: AudioUnitScope, _ bus: AudioUnitElement, _ value: T) throws {
  try withUnsafePointer(to: value) { try check(AudioUnitSetProperty(unit, property, scope, bus, $0, UInt32(MemoryLayout<T>.size))) }
}

private func check(_ status: OSStatus) throws { if status != noErr { throw MicrophoneError.failed(status) } }
