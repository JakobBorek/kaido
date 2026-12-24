import Foundation
import Testing
import WingsuitCore

@testable import ClaudeProvider

@Suite("Error mapping")
struct WireFailureTests {
  private func failure(
    _ status: Int, _ type: String?, _ message: String = "Something", code: String? = nil,
    headers: [String: String] = [:]
  ) -> WireFailure {
    var error: [String: JSONValue] = ["message": .string(message)]
    if let type { error["type"] = .string(type) }
    if let code { error["details"] = ["error_code": .string(code)] }
    let body: JSONValue = ["type": "error", "error": .object(error), "request_id": "req_1"]
    return APIError(status: status, headers: { headers[$0] }, body: body.serialized()).failure
  }

  @Test("every documented status and type")
  func documented() {
    let message = "Something"
    let expected: [(Int, String, ProviderError, Bool)] = [
      (400, "invalid_request_error", .badRequest(message), false),
      (401, "authentication_error", .invalidCredential, false),
      (402, "billing_error", .billing(message), false),
      (403, "permission_error", .server(status: 403, message: message), false),
      (404, "not_found_error", .server(status: 404, message: message), false),
      (409, "conflict_error", .server(status: 409, message: message), true),
      (413, "request_too_large", .contextTooLong, false),
      (429, "rate_limit_error", .rateLimited(retryAfter: nil), true),
      (500, "api_error", .server(status: 500, message: message), true),
      (504, "timeout_error", .server(status: 504, message: message), true),
      (529, "overloaded_error", .overloaded, true),
      // The type says more than the status.
      (503, "overloaded_error", .overloaded, true),
      (500, "timeout_error", .server(status: 500, message: message), true),
      (418, "invalid_request_error", .badRequest(message), false),
      (418, "brand_new_error", .server(status: 418, message: message), false),
      (599, "brand_new_error", .server(status: 599, message: message), true),
    ]
    for (status, type, error, isRetryable) in expected {
      let result = failure(status, type)
      #expect(result.error == error, "\(status) \(type)")
      #expect(result.isRetryable == isRetryable, "\(status) \(type)")
    }
  }

  @Test("the messages the docs quote")
  func messages() {
    let retention =
      "In order to access this model, your organization or workspace must have data retention "
      + "enabled."
    let organization = "You have reached your specified API usage limits. You will regain access."
    let workspace = "You have reached your specified workspace API usage limits. Access resumes."
    let credit = "Your credit balance is too low to access the Anthropic API."
    let health = "These features are not available without Zero Data Retention: web_fetch."
    let expected: [(String, ProviderError)] = [
      (retention, .dataRetentionRequired(retention)), (organization, .billing(organization)),
      (workspace, .billing(workspace)), (credit, .billing(credit)), (health, .badRequest(health)),
      ("prompt is too long: 1200000 tokens > 1000000 maximum", .contextTooLong),
    ]
    for (message, error) in expected {
      let result = failure(400, "invalid_request_error", message)
      #expect(result.error == error)
      #expect(!result.isRetryable)
    }
    let missing = "model: claude-opus-9"
    #expect(failure(404, "not_found_error", missing).error == .modelUnavailable(missing))
    let refused = "Your organization doesn't have access to this model."
    #expect(failure(403, "permission_error", refused).error == .modelUnavailable(refused))
  }

  @Test("a spend cap looks like a rate limit, but waiting doesn't help")
  func spendCap() {
    for code in ["enforced_spend_limit_reached", "contract_spend_limit_reached"] {
      let result = failure(
        429, "rate_limit_error", "You have reached your API usage limits", code: code,
        headers: ["retry-after": "1", "x-should-retry": "true"])
      #expect(result.error == .billing("You have reached your API usage limits"))
      #expect(!result.isRetryable)
    }
    let ramp = failure(
      429, "rate_limit_error", code: "ramp_limit_exceeded", headers: ["retry-after": "12"])
    #expect(ramp.error == .rateLimited(retryAfter: .seconds(12)))
    #expect(ramp.isRetryable)
  }

  @Test("x-should-retry overrules the status")
  func shouldRetry() {
    #expect(!failure(500, "api_error", headers: ["x-should-retry": "false"]).isRetryable)
    #expect(failure(400, "invalid_request_error", headers: ["x-should-retry": "true"]).isRetryable)
    #expect(failure(500, "api_error", headers: ["x-should-retry": "maybe"]).isRetryable)
  }

  @Test("retry-after in seconds or as a date")
  func retryAfter() {
    let now = Date(timeIntervalSince1970: 1_798_000_000)
    func read(_ text: String) -> Duration? { APIError.duration(retryAfter: text, now: now) }
    #expect(read("7") == .seconds(7))
    #expect(read(" 0.5 ") == .milliseconds(500))
    #expect(read("0") == .zero)
    #expect(read("-1") == nil)
    #expect(read("soon") == nil)
    #expect(read("nan") == nil)
    #expect(read("inf") == nil)
    #expect(read("") == nil)
    #expect(read("1e300") == .seconds(1e6), "too large for a Duration")
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.timeZone = TimeZone(identifier: "GMT")
    format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
    #expect(read(format.string(from: now.addingTimeInterval(30))) == .seconds(30))
    #expect(read(format.string(from: now.addingTimeInterval(-30))) == .zero)
  }

  @Test(
    "answers that aren't the API's",
    arguments: ["", "<html><body>502 Bad Gateway</body></html>", "{\"message\":", "[]", "null"])
  func foreignBodies(_ body: String) {
    func failure(_ status: Int) -> WireFailure {
      APIError(status: status, headers: { _ in nil }, body: Data(body.utf8)).failure
    }
    guard case .server(502, let message) = failure(502).error else {
      Issue.record("expected a server error")
      return
    }
    #expect(!message.contains("<"))
    #expect(!message.isEmpty)
    #expect(failure(502).isRetryable)
    #expect(failure(413).error == .contextTooLong)
    #expect(failure(429).error == .rateLimited(retryAfter: nil))
    #expect(failure(529).error == .overloaded)
    #expect(failure(401).error == .invalidCredential)
  }

  @Test("errors inside a stream have no status")
  func inStream() {
    func read(_ type: String, code: String? = nil) -> WireFailure {
      var error: [String: JSONValue] = ["type": .string(type), "message": "Text"]
      if let code { error["details"] = ["error_code": .string(code)] }
      return APIError(event: ["type": "error", "error": .object(error)]).failure
    }
    #expect(read("overloaded_error") == WireFailure(error: .overloaded, isRetryable: true))
    #expect(read("api_error").error == .server(status: 500, message: "Text"))
    #expect(read("api_error").error.isTransient)
    #expect(read("timeout_error").error == .server(status: 504, message: "Text"))
    #expect(read("rate_limit_error").error == .rateLimited(retryAfter: nil))
    #expect(
      read("rate_limit_error", code: "enforced_spend_limit_reached").error == .billing("Text"))
    #expect(read("invalid_request_error").error == .badRequest("Text"))
    #expect(read("permission_error").error == .server(status: 403, message: "Text"))
    #expect(read("something_new").error == .server(status: 500, message: "Text"))
    #expect(APIError(event: nil).failure.error.isTransient)
  }

  @Test("long messages are cut")
  func longMessage() {
    let result = failure(400, "invalid_request_error", String(repeating: "x", count: 10_000))
    #expect(result.error == .badRequest(String(repeating: "x", count: 500)))
  }

  @Test("connection problems")
  func network() {
    func read(_ code: URLError.Code, hasStarted: Bool = false) -> WireFailure {
      WireFailure(URLError(code), hasStarted: hasStarted)
    }
    for code in [
      URLError.Code.notConnectedToInternet, .timedOut, .cannotFindHost, .cannotConnectToHost,
      .networkConnectionLost, .cannotParseResponse,
    ] {
      guard case .network(let text) = read(code).error else {
        Issue.record("expected a network error for \(code)")
        continue
      }
      #expect(!text.isEmpty)
      #expect(read(code).isRetryable)
      #expect(read(code, hasStarted: true).error == .streamInterrupted(text))
      #expect(!read(code, hasStarted: true).isRetryable)
    }
    #expect(!read(.serverCertificateUntrusted).isRetryable)
    #expect(!read(.secureConnectionFailed).isRetryable)
  }
}

@Suite("Retry policy")
struct RetryPolicyTests {
  private let policy = RetryPolicy()
  private let busy = WireFailure(error: .overloaded, isRetryable: true)

  private func delay(
    _ failure: WireFailure, attempt: Int, elapsed: Duration = .zero, random: Double = 1
  ) -> Duration? {
    policy.delay(after: failure, attempt: attempt, elapsed: elapsed, random: random)
  }

  @Test("doubles, up to a limit, with jitter")
  func backoff() {
    #expect(delay(busy, attempt: 1) == .milliseconds(500))
    #expect(delay(busy, attempt: 2) == .seconds(1))
    #expect(delay(busy, attempt: 3) == .seconds(2))
    #expect(delay(busy, attempt: 1, random: 0) == .milliseconds(250))
    let patient = RetryPolicy(attempts: 100, patience: .seconds(3600))
    #expect(
      patient.delay(after: busy, attempt: 60, elapsed: .zero, random: 1) == patient.longestDelay)
  }

  @Test("gives up after the last attempt, and at once when it's pointless")
  func givesUp() {
    #expect(delay(busy, attempt: policy.attempts) == nil)
    #expect(delay(WireFailure(error: .invalidCredential, isRetryable: false), attempt: 1) == nil)
    #expect(RetryPolicy.never.delay(after: busy, attempt: 1, elapsed: .zero, random: 1) == nil)
  }

  @Test("waits at least as long as the server asks")
  func retryAfter() throws {
    var limited = WireFailure(error: .rateLimited(retryAfter: .seconds(3)), isRetryable: true)
    limited.retryAfter = .seconds(3)
    #expect(delay(limited, attempt: 1, random: 0) == .seconds(3))
    #expect(try #require(delay(limited, attempt: 1, random: 1)) > .seconds(3))
    limited.retryAfter = policy.longestRetryAfter + .seconds(1)
    #expect(delay(limited, attempt: 1) == nil, "the user should hear about a long wait")
  }

  @Test("a lost connection is replaced at once, then with backoff")
  func lostConnection() {
    let lost = WireFailure(URLError(.networkConnectionLost), hasStarted: false)
    #expect(delay(lost, attempt: 1) == .zero)
    #expect(delay(lost, attempt: 2) == .seconds(1))
  }

  @Test("doesn't start over after the user has waited long enough")
  func patience() {
    #expect(delay(busy, attempt: 1, elapsed: policy.patience) == nil)
    let timeout = WireFailure(URLError(.timedOut), hasStarted: false)
    #expect(delay(timeout, attempt: 1, elapsed: .seconds(60)) == nil)
  }
}
