import Foundation
import Network
import Synchronization
import WingsuitCore

/// macOS says when the internet goes and when it's back. So nobody has to wait for a request to fail, and a task goes on by itself.
public final class InternetWatch: InternetWatching {
  private let monitor = NWPathMonitor()
  private let state = Mutex(true)
  private let feed = Broadcaster<Bool>()

  public init() {
    monitor.pathUpdateHandler = { [weak self] path in
      guard let self else { return }
      let isThere = path.status == .satisfied
      let isNew = state.withLock { state in
        defer { state = isThere }
        return state != isThere
      }
      if isNew { feed.send(isThere) }
    }
    monitor.start(queue: DispatchQueue(label: "\(AppIdentity.bundleID).internet", qos: .utility))
  }

  deinit { monitor.cancel() }

  public var isThere: Bool { state.withLock { $0 } }
  public func changes() -> AsyncStream<Bool> { feed.subscribe() }

  /// Asks for the little page with which Apple's own devices find out whether there's internet.
  public func isSlow() async -> Bool {
    guard let page = URL(string: "https://www.apple.com/library/test/success.html") else {
      return false
    }
    let session = URLSession(configuration: .ephemeral)
    defer { session.invalidateAndCancel() }
    let request = URLRequest(
      url: page, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 2)
    let start = ContinuousClock.now
    guard (try? await session.data(for: request)) != nil else { return true }
    return ContinuousClock.now - start > .milliseconds(1300)
  }
}
