import Foundation
import WingsuitCore

/// Why one attempt failed, and whether another one could work.
struct WireFailure: Error, Hashable {
  var error: ProviderError
  var isRetryable: Bool
  /// What the server asked for with `retry-after`.
  var retryAfter: Duration?
  /// The connection itself broke, so the next attempt needs a new one.
  var brokeConnection = false
}

/// An error as the API describes it, in a response or inside a stream.
///
/// The mapping follows https://platform.claude.com/docs/en/api/errors. Types and codes decide where
/// the docs give one. They give none for a few cases that only the wording tells apart.
struct APIError: Hashable {
  /// Nil inside a stream, where the response already said 200.
  var status: Int?
  var type: String?
  /// `error.details.error_code`
  var code: String?
  var message = ""
  var requestID: String?
  var retryAfter: Duration?
  /// `x-should-retry`
  var shouldRetry: Bool?

  init(status: Int, headers: (String) -> String?, body: Data, now: Date = Date()) {
    self.status = status
    requestID = headers("request-id")
    retryAfter = headers("retry-after").flatMap { Self.duration(retryAfter: $0, now: now) }
    shouldRetry = headers("x-should-retry").flatMap {
      ["true": true, "false": false][$0.lowercased()]
    }
    // Proxies and the API's edge answer some requests themselves, with HTML or nothing.
    if let body = try? JSONReader.parse(body) { read(body) }
  }

  /// `payload` is the data of an `error` event.
  init(event payload: JSONValue) { read(payload) }

  private mutating func read(_ body: JSONValue) {
    type = body["error"]?["type"]?.stringValue
    code = body["error"]?["details"]?["error_code"]?.stringValue
    requestID = body["request_id"]?.stringValue ?? requestID
    let text = body["error"]?["message"]?.stringValue ?? ""
    message = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
  }

  /// Seconds, or a date as HTTP allows.
  static func duration(retryAfter text: String, now: Date) -> Duration? {
    let text = text.trimmingCharacters(in: .whitespaces)
    if let seconds = Double(text) {
      return seconds.isFinite && seconds >= 0 ? .seconds(min(seconds, 1e6)) : nil
    }
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.timeZone = TimeZone(identifier: "GMT")
    format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
    return format.date(from: text).map { .seconds(max(0, $0.timeIntervalSince(now))) }
  }

  var failure: WireFailure {
    let error = providerError
    if case .billing = error { return WireFailure(error: error, isRetryable: false) }
    return WireFailure(
      error: error, isRetryable: shouldRetry ?? isTransient, retryAfter: retryAfter)
  }

  private var isTransient: Bool {
    switch type {
    case "rate_limit_error", "overloaded_error", "api_error", "timeout_error", "conflict_error":
      true
    default: status.map { $0 >= 500 || [408, 409, 429].contains($0) } ?? false
    }
  }

  private var providerError: ProviderError {
    if let code, Self.spendingCodes.contains(code) { return .billing(text) }
    switch type ?? Self.type(for: status) {
    case "authentication_error": return .invalidCredential
    case "billing_error": return .billing(text)
    case "rate_limit_error": return .rateLimited(retryAfter: retryAfter)
    case "overloaded_error": return .overloaded
    case "request_too_large": return .contextTooLong
    case "not_found_error", "permission_error":
      if mentions("model") { return .modelUnavailable(text) }
      return .server(status: status ?? (type == "not_found_error" ? 404 : 403), message: text)
    case "timeout_error": return .server(status: max(status ?? 504, 500), message: text)
    case "invalid_request_error": return invalidRequest
    default: return .server(status: status ?? 500, message: text)
    }
  }

  private var invalidRequest: ProviderError {
    // "Zero data retention" appears in a different error, about features rather than models.
    if mentions("data retention"), !mentions("zero data retention") {
      return .dataRetentionRequired(text)
    }
    if mentions("api usage limits") || mentions("credit balance") { return .billing(text) }
    if mentions("prompt is too long") || mentions("exceed context limit") { return .contextTooLong }
    return .badRequest(text)
  }

  private func mentions(_ words: String) -> Bool { message.lowercased().contains(words) }

  private var text: String {
    guard message.isEmpty else { return message }
    return switch status ?? 500 {
    case 500...: "Claude's servers have a problem right now."
    default: "Claude refused the request (HTTP \(status ?? 0))."
    }
  }

  /// Limits on spending, which waiting doesn't lift. They come as rate limits with a code.
  private static let spendingCodes: Set<String> = [
    "enforced_spend_limit_reached", "contract_spend_limit_reached",
    "linked_organization_spend_limit_reached", "linked_organization_billing_unavailable",
  ]

  private static func type(for status: Int?) -> String? {
    switch status {
    case 400, 422: "invalid_request_error"
    case 401: "authentication_error"
    case 402: "billing_error"
    case 403: "permission_error"
    case 404: "not_found_error"
    case 408, 504: "timeout_error"
    case 413: "request_too_large"
    case 429: "rate_limit_error"
    case 529: "overloaded_error"
    default: nil
    }
  }
}

extension WireFailure {
  /// A failure below HTTP. `hasStarted` says whether events were already delivered: then the reply
  /// is lost, and only the caller knows whether asking again is safe.
  init(_ error: any Error, hasStarted: Bool) {
    let code = (error as? URLError)?.code ?? .unknown
    let text =
      switch code {
      case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff:
        "This Mac is offline."
      case .timedOut: "Claude didn't answer in time."
      case .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost:
        "Claude's server can't be reached. Check the internet connection."
      case .networkConnectionLost: "The connection to Claude was lost."
      case _ where Self.untrusted.contains(code):
        "No secure connection to Claude is possible. The reason may be a proxy, a firewall or the "
          + "Mac's clock."
      default: "The connection to Claude failed (\(code.rawValue))."
      }
    self.init(
      error: hasStarted ? .streamInterrupted(text) : .network(text),
      isRetryable: !hasStarted && !Self.untrusted.contains(code), brokeConnection: true)
  }

  /// The reply stopped before it was complete, or contained something that isn't an event.
  static func broken(_ reason: String, hasStarted: Bool) -> WireFailure {
    WireFailure(
      error: hasStarted ? .streamInterrupted(reason) : .network(reason), isRetryable: !hasStarted,
      brokeConnection: true)
  }

  /// Someone answered, but not the API: usually a proxy with a page of its own.
  static let unexpectedReply = WireFailure(
    error: .network(
      "Something between this Mac and Claude answered instead of Claude. Check the proxy, VPN or "
        + "firewall."),
    isRetryable: false)

  /// Trying again doesn't fix a certificate.
  private static let untrusted: Set<URLError.Code> = [
    .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
    .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot, .clientCertificateRejected,
    .clientCertificateRequired, .appTransportSecurityRequiresSecureConnection,
  ]
}
