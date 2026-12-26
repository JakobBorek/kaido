import AVFAudio
import WingsuitCore
import os

/// Plays the four cues next to whatever else is playing. Nothing is paused or turned down for them.
///
/// The audio engine runs only around a sound. It stays warm for a while, because the next one usually
/// follows soon, and then lets the hardware sleep.
public final class SoundPlayer: SoundPlaying {
  /// Ticks closer together than this would blur into a rattle.
  static let tickSpacing = Duration.milliseconds(60)
  static let warmth = Duration.seconds(4)

  private let isOn: @Sendable () -> Bool
  private let output: any CueOutput
  private let lastTick = OSAllocatedUnfairLock<ContinuousClock.Instant?>(initialState: nil)

  public convenience init(settings: any SettingsStoring) {
    self.init(output: EngineOutput()) { settings.current.sounds }
  }

  init(output: any CueOutput, isOn: @escaping @Sendable () -> Bool) {
    self.output = output
    self.isOn = isOn
  }

  public func play(_ cue: SoundCue) {
    guard isOn() || cue == .ring else { return }
    if cue == .tick {
      let now = ContinuousClock.now
      let isTooSoon = lastTick.withLock { last in
        if let last, now - last < Self.tickSpacing { return true }
        last = now
        return false
      }
      if isTooSoon { return }
    }
    output.play(cue)
  }
}

protocol CueOutput: Sendable {
  func play(_ cue: SoundCue)
}

/// Everything here happens on `queue`, so `play` returns at once.
final class EngineOutput: CueOutput, @unchecked Sendable {
  private let queue = DispatchQueue(label: "dev.wingsuit.sounds", qos: .userInteractive)
  private let volume: Float
  private var engine: AVAudioEngine?
  private var players: [SoundCue: AVAudioPlayerNode] = [:]
  private var buffers: [SoundCue: AVAudioPCMBuffer] = [:]
  private var rest: DispatchWorkItem?
  private var observer: (any NSObjectProtocol)?

  init(volume: Float = 1) {
    self.volume = volume
    // Ready before the first sound is wanted, without holding up the launch.
    queue.async(qos: .utility) { [self] in prepare() }
  }

  deinit {
    if let observer { NotificationCenter.default.removeObserver(observer) }
  }

  func play(_ cue: SoundCue) {
    queue.async { [self] in
      prepare()
      guard let engine, let player = players[cue], let buffer = buffers[cue] else { return }
      do {
        if !engine.isRunning { try engine.start() }
      } catch {
        // A Mac without a sound output stays silent.
        return
      }
      player.scheduleBuffer(buffer, at: nil, options: .interrupts)
      player.play()
      sleepLater()
    }
  }

  private func prepare() {
    guard engine == nil,
      let format = AVAudioFormat(standardFormatWithSampleRate: CueSynthesis.rate, channels: 1)
    else { return }
    let engine = AVAudioEngine()
    for cue in SoundCue.allCases {
      guard let buffer = Self.buffer(CueSynthesis.samples(for: cue), format) else { continue }
      let player = AVAudioPlayerNode()
      engine.attach(player)
      engine.connect(player, to: engine.mainMixerNode, format: format)
      players[cue] = player
      buffers[cue] = buffer
    }
    engine.mainMixerNode.outputVolume = volume
    engine.prepare()
    self.engine = engine
    // Other headphones: the engine has stopped and starts anew with the next sound.
    if observer == nil {
      observer = NotificationCenter.default.addObserver(
        forName: .AVAudioEngineConfigurationChange, object: nil, queue: nil
      ) { [weak self] note in
        let changed = (note.object as? AVAudioEngine).map(ObjectIdentifier.init)
        self?.queue.async { [weak self] in
          guard let self, let engine = self.engine, changed == ObjectIdentifier(engine) else {
            return
          }
          engine.stop()
        }
      }
    }
  }

  private func sleepLater() {
    rest?.cancel()
    let rest = DispatchWorkItem { [weak self] in self?.engine?.stop() }
    self.rest = rest
    queue.asyncAfter(
      deadline: .now() + SoundPlayer.warmth / .seconds(1), execute: rest)
  }

  /// Only for tests.
  var isRunning: Bool { queue.sync { engine?.isRunning ?? false } }

  static func buffer(_ samples: [Float], _ format: AVAudioFormat) -> AVAudioPCMBuffer? {
    guard
      let buffer = AVAudioPCMBuffer(
        pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
      let channel = buffer.floatChannelData?[0]
    else { return nil }
    buffer.frameLength = AVAudioFrameCount(samples.count)
    for (index, sample) in samples.enumerated() { channel[index] = sample }
    return buffer
  }
}
