import Foundation
import Security
import Testing
import WingsuitMocks
import WingsuitCore

@testable import ClaudeProvider

/// Whether tests can use the login keychain. A locked one would make macOS ask for the password.
enum LoginKeychain {
  static let isUnlocked = (LockStatus.self as any KeychainStatus.Type).isUnlocked
}

/// Only the old Keychain interface knows whether the login keychain is locked. Asking through a
/// protocol keeps its deprecation from being a warning here.
private protocol KeychainStatus {
  static var isUnlocked: Bool { get }
}

private enum LockStatus: KeychainStatus {
  @available(*, deprecated)
  static var isUnlocked: Bool {
    var keychain: SecKeychain?
    var status = SecKeychainStatus()
    return SecKeychainCopyDefault(&keychain) == errSecSuccess
      && SecKeychainGetStatus(keychain, &status) == errSecSuccess
      && status & UInt32(kSecUnlockStateStatus) != 0
  }
}

/// Uses items under a service name of its own and removes them again. Wingsuit's own item is never
/// touched.
@Suite("Keychain", .serialized, .enabled(if: LoginKeychain.isUnlocked, "Keychain is locked"))
struct KeychainStoreTests {
  private func withStore(
    environment: [String: String] = [:], _ body: (KeychainStore, String) throws -> Void
  ) throws {
    let service = "dev.wingsuit.tests.\(UUID().uuidString)"
    let store = KeychainStore(service: service, environment: environment)
    defer { for secret in SecretName.allCases { try? store.delete(secret) } }
    try body(store, service)
  }

  @Test("saves, replaces and deletes, also across launches")
  func roundTrip() throws {
    try withStore { store, service in
      #expect(try store.read(.claudeAPIKey) == nil)
      try store.save("sk-ant-test-one", as: .claudeAPIKey)
      #expect(try store.read(.claudeAPIKey) == "sk-ant-test-one")
      KeychainStore.forget()
      #expect(try store.read(.claudeAPIKey) == "sk-ant-test-one")
      try store.save("sk-ant-test-two", as: .claudeAPIKey)
      KeychainStore.forget()
      #expect(
        try KeychainStore(service: service, environment: [:]).read(.claudeAPIKey)
          == "sk-ant-test-two")
      try store.delete(.claudeAPIKey)
      #expect(try store.read(.claudeAPIKey) == nil)
      try store.delete(.claudeAPIKey)
    }
  }

  @Test("another store in the same process sees a change at once")
  func sharedView() throws {
    try withStore { store, service in
      let other = KeychainStore(service: service, environment: [:])
      try store.save("sk-ant-test-one", as: .claudeAPIKey)
      #expect(try other.read(.claudeAPIKey) == "sk-ant-test-one")
      try other.save("sk-ant-test-two", as: .claudeAPIKey)
      #expect(try store.read(.claudeAPIKey) == "sk-ant-test-two")
      try other.delete(.claudeAPIKey)
      #expect(try store.read(.claudeAPIKey) == nil)
    }
  }

  @Test("secrets don't mix")
  func separate() throws {
    try withStore { store, _ in
      try store.save("sk-ant-test-one", as: .claudeAPIKey)
      #expect(try store.read(.customEndpointKey) == nil)
      try store.save("endpoint", as: .customEndpointKey)
      try store.delete(.claudeAPIKey)
      #expect(try store.read(.customEndpointKey) == "endpoint")
    }
  }

  @Test("pasted blanks are dropped, and an empty value deletes")
  func trimming() throws {
    try withStore { store, _ in
      try store.save("  sk-ant-test-one\n", as: .claudeAPIKey)
      #expect(try store.read(.claudeAPIKey) == "sk-ant-test-one")
      try store.save(" \n", as: .claudeAPIKey)
      #expect(try store.read(.claudeAPIKey) == nil)
    }
  }

  @Test("the item doesn't sync")
  func attributes() throws {
    try withStore { store, service in
      try store.save("sk-ant-test-one", as: .claudeAPIKey)
      func find(synchronizable: Any) -> OSStatus {
        SecItemCopyMatching(
          [
            kSecClass: kSecClassGenericPassword, kSecAttrService: service,
            kSecAttrSynchronizable: synchronizable,
          ] as CFDictionary, nil)
      }
      #expect(find(synchronizable: false) == errSecSuccess)
      #expect(find(synchronizable: true) != errSecSuccess)
    }
  }

  @Test("the environment counts only when nothing is stored, and only for Claude")
  func environment() throws {
    let environment = ["ANTHROPIC_API_KEY": " sk-ant-test-environment\n", "PATH": "/bin"]
    try withStore(environment: environment) { store, _ in
      #expect(try store.read(.claudeAPIKey) == "sk-ant-test-environment")
      #expect(try store.read(.customEndpointKey) == nil)
      try store.save("sk-ant-test-stored", as: .claudeAPIKey)
      #expect(try store.read(.claudeAPIKey) == "sk-ant-test-stored")
    }
    try withStore(environment: ["ANTHROPIC_API_KEY": ""]) { store, _ in
      let key = try store.read(.claudeAPIKey)
      #expect(key == nil)
    }
  }

  @Test("errors say why, without the secret")
  func errors() {
    let error = KeychainError(status: errSecInteractionNotAllowed)
    #expect(error.errorDescription?.isEmpty == false)
  }
}

/// After an update macOS asks for the password before the key is read, and the app seemed to hang.
@Test func aSlowKeychainIsNoticed() {
  let heard = Locked<[Bool]>([])
  let note: @Sendable (Bool) -> Void = { waiting in heard.update { $0.append(waiting) } }
  #expect(KeychainStore.noticing(after: 5, note) { 1 } == 1)
  #expect(heard.value.isEmpty, "nothing to say when it answers at once")
  _ = KeychainStore.noticing(after: 0.02, note) { Thread.sleep(forTimeInterval: 0.2) }
  #expect(heard.value == [true, false])
}
