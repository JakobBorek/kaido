import AppKit
import AudioToolbox
import CoreAudio
import WingsuitCore

protocol SoundOutput: Sendable {
  func changeVolume(by step: Float) throws
  func setVolume(to level: Float) throws
  func setMuted(_ isMuted: Bool) throws
}

/// The volume of whatever the Mac is playing through. Needs no permission.
struct SystemSoundOutput: SoundOutput {
  func changeVolume(by step: Float) throws {
    var level = try volume() + step
    level = min(1, max(0, level))
    try write(level)
    if step > 0 { try? setMuted(false) }
  }

  func setVolume(to level: Float) throws {
    try write(min(1, max(0, level)))
    if level > 0 { try? setMuted(false) }
  }

  func volume() throws -> Float {
    let device = try defaultDevice()
    var address = property(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
    var volume = Float32(0)
    var size = UInt32(MemoryLayout<Float32>.size)
    try check(AudioObjectGetPropertyData(device, &address, 0, nil, &size, &volume))
    return volume
  }

  private func write(_ level: Float) throws {
    let device = try defaultDevice()
    var address = property(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
    var volume = Float32(level)
    try check(
      AudioObjectSetPropertyData(
        device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &volume))
  }

  func setMuted(_ isMuted: Bool) throws {
    let device = try defaultDevice()
    var address = property(kAudioDevicePropertyMute)
    var value: UInt32 = isMuted ? 1 : 0
    try check(
      AudioObjectSetPropertyData(
        device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value))
  }

  private func defaultDevice() throws -> AudioDeviceID {
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDefaultOutputDevice,
      mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var device = AudioDeviceID(kAudioObjectUnknown)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    try check(
      AudioObjectGetPropertyData(
        AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device))
    return device
  }

  private func property(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(
      mSelector: selector, mScope: kAudioDevicePropertyScopeOutput,
      mElement: kAudioObjectPropertyElementMain)
  }

  private func check(_ status: OSStatus) throws {
    guard status == noErr else {
      throw ActuationError.failed("This speaker sets its own volume. macOS can't change it.")
    }
  }
}
