import AVFoundation
import AgentTools
import AppKit
import ClaudeProvider
import InstantLayer
import Learning
import LocalProvider
import PracticeKit
import Voice
import Watcher
import WingsuitCore
import WingsuitMocks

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
      // `--past FILE`: invented tasks of earlier days, one in a line as "request => answer", to try whether they come to mind.
      var past: any TaskRemembering = NoPastTasks()
      if sentences.first == "--past", sentences.count > 1 {
        past = await earlierTasks(in: URL(filePath: sentences[1]))
        sentences.removeFirst(2)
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
        watcher: EvidenceWatcher(), settings: settings, past: past
      ) { parts in
        AgentTools.all(parts).filter { ["ax_press", "ax_set_value"].contains($0.definition.name) }
      }
      exit(0)
    }
    NSApplication.shared.run()
    exit(0)
  }

  static let imagineFlag = "--imagine"

  /// `--imagine MAC ENDPOINT NAME`: a model does tasks on a Mac that only exists in another program's memory. `research/tune/whole.py` runs it.
  /// `--imagine MAC plan NAME` is the same with the user's ChatGPT plan, `--imagine MAC here ID` with a model that's installed: the app starts
  /// it itself, exactly as it does for the user.
  static func imagine(_ words: [String]) -> Never {
    setlinebuf(stdout)
    NSApplication.shared.setActivationPolicy(.prohibited)
    guard words.count > 2, let mac = URL(string: words[0]), let base = URL(string: words[1]) else {
      print("--imagine MAC ENDPOINT NAME")
      exit(2)
    }
    Task {
      var settings = WingsuitSettings()
      settings.customEndpoint = CustomEndpoint(
        baseURL: base, model: words[2], contextTokens: 16_000)
      settings.engine = .local
      settings.isLearningEnabled = false
      var provider: any ModelProvider = ChatModelProvider(
        onThisMac: words[2], name: words[2], isTrained: words[2].hasPrefix("trained")
      ) { (base, nil) }
      if words[1] == "plan" {
        let endpoint = ChatGPTPlan.endpoint(model: words[2])
        (settings.customEndpoint, settings.engine) = (endpoint, .custom)
        provider = ChatModelProvider(endpoint: endpoint, account: account, isFast: true)
      }
      if words[1] == "claude" {
        settings = UserDefaultsSettingsStore().current
        (settings.customInstructions, settings.memories, settings.skills) = ("", [], [])
        (settings.engine, settings.isLearningEnabled) = (.claude, false)
        settings.claudeModel = words[2]
        provider = ClaudeModelProvider(
          secrets: KeychainStore(), settings: ImaginedRun.store(settings))
      }
      if words[1] == "here" {
        settings.localModel = words[2]
        guard let models = LocalModels(settings: ImaginedRun.store(settings)) else {
          print("This build came without models.")
          exit(1)
        }
        do {
          provider = try await models.provider { model, place in
            print("Holo here: \(model.displayName)")
            return ChatModelProvider(
              onThisMac: model.id, name: model.displayName,
              isTrained: model.actionFormat == .lines, place: place)
          }
          try await provider.warmUp()
        } catch {
          print("The model doesn't start: \(error)")
          exit(1)
        }
        installed = models
      }
      let useful: Set = [
        "ax_press", "ax_set_value", "open_app", "open_url", "mac", "search", "go_to", "look_at",
        "menu", "media", "set_volume", "quit_app", "read", "files", "calendar", "coding_project",
        "find_files",
      ]
      // IMAGINED_INSTANT=1: what's understood without a model is done without one, as in real life.
      let isWhole = ProcessInfo.processInfo.environment["IMAGINED_INSTANT"] == "1"
      let folder = ProcessInfo.processInfo.environment["IMAGINED_PLACES"]
      let memory = folder.map {
        TaskMemory(
          file: URL(filePath: $0).appending(path: "past-tasks.jsonl"),
          meaning: Bundle.main.url(forResource: "meaning", withExtension: "bin")
            ?? ProcessInfo.processInfo.environment["KAIDO_MEANING"].map { URL(filePath: $0) })
      }
      await ImaginedRun.run(
        at: mac, provider: provider, settings: settings, memory: memory,
        instant: isWhole
          ? {
            InstantCommands(
              catalog: $0.apps, actuator: $0.actuator, moves: $0.moves, clearDrawings: {})
          }
          : nil,
        listen: { sound, settings, instant in
          Self.ears.endEarly { words in
            instant.parse(words).map { $0.remainder == nil && $0.command.isQuick } ?? false
          }
          settings.update { ($0.voiceProfile, $0.speechEngine) = (nil, .parakeet) }
          let source = FileSpeech(url: sound)
          let voice = VoiceController(settings: settings, source: source, parakeet: Self.ears)
          try? await voice.prepare()
          return (voice, { source.began.value })
        },
        speculation: { LiveSpeculation(catalog: $0) },
        ask: { try await NameChecker($0).answer(to: $1, about: $2) },
        tools: { parts, files in
          AgentTools.all(parts, search: files).filter { useful.contains($0.definition.name) }
        })
      await installed?.unload()
      exit(0)
    }
    NSApplication.shared.run()
    exit(0)
  }

  /// In a file of its own, so the user's memory isn't touched.
  private static func earlierTasks(in list: URL) async -> any TaskRemembering {
    let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).jsonl")
    let meaning =
      Bundle.main.url(forResource: "meaning", withExtension: "bin")
      ?? ProcessInfo.processInfo.environment["KAIDO_MEANING"].map { URL(filePath: $0) }
    let before = TaskMemory(file: file, meaning: meaning)
    let lines = ((try? String(contentsOf: list, encoding: .utf8)) ?? "").split(separator: "\n")
    for (index, line) in lines.enumerated() {
      let parts = line.components(separatedBy: " => ")
      let time = Date(timeIntervalSinceNow: Double(index - lines.count - 9) * 86_400)
      await before.keep(PastTask(request: parts[0], answer: parts.last ?? "", at: time))
    }
    // As after a new start: what was done in the same run is in every request anyway.
    let memory = TaskMemory(file: file, meaning: meaning)
    print(
      "\(await memory.all().count) earlier tasks, \(meaning == nil ? "by their words" : "by their meaning")"
    )
    return memory
  }

  private static let account = ChatGPTAccount()
  /// Loaded once for all sound files.
  private static let ears = ParakeetEngine()
  /// Held for as long as tasks are running.
  private static var installed: LocalModels?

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
  /// When the first sound of the file was played.
  let began = Locked<MonotonicTime?>(nil)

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
      // Half a second of quiet comes first.
      began.value = start + .milliseconds(500)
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
