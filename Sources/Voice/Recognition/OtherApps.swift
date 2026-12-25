import CoreAudio
import Darwin

/// What the other apps do with the microphone and the loudspeaker right now.
struct OtherApps: Sendable, Equatable {
  /// Another app is making sound.
  var isPlaying = false
  /// Another app hears and plays at the same time: a call. A song only plays, a dictation only hears.
  var isOnCall = false

  static func now() -> OtherApps {
    var result = OtherApps()
    for process in processes() {
      let plays = value(of: process, kAudioProcessPropertyIsRunningOutput, as: UInt32.self) == 1
      guard plays, value(of: process, kAudioProcessPropertyPID, as: pid_t.self) != getpid() else {
        continue
      }
      result.isPlaying = true
      if value(of: process, kAudioProcessPropertyIsRunningInput, as: UInt32.self) == 1 {
        result.isOnCall = true
        break
      }
    }
    return result
  }

  /// While any app makes a call with Apple's voice processing, a MacBook hands every app its bare microphones, three channels
  /// in place of one finished one. They're far quieter: 26 dB, measured on an M1 Pro.
  static func hasBareMicrophone() -> Bool {
    let system = AudioObjectID(kAudioObjectSystemObject)
    guard
      let device = value(
        of: system, kAudioHardwarePropertyDefaultInputDevice, as: AudioObjectID.self),
      value(of: device, kAudioDevicePropertyTransportType, as: UInt32.self)
        == kAudioDeviceTransportTypeBuiltIn
    else { return false }
    return inputChannels(of: device) > 2
  }

  private static func inputChannels(of device: AudioObjectID) -> Int {
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioDevicePropertyStreamConfiguration, mScope: kAudioObjectPropertyScopeInput,
      mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size > 0 else {
      return 0
    }
    let memory = UnsafeMutableRawPointer.allocate(
      byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
    defer { memory.deallocate() }
    guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, memory) == noErr else {
      return 0
    }
    return UnsafeMutableAudioBufferListPointer(memory.assumingMemoryBound(to: AudioBufferList.self))
      .reduce(0) { $0 + Int($1.mNumberChannels) }
  }

  private static func processes() -> [AudioObjectID] {
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain)
    let system = AudioObjectID(kAudioObjectSystemObject)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else {
      return []
    }
    var all = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &all) == noErr else {
      return []
    }
    return all
  }

  private static func value<Value: BinaryInteger>(
    of object: AudioObjectID, _ selector: AudioObjectPropertySelector, as type: Value.Type
  ) -> Value? {
    var address = AudioObjectPropertyAddress(
      mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain)
    var value = Value.zero
    var size = UInt32(MemoryLayout<Value>.size)
    return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr
      ? value : nil
  }
}
