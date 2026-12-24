import AudioToolbox
import CoreAudio
import Foundation
import Synchronization

/// The volume of whatever the Mac is playing through. Needs no permission.
public enum OutputVolume {
  public struct Unavailable: Error { public init() {} }

  /// 0 to 1, as in the menu bar.
  public static func level() throws -> Float {
    var address = property(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
    var volume = Float32(0)
    var size = UInt32(MemoryLayout<Float32>.size)
    try check(AudioObjectGetPropertyData(try device(), &address, 0, nil, &size, &volume))
    return volume
  }

  public static func set(_ level: Float) throws {
    var address = property(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
    var volume = Float32(min(1, max(0, level)))
    let size = UInt32(MemoryLayout<Float32>.size)
    try check(AudioObjectSetPropertyData(try device(), &address, 0, nil, size, &volume))
  }

  public static func setMuted(_ isMuted: Bool) throws {
    var address = property(kAudioDevicePropertyMute)
    var value: UInt32 = isMuted ? 1 : 0
    let size = UInt32(MemoryLayout<UInt32>.size)
    try check(AudioObjectSetPropertyData(try device(), &address, 0, nil, size, &value))
  }

  /// What a level does to the sound, as a factor. The slider isn't linear, so the device is asked.
  public static func gain(at level: Float) -> Float {
    var address = property(kAudioDevicePropertyVolumeScalarToDecibels)
    var value = Float32(level)
    var size = UInt32(MemoryLayout<Float32>.size)
    // About what a Mac's own loudspeakers do, for those that don't say.
    let usual = pow(10, -63.5 * (1 - level) / 20)
    guard let device = try? device() else { return usual }
    for element in [kAudioObjectPropertyElementMain, 1] {
      address.mElement = element
      if AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr {
        return pow(10, value / 20)
      }
      value = level
    }
    return usual
  }

  /// Whether what's played reaches the microphone. Not with something in or on the ears.
  public static var isInTheRoom: Bool {
    guard let device = try? device() else { return true }
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioDevicePropertyDataSource, mScope: kAudioDevicePropertyScopeOutput,
      mElement: kAudioObjectPropertyElementMain)
    var source: UInt32 = 0
    var size = UInt32(MemoryLayout<UInt32>.size)
    if AudioObjectGetPropertyData(device, &address, 0, nil, &size, &source) == noErr {
      // 'hdpn'
      return source != 0x6864_706E
    }
    address.mSelector = kAudioDevicePropertyTransportType
    address.mScope = kAudioObjectPropertyScopeGlobal
    var transport: UInt32 = 0
    size = UInt32(MemoryLayout<UInt32>.size)
    guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &transport) == noErr else {
      return true
    }
    return ![kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE]
      .contains(transport)
  }

  private static func device() throws -> AudioDeviceID {
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDefaultOutputDevice,
      mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var device = AudioDeviceID(kAudioObjectUnknown)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    let system = AudioObjectID(kAudioObjectSystemObject)
    try check(AudioObjectGetPropertyData(system, &address, 0, nil, &size, &device))
    return device
  }

  private static func property(_ selector: AudioObjectPropertySelector)
    -> AudioObjectPropertyAddress
  {
    AudioObjectPropertyAddress(
      mSelector: selector, mScope: kAudioDevicePropertyScopeOutput,
      mElement: kAudioObjectPropertyElementMain)
  }

  private static func check(_ status: OSStatus) throws {
    guard status == noErr else { throw Unavailable() }
  }
}

/// Turns other sound down for the user: never much louder than a voice while the app listens, and far below it while they
/// speak. A shout over a loud song shouldn't be needed.
public final class SoundDucker: Sendable {
  public static let shared = SoundDucker()
  public static let key = "volumeBeforeDucking"

  private struct State {
    /// The user's own level, and the one it was changed to.
    var changed: (from: Float, to: Float)?
    var isListening = false
    var isLow = false
    var ending: Task<Void, Never>?
  }
  private let state = Mutex(State())
  private let volume: @Sendable () -> Float?
  private let write: @Sendable (Float) -> Void
  private let remember: @Sendable (Float?) -> Void
  private let gain: @Sendable (Float) -> Float

  /// On a Mac's loudspeakers a song at this level reaches the microphone about as loud as the person in front of it.
  static let likeAVoice: Float = 0.02
  /// 14 decibels below that.
  static let farBelow: Float = 0.2

  public init(
    volume: @escaping @Sendable () -> Float? = { try? OutputVolume.level() },
    write: @escaping @Sendable (Float) -> Void = { try? OutputVolume.set($0) },
    remember: @escaping @Sendable (Float?) -> Void = {
      UserDefaults.standard.set($0, forKey: SoundDucker.key)
    },
    gain: @escaping @Sendable (Float) -> Float = { OutputVolume.gain(at: $0) }
  ) {
    (self.volume, self.write, self.remember, self.gain) = (volume, write, remember, gain)
  }

  /// The user is speaking, as far as anybody can tell, and it's down.
  public var isLow: Bool { state.withLock { $0.isLow } }

  /// The app listens while something plays.
  public func beginListening() {
    state.withLock { state in
      state.isListening = true
      guard !state.isLow else { return }
      state.ending?.cancel()
      apply(&state)
    }
  }

  public func endListening() {
    let isNeeded = state.withLock { state -> Bool in
      state.isListening = false
      state.isLow = false
      state.ending?.cancel()
      return state.changed != nil
    }
    if isNeeded { rise(after: .milliseconds(300)) }
  }

  /// Down at once, and back when nobody has asked for `time`. Each call starts that anew.
  public func lower(for time: Duration) {
    state.withLock { state in
      state.ending?.cancel()
      if !state.isLow {
        state.isLow = true
        apply(&state)
      }
    }
    rise(after: time)
  }

  /// Back at once, before somebody changes the volume on purpose.
  public func end() {
    state.withLock { state in
      state.ending?.cancel()
      state.isLow = false
      guard let changed = state.changed else { return }
      state.changed = nil
      remember(nil)
      if isStill(changed.to) { write(changed.from) }
    }
  }

  /// Where the slider belongs right now, seen from the user's own level.
  private func wanted(_ state: State, from own: Float) -> Float {
    let loudness = gain(own)
    var limit = loudness
    if state.isListening || state.isLow { limit = min(limit, Self.likeAVoice) }
    if state.isLow { limit *= Self.farBelow }
    guard limit < loudness else { return own }
    // The slider means something else on every loudspeaker, so the place is looked for.
    var (low, high) = (Float(0.04), own)
    for _ in 0..<12 {
      let middle = (low + high) / 2
      if gain(middle) > limit { high = middle } else { low = middle }
    }
    return min(own, low)
  }

  private func apply(_ state: inout State) {
    guard let now = volume() else { return }
    // Somebody has turned it since: that's their level from now on.
    if let changed = state.changed, abs(now - changed.to) >= 0.035 { state.changed = nil }
    let own = state.changed?.from ?? now
    let to = wanted(state, from: own)
    guard abs(to - now) > 0.004 else { return }
    if state.changed == nil { remember(own) }
    state.changed = (own, to)
    write(to)
  }

  /// Not all at once: a song that jumps back to full volume is a fright.
  private func rise(after time: Duration) {
    let work = Task { [weak self] in
      do { try await Task.sleep(for: time) } catch { return }
      guard let self else { return }
      let way = state.withLock { state -> (from: Float, to: Float)? in
        guard !Task.isCancelled else { return nil }
        state.isLow = false
        guard let changed = state.changed, isStill(changed.to) else {
          if state.changed != nil { remember(nil) }
          state.changed = nil
          return nil
        }
        return (changed.to, wanted(state, from: changed.from))
      }
      guard let way else { return }
      for step in 1...12 {
        let level = way.from + (way.to - way.from) * Float(step) / 12
        let goesOn = state.withLock { state -> Bool in
          guard !Task.isCancelled, let own = state.changed?.from else { return false }
          write(level)
          state.changed = (own, level)
          if step == 12, abs(level - own) < 0.004 {
            state.changed = nil
            remember(nil)
          }
          return true
        }
        guard goesOn else { return }
        do { try await Task.sleep(for: .milliseconds(45)) } catch { return }
      }
    }
    state.withLock { $0.ending = work }
  }

  private func isStill(_ level: Float) -> Bool {
    volume().map { abs($0 - level) < 0.035 } ?? false
  }

  /// After a crash in between, the volume would stay low.
  public static func recover() {
    guard let level = UserDefaults.standard.object(forKey: key) as? Float else { return }
    UserDefaults.standard.removeObject(forKey: key)
    if let now = try? OutputVolume.level(), now < level { try? OutputVolume.set(level) }
  }
}
