import AppKit
import Foundation
import WingsuitCore
import WingsuitMocks

@testable import SetupUI

let testKey = "sk-ant-test-abcdefghijklmnop1234"

/// Holds every check until the test lets it go, and remembers which keys were sent.
final class GatedChecker: CredentialChecking {
  let asked = Locked<[String]>([])
  private let gate = Locked<[CheckedContinuation<Void, Never>]>([])
  private let result: @Sendable () throws -> [ModelInfo]

  init(_ result: @escaping @Sendable () throws -> [ModelInfo] = { [] }) { self.result = result }

  func validate(apiKey: String) async throws -> [ModelInfo] {
    await withCheckedContinuation { continuation in
      gate.update { $0.append(continuation) }
      asked.update { $0.append(apiKey) }
    }
    return try result()
  }

  func release() {
    gate.update { waiting in
      defer { waiting = [] }; return waiting
    }.forEach { $0.resume() }
  }
}

/// Answers at once, with an error or a model list.
struct FixedChecker: CredentialChecking {
  var error: ProviderError?
  let asked = Locked<[String]>([])

  func validate(apiKey: String) async throws -> [ModelInfo] {
    asked.update { $0.append(apiKey) }
    if let error { throw error }
    return [ModelInfo(id: "claude-opus-5-6", displayName: "Claude Opus 5.6")]
  }
}

struct LockedKeychain: SecretStoring {
  struct Locked: Error {}
  func read(_ secret: SecretName) throws -> String? { throw Locked() }
  func save(_ value: String, as secret: SecretName) throws { throw Locked() }
  func delete(_ secret: SecretName) throws { throw Locked() }
}

/// Names keys through a real U.S. layout, like the real one does on any keyboard.
@MainActor
final class NamingHotkeys: HotkeyRegistering {
  var onPress: ((HotkeyAction, MonotonicTime) -> Void)?
  var registered: [HotkeyAction: KeyCombo] = [:]
  var system: [KeyCombo: String] = [:]
  var otherApps: Set<KeyCombo> = []
  var layout = LatinLayout.named("com.apple.keylayout.US")

  func register(_ combo: KeyCombo, for action: HotkeyAction) throws {
    if let owner = system[combo] { throw HotkeyError.taken(by: owner) }
    if otherApps.contains(combo) { throw HotkeyError.taken(by: nil) }
    registered[action] = combo
  }
  func unregister(_ action: HotkeyAction) { registered[action] = nil }
  func systemConflict(for combo: KeyCombo) -> String? { system[combo] }
  func displayName(for combo: KeyCombo) -> String {
    let special: [UInt16: String] = [49: "Space", 53: "Esc", 36: "↩", 122: "F1"]
    return combo.modifiers.symbols
      + (special[combo.keyCode] ?? layout?.character(for: combo.keyCode)?.uppercased() ?? "?")
  }
}

/// Waits until something becomes true. Fails the test through the caller's own check when it doesn't.
///
/// Other tests can hold the main thread for seconds on a busy Mac. So time alone never ends the wait:
/// it also has to have looked often enough for the work it waits for to get its turn.
@MainActor
func eventually(
  within limit: Duration = .seconds(10), _ condition: @MainActor () async -> Bool
) async -> Bool {
  let end = ContinuousClock.now + limit
  var looks = 0
  while ContinuousClock.now < end || looks < 200 {
    if await condition() { return true }
    looks += 1
    try? await Task.sleep(for: .milliseconds(5))
  }
  return await condition()
}

/// An engine that's there and does nothing.
struct SilentEngine: SpeechEngine {
  let info = SpeechEngineInfo(kind: .parakeet, displayName: "P", downloadMegabytes: 460)
  var isInstalled: Bool { true }
  func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {}
  func transcribe(_ audio: AsyncStream<AudioChunk>) -> AsyncThrowingStream<SpeechEvent, any Error> {
    AsyncThrowingStream { $0.finish() }
  }
  func unload() async {}
}

@MainActor
func makeServices(
  settings: InMemorySettingsStore = InMemorySettingsStore(),
  secrets: any SecretStoring = InMemorySecretStore(),
  checker: any CredentialChecking = MockCredentialChecker(),
  hotkeys: any HotkeyRegistering = NamingHotkeys(),
  permissions: any PermissionChecking = MockPermissions.allGranted(),
  models: (any ModelInstalling)? = nil, hasVoice: Bool = true
) -> SetupServices {
  var services = SetupServices(
    settings: settings, secrets: secrets, credentials: checker, hotkeys: hotkeys,
    permissions: permissions, usage: MockUsageTracker(), log: MockActionLog())
  services.models = models
  services.speechEngines = hasVoice ? [SilentEngine()] : []
  services.logsFolder = FileManager.default.temporaryDirectory.appending(
    path: "setup-tests-\(UUID().uuidString)")
  services.open = { _ in }
  return services
}
