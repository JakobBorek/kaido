import WingsuitCore

/// The steps of the first launch. The numbers are saved in the settings, so they never change.
enum OnboardingStep: Int, CaseIterable, Identifiable, Sendable {
  case welcome = 0
  case engine = 1
  case key = 2
  case download = 3
  case screenRecording = 4
  case accessibility = 5
  case microphone = 6
  case shortcut = 7
  case tryIt = 8
  case done = 9

  var id: Int { rawValue }

  /// The name in the list on the left.
  var title: String {
    switch self {
    case .welcome: "Welcome"
    case .engine: "Engine"
    case .key: "API Key"
    case .download: "Model"
    case .screenRecording: "Screen Recording"
    case .accessibility: "Accessibility"
    case .microphone: "Microphone"
    case .shortcut: "Shortcut"
    case .tryIt: "Try It"
    case .done: "Done"
    }
  }

  var permission: PermissionKind? {
    switch self {
    case .screenRecording: .screenRecording
    case .accessibility: .accessibility
    case .microphone: .microphone
    default: nil
    }
  }

  init(_ permission: PermissionKind) {
    switch permission {
    case .screenRecording: self = .screenRecording
    case .accessibility: self = .accessibility
    case .microphone: self = .microphone
    }
  }
}

/// What the user wants Wingsuit to think with.
enum EngineChoice: String, CaseIterable, Identifiable, Sendable {
  case claude, plan, other, local, both

  var id: String { rawValue }
  var usesClaude: Bool { self == .claude || self == .both }
  var usesLocal: Bool { self == .local || self == .both }

  /// The steps for this choice, in order.
  var steps: [OnboardingStep] {
    OnboardingStep.allCases.filter {
      switch $0 {
      case .key: self != .local
      case .download: usesLocal
      default: true
      }
    }
  }
}
