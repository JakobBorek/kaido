import CryptoKit
import Foundation
import Network
import Security
import WingsuitCore

/// "Sign in with ChatGPT" for open-source apps on the user's own computer: the user's plan pays, no key and no credit.
/// https://developers.openai.com/siwc/token-sharing-open-source
///
/// The browser does the signing in; the app never sees a password. What it gets is kept in a file only this user can read, as OpenAI
/// describes it. Not in the Keychain: macOS would ask for the Mac's password after every update.
public actor ChatGPTAccount: PlanAccount {
  private static let issuer = "https://auth.openai.com"
  private static let tokens = URL(string: issuer + "/api/accounts/oauth/token")!
  private static let permission = "chatgpt.tokens.use.direct"

  struct Record: Codable, Equatable {
    var host: String
    var clientID: String?
    var subject: String?
    var email: String?
    var idToken: String?
    var accessToken: String?
    var refreshToken: String?
    var scopes: [String] = []
    var expiresAt = Date.distantPast

    static func new() -> Record { Record(host: "urn:uuid:" + UUID().uuidString.lowercased()) }
  }

  typealias Transport = @Sendable (URLRequest) async throws -> (Data, Int)
  /// Shared by all tasks, so each finds a line that's already open.
  nonisolated let lines = ResponsesLines()
  private let file: URL
  private let transport: Transport
  private var record: Record
  private var refreshing: Task<String, any Error>?

  public init(file: URL = AppPaths.home.appending(path: "chatgpt.json")) {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 30
    let session = URLSession(configuration: configuration)
    self.init(file: file) { request in
      let (data, response) = try await session.data(for: request)
      return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
  }

  init(file: URL, transport: @escaping Transport) {
    self.file = file
    self.transport = transport
    record = Self.read(file) ?? .new()
  }

  private static func read(_ file: URL) -> Record? {
    (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Record.self, from: $0) }
  }

  public func current() -> String? {
    // Somebody can sign in and still not let the plan be used.
    record.refreshToken != nil && record.scopes.contains(Self.permission)
      ? record.email ?? ChatGPTPlan.name : nil
  }

  // MARK: Signing in

  public func signIn(
    opening open: @escaping @Sendable (URL) -> Void
  ) async throws -> PlanSignIn {
    let isFirst = record.subject == nil
    // The host is remembered before the first attempt, so it stays the same whatever happens.
    try save()
    let state = Attempt.secret()
    let callback = try await Callback.listen(for: state)
    defer { callback.stop() }
    let attempt = Attempt(
      redirect: "http://127.0.0.1:\(callback.port)/auth/callback", state: state)
    open(Self.page(for: attempt, record))
    let answer = try await callback.answer(within: .seconds(300))
    try await finish(attempt, with: answer)
    return PlanSignIn(email: current() ?? ChatGPTPlan.name, isFirst: isFirst)
  }

  struct Attempt {
    var redirect: String
    var state = Attempt.secret()
    var nonce = Attempt.secret()
    var verifier = Attempt.secret()

    var challenge: String { Data(SHA256.hash(data: Data(verifier.utf8))).base64URL }

    static func secret() -> String {
      Data((0..<32).map { _ in UInt8.random(in: .min ... .max) }).base64URL
    }
  }

  static func page(for attempt: Attempt, _ record: Record) -> URL {
    var parts = URLComponents(string: issuer + "/api/accounts/authorize")!
    var items = [
      "client_id": record.clientID ?? "dynamic_agent_client", "ext_agent_host_id": record.host,
      "response_type": "code", "redirect_uri": attempt.redirect,
      "scope": "openid profile email offline_access resource.invoke \(permission)",
      "resource": ChatGPTPlan.base.absoluteString, "state": attempt.state, "nonce": attempt.nonce,
      "code_challenge_method": "S256", "code_challenge": attempt.challenge,
    ]
    if record.clientID == nil { items["agent_name_hint"] = AppIdentity.name }
    if let hint = record.idToken { items["id_token_hint"] = hint }
    // Signed in before, but the plan was left out: without this the page wouldn't ask again.
    if record.idToken != nil, !record.scopes.contains(permission) { items["prompt"] = "consent" }
    parts.queryItems = items.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0, value: $1) }
    return parts.url!
  }

  func finish(_ attempt: Attempt, with answer: [String: String]) async throws {
    guard answer["state"] == attempt.state else {
      throw ProviderError.badRequest("The answer from the browser doesn't belong to this sign-in.")
    }
    if let error = answer["error"] {
      throw ProviderError.badRequest(
        error == "access_denied"
          ? "You didn't allow it in the browser." : "ChatGPT didn't sign you in (\(error)).")
    }
    guard let code = answer["code"], let client = record.clientID ?? answer["client_id"],
      answer["client_id"].map({ $0 == client }) ?? true, client != "dynamic_agent_client"
    else { throw ProviderError.badRequest("ChatGPT's answer is incomplete. Please try again.") }
    let reply = try await exchange([
      "grant_type": "authorization_code", "client_id": client, "code": code,
      "code_verifier": attempt.verifier, "redirect_uri": attempt.redirect,
      "resource": ChatGPTPlan.base.absoluteString,
    ])
    guard let identity = reply["id_token"]?.stringValue else {
      throw ProviderError.badRequest("ChatGPT didn't say who signed in.")
    }
    let claims = try await verified(identity, client: client, nonce: attempt.nonce)
    if let known = record.subject, known != claims["sub"]?.stringValue {
      throw ProviderError.badRequest("That's a different account. Sign out first.")
    }
    var new = record
    (new.clientID, new.idToken) = (client, identity)
    (new.subject, new.email) = (claims["sub"]?.stringValue, claims["email"]?.stringValue)
    try take(reply, into: new)
    guard record.scopes.contains(Self.permission) else {
      throw ProviderError.badRequest(
        "ChatGPT signed you in, but your plan may not be used. Allow it in the browser, or your plan doesn't include it."
      )
    }
  }

  /// Signed by OpenAI, for this app, for this attempt, and still valid.
  private func verified(_ token: String, client: String, nonce: String) async throws -> JSONValue {
    let parts = token.split(separator: ".").map(String.init)
    guard parts.count == 3,
      let head = Data(base64URL: parts[0]).flatMap({ try? JSONValue(parsing: $0) }),
      let claims = Data(base64URL: parts[1]).flatMap({ try? JSONValue(parsing: $0) }),
      let signature = Data(base64URL: parts[2]), head["alg"]?.stringValue == "RS256"
    else { throw ProviderError.invalidCredential }
    let (body, status) = try await transport(
      URLRequest(url: URL(string: Self.issuer + "/.well-known/jwks.json")!))
    guard status == 200, let keys = try? JSONValue(parsing: body)["keys"]?.arrayValue,
      let key = keys.first(where: { $0["kid"]?.stringValue == head["kid"]?.stringValue }),
      let modulus = key["n"]?.stringValue.flatMap(Data.init(base64URL:)),
      let exponent = key["e"]?.stringValue.flatMap(Data.init(base64URL:)),
      Self.isSigned(Data((parts[0] + "." + parts[1]).utf8), signature, modulus, exponent)
    else { throw ProviderError.invalidCredential }
    let audience =
      claims["aud"]?.arrayValue?.compactMap(\.stringValue) ?? [claims["aud"]?.stringValue ?? ""]
    guard claims["iss"]?.stringValue == Self.issuer, audience.contains(client),
      claims["nonce"]?.stringValue == nonce,
      (claims["exp"]?.doubleValue ?? 0) > Date().timeIntervalSince1970 - 60
    else { throw ProviderError.invalidCredential }
    return claims
  }

  static func isSigned(_ text: Data, _ signature: Data, _ modulus: Data, _ exponent: Data) -> Bool {
    func field(_ tag: UInt8, _ body: Data) -> Data {
      var length = Data()
      if body.count < 128 {
        length = Data([UInt8(body.count)])
      } else {
        var bytes = Data()
        var rest = body.count
        while rest > 0 {
          bytes.insert(UInt8(rest & 255), at: 0)
          rest >>= 8
        }
        length = Data([0x80 | UInt8(bytes.count)]) + bytes
      }
      return Data([tag]) + length + body
    }
    func number(_ value: Data) -> Data {
      field(2, (value.first ?? 0) & 0x80 == 0 ? value : Data([0]) + value)
    }
    let attributes = [
      kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic,
    ]
    guard
      let key = SecKeyCreateWithData(
        field(0x30, number(modulus) + number(exponent)) as CFData, attributes as CFDictionary, nil)
    else { return false }
    return SecKeyVerifySignature(
      key, .rsaSignatureMessagePKCS1v15SHA256, text as CFData, signature as CFData, nil)
  }

  // MARK: Tokens

  /// A token that's good for the next minutes. Several requests at once ask for it only once.
  func token() async throws -> String {
    // Another copy of the app may have renewed it, and the old one is worth nothing then.
    if record.expiresAt <= Date().addingTimeInterval(120), refreshing == nil,
      let saved = Self.read(file)
    {
      record = saved
    }
    guard let refresh = record.refreshToken, let client = record.clientID else {
      throw ProviderError.missingCredential
    }
    if let token = record.accessToken, record.expiresAt > Date().addingTimeInterval(120) {
      return token
    }
    if let refreshing { return try await refreshing.value }
    let job = Task { () async throws -> String in
      let reply = try await exchange([
        "grant_type": "refresh_token", "client_id": client, "refresh_token": refresh,
        "resource": ChatGPTPlan.base.absoluteString,
      ])
      guard record.refreshToken != nil else { throw ProviderError.missingCredential }
      try take(reply, into: record)
      return record.accessToken ?? ""
    }
    refreshing = job
    defer { refreshing = nil }
    return try await job.value
  }

  private func take(_ reply: JSONValue, into new: Record) throws {
    guard let access = reply["access_token"]?.stringValue else {
      throw ProviderError.invalidCredential
    }
    var new = new
    new.accessToken = access
    new.refreshToken = reply["refresh_token"]?.stringValue ?? new.refreshToken
    new.expiresAt = Date().addingTimeInterval(reply["expires_in"]?.doubleValue ?? 3600)
    if let scope = reply["scope"]?.stringValue {
      new.scopes = scope.split(separator: " ").map(String.init)
    }
    record = new
    try save()
  }

  private func exchange(_ fields: [String: String]) async throws -> JSONValue {
    let (data, status) = try await send(fields, to: Self.tokens)
    let reply = try? JSONValue(parsing: data)
    guard status == 200, let reply else {
      let code = reply?["error"]?.stringValue ?? reply?["error"]?["code"]?.stringValue ?? ""
      if status == 400 || status == 401, fields["grant_type"] == "refresh_token" {
        // Signed out elsewhere, or not used for a month.
        (record.accessToken, record.refreshToken) = (nil, nil)
        try? save()
        throw ProviderError.invalidCredential
      }
      throw status >= 500 || status == 0
        ? ProviderError.network("ChatGPT didn't answer.")
        : .badRequest("ChatGPT refused the sign-in (\(status) \(code)).")
    }
    return reply
  }

  private func send(_ fields: [String: String], to url: URL) async throws -> (Data, Int) {
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-._~")
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    request.httpBody = Data(
      fields.sorted { $0.key < $1.key }.map {
        "\($0)=\($1.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")"
      }.joined(separator: "&").utf8)
    do { return try await transport(request) } catch {
      throw ProviderError.network(error.localizedDescription)
    }
  }

  public func signOut() async {
    await lines.close()
    if let refresh = record.refreshToken, let client = record.clientID {
      _ = try? await send(
        ["token": refresh, "token_type_hint": "refresh_token", "client_id": client],
        to: URL(string: Self.issuer + "/api/accounts/oauth/revoke")!)
    }
    // The registration stays, so the next sign-in is the same app to ChatGPT.
    var new = Record(host: record.host)
    (new.clientID, new.subject, new.email) = (record.clientID, record.subject, record.email)
    record = new
    try? save()
  }

  private func save() throws {
    let data = try JSONEncoder().encode(record)
    let draft = file.appendingPathExtension("new")
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? FileManager.default.removeItem(at: draft)
    guard
      FileManager.default.createFile(
        atPath: draft.path(percentEncoded: false), contents: data,
        attributes: [.posixPermissions: 0o600])
    else { throw ProviderError.badRequest("The sign-in couldn't be saved.") }
    _ = try FileManager.default.replaceItemAt(file, withItemAt: draft)
  }

  // MARK: Models

  public func models() async throws -> [OfferedModel] {
    var request = URLRequest(url: ChatGPTPlan.base.appending(path: "models"))
    request.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
    let (data, status) = try await transport(request)
    guard status == 200, let list = try? JSONValue(parsing: data) else {
      throw status == 401
        ? ProviderError.invalidCredential : .network("ChatGPT didn't list its models (\(status)).")
    }
    return Self.offered(list)
  }

  static func offered(_ list: JSONValue) -> [OfferedModel] {
    let all = (list["models"]?.arrayValue ?? list["data"]?.arrayValue ?? []).compactMap {
      model -> OfferedModel? in
      guard let id = model["slug"]?.stringValue ?? model["id"]?.stringValue,
        model["visibility"]?.stringValue ?? "list" == "list"
      else { return nil }
      let sees = model["input_modalities"]?.arrayValue.map {
        $0.contains { $0.stringValue == "image" }
      }
      return OfferedModel(id: id, name: model["display_name"]?.stringValue, isCapable: sees)
    }.filter { $0.isCapable ?? true }
    // OpenAI calls Terra quick and precise at operating a computer. The others think longer or see less.
    func rank(_ model: OfferedModel) -> Int {
      ["terra", "sol", "luna"].firstIndex { model.id.contains($0) } ?? 3
    }
    return all.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
      .map(\.element)
  }
}

/// Waits on this Mac alone for the browser to come back with an answer.
private final class Callback: @unchecked Sendable {
  private let state: String
  private let listener: NWListener
  private let queue = DispatchQueue(label: "dev.wingsuit.sign-in")
  private let answers: AsyncStream<[String: String]>
  private let output: AsyncStream<[String: String]>.Continuation
  var port: UInt16 { listener.port?.rawValue ?? 0 }

  /// Only an answer with this state counts. Any other program on this Mac could knock here too.
  static func listen(for state: String) async throws -> Callback {
    let callback = try Callback(state)
    try await callback.start()
    return callback
  }

  private init(_ state: String) throws {
    self.state = state
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
    listener = try NWListener(using: parameters)
    (answers, output) = AsyncStream.makeStream()
  }

  private func start() async throws {
    listener.newConnectionHandler = { [weak self] in self?.serve($0) }
    try await withCheckedThrowingContinuation { (ready: CheckedContinuation<Void, any Error>) in
      listener.stateUpdateHandler = { [listener] state in
        switch state {
        case .ready:
          listener.stateUpdateHandler = nil
          ready.resume()
        case .failed(let error):
          listener.stateUpdateHandler = nil
          ready.resume(throwing: ProviderError.network(error.localizedDescription))
        default: break
        }
      }
      listener.start(queue: queue)
    }
  }

  private func serve(_ connection: NWConnection) {
    connection.start(queue: queue)
    connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) {
      [output, state] data, _, _, _ in
      let line = String(decoding: data ?? Data(), as: UTF8.self).prefix { !$0.isNewline }
      let path = line.split(separator: " ").dropFirst().first.map(String.init) ?? ""
      let parts = URLComponents(string: "http://127.0.0.1" + path)
      let fields = Dictionary(
        (parts?.queryItems ?? []).map { ($0.name, $0.value ?? "") },
        uniquingKeysWith: { first, _ in first })
      let isAnswer = parts?.path == "/auth/callback" && fields["state"] == state
      let words =
        !isAnswer
        ? "Not found"
        : fields["error"] == nil
          ? "Done here. Go back to \(AppIdentity.name)."
          : "Not connected. Go back to \(AppIdentity.name) to try again."
      let page = """
        <!doctype html><meta charset="utf-8"><title>\(AppIdentity.name)</title><body style="font:600 24px system-ui;display:grid;place-items:center;height:90vh;margin:0;color:#0b1533;background:#eef3fc">\(words)
        """
      let head =
        "HTTP/1.1 \(isAnswer ? "200 OK" : "404 Not Found")\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(page.utf8.count)\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n"
      connection.send(
        content: Data((head + page).utf8),
        completion: .contentProcessed { _ in connection.cancel() })
      if isAnswer { output.yield(fields) }
    }
  }

  func answer(within limit: Duration) async throws -> [String: String] {
    try await withThrowingTaskGroup(of: [String: String]?.self) { group in
      group.addTask { [answers] in
        for await answer in answers { return answer }
        return nil
      }
      group.addTask {
        try await Task.sleep(for: limit)
        return nil
      }
      defer { group.cancelAll() }
      guard let first = try await group.next(), let answer = first else {
        try Task.checkCancellation()
        throw ProviderError.badRequest("Nobody signed in. Please try again.")
      }
      return answer
    }
  }

  func stop() {
    listener.cancel()
    output.finish()
  }
}

extension Data {
  /// As in web tokens: two other characters, and no padding.
  var base64URL: String {
    base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing(
      "=", with: "")
  }

  init?(base64URL text: String) {
    let plain = text.replacing("-", with: "+").replacing("_", with: "/")
    self.init(base64Encoded: plain + String(repeating: "=", count: (4 - plain.count % 4) % 4))
  }
}
