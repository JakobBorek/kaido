import Foundation
import Observation
import WingsuitCore

/// Signing in with ChatGPT, so the user's plan pays instead of a key.
@MainActor
@Observable
final class PlanModel {
  private(set) var email: String?
  private(set) var isSigningIn = false
  private(set) var problem: SetupProblem?
  /// Told once, after the very first sign-in.
  var isWelcoming = false

  @ObservationIgnored private let account: (any PlanAccount)?
  @ObservationIgnored let settings: SettingsMirror
  @ObservationIgnored private let open: @MainActor @Sendable (URL) -> Void
  @ObservationIgnored private var attempt: Task<PlanSignIn, any Error>?

  init(
    account: (any PlanAccount)?, settings: SettingsMirror,
    open: @escaping @MainActor @Sendable (URL) -> Void
  ) {
    self.account = account
    self.settings = settings
    self.open = open
  }

  var isAvailable: Bool { account != nil }
  var isSignedIn: Bool { email != nil }
  /// Tasks run on the plan now.
  var isInUse: Bool { settings.values.engine == .custom && isChosen }
  /// It's what "your own provider" means at the moment.
  var isChosen: Bool { settings.values.customEndpoint?.usesPlan == true }

  func load() async {
    guard let account, !isSigningIn else { return }
    email = await account.current()
    guard email != nil, isChosen else { return }
    await offerModels()
  }

  /// Opens the browser, waits for the user, and uses the plan from then on.
  @discardableResult
  func signIn() async -> Bool {
    guard let account, attempt == nil else { return false }
    problem = nil
    isSigningIn = true
    defer {
      isSigningIn = false
      attempt = nil
    }
    let open = open
    let task = Task { try await account.signIn { url in Task { @MainActor in open(url) } } }
    attempt = task
    do {
      let result = try await task.value
      email = result.email
      use()
      await offerModels()
      isWelcoming = result.isFirst
      return true
    } catch {
      if !task.isCancelled { problem = Self.explain(error) }
      return false
    }
  }

  func cancel() { attempt?.cancel() }

  func use() {
    if !isChosen {
      settings.set(\.customEndpoint, to: ChatGPTPlan.endpoint(model: ChatGPTPlan.usualModel))
      Task { await offerModels() }
    }
    settings.set(\.engine, to: .custom)
  }

  private func offerModels() async {
    guard let account, let models = try? await account.models() else { return }
    guard var endpoint = settings.store.current.customEndpoint, endpoint.usesPlan == true else {
      return
    }
    endpoint.offer(models.map(\.id))
    settings.set(\.customEndpoint, to: endpoint)
  }

  func signOut() async {
    await account?.signOut()
    email = nil
    guard settings.store.current.customEndpoint?.usesPlan == true else { return }
    if settings.store.current.engine == .custom { settings.set(\.engine, to: .claude) }
    settings.set(\.customEndpoint, to: nil)
  }

  private static func explain(_ error: any Error) -> SetupProblem {
    switch error as? ProviderError {
    case .badRequest(let message), .billing(let message):
      SetupProblem(message: message, canRetry: true)
    case .network:
      SetupProblem(
        message: "ChatGPT can’t be reached. Check your connection and try again.", canRetry: true)
    default: SetupProblem(message: "The sign-in didn’t work. Please try again.", canRetry: true)
    }
  }
}
