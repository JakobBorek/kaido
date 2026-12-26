import Foundation

/// Where the thinking happens. The user picks one, and each has its own settings.
public enum AISource: Sendable, Hashable, Identifiable {
  /// A small model that runs on this Mac.
  case local
  /// The user's ChatGPT plan.
  case plan
  case claude
  /// Another company or server, by its address.
  case provider(URL)

  public var id: String {
    switch self {
    case .local: "local"
    case .plan: "plan"
    case .claude: "claude"
    case .provider(let url): url.absoluteString
    }
  }
}

extension WingsuitSettings {
  /// What's in use now.
  public var source: AISource {
    switch engine {
    case .local: .local
    case .claude: .claude
    case .custom:
      customEndpoint.map { $0.usesPlan == true ? .plan : .provider($0.baseURL) } ?? .claude
    }
  }

  /// Everything there is to choose from: what stays on this Mac first, then what the user has added.
  public var sources: [AISource] {
    [.local, .plan, .claude] + providers.map { .provider($0.baseURL) }
  }

  public func provider(at url: URL) -> CustomEndpoint? { providers.first { $0.baseURL == url } }

  /// Switches, with the model that was chosen there the last time. Does nothing when it isn't set up.
  public mutating func use(_ source: AISource) {
    switch source {
    case .local: engine = .local
    case .claude: engine = .claude
    case .plan:
      guard let planEndpoint else { return }
      (customEndpoint, engine) = (planEndpoint, .custom)
    case .provider(let url):
      guard let provider = provider(at: url) else { return }
      (customEndpoint, engine) = (provider, .custom)
    }
  }

  /// The switch in the menu bar: to this Mac, and back to what was in use before.
  public mutating func thinkOnThisMac(_ isOn: Bool) {
    guard isOn != (engine == .local) else { return }
    if isOn {
      (engineBefore, engine) = (engine, .local)
    } else {
      let before = engineBefore ?? .custom
      engine = before == .custom && customEndpoint != nil ? .custom : .claude
      engineBefore = nil
    }
  }

  /// Adds a provider or changes it. With `using`, or when it's in use already, it's the one that works from now on.
  public mutating func save(_ provider: CustomEndpoint, using: Bool) {
    if using || customEndpoint?.baseURL == provider.baseURL && customEndpoint?.usesPlan != true {
      customEndpoint = provider
    } else {
      remember(provider)
    }
  }

  /// Takes it off the list. If it was in use, Claude or the plan takes over.
  public mutating func forget(_ source: AISource) {
    let wasInUse = self.source == source
    switch source {
    case .local, .claude: return
    case .plan: planEndpoint = nil
    case .provider(let url): providers.removeAll { $0.baseURL == url }
    }
    if customEndpoint.map({ $0.usesPlan == true ? AISource.plan : .provider($0.baseURL) }) == source
    {
      customEndpoint = nil
    }
    guard wasInUse else { return }
    if planEndpoint != nil { use(.plan) } else { engine = .claude }
  }
}
