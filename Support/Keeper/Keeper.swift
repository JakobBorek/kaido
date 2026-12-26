import CryptoKit
import Foundation
import Security

// Keeps the app's keys in the login keychain. macOS shows an item only to the very program that has made it, and to macOS every new version of the app is
// another program: it asked for the Mac's password after each update. This one never changes, so nobody is asked again. It answers nobody but the app it
// belongs to, the one with its own certificate and its own name without ".keeper".
//
// The signed program is Support/Keeper/Keeper.xpc and goes into the app byte for byte. scripts/keeper.sh makes it, once and for all: a new one would be a stranger
// to the items of the old one.

@objc(KaidoKeeping) protocol Keeping {
  func read(_ service: String, _ account: String, reply: @escaping (String?, Int32) -> Void)
  func save(
    _ value: String, _ service: String, _ account: String, _ label: String,
    reply: @escaping (Int32) -> Void)
  func delete(_ service: String, _ account: String, reply: @escaping (Int32) -> Void)
}

final class Keeper: NSObject, Keeping, NSXPCListenerDelegate {
  private let owner: String
  init(owner: String) { self.owner = owner }

  /// macOS checks every single message for it, not only the first.
  func listener(_ listener: NSXPCListener, shouldAcceptNewConnection new: NSXPCConnection) -> Bool {
    new.setCodeSigningRequirement(owner)
    new.exportedInterface = NSXPCInterface(with: Keeping.self)
    new.exportedObject = self
    new.resume()
    return true
  }

  private func item(_ service: String, _ account: String) -> [CFString: Any] {
    [
      kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account,
      kSecAttrSynchronizable: false, kSecUseDataProtectionKeychain: false,
    ]
  }

  func read(_ service: String, _ account: String, reply: @escaping (String?, Int32) -> Void) {
    var query = item(service, account)
    query[kSecReturnData] = true
    var found: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &found)
    reply((found as? Data).map { String(decoding: $0, as: UTF8.self) }, status)
  }

  func save(
    _ value: String, _ service: String, _ account: String, _ label: String,
    reply: @escaping (Int32) -> Void
  ) {
    let content: [CFString: Any] = [kSecValueData: Data(value.utf8), kSecAttrLabel: label]
    let status = SecItemUpdate(item(service, account) as CFDictionary, content as CFDictionary)
    guard status != errSecSuccess else { return reply(status) }
    // It's new, or somebody else has made it and nobody can read it any more.
    if status != errSecItemNotFound { SecItemDelete(item(service, account) as CFDictionary) }
    reply(SecItemAdd(item(service, account).merging(content) { $1 } as CFDictionary, nil))
  }

  func delete(_ service: String, _ account: String, reply: @escaping (Int32) -> Void) {
    reply(SecItemDelete(item(service, account) as CFDictionary))
  }

  /// Whom it works for, taken from its own signature. Without a certificate anybody could claim to be the app, so then it works for nobody.
  static func owner() -> String? {
    var code: SecCode?
    var still: SecStaticCode?
    var info: CFDictionary?
    guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
      SecCodeCopyStaticCode(code, [], &still) == errSecSuccess, let still,
      SecCodeCopySigningInformation(
        still, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
      let info = info as? [CFString: Any],
      let name = info[kSecCodeInfoIdentifier] as? String, name.hasSuffix(".keeper"),
      let leaf = (info[kSecCodeInfoCertificates] as? [SecCertificate])?.first
    else { return nil }
    let hash = Insecure.SHA1.hash(data: SecCertificateCopyData(leaf) as Data)
      .map { String(format: "%02x", $0) }.joined()
    return "identifier \"\(name.dropLast(".keeper".count))\" and certificate leaf = H\"\(hash)\""
  }
}

// It never puts a window in front of anybody. What it may not read, it doesn't.
SecKeychainSetUserInteractionAllowed(false)
guard let owner = Keeper.owner() else { exit(1) }
let keeper = Keeper(owner: owner)
let listener = NSXPCListener.service()
listener.delegate = keeper
listener.resume()
