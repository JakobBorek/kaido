import Foundation
import Security
import Synchronization
import WingsuitCore

/// What the helper in the app can do. The names are the helper's own, see Support/Keeper, and stay as they are.
@objc(KaidoKeeping) private protocol Keeping {
  func read(
    _ service: String, _ account: String, reply: @escaping @Sendable (String?, Int32) -> Void)
  func save(
    _ value: String, _ service: String, _ account: String, _ label: String,
    reply: @escaping @Sendable (Int32) -> Void)
  func delete(_ service: String, _ account: String, reply: @escaping @Sendable (Int32) -> Void)
}

/// The helper that holds the keys. macOS shows an item only to the very program that has made it, and to macOS each new version of the app is another one: it
/// asked for the Mac's password after every update, also when nobody was there to type it. The helper never changes, and answers only to this app.
struct Keeper: Sendable {
  private static let name = AppIdentity.bundleID + ".keeper"

  /// Nil in tests and in programs that aren't an app.
  static let shared: Keeper? = {
    let place = Bundle.main.bundleURL.appending(path: "Contents/XPCServices/Keeper.xpc")
    guard Bundle(url: place)?.bundleIdentifier == name else { return nil }
    return Keeper()
  }()

  /// Nil when the helper doesn't answer.
  func read(_ service: String, _ account: String) -> (value: String?, status: Int32)? {
    ask { helper, answer in
      helper.read(service, account) { answer(($0, $1)) }
    }
  }

  func save(_ value: String, _ service: String, _ account: String, label: String) -> Int32? {
    ask { helper, answer in
      helper.save(value, service, account, label) { answer($0) }
    }
  }

  func delete(_ service: String, _ account: String) -> Int32? {
    ask { helper, answer in helper.delete(service, account) { answer($0) } }
  }

  private func ask<Answer: Sendable>(
    _ question: (any Keeping, @escaping @Sendable (Answer) -> Void) -> Void
  ) -> Answer? {
    let line = NSXPCConnection(serviceName: Self.name)
    line.remoteObjectInterface = NSXPCInterface(with: (any Keeping).self)
    line.resume()
    defer { line.invalidate() }
    let result = Mutex<Answer?>(nil)
    let isDone = DispatchSemaphore(value: 0)
    let helper = line.remoteObjectProxyWithErrorHandler { _ in isDone.signal() }
    guard let helper = helper as? any Keeping else { return nil }
    question(helper) { answer in
      result.withLock { $0 = answer }
      isDone.signal()
    }
    _ = isDone.wait(timeout: .now() + 5)
    return result.withLock { $0 }
  }
}
