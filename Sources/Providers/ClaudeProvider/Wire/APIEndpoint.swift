import Foundation
import WingsuitCore

/// Where requests go. It exists only for HTTPS, or for plain HTTP to this Mac, so there is no way to
/// send a key or a screenshot across a network unencrypted.
struct APIEndpoint: Sendable, Hashable {
  static let anthropic = APIEndpoint(root: "https://api.anthropic.com")

  /// Scheme, host and port, without a slash at the end.
  let root: String

  private init(root: String) { self.root = root }

  /// Tests and the bench point this at a local server.
  init(_ url: URL) throws(ProviderError) {
    let isAllowed = url.scheme?.lowercased() == "https" || CustomEndpoint.isLoopback(url)
    guard isAllowed, let host = url.host(), !host.isEmpty, url.user() == nil,
      url.password() == nil, url.path().isEmpty || url.path() == "/", url.query() == nil,
      url.fragment() == nil, let scheme = url.scheme
    else {
      throw .badRequest("Claude can only be reached over HTTPS.")
    }
    root = "\(scheme.lowercased())://\(host)" + (url.port.map { ":\($0)" } ?? "")
  }

  func url(for path: String) throws(ProviderError) -> URL {
    guard path.hasPrefix("/"), let url = URL(string: root + path) else {
      throw .badRequest("Not a path: \(path)")
    }
    return url
  }
}
