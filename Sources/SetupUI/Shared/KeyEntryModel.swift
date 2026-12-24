import Observation
import WingsuitCore

/// What a pasted key looks like once everything that can't belong to it is gone.
enum APIKeyText {
  /// Removes blanks, line breaks and invisible marks. Copying from right-to-left text or a PDF adds
  /// direction marks that nobody can see.
  static func clean(_ pasted: String) -> String {
    var kept = String.UnicodeScalarView()
    for scalar in pasted.unicodeScalars where !scalar.properties.isWhitespace {
      switch scalar.properties.generalCategory {
      case .control, .format: continue
      default: kept.append(scalar)
      }
    }
    return String(kept)
  }

  /// Whether it can be a Claude key at all. Anything else on the clipboard, such as a password,
  /// must not be sent anywhere.
  static func isPlausible(_ key: String) -> Bool {
    key.hasPrefix("sk-ant-")
      && key.unicodeScalars.allSatisfy {
        $0.isASCII && ($0.properties.isAlphabetic || $0.properties.numericType != nil)
          || $0 == "-" || $0 == "_"
      }
  }

  /// All that's ever shown of a saved key.
  static func masked(_ key: String) -> String {
    "sk-ant-••••••••" + (key.count > 20 ? String(key.suffix(4)) : "")
  }
}

/// Entering, checking and removing the Claude key. Used by onboarding and Settings.
///
/// The key passes through here on its way to the Keychain. It's never logged, never kept after it was
/// saved, and never shown again except for its last four characters.
@MainActor
@Observable
final class KeyEntryModel {
  enum Stored: Equatable {
    case unknown, none
    case saved(masked: String)
    case unreadable
  }

  enum Activity: Equatable { case idle, checking, removing }

  private(set) var stored = Stored.unknown
  private(set) var activity = Activity.idle
  private(set) var problem: SetupProblem?
  /// The saved key was accepted while this window was open.
  private(set) var isVerified = false
  /// What the key gives access to. Known after a check.
  private(set) var models: [ModelInfo] = []
  private(set) var isReplacing = false
  var draft = "" {
    didSet { if draft != oldValue, !draft.isEmpty { problem = nil } }
  }

  @ObservationIgnored private let secrets: any SecretStoring
  @ObservationIgnored private let checker: any CredentialChecking
  /// Grows with every new operation, so a reply to an abandoned one changes nothing.
  @ObservationIgnored private var generation = 0

  init(secrets: any SecretStoring, checker: any CredentialChecking) {
    self.secrets = secrets
    self.checker = checker
  }

  var hasKey: Bool { if case .saved = stored { true } else { false } }
  var showsField: Bool { isReplacing || stored == .none || stored == .unreadable }
  var canSubmit: Bool { activity == .idle && !APIKeyText.clean(draft).isEmpty }

  /// Finds out whether a key is saved. The Keychain can take a while, so it never runs on the main
  /// thread.
  func load() async {
    let secrets = secrets
    let current = generation
    let found = await Task.detached {
      Result { try secrets.read(.claudeAPIKey).map(APIKeyText.masked) }
    }.value
    guard current == generation else { return }
    switch found {
    case .success(let masked?): stored = .saved(masked: masked)
    case .success(nil): stored = .none
    case .failure: stored = .unreadable
    }
  }

  /// Checks the pasted key and saves it if it works. Returns whether it's saved.
  @discardableResult
  func submit() async -> Bool {
    guard activity == .idle else { return false }
    let key = APIKeyText.clean(draft)
    guard !key.isEmpty else {
      problem = SetupProblem(checkingKey: ProviderError.missingCredential)
      return false
    }
    guard APIKeyText.isPlausible(key) else {
      problem = SetupProblem(
        message: "That isn’t a Claude API key. They start with “sk-ant-”.",
        link: SetupLinks.link("Open Your Keys", SetupLinks.keys))
      return false
    }
    let current = begin(.checking)
    do {
      let found = try await checker.validate(apiKey: key)
      guard current == generation else { return false }
      let secrets = secrets
      let saved = await Task.detached { Result { try secrets.save(key, as: .claudeAPIKey) } }.value
      guard current == generation else { return false }
      activity = .idle
      guard case .success = saved else {
        problem = .keychainLocked
        return false
      }
      models = found
      stored = .saved(masked: APIKeyText.masked(key))
      isVerified = true
      isReplacing = false
      draft = ""
      return true
    } catch {
      guard current == generation else { return false }
      activity = .idle
      problem = SetupProblem(checkingKey: error)
      return false
    }
  }

  /// Checks the key that's already saved, which also loads the model list. Free of charge.
  func verify() async {
    guard activity == .idle, hasKey else { return }
    let current = begin(.checking)
    let secrets = secrets
    let read = await Task.detached { Result { try secrets.read(.claudeAPIKey) } }.value
    guard current == generation else { return }
    do {
      guard let key = try read.get() else {
        activity = .idle
        stored = .none
        return
      }
      let found = try await checker.validate(apiKey: key)
      guard current == generation else { return }
      models = found
      isVerified = true
    } catch {
      guard current == generation else { return }
      isVerified = false
      problem = SetupProblem(checkingKey: error)
    }
    activity = .idle
  }

  func remove() async {
    guard activity == .idle else { return }
    let current = begin(.removing)
    let secrets = secrets
    let removed = await Task.detached { Result { try secrets.delete(.claudeAPIKey) } }.value
    guard current == generation else { return }
    activity = .idle
    switch removed {
    case .success:
      stored = .none
      isVerified = false
      isReplacing = false
      models = []
    case .failure:
      problem = SetupProblem(
        message: "The key couldn’t be removed because the Keychain is locked. Unlock it and try "
          + "again.", canRetry: true)
    }
  }

  func startReplacing() {
    guard activity == .idle else { return }
    problem = nil
    isReplacing = true
  }

  /// Stops a check and forgets what was typed. Also called when the window closes.
  func cancel() {
    generation += 1
    activity = .idle
    isReplacing = false
    problem = nil
    draft = ""
  }

  private func begin(_ next: Activity) -> Int {
    generation += 1
    activity = next
    problem = nil
    return generation
  }
}
