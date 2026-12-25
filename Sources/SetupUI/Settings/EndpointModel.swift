import Foundation
import Observation
import WingsuitCore

/// The address field of a server.
enum EndpointAddress {
  /// Turns what people write (`localhost:1234`) into an address, or explains what's wrong with it.
  static func parse(_ text: String) -> Result<URL, SetupProblemError> {
    var address = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !address.isEmpty else {
      return .failure(.init("Enter the server’s address, such as localhost:1234."))
    }
    if !address.contains("://") {
      let isHere = URL(string: "http://" + address).map(CustomEndpoint.isLoopback) ?? false
      address = (isHere ? "http://" : "https://") + address
    }
    guard var parts = URLComponents(string: address), let scheme = parts.scheme?.lowercased(),
      let host = parts.host, !host.isEmpty
    else { return .failure(.init("That isn’t a valid address. Try localhost:1234.")) }
    guard scheme == "http" || scheme == "https" else {
      return .failure(.init("The address has to start with http:// or https://."))
    }
    guard parts.user == nil, parts.password == nil else {
      return .failure(.init("Leave the name and password out of the address. Use the key instead."))
    }
    parts.query = nil
    parts.fragment = nil
    // Nearly every server keeps its interface there, and hardly anyone types it.
    if parts.path.isEmpty || parts.path == "/" { parts.path = "/v1" }
    while parts.path.hasSuffix("/") { parts.path.removeLast() }
    guard let url = parts.url else {
      return .failure(.init("That isn’t a valid address. Try localhost:1234."))
    }
    guard CustomEndpoint.isAllowed(url) else {
      return .failure(
        .init("Outside this Mac the address has to start with https://, so nobody can read along."))
    }
    return .success(url)
  }
}

struct SetupProblemError: Error, Equatable {
  var problem: SetupProblem
  init(_ message: String) { problem = SetupProblem(message: message) }
}

/// Another company's models: which one, the key, the model and what it costs.
@MainActor
@Observable
final class EndpointModel {
  enum Check: Equatable {
    case idle, running
    case reachable([OfferedModel])
  }

  /// Nil is a server the user names by its address.
  var service: ModelService? {
    didSet {
      guard service != oldValue else { return }
      address = service?.baseURL.absoluteString ?? ""
      modelName = ""
      keyDraft = ""
    }
  }
  var address = "" { didSet { if address != oldValue { edited() } } }
  var modelName = "" {
    didSet {
      guard modelName != oldValue else { return }
      problem = nil
      suggestPrice()
    }
  }
  var keyDraft = "" { didSet { if keyDraft != oldValue, !keyDraft.isEmpty { edited() } } }
  /// Dollars per million tokens, as typed.
  var inputPrice = ""
  var outputPrice = ""
  private(set) var check = Check.idle
  private(set) var problem: SetupProblem?
  /// The saved keys, each with the host it belongs to.
  private var stored: String?
  /// The provider these fields are about. Nil while a new one is added.
  private var original: URL?

  @ObservationIgnored private let settings: SettingsMirror
  @ObservationIgnored private let secrets: any SecretStoring
  @ObservationIgnored private let tester: any EndpointTesting
  @ObservationIgnored private var generation = 0

  init(settings: SettingsMirror, secrets: any SecretStoring, tester: any EndpointTesting) {
    self.settings = settings
    self.secrets = secrets
    self.tester = tester
    let saved = Self.own(settings)
    original = saved?.baseURL
    service = saved.map { ModelService.at($0.baseURL) } ?? ModelService.all.first
    address = saved?.baseURL.absoluteString ?? service?.baseURL.absoluteString ?? ""
    modelName = saved?.model ?? ""
    show(saved?.price)
  }

  var isConfigured: Bool { saved != nil }
  /// Where the saved provider is.
  var savedURL: URL? { saved?.baseURL }

  /// Fills the fields with a provider the user has, to change it.
  func edit(_ provider: CustomEndpoint) {
    original = provider.baseURL
    service = ModelService.at(provider.baseURL)
    address = provider.baseURL.absoluteString
    modelName = provider.model
    finishOpening(provider.price)
  }

  /// Empties them for a new one. Without a service the user types the address.
  func add(_ service: ModelService?, address: String = "") {
    original = nil
    self.service = service
    self.address = service?.baseURL.absoluteString ?? address
    modelName = ""
    finishOpening(nil)
  }

  private func finishOpening(_ price: ModelPrice?) {
    generation += 1
    (keyDraft, check, problem) = ("", .idle, nil)
    show(price)
  }

  /// What was saved here. A ChatGPT plan has fields of its own.
  private var saved: CustomEndpoint? { original.flatMap(settings.values.provider(at:)) }
  private static func own(_ settings: SettingsMirror) -> CustomEndpoint? {
    settings.values.customEndpoint.flatMap { $0.usesPlan == true ? nil : $0 }
  }

  private var url: URL? { try? EndpointAddress.parse(address).get() }
  var isOnThisMac: Bool { url.map(CustomEndpoint.isLoopback) ?? false }
  /// Whether there's a saved key for what the fields say now.
  var hasKey: Bool { url.map { BoundKey.key(in: stored, for: $0) != nil } ?? false }

  /// Whether the fields differ from what's saved.
  var hasChanges: Bool {
    return address != (saved?.baseURL.absoluteString ?? "") || modelName != (saved?.model ?? "")
      || !keyDraft.isEmpty || typedPrice != saved?.price
  }

  /// What it offers and Wingsuit can work with.
  var foundModels: [OfferedModel] {
    guard case .reachable(let models) = check else { return [] }
    return models.filter { $0.isCapable ?? true }.sorted { $0.id < $1.id }
  }

  /// Those that fit what's typed so far.
  var suggestions: [OfferedModel] {
    let typed = modelName.lowercased()
    guard !foundModels.contains(where: { $0.id == modelName }) else { return [] }
    return foundModels.filter { typed.isEmpty || $0.id.lowercased().contains(typed) }
  }

  func load() async {
    let secrets = secrets
    stored = await Task.detached { try? secrets.read(.customEndpointKey) }.value
  }

  private func key(for url: URL) -> String? {
    let typed = APIKeyText.clean(keyDraft)
    return typed.isEmpty ? BoundKey.key(in: stored, for: url) : typed
  }

  /// Checks key and address, asks for the models, and fills in the only one there is.
  func test() async {
    guard case .success(let url) = parsed() else { return }
    generation += 1
    let current = generation
    problem = nil
    let key = key(for: url)
    guard key != nil || CustomEndpoint.isLoopback(url) else {
      problem = SetupProblem(message: "Paste your key first.")
      return
    }
    check = .running
    do {
      let models = try await tester.models(at: url, key: key)
      guard current == generation else { return }
      check = .reachable(models)
      if modelName.isEmpty, foundModels.count == 1 { modelName = foundModels[0].id }
      suggestPrice()
      if !modelName.isEmpty, !models.isEmpty, !models.contains(where: { $0.id == modelName }) {
        problem = SetupProblem(message: "There’s no model called “\(modelName)”.")
      }
    } catch {
      guard current == generation else { return }
      check = .idle
      problem = Self.explain(error, at: url)
    }
  }

  /// Saves the fields. Elsewhere than on this Mac it needs a key, and a price for the limits.
  @discardableResult
  func save() async -> Bool {
    guard case .success(let url) = parsed() else { return false }
    let model = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
    let isHere = CustomEndpoint.isLoopback(url)
    let key = key(for: url)
    let price = typedPrice
    if key == nil, !isHere {
      problem = SetupProblem(message: "Paste your key first.")
    } else if model.isEmpty {
      problem = SetupProblem(message: "Choose a model. Press Check to see what’s there.")
    } else if price == nil, !isHere {
      problem = SetupProblem(
        message: "Enter what the model costs. Without it your spending limits can’t work.")
    } else {
      problem = nil
    }
    guard problem == nil else { return false }
    let packed = BoundKey.setting(key, for: url, in: stored)
    if packed != stored {
      let secrets = secrets
      let saved = await Task.detached {
        if let packed { return (try? secrets.save(packed, as: .customEndpointKey)) != nil }
        return (try? secrets.delete(.customEndpointKey)) != nil
      }.value
      guard saved else {
        problem = .keychainLocked
        return false
      }
      stored = packed
    }
    let context = foundModels.first { $0.id == model }?.contextTokens
    let found = check
    keyDraft = ""
    address = url.absoluteString
    modelName = model
    // Tidying up the text isn't an edit: the result of the check still holds.
    check = found
    problem = nil
    let old = saved
    let provider = CustomEndpoint(
      baseURL: url, model: model, price: price,
      contextTokens: context
        ?? (old?.baseURL == url && old?.model == model ? old?.contextTokens : nil))
    settings.change { [original] settings in
      let isNew = original == nil
      // Another address is another provider.
      if let original, original != url { settings.forget(.provider(original)) }
      settings.save(provider, using: isNew || settings.customEndpoint == nil)
    }
    original = url
    return true
  }

  func remove() async {
    let secrets = secrets
    let place = original ?? url
    let left = place.flatMap { BoundKey.setting(nil, for: $0, in: stored) }
    await Task.detached {
      if let left {
        try? secrets.save(left, as: .customEndpointKey)
      } else {
        try? secrets.delete(.customEndpointKey)
      }
    }.value
    stored = left
    keyDraft = ""
    modelName = ""
    (inputPrice, outputPrice) = ("", "")
    if service == nil { address = "" }
    problem = nil
    if let place { settings.change { $0.forget(.provider(place)) } }
    original = nil
  }

  // MARK: Prices

  /// Fills in what's known. The user's own numbers for a saved model stay.
  private func suggestPrice() {
    if let saved, saved.model == modelName, saved.price != nil {
      return show(saved.price)
    }
    let listed = foundModels.first { $0.id == modelName }?.price
    show(listed ?? ModelService.suggestedPrice(of: modelName))
  }

  private func show(_ price: ModelPrice?) {
    inputPrice = price.map { Self.write($0.input) } ?? ""
    outputPrice = price.map { Self.write($0.output) } ?? ""
  }

  private static func write(_ amount: Double) -> String {
    amount.formatted(
      .number.precision(.fractionLength(0...4)).grouping(.never).locale(Locale(identifier: "en_US"))
    )
  }

  private var typedPrice: ModelPrice? {
    func read(_ text: String) -> Double? {
      let clean = text.replacing("$", with: "").replacing(",", with: ".")
        .trimmingCharacters(in: .whitespaces)
      return Double(clean).flatMap { $0.isFinite && $0 >= 0 && $0 < 100_000 ? $0 : nil }
    }
    guard let input = read(inputPrice), let output = read(outputPrice) else { return nil }
    let known =
      foundModels.first { $0.id == modelName }?.price
      ?? saved.flatMap { $0.model == modelName ? $0.price : nil }
      ?? ModelService.suggestedPrice(of: modelName)
    // What's read again costs less, but only as long as the rest of the price is the known one.
    if let known, Self.write(known.input) == Self.write(input),
      Self.write(known.output) == Self.write(output)
    {
      return known
    }
    return ModelPrice(input: input, output: output)
  }

  private func parsed() -> Result<URL, SetupProblemError> {
    let result = EndpointAddress.parse(address)
    if case .failure(let error) = result {
      problem = error.problem
      check = .idle
    }
    return result
  }

  private func edited() {
    generation += 1
    check = .idle
    problem = nil
  }

  private static func explain(_ error: any Error, at url: URL) -> SetupProblem {
    let host = ModelService.at(url)?.name ?? url.host(percentEncoded: false) ?? "that address"
    let place = url.port.map { "\(host):\($0)" } ?? host
    switch error as? EndpointError {
    case .notAllowed:
      return SetupProblem(message: "Outside this Mac the address has to start with https://.")
    case .unauthorized:
      return SetupProblem(message: "\(host) doesn’t accept this key.")
    case .unexpectedReply(let status):
      return SetupProblem(
        message: "Something answers there, but it isn’t a model server (\(status)). Check the "
          + "address.")
    case .unreachable, nil:
      return SetupProblem(
        message: "Nothing answers at \(place). Check your connection.",
        canRetry: true)
    }
  }
}
