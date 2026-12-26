import Foundation
import Security
import Synchronization
import WingsuitCore

/// Keeps secrets in the macOS Keychain and nowhere else.
///
/// Items stay on this Mac: they're never synchronized with iCloud, and they can be read once the
/// user has logged in. macOS enforces that through the data protection keychain, which needs an
/// entitlement that only a developer team can sign. Without one, the item goes into the login
/// keychain. That file doesn't sync either and opens at login, and macOS shows the item only to the
/// program that made it. In the app that's a helper which stays the same with every update (`Keeper`).
public struct KeychainStore: SecretStoring {
  private struct Item: Hashable {
    var service: String
    var account: String
  }

  /// What this process has read or saved. After an update with a different signature, macOS asks
  /// the user before each access. This way it asks once per launch instead of once per request.
  private static let known = Mutex<[Item: String]>([:])
  /// Hears true while macOS keeps the app waiting for the user's permission, and false once it's over. Without
  /// this the app simply seemed to hang after each update.
  private static let listener = Mutex<(@Sendable (Bool) -> Void)?>(nil)
  public static func onWaiting(_ handler: @escaping @Sendable (Bool) -> Void) {
    listener.withLock { $0 = handler }
  }

  private let service: String
  private let environment: [String: String]

  /// - Parameters:
  ///   - service: The name the items are filed under. Tests use their own.
  ///   - readsEnvironment: For the bench only: without a stored Claude key, `ANTHROPIC_API_KEY`
  ///     counts. The app leaves this off.
  public init(service: String = AppIdentity.bundleID, readsEnvironment: Bool = false) {
    self.init(
      service: service,
      environment: readsEnvironment ? ProcessInfo.processInfo.environment : [:])
  }

  init(service: String, environment: [String: String]) {
    self.service = service
    self.environment = environment.filter { $0.key == Self.environmentVariable }
  }

  private static let environmentVariable = "ANTHROPIC_API_KEY"

  public func read(_ secret: SecretName) throws -> String? {
    let item = Item(service: service, account: secret.rawValue)
    // The lock is held while macOS may be asking the user, so two requests never ask twice.
    let stored = try Self.known.withLock { known in
      if let value = known[item] { return value as String? }
      let value = try Self.noticing(after: 0.8, Self.listener.withLock { $0 }) {
        try Self.kept(item) ?? Self.load(item).map { Self.handOver($0, item) }
      }
      known[item] = value
      return value
    }
    if let stored { return stored }
    guard secret == .claudeAPIKey, let value = environment[Self.environmentVariable] else {
      return nil
    }
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }

  /// Saves without the blanks and line breaks that come along when a key is pasted. An empty value
  /// deletes the item.
  public func save(_ value: String, as secret: SecretName) throws {
    let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty else { return try delete(secret) }
    let item = Item(service: service, account: secret.rawValue)
    try Self.known.withLock { known in
      known[item] = nil
      if Self.keep(value, item) { Self.drop(item) } else { try Self.store(value, as: item) }
      known[item] = value
    }
  }

  public func delete(_ secret: SecretName) throws {
    let item = Item(service: service, account: secret.rawValue)
    try Self.known.withLock { known in
      known[item] = nil
      _ = Keeper.shared?.delete(Self.shelf(of: item), item.account)
      for keychain in Keychain.allCases {
        let status = SecItemDelete(Self.query(item, in: keychain) as CFDictionary)
        guard [errSecSuccess, errSecItemNotFound, errSecMissingEntitlement].contains(status) else {
          throw KeychainError(status: status)
        }
      }
    }
  }

  // MARK: The helper

  /// What it holds has a name of its own, so the two never get in each other's way.
  private static func shelf(of item: Item) -> String { item.service + ".kept" }

  /// Nil when there's nothing. A helper that doesn't answer is something else: the key would seem to be gone.
  private static func kept(_ item: Item) throws -> String? {
    guard let keeper = Keeper.shared else { return nil }
    let answer = keeper.read(shelf(of: item), item.account)
    guard let answer, [errSecSuccess, errSecItemNotFound].contains(answer.status) else {
      throw KeychainError(status: answer?.status ?? errSecNotAvailable)
    }
    return answer.value
  }

  private static func keep(_ value: String, _ item: Item) -> Bool {
    let label = "\(AppIdentity.name): \(item.account)"
    return Keeper.shared?.save(value, shelf(of: item), item.account, label: label) == errSecSuccess
  }

  /// Something an earlier version has saved. macOS may have asked for it just now, and that was the last time.
  private static func handOver(_ value: String, _ item: Item) -> String {
    if keep(value, item), (try? kept(item)) == value { drop(item) }
    return value
  }

  private static func drop(_ item: Item) {
    for keychain in Keychain.allCases {
      SecItemDelete(query(item, in: keychain) as CFDictionary)
    }
  }

  /// Tells `notice` when `body` takes longer than `limit` seconds, and again when it's done.
  static func noticing<T>(
    after limit: Double, _ notice: (@Sendable (Bool) -> Void)?, _ body: () throws -> T
  ) rethrows -> T {
    guard let notice else { return try body() }
    let hasNoticed = Mutex(false)
    let timer = DispatchSource.makeTimerSource(queue: .global(qos: .userInitiated))
    timer.schedule(deadline: .now() + limit)
    timer.setEventHandler {
      hasNoticed.withLock { $0 = true }
      notice(true)
    }
    timer.resume()
    defer {
      timer.cancel()
      if hasNoticed.withLock({ $0 }) { notice(false) }
    }
    return try body()
  }

  /// Drops what this process remembers, as a new launch would.
  static func forget() { known.withLock { $0.removeAll() } }

  // MARK: Keychain Services

  private enum Keychain: CaseIterable {
    case dataProtection, login
  }

  private static func query(_ item: Item, in keychain: Keychain) -> [CFString: Any] {
    [
      kSecClass: kSecClassGenericPassword, kSecAttrService: item.service,
      kSecAttrAccount: item.account, kSecAttrSynchronizable: false,
      kSecUseDataProtectionKeychain: keychain == .dataProtection,
    ]
  }

  private static func load(_ item: Item) throws -> String? {
    for keychain in Keychain.allCases {
      var query = query(item, in: keychain)
      query[kSecReturnData] = true
      query[kSecMatchLimit] = kSecMatchLimitOne
      var result: CFTypeRef?
      let status = SecItemCopyMatching(query as CFDictionary, &result)
      switch status {
      case errSecSuccess:
        guard let data = result as? Data, let value = String(data: data, encoding: .utf8) else {
          throw KeychainError(status: errSecDecode)
        }
        return value
      case errSecItemNotFound, errSecMissingEntitlement: continue
      default: throw KeychainError(status: status)
      }
    }
    return nil
  }

  private static func store(_ value: String, as item: Item) throws {
    for keychain in Keychain.allCases {
      let query = query(item, in: keychain)
      let content: [CFString: Any] = [
        kSecValueData: Data(value.utf8),
        kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
      ]
      var status = SecItemUpdate(query as CFDictionary, content as CFDictionary)
      if status == errSecItemNotFound {
        let label: [CFString: Any] = [kSecAttrLabel: "\(AppIdentity.name): \(item.account)"]
        status = SecItemAdd(
          query.merging(content) { $1 }.merging(label) { $1 } as CFDictionary, nil)
      }
      if status == errSecSuccess { return }
      guard keychain == .dataProtection, status == errSecMissingEntitlement else {
        throw KeychainError(status: status)
      }
    }
  }
}

/// A Keychain call that failed. It carries the reason, never the secret.
public struct KeychainError: LocalizedError, Hashable {
  public var status: Int32

  public var errorDescription: String? {
    let reason = SecCopyErrorMessageString(status, nil) as String? ?? "Error \(status)"
    return "The Keychain didn't answer: \(reason)"
  }
}
