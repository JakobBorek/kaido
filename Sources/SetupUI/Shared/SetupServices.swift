import AppKit
import WingsuitCore

/// What one week of requests cost, for the chart in Settings.
public struct WeeklySpend: Sendable, Hashable, Identifiable {
  public var start: Date
  public var usd: Double
  public var id: Date { start }

  public init(start: Date, usd: Double) {
    self.start = start
    self.usd = usd
  }
}

/// Everything the setup and settings windows need, as protocols.
///
/// The optional parts may be missing while their modules aren't in the app yet. The windows then say
/// so plainly instead of showing controls that do nothing.
public struct SetupServices: Sendable {
  public var settings: any SettingsStoring
  public var secrets: any SecretStoring
  public var credentials: any CredentialChecking
  public var hotkeys: any HotkeyRegistering
  public var permissions: any PermissionChecking
  public var usage: any UsageTracking
  public var log: any ActionLogging

  /// Downloads for Local mode. While it's nil, the app has no local engine, and neither "This Mac" nor
  /// the custom server is offered.
  public var models: (any ModelInstalling)?
  /// The speech engines, to show what's installed and fetch what isn't. While it's empty, the app has
  /// no voice, and onboarding doesn't ask for the microphone.
  public var speechEngines: [any SpeechEngine] = []
  /// Other versions of the app. Nil leaves them out of Settings.
  public var updater: (any Updating)?
  /// Describes how the user writes.
  public var styleLearner: (any StyleLearning)?
  /// For developer mode.
  public var events: AgentEventBus?
  /// Learns the user's voice. Nil leaves that out of Settings.
  public var voiceLearning: (any VoiceLearning)?
  /// Closes the bar, so the sentences read out for learning aren't taken for requests.
  public var quiet: @MainActor @Sendable () -> Void = {}
  public var recorder: (any EpisodeRecording)?
  /// The tasks of earlier days. Nil leaves them out of Settings.
  public var past: (any TaskRemembering)?
  public var learning: (any LearningTraining)?
  /// Whether a text looks like a password, card number or code. Without it, nothing can be added to the
  /// memory in Settings, so nobody can forget to connect it.
  public var isSecret: (@Sendable (String) -> Bool)?
  /// The last weeks, oldest first. Without it the Usage pane leaves out the chart.
  public var weeklySpend: (@Sendable () async -> [WeeklySpend])?
  /// Leads Codex and Claude. Nil leaves the page out.
  public var coding: (any CodingLeading)?
  /// The user's phone, for news and questions.
  public var phone: (any PhoneConnecting)?
  /// The user's ChatGPT plan. Nil leaves it out.
  public var plan: (any PlanAccount)?
  public var endpoints: any EndpointTesting = EndpointTester()
  /// Nil means `AppPaths.logs`.
  public var logsFolder: URL?
  public var open: @MainActor @Sendable (URL) -> Void = { NSWorkspace.shared.open($0) }

  var hasLocalEngine: Bool { models != nil }
  var hasVoice: Bool { !speechEngines.isEmpty }

  public init(
    settings: any SettingsStoring, secrets: any SecretStoring,
    credentials: any CredentialChecking, hotkeys: any HotkeyRegistering,
    permissions: any PermissionChecking, usage: any UsageTracking, log: any ActionLogging
  ) {
    self.settings = settings
    self.secrets = secrets
    self.credentials = credentials
    self.hotkeys = hotkeys
    self.permissions = permissions
    self.usage = usage
    self.log = log
  }
}
