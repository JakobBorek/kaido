import Foundation
import WingsuitCore

public final class InMemorySettingsStore: SettingsStoring {
  private let state: Locked<WingsuitSettings>
  private let broadcaster = Broadcaster<WingsuitSettings>()

  public init(_ settings: WingsuitSettings = WingsuitSettings()) { state = Locked(settings) }

  public var current: WingsuitSettings { state.value }

  public func update(_ change: @Sendable (inout WingsuitSettings) -> Void) {
    broadcaster.send(
      state.update {
        change(&$0); return $0
      })
  }

  public func changes() -> AsyncStream<WingsuitSettings> { broadcaster.subscribe() }
}

public final class InMemorySecretStore: SecretStoring {
  private let secrets: Locked<[SecretName: String]>
  public init(_ secrets: [SecretName: String] = [:]) { self.secrets = Locked(secrets) }
  public func read(_ secret: SecretName) throws -> String? { secrets.value[secret] }
  public func save(_ value: String, as secret: SecretName) throws {
    secrets.update { $0[secret] = value }
  }
  public func delete(_ secret: SecretName) throws {
    secrets.update { _ = $0.removeValue(forKey: secret) }
  }
}

/// Accepts keys that start with `sk-ant-test`.
public struct MockCredentialChecker: CredentialChecking {
  public init() {}
  public func validate(apiKey: String) async throws -> [ModelInfo] {
    guard apiKey.hasPrefix("sk-ant-test") else { throw ProviderError.invalidCredential }
    return [
      ModelInfo(id: "claude-opus-5-6", displayName: "Claude Opus 5.6"),
      ModelInfo(id: "claude-sonnet-5-6", displayName: "Claude Sonnet 5.6"),
    ]
  }
}

public final class MockPermissions: PermissionChecking {
  public let statuses: Locked<[PermissionKind: PermissionStatus]>
  public let requested = Locked<[PermissionKind]>([])
  public let openedSettings = Locked<[PermissionKind]>([])
  public let relaunches = Locked(0)
  private let broadcaster = Broadcaster<(PermissionKind, PermissionStatus)>()

  public init(_ statuses: [PermissionKind: PermissionStatus] = [:]) {
    self.statuses = Locked(statuses)
  }

  /// Everything granted.
  public static func allGranted() -> MockPermissions {
    MockPermissions(
      Dictionary(uniqueKeysWithValues: PermissionKind.allCases.map { ($0, .granted) }))
  }

  public func status(of kind: PermissionKind) -> PermissionStatus {
    statuses.value[kind] ?? .notDetermined
  }

  public func request(_ kind: PermissionKind) async -> PermissionStatus {
    requested.update { $0.append(kind) }
    return status(of: kind)
  }

  public func openSettings(for kind: PermissionKind) async {
    openedSettings.update { $0.append(kind) }
  }

  public func changes() -> AsyncStream<(PermissionKind, PermissionStatus)> {
    broadcaster.subscribe()
  }

  public func relaunch() async { relaunches.update { $0 += 1 } }

  /// The user flips a switch in System Settings.
  public func set(_ kind: PermissionKind, to status: PermissionStatus) {
    statuses.update { $0[kind] = status }
    broadcaster.send((kind, status))
  }
}

public final class MockFileSearch: FileSearching {
  public let files: Locked<[FoundFile]>
  public let queries = Locked<[FileQuery]>([])
  public init(_ files: [FoundFile] = []) { self.files = Locked(files) }
  public func search(_ query: FileQuery, limit: Int) async throws -> [FoundFile] {
    queries.update { $0.append(query) }
    return Array(files.value.prefix(limit))
  }
}

public final class MockChatStore: ChatStoring {
  private let chats: Locked<[ChatTranscript]>
  public init(_ chats: [ChatTranscript] = []) { self.chats = Locked(chats) }
  public func conversations() async -> [ChatTranscript] { chats.value }
  public func save(_ transcript: ChatTranscript) async throws {
    chats.update { chats in
      chats.removeAll { $0.id == transcript.id }
      chats.insert(transcript, at: 0)
    }
  }
  public func delete(_ id: UUID) async throws { chats.update { $0.removeAll { $0.id == id } } }
}

/// Records step counts and outcomes, never pictures. Off by default, like the real one.
public final class MockEpisodeRecorder: EpisodeRecording {
  public let isEnabled: Locked<Bool>
  public let summaries = Locked<[EpisodeSummary]>([])
  private let demonstration = Locked<EpisodeID?>(nil)
  private let broadcaster = Broadcaster<Bool>()

  public init(isEnabled: Bool = false) { self.isEnabled = Locked(isEnabled) }

  public var isRecording: Bool { demonstration.value != nil }
  public func recordingChanges() -> AsyncStream<Bool> { broadcaster.subscribe() }

  public func begin(task: String, app: AppInfo?, source: EpisodeSource) async -> EpisodeID? {
    guard isEnabled.value else { return nil }
    let id = EpisodeID()
    summaries.update {
      $0.append(
        EpisodeSummary(
          id: id, task: task, appBundleID: app?.bundleID, source: source, outcome: .abandoned,
          stepCount: 0, startedAt: Date()))
    }
    return id
  }

  public func record(_ step: EpisodeStep, in episode: EpisodeID) async {
    edit(episode) { $0.stepCount += 1 }
  }

  public func finish(_ episode: EpisodeID, outcome: EpisodeOutcome) async {
    edit(episode) { $0.outcome = outcome }
  }

  public func startDemonstration(of task: String) async throws {
    demonstration.value = await begin(task: task, app: nil, source: .demonstration)
    broadcaster.send(isRecording)
  }

  public func stopDemonstration() async -> EpisodeSummary? {
    guard let id = demonstration.value else { return nil }
    demonstration.value = nil
    broadcaster.send(false)
    await finish(id, outcome: .success)
    return summaries.value.first { $0.id == id }
  }

  public func episodes() async -> [EpisodeSummary] { summaries.value }
  public func delete(_ episodes: [EpisodeID]) async throws {
    summaries.update { $0.removeAll { episodes.contains($0.id) } }
  }

  private func edit(_ id: EpisodeID, _ change: (inout EpisodeSummary) -> Void) {
    summaries.update { summaries in
      guard let index = summaries.firstIndex(where: { $0.id == id }) else { return }
      change(&summaries[index])
    }
  }
}

public final class MockExampleRetriever: ExampleRetrieving {
  public let stored: Locked<[FewShotExample]>
  public init(_ examples: [FewShotExample] = []) { stored = Locked(examples) }
  public func examples(for task: String, app: AppInfo?, limit: Int) async -> [FewShotExample] {
    Array(stored.value.prefix(limit))
  }
}

public final class MockLearningTrainer: LearningTraining {
  public let current: Locked<LearningStatus>
  private let broadcaster = Broadcaster<LearningStatus>()
  public init(_ status: LearningStatus = LearningStatus()) { current = Locked(status) }
  public func status() async -> LearningStatus { current.value }
  public func changes() -> AsyncStream<LearningStatus> { broadcaster.subscribe() }
  public func train(now: Bool) async { set { $0.activity = .training(progress: 0) } }
  public func pause() async { set { $0.activity = .idle } }
  public func rollBack() async throws {
    set {
      $0.active = $0.previous
      $0.previous = nil
    }
  }
  public func set(_ change: (inout LearningStatus) -> Void) {
    broadcaster.send(
      current.update {
        change(&$0); return $0
      })
  }
}

/// "Downloads" a small made-up model.
public final class MockModelInstaller: ModelInstalling {
  public static let model = LocalModelSpec(
    id: "mock-4b", displayName: "Mock 4B", role: .action, runtime: .llamaCpp,
    actionFormat: .guiOwl, repository: "example/mock", revision: "0", license: "MIT",
    files: [
      ModelFile(
        path: "model.gguf", url: URL(filePath: "/dev/null"), sha256: "", bytes: 3_000_000_000)
    ], residentMegabytes: 4000, isDefault: true)

  public let installed = Locked<Set<String>>([])
  private let stepInterval: Duration
  public init(stepInterval: Duration = .zero) { self.stepInterval = stepInterval }

  public func catalog() -> ModelsLock { ModelsLock(models: [Self.model]) }

  public func state(of model: LocalModelSpec) async -> ModelInstallState {
    installed.value.contains(model.id)
      ? .installed(URL(filePath: "/tmp/\(model.id)")) : .notInstalled
  }

  public func install(
    _ model: LocalModelSpec
  ) -> AsyncThrowingStream<DownloadProgress, any Error> {
    AsyncThrowingStream { continuation in
      let task = Task { [installed, stepInterval] in
        let total = model.downloadBytes
        for step in 1...20 {
          if stepInterval > .zero { try? await Task.sleep(for: stepInterval) }
          if Task.isCancelled {
            continuation.finish(throwing: ModelDownloadError.cancelled)
            return
          }
          continuation.yield(
            DownloadProgress(
              phase: .downloading, receivedBytes: total * Int64(step) / 20, totalBytes: total,
              bytesPerSecond: 48_000_000))
        }
        continuation.yield(
          DownloadProgress(phase: .verifying, receivedBytes: total, totalBytes: total))
        installed.update { _ = $0.insert(model.id) }
        continuation.yield(
          DownloadProgress(phase: .finished, receivedBytes: total, totalBytes: total))
        continuation.finish()
      }
      continuation.onTermination = { _ in task.cancel() }
    }
  }

  public func remove(_ model: LocalModelSpec) async throws {
    installed.update { _ = $0.remove(model.id) }
  }
}

/// Writes scripted text.
public final class MockLocalRuntime: LocalRuntime {
  public let replies: Locked<[String]>
  public let requests = Locked<[LocalGenerationRequest]>([])
  private let loaded = Locked(false)
  public init(_ replies: [String] = []) { self.replies = Locked(replies) }

  public var isLoaded: Bool { loaded.value }
  public func load(_ model: LocalModelSpec, at folder: URL, adapters: [URL]) async throws {
    loaded.value = true
  }
  public func unload() async { loaded.value = false }

  public func generate(
    _ request: LocalGenerationRequest
  ) -> AsyncThrowingStream<LocalGenerationEvent, any Error> {
    requests.update { $0.append(request) }
    let reply = replies.update { $0.isEmpty ? "" : $0.removeFirst() }
    return AsyncThrowingStream { continuation in
      for piece in reply.split(separator: " ", omittingEmptySubsequences: false) {
        continuation.yield(.text(piece + " "))
      }
      continuation.yield(
        .finished(
          LocalGenerationStats(
            promptTokens: 1500, cachedTokens: 1000, outputTokens: 40,
            timeToFirstToken: .milliseconds(400), tokensPerSecond: 45)))
      continuation.finish()
    }
  }

  public func residentMegabytes() async -> Int? { loaded.value ? 4000 : nil }
}

extension AgentDependencies {
  /// All mocks. Change single fields afterwards:
  ///
  ///     var dependencies = AgentDependencies.mock(provider: MockProvider([…]))
  ///     dependencies.safety = MockSafety { … }
  public static func mock(
    provider: any ModelProvider = MockProvider(), settings: WingsuitSettings = WingsuitSettings()
  ) -> AgentDependencies {
    let frames = MockFrameSource()
    let encoder = MockFrameEncoder()
    let accessibility = MockAccessibility(
      AXSnapshot(
        app: AppInfo(bundleID: "com.apple.TextEdit", name: "TextEdit", pid: 100),
        windowTitle: "Untitled",
        elements: [
          AXElement(
            id: "e1", role: "Button", label: "Save",
            frame: ScreenRect(x: 100, y: 100, width: 60, height: 24), isPressable: true),
          AXElement(
            id: "e2", role: "TextField", label: "Name", value: "",
            frame: ScreenRect(x: 100, y: 140, width: 300, height: 24), isFocused: true,
            isEditable: true),
        ]))
    let steering: Set = [
      "annotate", "clear_annotations", "request_review", "say", "ask_user", "switch_display",
      "take_dictation",
      "task_done",
    ]
    return AgentDependencies(
      settings: InMemorySettingsStore(settings), events: AgentEventBus(),
      provider: { _ in provider }, displays: MockDisplayManager([.macBook, .external]),
      frames: frames, encoder: encoder,
      screenshots: MockScreenshotPrefetcher(source: frames, encoder: encoder),
      accessibility: accessibility, accessibilityActions: accessibility,
      compactor: MockAXCompactor(), watcher: MockChangeWatcher(), actuator: MockActuator(),
      takeover: MockTakeoverMonitor(), overlay: MockOverlay(), instant: MockInstantLayer(),
      apps: MockAppCatalog(),
      tools: ToolCatalog.all.filter { !steering.contains($0.name) }.map { MockTool($0) },
      safety: MockSafety(), reviews: MockReviewer(), usage: MockUsageTracker(),
      log: MockActionLog(), permissions: MockPermissions.allGranted(), voice: MockVoice(),
      speculation: MockSpeculation(), sounds: MockSoundPlayer(), recorder: MockEpisodeRecorder(),
      examples: MockExampleRetriever())
  }
}
