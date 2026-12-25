import AVFoundation
import AgentTools
import AppKit
import ClaudeProvider
import PracticeKit
import Voice
import Watcher
import WingsuitCore

/// `Kaido --talk "sentence" "next sentence"`: the user's own Claude key, but only the practice window. Costs a few
/// cents. `scripts/talk.sh` runs it.
@MainActor
enum LiveTalk {
  static let flag = "--talk"
  static let withoutModel = "--without-model"

  static func run(_ sentences: [String]) -> Never {
    setlinebuf(stdout)
    NSApplication.shared.setActivationPolicy(.accessory)
    Task {
      let store = UserDefaultsSettingsStore()
      var settings = store.current
      settings.customInstructions = ""
      settings.memories = []
      settings.skills = []
      settings.isLearningEnabled = false
      // Without the model the key stays untouched, so a new build doesn't ask for the password.
      let isAlone = sentences.first == withoutModel
      let isPlain = sentences.first == plainInterface
      if isPlain { settings.engine = .custom }
      var sentences = sentences
      if sentences.first == "--models" {
        let models = try? await ChatGPTAccount().models()
        print((models ?? []).map { "\($0.id) \($0.name ?? "")" }.joined(separator: "\n"))
        exit(0)
      }
      // `--model NAME`: another model of the plan than the one in Settings, to compare them.
      if sentences.first == "--model", sentences.count > 1 {
        settings.customEndpoint = ChatGPTPlan.endpoint(model: sentences[1])
        settings.engine = .custom
        sentences.removeFirst(2)
      }
      // `--endpoint http://127.0.0.1:1234/v1 NAME`: a server on this Mac, to try a model before it's offered.
      var trial: (any ModelProvider)?
      if sentences.first == "--endpoint", sentences.count > 2, let base = URL(string: sentences[1])
      {
        let endpoint = CustomEndpoint(baseURL: base, model: sentences[2], contextTokens: 16_000)
        settings.customEndpoint = endpoint
        let isTrained = sentences[2].hasPrefix("trained")
        let isSmall = isTrained || sentences[2].hasPrefix("small")
        settings.engine = isSmall ? .local : .custom
        // With "small" or "trained" in front of the name it's asked the way the app asks its own small models.
        trial =
          isSmall
          ? ChatModelProvider(onThisMac: sentences[2], name: sentences[2], isTrained: isTrained) {
            (base, nil)
          }
          : try? ChatModelProvider(endpoint: endpoint, secrets: Borrowed(key: nil, base: base))
        sentences.removeFirst(3)
      }
      let provider: (any ModelProvider)? =
        trial ?? (isAlone ? nil : isPlain ? plainClaude() : chosen(settings, store))
      // The app's own tools, but only those that stay inside the practice window.
      await PracticeTalk.run(
        isAlone || isPlain ? Array(sentences.dropFirst()) : sentences, provider: provider,
        backup: settings.onBackupPlan.map { chosen($0, store) },
        watcher: EvidenceWatcher(), settings: settings
      ) { parts in
        AgentTools.all(parts).filter { ["ax_press", "ax_set_value"].contains($0.definition.name) }
      }
      exit(0)
    }
    NSApplication.shared.run()
    exit(0)
  }

  private static let account = ChatGPTAccount()

  /// What the user has chosen in Settings.
  private static func chosen(
    _ settings: WingsuitSettings, _ store: UserDefaultsSettingsStore
  ) -> any ModelProvider {
    if settings.engine == .custom, let endpoint = settings.customEndpoint, endpoint.usesPlan == true
    {
      return ChatModelProvider(
        endpoint: endpoint, account: account,
        isFast: ProcessInfo.processInfo.environment["KAIDO_SLOW"] == nil)
    }
    return ClaudeModelProvider(secrets: KeychainStore(), settings: store)
  }

  /// `--plain-interface`: Claude over the interface other companies offer, with the key that's there anyway. A real
  /// test of `ChatModelProvider` without anyone else's key.
  static let plainInterface = "--plain-interface"

  private static func plainClaude() -> (any ModelProvider)? {
    let base = URL(string: "https://api.anthropic.com/v1")!
    let key = (try? KeychainStore().read(.claudeAPIKey)) ?? nil
    let endpoint = CustomEndpoint(
      baseURL: base, model: "claude-haiku-5-5", price: ModelPrice(input: 0.1, output: 0.5),
      contextTokens: 200_000)
    return try? ChatModelProvider(endpoint: endpoint, secrets: Borrowed(key: key, base: base))
  }

  private struct Borrowed: SecretStoring {
    var key: String?
    var base: URL
    func read(_ secret: SecretName) throws -> String? { key.map { BoundKey.pack($0, for: base) } }
    func save(_ value: String, as secret: SecretName) throws {}
    func delete(_ secret: SecretName) throws {}
  }

  static let dictationFlag = "--dictate"

  /// `--dictate FILE`: a sound file in place of the microphone.
  static func dictate(_ path: String) -> Never {
    setlinebuf(stdout)
    NSApplication.shared.setActivationPolicy(.accessory)
    Task {
      let store = UserDefaultsSettingsStore()
      let voice = VoiceController(settings: store, source: FileSpeech(url: URL(filePath: path)))
      await PracticeTalk.dictate(voice, settings: store.current)
      exit(0)
    }
    NSApplication.shared.run()
    exit(0)
  }
}

/// Plays a 16 kHz file into the recognizer as fast as somebody speaks.
private struct FileSpeech: AudioSource {
  var url: URL

  func start() async throws -> AsyncStream<AudioChunk> {
    let file = try AVAudioFile(forReading: url)
    guard
      let buffer = AVAudioPCMBuffer(
        pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
    else { throw VoiceError.noInputDevice }
    try file.read(into: buffer)
    guard let data = buffer.floatChannelData?[0] else { throw VoiceError.noInputDevice }
    let speech = Array(UnsafeBufferPointer(start: data, count: Int(buffer.frameLength)))
    let samples = [Float](repeating: 0, count: 8000) + speech + [Float](repeating: 0, count: 64000)
    return AsyncStream { output in
      let start = MonotonicTime.now()
      let job = Task {
        for offset in stride(from: 0, to: samples.count, by: 320) {
          let chunk = AudioChunk(
            samples: Array(samples[offset..<min(offset + 320, samples.count)]),
            startedAt: start + .seconds(Double(offset) / 16000))
          let wait = chunk.startedAt + chunk.duration - .now()
          if wait > .zero { try? await Task.sleep(for: wait) }
          output.yield(chunk)
        }
      }
      output.onTermination = { _ in job.cancel() }
    }
  }

  func stop() async {}
}
