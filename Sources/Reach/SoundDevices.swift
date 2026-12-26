import CoreAudio
import Foundation

/// Speakers, headphones and microphones, switched by name. Needs no permission.
enum SoundDevices {
  struct Device: Hashable {
    var id: AudioObjectID
    var name: String
    var isBuiltIn: Bool
  }

  static func all(isInput: Bool) -> [Device] {
    var address = Self.address(kAudioHardwarePropertyDevices)
    var size: UInt32 = 0
    let system = AudioObjectID(kAudioObjectSystemObject)
    guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else {
      return []
    }
    var ids = [AudioObjectID](
      repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else {
      return []
    }
    return ids.compactMap { id in
      guard hasStreams(id, isInput: isInput), let name = name(of: id) else { return nil }
      var transport: UInt32 = 0
      var size = UInt32(MemoryLayout<UInt32>.size)
      var address = Self.address(kAudioDevicePropertyTransportType)
      AudioObjectGetPropertyData(id, &address, 0, nil, &size, &transport)
      return Device(
        id: id, name: name, isBuiltIn: transport == kAudioDeviceTransportTypeBuiltIn)
    }
  }

  static func current(isInput: Bool) -> Device? {
    var address = Self.address(
      isInput
        ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice)
    var id: AudioObjectID = 0
    var size = UInt32(MemoryLayout<AudioObjectID>.size)
    let system = AudioObjectID(kAudioObjectSystemObject)
    guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &id) == noErr else {
      return nil
    }
    return all(isInput: isInput).first { $0.id == id }
  }

  static func choose(_ device: Device, isInput: Bool) -> Bool {
    var id = device.id
    var address = Self.address(
      isInput
        ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice)
    return AudioObjectSetPropertyData(
      AudioObjectID(kAudioObjectSystemObject), &address, 0, nil,
      UInt32(MemoryLayout<AudioObjectID>.size), &id) == noErr
  }

  /// "AirPods", "the speakers", "headphones". The Mac's own have a long name that nobody says.
  static func match(_ wanted: String, among devices: [Device]) -> Device? {
    let words = Names.words(wanted)
    if let device = Names.best(wanted, among: devices, name: \.name) { return device }
    let own: Set = [
      "speaker", "speakers", "lautsprecher", "built-in", "builtin", "internal", "internen",
      "microphone", "mikrofon", "mac", "macbook", "laptop", "computer",
    ]
    if !own.isDisjoint(with: words) { return devices.first(where: \.isBuiltIn) }
    let worn: Set = [
      "headphones", "headphone", "headset", "earphones", "earbuds", "kopfhörer", "kopfhorer",
    ]
    if !worn.isDisjoint(with: words) {
      let others = devices.filter { !$0.isBuiltIn }
      return others.first {
        let name = $0.name.lowercased()
        return ["airpods", "headphone", "buds", "beats", "kopfh", "headset", "wh-", "wf-", "qc"]
          .contains(where: name.contains)
      } ?? (others.count == 1 ? others[0] : nil)
    }
    return nil
  }

  private static func address(
    _ selector: AudioObjectPropertySelector,
    _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
  ) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(
      mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
  }

  private static func hasStreams(_ id: AudioObjectID, isInput: Bool) -> Bool {
    var address = Self.address(
      kAudioDevicePropertyStreams,
      isInput ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput)
    var size: UInt32 = 0
    return AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr && size > 0
  }

  private static func name(of id: AudioObjectID) -> String? {
    var address = Self.address(kAudioObjectPropertyName)
    var name: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &name) == noErr else {
      return nil
    }
    return name?.takeRetainedValue() as String?
  }
}
