import Foundation

/// A model the user can choose, with how quick it is behind its name.
public struct ModelChoice: Sendable, Hashable, Identifiable {
  public var id: String
  public var name: String
  /// "fastest". Empty when nobody has measured it.
  public var pace: String

  public init(id: String, name: String? = nil) {
    self.id = id
    self.name = name ?? WingsuitSettings.name(of: id)
    pace = Self.pace(of: id)
  }

  /// "GPT-6.1 Terra (fastest)"
  public var label: String { pace.isEmpty ? name : "\(name) (\(pace))" }

  /// Every company's models from the quickest to the smartest.
  static let families = [["haiku", "sonnet", "opus", "fable"], ["terra", "sol", "astra"]]

  static func family(of id: String) -> String? {
    (families.joined() + ["luna"]).first { id.lowercased().contains($0) }
  }

  /// Seconds for a short task, such as sending a message: the mean of 15 on 25 December 2026, in fast mode, in the practice window, all
  /// models at the same moment. What nobody has measured gets words.
  private static let seconds = [
    "gpt-6.1-terra": "2.9", "gpt-6.2-sol": "3.1", "gpt-6.3-astra": "4.2",
  ]

  private static func pace(of id: String) -> String {
    let time = seconds[id].map { "\($0) s" }
    let words: String?
    switch family(of: id) {
    case "haiku", "terra": words = "fastest"
    case "sonnet": words = "fast"
    case "luna": words = "for simple things"
    case "opus", "sol": words = time == nil ? "slower, smarter" : "smarter"
    case "fable", "astra": words = time == nil ? "slowest, smartest" : "smartest"
    default: words = nil
    }
    return [words, time].compactMap(\.self).joined(separator: ", ")
  }

  /// The newest of each family, the quickest first. The service lists the newest ones first. Luna answers quicker than Terra but
  /// needs more steps, so it's slower in the end, and it pressed wrong buttons: it's only there when nothing else is.
  public static func newest(of ids: [String]) -> [String] {
    let best = families.joined().compactMap { family in
      ids.first { $0.lowercased().contains(family) }
    }
    return best.isEmpty ? ids.filter { $0.contains("luna") }.prefix(1).map(\.self) : best
  }
}

extension WingsuitSettings {
  /// Claude's models, whatever is in use now.
  public static var claudeChoices: [ModelChoice] { ladder.map { ModelChoice(id: $0) } }

  /// What the menu and the settings offer for whoever pays now. Empty when there's nothing to choose.
  public var modelChoices: [ModelChoice] {
    switch engine {
    case .claude: Self.ladder.map { ModelChoice(id: $0) }
    case .custom: (customEndpoint?.planModels ?? []).map { ModelChoice(id: $0) }
    case .local: []
    }
  }

  /// The one the user wants for everything. Nil: the quick one for simple things, a smarter one for the rest.
  public var chosenModel: String? {
    get {
      switch engine {
      case .claude: claudeModel
      case .custom: customEndpoint?.smarterModel == nil ? customEndpoint?.model : nil
      case .local: localModel
      }
    }
    set {
      switch engine {
      case .claude: claudeModel = newValue
      case .custom: customEndpoint?.choose(newValue)
      case .local: localModel = newValue
      }
    }
  }

  /// "Automatic": which model does what.
  public var automaticModels: (quick: String, smart: String)? {
    switch engine {
    case .claude:
      return (Self.name(of: ModelDefaults.routine), Self.name(of: ModelDefaults.drawing))
    case .custom:
      guard let pair = customEndpoint?.automatic else { return nil }
      return (Self.name(of: pair.quick), Self.name(of: pair.smart))
    case .local: return nil
    }
  }
}

extension CustomEndpoint {
  /// The quickest one for simple things. Sol for the rest: smarter without being the slowest.
  var automatic: (quick: String, smart: String)? {
    guard usesPlan == true, let models = planModels,
      let quick = models.first,
      let smart = models.first(where: { $0.contains("sol") }) ?? models.dropFirst().last
    else { return nil }
    return (quick, smart)
  }

  mutating func choose(_ id: String?) {
    if let id {
      (model, smarterModel) = (id, nil)
    } else if let automatic {
      (model, smarterModel) = (automatic.quick, automatic.smart)
    }
  }

  /// The plan's models as the service lists them. The first time it also starts with the automatic choice.
  public mutating func offer(_ ids: [String]) {
    let isFirst = planModels == nil
    let models = ModelChoice.newest(of: ids)
    guard usesPlan == true, !models.isEmpty else { return }
    planModels = models
    // One that's gone would only fail.
    if isFirst || smarterModel != nil || !ids.contains(model) { choose(nil) }
  }
}
