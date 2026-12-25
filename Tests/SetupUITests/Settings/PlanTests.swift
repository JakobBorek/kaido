import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import SetupUI

@MainActor
@Suite struct PlanTests {
  private final class FakeAccount: PlanAccount {
    let email = Locked<String?>(nil)
    let error = Locked<ProviderError?>(nil)
    let waits = Locked(false)
    func current() async -> String? { email.value }
    func signIn(opening open: @escaping @Sendable (URL) -> Void) async throws -> PlanSignIn {
      open(URL(string: "https://auth.example.com")!)
      if waits.value { try await Task.sleep(for: .seconds(60)) }
      if let error = error.value { throw error }
      email.update { $0 = "alex@example.com" }
      return PlanSignIn(email: "alex@example.com", isFirst: true)
    }
    func signOut() async { email.update { $0 = nil } }
    func models() async throws -> [OfferedModel] {
      [OfferedModel(id: "gpt-6.1-terra"), OfferedModel(id: "gpt-6.2-sol")]
    }
  }

  private let store = InMemorySettingsStore()
  private let account = FakeAccount()

  private func model() -> PlanModel {
    PlanModel(account: account, settings: SettingsMirror(store), open: { _ in })
  }

  @Test func signingInIsAllItTakes() async {
    let plan = model()
    #expect(await plan.signIn())
    #expect(plan.isInUse && plan.isWelcoming && plan.email == "alex@example.com")
    #expect(store.current.engine == .custom)
    #expect(store.current.customEndpoint?.usesPlan == true)
    // From the start: quick for simple things, smarter for complex ones.
    #expect(store.current.chosenModel == nil)
    #expect(store.current.customEndpoint?.smarterModel == "gpt-6.2-sol")
    #expect(store.current.customEndpoint?.name == "ChatGPT")
    // The dollar limits are for what costs dollars.
    #expect(!store.current.isPaid)

    await plan.signOut()
    #expect(store.current.engine == .claude && store.current.customEndpoint == nil)
  }

  @Test func aFailedSignInChangesNothing() async {
    account.error.update { $0 = .badRequest("You didn't allow it in the browser.") }
    let plan = model()
    #expect(await plan.signIn() == false)
    #expect(plan.problem?.message == "You didn't allow it in the browser.")
    #expect(store.current.engine == .claude && store.current.customEndpoint == nil)
  }

  @Test(.timeLimit(.minutes(1))) func canBeCancelled() async throws {
    account.waits.update { $0 = true }
    let plan = model()
    let attempt = Task { await plan.signIn() }
    while !plan.isSigningIn { await Task.yield() }
    plan.cancel()
    #expect(await attempt.value == false)
    #expect(plan.problem == nil && !plan.isSigningIn)
  }

  /// The plan and somebody's own key don't get into each other's fields.
  @Test func theOtherProviderStaysApart() async {
    let plan = model()
    await plan.signIn()
    let endpoint = EndpointModel(
      settings: SettingsMirror(store), secrets: InMemorySecretStore(),
      tester: EndpointTests.FakeTester())
    #expect(!endpoint.isConfigured && endpoint.modelName.isEmpty)
  }
}
