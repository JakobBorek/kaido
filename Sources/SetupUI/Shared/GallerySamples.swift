import AppKit
import Synchronization
import WingsuitCore

/// Made-up services for the gallery. They ask for nothing, save nothing and contact nobody, and all
/// their data is invented.
@MainActor
enum GallerySamples {
  static func services(
    _ change: (inout WingsuitSettings) -> Void = { _ in },
    key: String? = "sk-ant-test-0000000000003f9a",
    permissions: [PermissionKind: PermissionStatus] = [
      .screenRecording: .granted, .accessibility: .granted, .microphone: .granted,
    ],
    models: SampleModels.Situation = .installed, learning: LearningStatus = status,
    conflicts: [KeyCombo: String] = [:], plan: SamplePlan = SamplePlan()
  ) -> SetupServices {
    var settings = WingsuitSettings()
    settings.shortcut = .optionUp
    settings.teach("Kaido", heardAs: "kido")
    settings.teach("Subway Surfers", heardAs: "subway service")
    change(&settings)
    var services = SetupServices(
      settings: SampleSettings(settings), secrets: SampleSecrets(key),
      credentials: SampleCredentials(), hotkeys: SampleHotkeys(conflicts),
      permissions: SamplePermissions(permissions), usage: SampleUsage(), log: SampleLog())
    services.models = SampleModels(models)
    services.isSecret = { _ in false }
    (services.coding, services.phone) = (SampleCoding(), SamplePhone())
    services.voiceLearning = SampleTeacher()
    services.updater = SampleUpdater(current: 12)
    services.styleLearner = SampleStyle()
    services.speechEngines = [
      SampleSpeech(
        info: SpeechEngineInfo(
          kind: .parakeet, displayName: "Parakeet TDT 0.6B v3", downloadMegabytes: 460),
        isInstalled: false),
      SampleSpeech(
        info: SpeechEngineInfo(
          kind: .system, displayName: "Built into macOS", downloadMegabytes: 0),
        isInstalled: true),
    ]
    services.recorder = SampleRecorder()
    services.past = SamplePast()
    services.learning = SampleTrainer(status: learning)
    services.weeklySpend = { weeks }
    services.endpoints = SampleEndpoints()
    services.plan = plan
    services.logsFolder = FileManager.default.temporaryDirectory.appending(
      path: "wingsuit-gallery-logs")
    services.open = { _ in }
    return services
  }

  /// Monday, 4 January 2027, noon in UTC: the same picture on every day it's taken.
  nonisolated static let today = Date(timeIntervalSince1970: 1_799_064_000)

  nonisolated static let weeks: [WeeklySpend] = [4.1, 7.85, 0, 12.4, 9.2, 6.35].enumerated().map {
    WeeklySpend(start: today.addingTimeInterval(Double($0.offset - 5) * 604_800), usd: $0.element)
  }

  nonisolated static let status = LearningStatus(
    activity: .waiting("Waits until the Mac is idle and plugged in"), demonstrationCount: 2,
    episodeCount: 3,
    active: AdapterInfo(
      id: "2", baseModel: "local-4b", trainedAt: today, episodeCount: 42, successRate: 0.81,
      baselineSuccessRate: 0.69, medianStepMilliseconds: 2100))
}

final class SampleSettings: SettingsStoring {
  private let state: Mutex<WingsuitSettings>
  private let broadcaster = Broadcaster<WingsuitSettings>()
  init(_ settings: WingsuitSettings) { state = Mutex(settings) }
  var current: WingsuitSettings { state.withLock { $0 } }
  func update(_ change: @Sendable (inout WingsuitSettings) -> Void) {
    state.withLock { change(&$0) }
    broadcaster.send(current)
  }
  func changes() -> AsyncStream<WingsuitSettings> { broadcaster.subscribe() }
}

final class SampleSecrets: SecretStoring {
  private let key: Mutex<String?>
  init(_ key: String?) { self.key = Mutex(key) }
  func read(_ secret: SecretName) -> String? {
    secret == .claudeAPIKey ? key.withLock { $0 } : nil
  }
  func save(_ value: String, as secret: SecretName) { key.withLock { $0 = value } }
  func delete(_ secret: SecretName) { key.withLock { $0 = nil } }
}

/// The key's ending decides what happens: `billing`, `offline`, `slow` or `bad`.
struct SampleCredentials: CredentialChecking {
  func validate(apiKey: String) async throws -> [ModelInfo] {
    if apiKey.hasSuffix("billing") { throw ProviderError.billing("") }
    if apiKey.hasSuffix("offline") { throw ProviderError.network("") }
    if apiKey.hasSuffix("bad") { throw ProviderError.invalidCredential }
    if apiKey.hasSuffix("slow") { try await Task.sleep(for: .seconds(60)) }
    return [
      ModelInfo(id: "claude-opus-5-6", displayName: "Claude Opus 5.6"),
      ModelInfo(id: "claude-sonnet-5-6", displayName: "Claude Sonnet 5.6"),
    ]
  }
}

@MainActor
final class SampleHotkeys: HotkeyRegistering {
  var onPress: ((HotkeyAction, MonotonicTime) -> Void)?
  private static let names: [UInt16: String] = [49: "Space", 126: "↑"]
  private let conflicts: [KeyCombo: String]
  init(_ conflicts: [KeyCombo: String]) { self.conflicts = conflicts }
  func register(_ combo: KeyCombo, for action: HotkeyAction) throws {
    if let owner = conflicts[combo] { throw HotkeyError.taken(by: owner) }
  }
  func unregister(_ action: HotkeyAction) {}
  func systemConflict(for combo: KeyCombo) -> String? { conflicts[combo] }
  func displayName(for combo: KeyCombo) -> String {
    combo.modifiers.symbols
      + (Self.names[combo.keyCode]
        ?? LatinLayout.current?.character(for: combo.keyCode)?.uppercased() ?? "?")
  }
}

final class SamplePermissions: PermissionChecking {
  private let statuses: [PermissionKind: PermissionStatus]
  init(_ statuses: [PermissionKind: PermissionStatus]) { self.statuses = statuses }
  func status(of kind: PermissionKind) -> PermissionStatus { statuses[kind] ?? .notDetermined }
  func request(_ kind: PermissionKind) async -> PermissionStatus { status(of: kind) }
  func openSettings(for kind: PermissionKind) async {}
  func changes() -> AsyncStream<(PermissionKind, PermissionStatus)> {
    AsyncStream { $0.finish() }
  }
  func relaunch() async {}
}

struct SampleUsage: UsageTracking {
  var isUnused = false
  func record(_ event: UsageEvent) async {}
  func snapshot() async -> UsageSnapshot {
    if isUnused { return UsageSnapshot() }
    return UsageSnapshot(sessionUSD: 0.42, todayUSD: 1.18, weekUSD: 6.35, weeklyBudgetUSD: 20)
  }
  func checkBudget() async -> BudgetNotice? { nil }
}

struct SampleLog: ActionLogging {
  func log(_ entry: ActionLogEntry) {}
  func attach(_ image: EncodedImage, task: String) {}
  func rotate() async {}
  func flush() async {}
}

struct SampleModels: ModelInstalling {
  /// `plain`: the original is here, and the trained one is new.
  enum Situation: Sendable { case missing, paused, downloading, installed, full, plain }

  private var situation: Situation
  init(_ situation: Situation) { self.situation = situation }

  private static func model(
    _ id: String, _ name: String, _ about: String, files: [(String, Double)], memory: Int,
    isDefault: Bool = false
  ) -> LocalModelSpec {
    LocalModelSpec(
      id: id, displayName: name, role: .action, runtime: .llamaCpp, actionFormat: .guiOwl,
      repository: "", revision: "", license: "MIT",
      files: files.map { name, gigabytes in
        ModelFile(
          path: name, url: URL(filePath: "/dev/null"), sha256: name,
          bytes: Int64(gigabytes * 1_000_000_000))
      }, residentMegabytes: memory, isDefault: isDefault, about: about)
  }

  func catalog() -> ModelsLock {
    ModelsLock(models: [
      Self.model(
        "trained", "Holo for \(AppIdentity.name)",
        "Trained for \(AppIdentity.name): quicker, and better at finding its way around apps",
        files: [("holo", 3.43), ("learned", 0.024)], memory: 3700, isDefault: true),
      Self.model(
        "small", "Holo for \(AppIdentity.name), small", "The quickest. For short, clear tasks",
        files: [("tiny", 0.97)], memory: 1300),
      Self.model(
        "plain", "Holo 3.1 4B", "The original, made for using any computer",
        files: [("holo", 3.43)], memory: 3700),
    ])
  }

  func state(of model: LocalModelSpec) async -> ModelInstallState {
    switch situation {
    case .installed: model.isDefault ? .installed(URL(filePath: "/dev/null")) : .notInstalled
    case .paused: model.isDefault ? .partial(bytes: 1_200_000_000) : .notInstalled
    case .plain: model.id == "plain" ? .installed(URL(filePath: "/dev/null")) : .notInstalled
    case .missing, .downloading, .full: .notInstalled
    }
  }

  func install(_ model: LocalModelSpec) -> AsyncThrowingStream<DownloadProgress, any Error> {
    AsyncThrowingStream { continuation in
      if situation == .full {
        continuation.finish(
          throwing: ModelDownloadError.notEnoughDiskSpace(
            neededBytes: model.downloadBytes, availableBytes: 1_100_000_000))
      } else {
        continuation.yield(
          DownloadProgress(
            phase: .downloading, receivedBytes: model.downloadBytes * 2 / 5,
            totalBytes: model.downloadBytes, bytesPerSecond: 21_000_000))
      }
    }
  }

  func remove(_ model: LocalModelSpec) async throws {}
}

struct SampleSpeech: SpeechEngine {
  var info: SpeechEngineInfo
  var isInstalled: Bool
  func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {}
  func transcribe(_ audio: AsyncStream<AudioChunk>) -> AsyncThrowingStream<SpeechEvent, any Error> {
    AsyncThrowingStream { $0.finish() }
  }
  func unload() async {}
}

struct SampleRecorder: EpisodeRecording {
  var isRecording: Bool { false }
  func recordingChanges() -> AsyncStream<Bool> { AsyncStream { $0.finish() } }
  func begin(task: String, app: AppInfo?, source: EpisodeSource) async -> EpisodeID? { nil }
  func record(_ step: EpisodeStep, in episode: EpisodeID) async {}
  func finish(_ episode: EpisodeID, outcome: EpisodeOutcome) async {}
  func startDemonstration(of task: String) async throws {}
  func stopDemonstration() async -> EpisodeSummary? { nil }
  func delete(_ episodes: [EpisodeID]) async throws {}
  func episodes() async -> [EpisodeSummary] {
    [
      ("Rename the invoices by date and customer", EpisodeSource.demonstration, 14, 2.0),
      ("Put the meeting notes into the weekly report", .demonstration, 9, 26),
      ("Open Calculator and add 2 and 2", .agent, 4, 51),
    ].map { task, source, steps, hours in
      EpisodeSummary(
        id: EpisodeID(), task: task, appBundleID: nil, source: source, outcome: .success,
        stepCount: steps, startedAt: GallerySamples.today.addingTimeInterval(-hours * 3600))
    }
  }
}

struct SampleTrainer: LearningTraining {
  var status: LearningStatus
  func status() async -> LearningStatus { status }
  func changes() -> AsyncStream<LearningStatus> { AsyncStream { $0.finish() } }
  func train(now: Bool) async {}
  func pause() async {}
  func rollBack() async throws {}
}

struct SampleEndpoints: EndpointTesting {
  func models(at baseURL: URL, key: String?) async throws -> [OfferedModel] {
    CustomEndpoint.isLoopback(baseURL)
      ? [OfferedModel(id: "local-vision-8b")]
      : ["gpt-6.2-sol", "gpt-6-luna", "gpt-6.3-astra"].map { OfferedModel(id: $0) }
  }
}

/// Hears sentences without a microphone. The last step stays open, so a picture can be taken of it.
struct SampleTeacher: VoiceLearning {
  var steps: [VoiceLearningStep] = [.listening, .level(0.6), .heard(1), .heard(2)]
  var downloadMegabytes: Int { 29 }
  var isInstalled: Bool { get async { true } }
  func install(progress: @escaping @Sendable (Double) -> Void) async throws { progress(1) }
  func learn(sentences: Int) -> AsyncThrowingStream<VoiceLearningStep, any Error> {
    AsyncThrowingStream { output in
      for step in steps { output.yield(step) }
      if case .learned? = steps.last { output.finish() }
    }
  }
}

struct SampleStyle: StyleLearning {
  func describe(_ samples: [String]) async throws -> String {
    "Starts with hey and the first name.\nShort sentences, hardly any capitals.\nThanks people warmly, once.\nNo formal ending, just the first letter of the name."
  }
}

struct SampleUpdater: Updating {
  var current: Int
  var error: UpdateError?
  var installed: @Sendable (Int) -> Void = { _ in }
  func releases() async throws -> [Release] {
    [
      (14, "1.1.0", "2027-01-08", ["Answers while it still works.", "Two displays at once."]),
      (12, "1.0.1", "2026-12-28", ["Pictures finish faster."]),
      (10, "1.0.0", "2026-12-24", ["The first version for everybody."]),
    ].map { build, version, date, notes in
      Release(
        version: version, build: build, date: date, notes: notes,
        url: URL(filePath: "/nowhere"), size: 1, sha256: "", minimumSystem: "26.0")
    }
  }
  func install(_ release: Release, progress: @escaping @Sendable (Double) -> Void) async throws {
    if let error { throw error }
    installed(release.build)
  }
}

struct SamplePlan: PlanAccount {
  var email: String?
  func current() async -> String? { email }
  func signIn(opening open: @escaping @Sendable (URL) -> Void) async throws -> PlanSignIn {
    PlanSignIn(email: email ?? "alex@example.com", isFirst: false)
  }
  func signOut() async {}
  func models() async throws -> [OfferedModel] {
    [
      OfferedModel(id: "gpt-6.1-terra", name: "GPT-6.1 Terra"),
      OfferedModel(id: "gpt-6.2-sol", name: "GPT-6.2 Sol"),
      OfferedModel(id: "gpt-6-luna"), OfferedModel(id: "gpt-6.3-astra"),
    ]
  }
}

/// Four tasks of the days before.
private struct SamplePast: TaskRemembering {
  func keep(_ task: PastTask) async {}
  func recall(_ words: String, before: String?, limit: Int) async -> [PastTask] { [] }
  func forget(_ tasks: Set<UUID>?) async {}
  func warmUp() async {}
  func all() async -> [PastTask] {
    [
      ("Make a study plan for the biology exam", "Six days, one chapter each."),
      ("Find a birthday present for Mia", "Three ideas: a pottery class, a glaze set, a book."),
      ("Book a table for four on Friday", "Booked for 7:30 PM."),
      ("Rename the holiday photos by date", "84 photos renamed."),
    ].enumerated().map { index, task in
      PastTask(
        request: task.0, answer: task.1,
        at: GallerySamples.today.addingTimeInterval(Double(-index * 5 - 1) * 86_400))
    }
  }
}
