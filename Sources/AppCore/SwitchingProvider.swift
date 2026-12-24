import WingsuitCore

/// Resolve once when a task asks for its engine. The caller retains the returned instance
/// for that task. A missing credential never causes a new remote destination or a paid fallback.
public struct SwitchingProvider: Sendable {
  public typealias Factory = @Sendable () async throws -> any ModelProvider
  private let factories: [EngineKind: Factory]
  private let events: AgentEventBus

  public init(
    events: AgentEventBus, claude: Factory? = nil, local: Factory? = nil,
    custom: Factory? = nil
  ) {
    self.events = events
    var providers = [EngineKind: Factory]()
    providers[.claude] = claude
    providers[.local] = local
    providers[.custom] = custom
    factories = providers
  }

  public func provider(for engine: EngineKind) async throws -> any ModelProvider {
    do {
      return try await resolve(engine)
    } catch let error as ProviderError {
      switch error {
      case .missingCredential, .localModelNotReady, .modelUnavailable:
        if engine != .local, let offline = try? await resolve(.local), !offline.descriptor.isMetered
        {
          events.send(
            .problem(nil, "The selected engine is unavailable. Using the local model on this Mac."))
          return offline
        }
        let message =
          switch engine {
          case .claude: "Check the API key and selected model in Settings."
          case .local: "Install a local model or choose an engine in Settings."
          case .custom: "Check the provider, key and model in Settings."
          }
        events.send(.problem(nil, message))
      default: break
      }
      throw error
    }
  }

  private func resolve(_ engine: EngineKind) async throws -> any ModelProvider {
    try Task.checkCancellation()
    guard let factory = factories[engine] else {
      switch engine {
      case .claude: throw ProviderError.missingCredential
      case .local: throw ProviderError.localModelNotReady("No local model is installed.")
      case .custom: throw ProviderError.missingCredential
      }
    }
    let provider = try await factory()
    guard provider.descriptor.engine == engine else {
      throw ProviderError.badRequest("The provider does not match the selected engine.")
    }
    return provider
  }
}
