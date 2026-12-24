import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import SetupUI

@MainActor
@Suite struct KeyEntryTests {
  private func model(
    _ secrets: any SecretStoring = InMemorySecretStore(),
    _ checker: any CredentialChecking = MockCredentialChecker()
  ) async -> KeyEntryModel {
    let model = KeyEntryModel(secrets: secrets, checker: checker)
    await model.load()
    return model
  }

  @Test func savesAKeyOnlyAfterItWasAccepted() async throws {
    let secrets = InMemorySecretStore()
    let checker = GatedChecker()
    let model = await model(secrets, checker)
    #expect(model.stored == .none)
    #expect(model.showsField)
    model.draft = "  \(testKey)\n"
    let submitted = Task { await model.submit() }
    #expect(await eventually { checker.asked.value == [testKey] })
    #expect(model.activity == .checking)
    #expect(try secrets.read(.claudeAPIKey) == nil)
    checker.release()
    #expect(await submitted.value)
    #expect(try secrets.read(.claudeAPIKey) == testKey)
    #expect(model.stored == .saved(masked: "sk-ant-••••••••1234"))
    #expect(model.isVerified)
    #expect(model.draft.isEmpty)
  }

  @Test(arguments: [
    ProviderError.invalidCredential, .billing("x"), .network("x"), .dataRetentionRequired("x"),
    .overloaded, .rateLimited(retryAfter: nil), .server(status: 500, message: testKey),
    .badRequest(testKey),
  ])
  func explainsEveryProblemAndSavesNothing(_ error: ProviderError) async throws {
    let secrets = InMemorySecretStore()
    let model = await model(secrets, FixedChecker(error: error))
    model.draft = testKey
    #expect(await model.submit() == false)
    let problem = try #require(model.problem)
    #expect(!problem.message.isEmpty)
    #expect(!problem.message.contains("sk-ant-test"))
    #expect(try secrets.read(.claudeAPIKey) == nil)
    #expect(model.activity == .idle)
    // It stays, so a network problem doesn't cost another trip to the website.
    #expect(model.draft == testKey)
  }

  @Test func problemsThatNeedDifferentHelpReadDifferently() {
    let errors: [ProviderError] = [
      .invalidCredential, .billing(""), .network(""), .dataRetentionRequired(""), .overloaded,
      .rateLimited(retryAfter: nil), .server(status: 500, message: ""),
    ]
    #expect(Set(errors.map { SetupProblem(checkingKey: $0).message }).count == errors.count)
  }

  @Test func neverSendsSomethingThatIsNotAKey() async {
    let checker = FixedChecker()
    let model = await model(InMemorySecretStore(), checker)
    for text in ["correct horse battery staple", "sk-ant-test key: ü", "sk-other-1234", "ключ"] {
      model.draft = text
      #expect(await model.submit() == false)
      #expect(model.problem != nil)
    }
    model.draft = " \n\t"
    #expect(!model.canSubmit)
    #expect(await model.submit() == false)
    #expect(checker.asked.value.isEmpty)
  }

  @Test func removesInvisibleMarksFromPastedText() {
    // Copied out of right-to-left text, wrapped by a mail program.
    #expect(
      APIKeyText.clean("\u{200F}\u{202B}sk-ant-\u{200B}test\r\n  -12\u{FEFF}\u{A0}")
        == "sk-ant-test-12")
  }

  @Test func showsNothingOfAShortKey() {
    #expect(!APIKeyText.masked("sk-ant-test").contains("test"))
    #expect(APIKeyText.masked(testKey) == "sk-ant-••••••••1234")
  }

  @Test func anAbandonedCheckSavesNothing() async throws {
    let secrets = InMemorySecretStore()
    let checker = GatedChecker()
    let model = await model(secrets, checker)
    model.draft = testKey
    let submitted = Task { await model.submit() }
    #expect(await eventually { !checker.asked.value.isEmpty })
    model.cancel()
    checker.release()
    #expect(await submitted.value == false)
    #expect(try secrets.read(.claudeAPIKey) == nil)
    #expect(model.draft.isEmpty)
    #expect(model.stored == .none)
  }

  @Test func aLockedKeychainIsExplained() async {
    let model = await model(LockedKeychain())
    #expect(model.stored == .unreadable)
    #expect(model.showsField)
    model.draft = testKey
    #expect(await model.submit() == false)
    #expect(model.problem == .keychainLocked)
  }

  @Test func replacingKeepsTheOldKeyUntilTheNewOneWorks() async throws {
    let secrets = InMemorySecretStore([.claudeAPIKey: testKey])
    let model = await model(secrets, FixedChecker(error: .invalidCredential))
    model.startReplacing()
    #expect(model.showsField)
    model.draft = "sk-ant-test-another-key-9876"
    #expect(await model.submit() == false)
    #expect(try secrets.read(.claudeAPIKey) == testKey)
    model.cancel()
    #expect(!model.showsField)
    #expect(model.hasKey)
  }

  @Test func removesTheKey() async throws {
    let secrets = InMemorySecretStore([
      .claudeAPIKey: testKey, .customEndpointKey: "other",
    ])
    let model = await model(secrets)
    await model.verify()
    #expect(model.models.count == 2)
    await model.remove()
    #expect(try secrets.read(.claudeAPIKey) == nil)
    #expect(try secrets.read(.customEndpointKey) == "other")
    #expect(model.stored == .none)
    #expect(model.models.isEmpty)
  }

  @Test func checkingASavedKeyReportsWhenItStoppedWorking() async {
    let model = await model(
      InMemorySecretStore([.claudeAPIKey: testKey]), FixedChecker(error: .invalidCredential))
    await model.verify()
    #expect(!model.isVerified)
    #expect(model.problem != nil)
    #expect(model.hasKey)
  }

  @Test func neitherTheModelNorItsProblemsPrintTheKey() async {
    let model = await model(InMemorySecretStore(), FixedChecker(error: .badRequest(testKey)))
    model.draft = testKey
    await model.submit()
    #expect(!String(describing: model.problem).contains(testKey))
    #expect(!String(describing: model.stored).contains(testKey))
  }
}
