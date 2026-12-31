import Foundation

/// Everything the agent needs, as protocols. The app fills it with real modules, tests with mocks
/// from `WingsuitMocks`, the bench with a mix.
public struct AgentDependencies: Sendable {
  package let session = SessionAccess()
  public var settings: any SettingsStoring
  public var events: AgentEventBus
  /// Returns the provider for an engine. Asked again whenever the engine setting changes.
  public var provider: @Sendable (EngineKind) async throws -> any ModelProvider

  public var displays: any DisplayManaging
  public var frames: any FrameSource
  public var encoder: any FrameEncoding
  public var screenshots: any ScreenshotPrefetching
  public var accessibility: any AccessibilityReading
  public var accessibilityActions: any AccessibilityActing
  public var compactor: any AXCompacting
  public var watcher: any ChangeWatching

  public var actuator: any Actuating
  public var takeover: any TakeoverMonitoring
  public var overlay: any OverlayPresenting
  public var instant: any InstantHandling
  public var apps: any AppCataloging
  public var tools: [any AgentTool]

  public var safety: any SafetyChecking
  public var reviews: any ReviewPresenting
  public var usage: any UsageTracking
  public var log: any ActionLogging
  public var permissions: any PermissionChecking

  public var voice: any VoiceControlling
  public var speculation: any SpeculativeStarting
  public var sounds: any SoundPlaying
  public var recorder: any EpisodeRecording
  public var examples: any ExampleRetrieving
  public var past: any TaskRemembering = NoPastTasks()
  public var moves: any DirectMoving = NoDirectMoves()
  public var coding: any CodingLeading = NoCoding()
  public var countdowns: any CountdownKeeping = NoCountdowns()
  public var internet: any InternetWatching = AlwaysOnline()
  /// Where the user's own mouse is, and what's there.
  public var pointer: any PointerReading = NoPointer()
  /// Nil when there's no way to the user's phone.
  public var phone: (any PhoneTalking)?

  public init(
    settings: any SettingsStoring, events: AgentEventBus,
    provider: @escaping @Sendable (EngineKind) async throws -> any ModelProvider,
    displays: any DisplayManaging, frames: any FrameSource, encoder: any FrameEncoding,
    screenshots: any ScreenshotPrefetching, accessibility: any AccessibilityReading,
    accessibilityActions: any AccessibilityActing, compactor: any AXCompacting,
    watcher: any ChangeWatching, actuator: any Actuating, takeover: any TakeoverMonitoring,
    overlay: any OverlayPresenting, instant: any InstantHandling, apps: any AppCataloging,
    tools: [any AgentTool], safety: any SafetyChecking, reviews: any ReviewPresenting,
    usage: any UsageTracking, log: any ActionLogging, permissions: any PermissionChecking,
    voice: any VoiceControlling, speculation: any SpeculativeStarting, sounds: any SoundPlaying,
    recorder: any EpisodeRecording, examples: any ExampleRetrieving
  ) {
    self.settings = settings
    self.events = events
    self.provider = provider
    self.displays = displays
    self.frames = frames
    self.encoder = encoder
    self.screenshots = screenshots
    self.accessibility = accessibility
    self.accessibilityActions = accessibilityActions
    self.compactor = compactor
    self.watcher = watcher
    self.actuator = actuator
    self.takeover = takeover
    self.overlay = overlay
    self.instant = instant
    self.apps = apps
    self.tools = tools
    self.safety = safety
    self.reviews = reviews
    self.usage = usage
    self.log = log
    self.permissions = permissions
    self.voice = voice
    self.speculation = speculation
    self.sounds = sounds
    self.recorder = recorder
    self.examples = examples
  }
}
