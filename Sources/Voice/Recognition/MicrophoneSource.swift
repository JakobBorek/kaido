import AVFoundation
import Foundation
import Synchronization
import WingsuitCore
import os

/// The tap owns its converter. AVAudioEngine serializes calls to this tap. No AV buffer
/// escapes the callback, including on a route change.
final class PCMConverter: @unchecked Sendable {
  private let converter: AVAudioConverter
  private let format: AVAudioFormat

  init(from input: AVAudioFormat, to output: AVAudioFormat) throws {
    guard input.sampleRate > 0, input.channelCount > 0,
      let converter = AVAudioConverter(from: input, to: output)
    else { throw VoiceError.noInputDevice }
    self.converter = converter
    self.format = output
    converter.primeMethod = .none
    if input.channelCount > 2 {
      // With voice processing, a MacBook hands over nine channels without saying what they are. The
      // cleaned voice is in the first. Mixing them down turns all of it into silence.
      converter.channelMap = [0]
    } else {
      converter.downmix = true
    }
  }

  static func mono() throws -> AVAudioFormat {
    guard
      let format = AVAudioFormat(standardFormatWithSampleRate: AudioChunk.sampleRate, channels: 1)
    else { throw VoiceError.noInputDevice }
    return format
  }

  func convert(_ buffer: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer {
    let count = ceil(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate)
    guard count > 0, count < Double(UInt32.max) - 64,
      let result = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(count) + 64)
    else { throw VoiceError.noInputDevice }
    let input = OneInput(buffer)
    var error: NSError?
    let status = converter.convert(to: result, error: &error) { _, flag in
      guard let next = input.take() else {
        flag.pointee = .noDataNow
        return nil
      }
      flag.pointee = .haveData
      return next
    }
    guard status != .error else { throw VoiceError.noInputDevice }
    return result
  }

  // This state lives for a single synchronous convert() call, whose input block may
  // be invoked repeatedly. Returning the same buffer twice would repeat words.
  private final class OneInput: @unchecked Sendable {
    private var buffer: AVAudioPCMBuffer?
    init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }
    func take() -> AVAudioPCMBuffer? {
      defer { buffer = nil }
      return buffer
    }
  }

  func chunk(_ input: AVAudioPCMBuffer, at time: MonotonicTime, boost: Boost? = nil) throws
    -> AudioChunk
  {
    let data = try convert(input)
    guard let channel = data.floatChannelData?[0] else { throw VoiceError.noInputDevice }
    let samples = UnsafeBufferPointer(start: channel, count: Int(data.frameLength))
    let clean = samples.map { $0.isFinite ? min(1, max(-1, $0)) : 0 }
    return AudioChunk(samples: boost?.apply(to: clean) ?? clean, startedAt: time)
  }
}

/// Notes how long it took from the wish to listen to the first sound. The number goes into the log, nothing else.
private final class FirstSound: Sendable {
  private let start: MonotonicTime
  private let isOver = Mutex(false)

  init(since start: MonotonicTime) { self.start = start }

  func arrived() {
    let isFirst = isOver.withLock { isOver in
      defer { isOver = true }
      return !isOver
    }
    guard isFirst else { return }
    let delay = Int(MonotonicTime.now().milliseconds(since: start))
    Log.voice.notice("The microphone delivers after \(delay, privacy: .public) ms.")
  }
}

/// Makes up for a microphone that got quieter because another app is on a call, and takes out the rumble of the room that
/// macOS otherwise removes itself.
final class Boost: Sendable {
  /// 26 dB.
  static let onCall: Float = 20
  private struct State {
    var isOn = false
    var filters = [HighPass(), HighPass()]
  }
  private let state = Mutex(State())

  func set(isBare: Bool) {
    let isNew = state.withLock { state in
      guard state.isOn != isBare else { return false }
      state = State(isOn: isBare)
      return true
    }
    guard isNew else { return }
    Log.voice.notice(
      "\(isBare ? "Another app is on a call. The microphone is made louder." : "The microphone is as loud as always again.", privacy: .public)"
    )
  }

  func apply(to samples: [Float]) -> [Float] {
    state.withLock { state in
      guard state.isOn else { return samples }
      return samples.map { sample in
        var value = sample * Self.onCall
        for index in state.filters.indices { value = state.filters[index].next(value) }
        return min(1, max(-1, value))
      }
    }
  }
}

/// Lets a voice through and stops what's below it, at 16 kHz.
struct HighPass {
  private static let cutoff: Float = 180
  private static let (b0, b1, a1, a2) = {
    let w = 2 * Float.pi * cutoff / Float(AudioChunk.sampleRate)
    let alpha = sin(w) / (2 * 0.7071)
    let a0 = 1 + alpha
    return (
      (1 + cos(w)) / 2 / a0, -(1 + cos(w)) / a0, -2 * cos(w) / a0, (1 - alpha) / a0
    )
  }()
  private var (x1, x2, y1, y2): (Float, Float, Float, Float) = (0, 0, 0, 0)

  mutating func next(_ x: Float) -> Float {
    let y = Self.b0 * x + Self.b1 * x1 + Self.b0 * x2 - Self.a1 * y1 - Self.a2 * y2
    (x2, x1, y2, y1) = (x1, x, y1, y)
    return y
  }
}

public actor MicrophoneSource: AudioSource {
  private var engine: AVAudioEngine?
  /// What the tap was made for. The engine can go on as long as that stays the same.
  private var format: AVAudioFormat?
  private var output: AsyncStream<AudioChunk>.Continuation?
  private var observer: NSObjectProtocol?
  private var recovery: Task<Void, Never>?
  private var generation = 0

  typealias Connection =
    @Sendable (
      AsyncStream<AudioChunk>.Continuation, @escaping @Sendable () -> Void
    ) throws -> Void
  private let connection: Connection?
  private let retry: [Int]
  private let boost = Boost()
  private var check: Task<Void, Never>?
  /// Takes the sound of the speakers out of the recording. macOS needs almost three seconds for it: it builds
  /// a device of its own and stops the engine in the middle. So only when it's needed.
  private let cancelsEcho: @Sendable () -> Bool
  /// The microphone to take in place of the one that's set. Nil: that one.
  private let instead: @Sendable () -> AVCaptureDevice?
  private var one: OneMicrophone?

  /// `sparesHeadphones` as in the settings: wireless ones go on playing, and the Mac's own microphone listens.
  public init(
    cancelsEcho: @escaping @Sendable () -> Bool = { false },
    sparesHeadphones: @escaping @Sendable () -> Bool = { true }
  ) {
    self.init(
      cancelsEcho: cancelsEcho, instead: { sparesHeadphones() ? MicrophoneChoice.instead() : nil })
  }

  init(
    cancelsEcho: @escaping @Sendable () -> Bool = { false },
    instead: @escaping @Sendable () -> AVCaptureDevice?
  ) {
    connection = nil
    retry = [0, 40, 120, 300, 600]
    (self.cancelsEcho, self.instead) = (cancelsEcho, instead)
  }

  /// The Mac's own microphone, whatever is set.
  public static func ofTheMac() -> MicrophoneSource {
    MicrophoneSource(instead: { MicrophoneChoice.builtIn() })
  }

  init(retry: [Int], connection: @escaping Connection) {
    self.retry = retry
    self.connection = connection
    (cancelsEcho, instead) = ({ false }, { nil })
  }

  public func start() throws -> AsyncStream<AudioChunk> {
    stop()
    opened = .now()
    guard connection != nil || AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    else { throw VoiceError.microphoneDenied }
    // Enough for a recognizer that has to be loaded first.
    let (stream, sink) = AsyncStream<AudioChunk>.makeStream(bufferingPolicy: .bufferingOldest(2048))
    output = sink
    let token = UUID()
    subscription = token
    sink.onTermination = { [weak self] _ in Task { await self?.close(token) } }
    do {
      try connect(sink)
    } catch {
      stop()
      throw VoiceError.noInputDevice
    }
    return stream
  }

  private func connect(_ sink: AsyncStream<AudioChunk>.Continuation) throws {
    let changed: @Sendable () -> Void = { [weak self, generation] in
      Task { await self?.reconnect(generation) }
    }
    if let connection { return try connection(sink, changed) }
    guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
      AVCaptureDevice.default(for: .audio) != nil
    else { throw VoiceError.noInputDevice }
    listenAsLoudAsNeeded()
    // What headphones play doesn't get into the room, so there's no echo to take out.
    if let device = instead() { return try open(device, sink, changed) }
    let engine = AVAudioEngine()
    let node = engine.inputNode
    guard node.inputFormat(forBus: 0).channelCount > 0 else { throw VoiceError.noInputDevice }
    if cancelsEcho() {
      try node.setVoiceProcessingEnabled(true)
      // Otherwise macOS turns every other app down for as long as the microphone is open.
      node.voiceProcessingOtherAudioDuckingConfiguration = .init(
        enableAdvancedDucking: true, duckingLevel: .min)
    }
    let input = node.outputFormat(forBus: 0)
    let converter = try PCMConverter(from: input, to: PCMConverter.mono())
    node.installTap(
      onBus: 0, bufferSize: AVAudioFrameCount(input.sampleRate * 0.02),
      format: input, block: Self.tap(converter, sink, FirstSound(since: opened), boost))
    self.engine = engine
    format = input
    engine.prepare()
    try engine.start()
    observer = NotificationCenter.default.addObserver(
      forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
    ) { _ in changed() }
  }

  private func open(
    _ device: AVCaptureDevice, _ sink: AsyncStream<AudioChunk>.Continuation,
    _ changed: @escaping @Sendable () -> Void
  ) throws {
    let first = FirstSound(since: opened)
    let one = try OneMicrophone(device, failed: changed) { [boost] samples, time in
      guard !samples.isEmpty else { return }
      first.arrived()
      let chunk = AudioChunk(samples: boost.apply(to: samples), startedAt: time)
      if case .dropped = sink.yield(chunk) { sink.finish() }
    }
    try one.start()
    self.one = one
    Log.voice.notice("The Mac's own microphone listens, so the headphones go on playing music.")
  }

  private nonisolated static func tap(
    _ converter: PCMConverter, _ sink: AsyncStream<AudioChunk>.Continuation, _ first: FirstSound,
    _ boost: Boost
  ) -> AVAudioNodeTapBlock {
    { buffer, time in
      guard buffer.frameLength > 0 else { return }
      first.arrived()
      let start = time.isHostTimeValid ? MonotonicTime(machTicks: time.hostTime) : .now()
      do {
        let chunk = try converter.chunk(buffer, at: start, boost: boost)
        if !chunk.samples.isEmpty, case .dropped = sink.yield(chunk) { sink.finish() }
      } catch {
        sink.finish()
      }
    }
  }

  /// The device tells how it is a moment after it has changed, sometimes later than the engine.
  private func listenAsLoudAsNeeded() {
    boost.set(isBare: OtherApps.hasBareMicrophone())
    check?.cancel()
    check = Task { [boost] in
      for delay in [100, 400, 1500, 4000] {
        do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
        boost.set(isBare: OtherApps.hasBareMicrophone())
      }
    }
  }

  private func disconnect() {
    generation += 1
    check?.cancel()
    if let observer { NotificationCenter.default.removeObserver(observer) }
    observer = nil
    engine?.stop()
    engine?.inputNode.removeTap(onBus: 0)
    engine = nil
    one?.stop()
    one = nil
    format = nil
  }

  private func reconnect(_ ticket: Int) {
    guard ticket == generation, let output else { return }
    // Mostly the engine only stopped, and everything else is as it was. Starting it again is a matter of
    // milliseconds. Building a new one cost over a second each time.
    if connection == nil { listenAsLoudAsNeeded() }
    if let engine, let format, instead() == nil,
      engine.inputNode.outputFormat(forBus: 0) == format, (try? engine.start()) != nil
    {
      return
    }
    disconnect()
    recovery = Task {
      for delay in retry {
        do {
          try await Task.sleep(for: .milliseconds(delay))
          try Task.checkCancellation()
          try connect(output)
          return
        } catch {
          if Task.isCancelled { return }
          disconnect()
        }
      }
      stop()
    }
  }

  private var subscription: UUID?
  private var opened = MonotonicTime.now()

  private func close(_ token: UUID) {
    if subscription == token { stop() }
  }

  public func stop() {
    subscription = nil
    recovery?.cancel()
    recovery = nil
    disconnect()
    output?.finish()
    output = nil
  }
}
