import AVFoundation
import Foundation
import Synchronization
import Voice
import WingsuitCore

/// `--hear SECONDS`: how loud the microphone is at each stage and which words come out, for finding out
/// why the app doesn't hear somebody. Nothing is stored. `scripts/hear.sh` runs it.
enum HearingTest {
  static let flag = "--hear"

  static func run(seconds: Double) -> Never {
    setlinebuf(stdout)
    Task {
      print("permission: \(AVCaptureDevice.authorizationStatus(for: .audio) == .authorized)")
      print("device: \(AVCaptureDevice.default(for: .audio)?.localizedName ?? "none")")
      await raw(voiceProcessing: false, seconds: min(seconds, 4))
      await raw(voiceProcessing: true, seconds: min(seconds, 4))
      let voice = VoiceController(settings: UserDefaultsSettingsStore())
      let events = voice.events()
      let printer = Task { await show(events) }
      do {
        try await voice.prepare()
        print("— listening —")
        try await voice.startListening()
        try await Task.sleep(for: .seconds(seconds))
        print("— microphone off and on again —")
        await voice.setMuted(true)
        try await Task.sleep(for: .seconds(1))
        await voice.setMuted(false)
        try await Task.sleep(for: .seconds(seconds))
      } catch { print("failed: \(error)") }
      await voice.stopListening()
      printer.cancel()
      exit(0)
    }
    RunLoop.main.run()
    exit(0)
  }

  static let musicFlag = "--hear-music"

  /// What happens to the Mac's volume while something plays and the app listens: a line for every change of the slider. Meant for a sound
  /// that nobody hears, which `scripts/hear.sh --music` plays. In the end the slider is where it was.
  static func overMusic() -> Never {
    setlinebuf(stdout)
    Task {
      let own = (try? OutputVolume.level()) ?? 0.5
      let start = MonotonicTime.now()
      let last = Mutex(Float(-1))
      func note(_ text: String) {
        print(
          String(format: "%5.1f s  %@", MonotonicTime.now().milliseconds(since: start) / 1000, text)
        )
      }
      let slider = Task {
        while !Task.isCancelled {
          let now = (try? OutputVolume.level()) ?? 0
          if last.withLock({ abs($0 - now) > 0.004 }) {
            note("volume \(Int((now * 100).rounded()))")
            last.withLock { $0 = now }
          }
          try? await Task.sleep(for: .milliseconds(200))
        }
      }
      let voice = VoiceController(settings: UserDefaultsSettingsStore())
      let printer = Task { [events = voice.events()] in
        for await event in events {
          switch event {
          case .overMusic(let on): note(on ? "TOO LOUD TO HEAR ANYBODY" : "hears again")
          case .listening(let on): note("listening: \(on)")
          case .failed(let error): note("failed: \(error)")
          default: break
          }
        }
      }
      try? await voice.prepare()
      note("— it opens —")
      try? await voice.startListening()
      try? await Task.sleep(for: .seconds(15))
      note("— “make it 90 percent” —")
      SoundDucker.shared.end()
      try? OutputVolume.set(0.9)
      try? await Task.sleep(for: .seconds(7))
      note("— the shortcut —")
      await voice.listenClosely()
      try? await Task.sleep(for: .seconds(8))
      note("— closed —")
      await voice.stopListening()
      try? await Task.sleep(for: .seconds(2))
      (slider.cancel(), printer.cancel())
      try? OutputVolume.set(own)
      note("back at \(Int((own * 100).rounded()))")
      exit(0)
    }
    RunLoop.main.run()
    exit(0)
  }

  static let ownFlag = "--hear-own"

  /// The two ways to open a microphone beside each other: the one that's set, and the Mac's own as with wireless headphones. How soon the first
  /// sound comes, how much of it, how loud and how late. No words.
  static func bothWays() -> Never {
    setlinebuf(stdout)
    Task {
      for (name, source) in [
        ("the one that's set", MicrophoneSource()), ("the Mac's own", .ofTheMac()),
        ("set, once more", MicrophoneSource()), ("own, once more", .ofTheMac()),
      ] {
        do {
          let start = MonotonicTime.now()
          var (first, late, all) = (Double?.none, [Double](), [Float]())
          let sound = try await source.start()
          let end = Task {
            try? await Task.sleep(for: .seconds(4))
            await source.stop()
          }
          for await chunk in sound {
            let now = MonotonicTime.now()
            first = first ?? now.milliseconds(since: start)
            all += chunk.samples
            late.append(
              now.milliseconds(since: chunk.startedAt)
                - Double(chunk.samples.count) / AudioChunk.sampleRate * 1000)
          }
          await end.value
          let power = all.reduce(Float.zero) { $0 + $1 * $1 } / Float(max(all.count, 1))
          let seconds = Double(all.count) / AudioChunk.sampleRate
          print(
            String(
              format:
                "%@: first sound after %.0f ms, %.2f s of sound, %.1f dB, usually %.0f ms late, at most %.0f",
              name.padding(toLength: 20, withPad: " ", startingAt: 0), first ?? -1, seconds,
              10 * log10(max(power, 1e-12)), late.sorted()[late.count / 2], late.max() ?? -1))
        } catch { print("\(name): \(error)") }
      }
      exit(0)
    }
    RunLoop.main.run()
    exit(0)
  }

  static let callFlag = "--hear-call"

  private final class Heard: Sendable {
    private let samples = Mutex<[Float]>([])
    func add(_ new: [Float]) { samples.withLock { $0 += new } }
    func take() -> [Float] {
      samples.withLock { samples in
        defer { samples = [] }
        return samples
      }
    }
  }

  /// How the microphone does while another app makes a call: how much sound comes in and how loud it is, no words.
  /// `--hear-call other` is the other app. `scripts/hear.sh --call` runs both.
  static func duringCall(_ role: String?) -> Never {
    setlinebuf(stdout)
    Task {
      if role == "other" {
        await raw(voiceProcessing: true, seconds: 11)
        exit(0)
      }
      let source = MicrophoneSource()
      do {
        let start = MonotonicTime.now()
        let counted = Heard()
        let sound = try await source.start()
        let engine = ParakeetEngine()
        try await engine.prepare { _ in }
        let (copy, input) = AsyncStream<AudioChunk>.makeStream()
        let reader = Task {
          for await chunk in sound {
            counted.add(chunk.samples)
            input.yield(chunk)
          }
          print("the sound ended")
        }
        // Whether the sentence that's played gets through. No other word is shown.
        let words = Task {
          for try await case .transcript(let update) in engine.transcribe(copy) where update.isFinal
          {
            let seconds = Double(MonotonicTime.now().milliseconds(since: start)) / 1000
            // Words of the sentence that's played. Whatever else is said in the room stays unread.
            let known: Set = [
              "hey", "kaido", "text", "tell", "anna", "that", "i'm", "ten", "10", "minutes", "late",
              "running", "send",
            ]
            let all = update.text.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "'" }
              .map(String.init)
            print(
              String(format: "%5.1f s  ", seconds)
                + "called: \(WakePhrase.addresses(update.text)), "
                + all.map { known.contains($0) ? $0 : "·" }.joined(separator: " "))
          }
        }
        defer { words.cancel() }
        while MonotonicTime.now() - start < .seconds(18) {
          try await Task.sleep(for: .milliseconds(500))
          let samples = counted.take()
          let power = samples.reduce(Float.zero) { $0 + $1 * $1 } / Float(max(samples.count, 1))
          print(
            String(
              format: "%5.1f s  %4.0f %% of the sound  %.0f dB",
              Double(MonotonicTime.now().milliseconds(since: start)) / 1000,
              Double(samples.count) / 80, 10 * log10(max(power, 1e-12))))
        }
        reader.cancel()
        await source.stop()
      } catch { print("failed: \(error)") }
      exit(0)
    }
    RunLoop.main.run()
    exit(0)
  }

  /// The engine alone, channel by channel.
  private static func raw(voiceProcessing: Bool, seconds: Double) async {
    let engine = AVAudioEngine()
    let node = engine.inputNode
    if voiceProcessing {
      do { try node.setVoiceProcessingEnabled(true) } catch { return print("no voice processing") }
      // Other sound stays as loud as it is, so what's measured is only the microphone.
      node.voiceProcessingOtherAudioDuckingConfiguration = .init(
        enableAdvancedDucking: false, duckingLevel: .min)
    }
    let format = node.outputFormat(forBus: 0)
    print(
      "— \(voiceProcessing ? "voice processing" : "plain"): \(format.channelCount) channels, \(Int(format.sampleRate)) Hz —"
    )
    node.installTap(onBus: 0, bufferSize: 9600, format: format, block: meter())
    do { try engine.start() } catch { return print("engine: \(error)") }
    try? await Task.sleep(for: .seconds(seconds))
    engine.stop()
    node.removeTap(onBus: 0)
  }

  /// Made here, where nothing is isolated: the audio thread calls it.
  private static func meter() -> AVAudioNodeTapBlock {
    { buffer, _ in
      guard let data = buffer.floatChannelData, buffer.frameLength > 0 else { return }
      let count = Int(buffer.frameLength)
      let levels = (0..<Int(buffer.format.channelCount)).map { channel in
        let power = (0..<count).reduce(Float.zero) { $0 + data[channel][$1] * data[channel][$1] }
        return String(format: "%.0f", 10 * log10(max(power / Float(count), 1e-12)))
      }
      print("dB " + levels.joined(separator: " "))
    }
  }

  private static func show(_ events: AsyncStream<VoiceEvent>) async {
    var loudest: Float = 0
    var pitch: Float = 0
    var last = MonotonicTime.now()
    for await event in events {
      switch event {
      case .called: print("called by name")
      case .onCall(let on): print("on a call: \(on)")
      case .overMusic(let on): print("too loud to hear anybody: \(on)")
      case .level(let level):
        loudest = max(loudest, level)
        guard MonotonicTime.now() - last > .milliseconds(400) else { continue }
        print(String(format: "level %.2f  pitch %.2f", loudest, pitch))
        (loudest, last) = (0, .now())
      case .pitch(let value): pitch = value
      case .transcript(let update):
        print("heard\(update.isFinal ? " (final)" : ""): \(update.text)")
      case .speechStarted: print("speech")
      case .stopOverheard: print("stop, in another voice")
      case .speechEnded: print("silence")
      case .failed(let error): print("failed: \(error)")
      case .muted(let muted): print("muted: \(muted)")
      case .listening(let on): print("listening: \(on)")
      case .speaking, .bargeIn: break
      }
    }
  }
}
