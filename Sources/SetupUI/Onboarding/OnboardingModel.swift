import Observation
import WingsuitCore

/// The path through the first launch: which steps there are, where the user is, and what's still
/// missing. Every step can be left in both directions.
@MainActor
@Observable
final class OnboardingModel {
  private(set) var step = OnboardingStep.welcome
  private(set) var choice = EngineChoice.claude
  /// The furthest step reached, so the list lets people go back to it.
  private(set) var furthest = OnboardingStep.welcome
  private(set) var isRelaunching = false
  /// Which way the last change went, for the transition.
  private(set) var isGoingBack = false

  /// The permission the user is switching on in System Settings right now.
  private(set) var helping: PermissionKind? {
    didSet { if helping != oldValue { helpingChanged?(helping) } }
  }
  @ObservationIgnored var helpingChanged: ((PermissionKind?) -> Void)?

  let settings: SettingsMirror
  let key: KeyEntryModel
  /// Another provider than Claude.
  let endpoint: EndpointModel
  let plan: PlanModel
  let downloads: ModelDownloads
  let permissions: PermissionsModel
  let shortcut: ShortcutModel
  let tryIt: TryItModel
  @ObservationIgnored let services: SetupServices
  @ObservationIgnored private let finished: () -> Void
  @ObservationIgnored private let pause: @Sendable (Duration) async throws -> Void

  /// Time to read that it worked before the window goes away.
  static let relaunchDelay = Duration.milliseconds(1500)

  init(
    services: SetupServices, downloads: ModelDownloads? = nil,
    tryIt: @escaping @MainActor () -> AsyncStream<TryItEvent>, finished: @escaping () -> Void = {},
    pause: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
  ) {
    self.services = services
    self.finished = finished
    self.pause = pause
    let settings = SettingsMirror(services.settings)
    self.settings = settings
    key = KeyEntryModel(secrets: services.secrets, checker: services.credentials)
    endpoint = EndpointModel(
      settings: settings, secrets: services.secrets, tester: services.endpoints)
    plan = PlanModel(account: services.plan, settings: settings, open: services.open)
    self.downloads = downloads ?? ModelDownloads(installer: services.models)
    permissions = PermissionsModel(services.permissions)
    shortcut = ShortcutModel(settings: settings, hotkeys: services.hotkeys)
    self.tryIt = TryItModel(run: tryIt)
  }

  var steps: [OnboardingStep] {
    choice.steps.filter { $0 != .microphone || services.hasVoice }
  }

  /// The name in the list on the left.
  func title(of step: OnboardingStep) -> String {
    step == .key && choice == .plan ? "Sign In" : step.title
  }

  // MARK: Where to start

  /// Finds the step to begin with: the start, where the relaunch interrupted it, or a permission that
  /// was switched off since.
  func resume() async {
    await key.load()
    await endpoint.load()
    await plan.load()
    await downloads.refresh()
    permissions.refresh()
    choice = rememberedChoice()
    let saved = OnboardingStep(rawValue: settings.values.onboardingStep) ?? .welcome
    var target = settings.values.hasCompletedOnboarding ? firstMissingPermission ?? .welcome : saved
    if !steps.contains(target) {
      target = steps.first { $0.rawValue > target.rawValue } ?? .welcome
    }
    // Granting Screen Recording is what caused the restart. Nobody wants to see that page again.
    if target == .screenRecording, permissions.isGranted(.screenRecording) {
      target = .accessibility
    }
    step = target
    furthest = settings.values.hasCompletedOnboarding ? .done : target
    if case .paused = downloads.model(id: nil).map(downloads.state(of:)), choice.usesLocal,
      saved.rawValue > OnboardingStep.download.rawValue
    {
      // It was under way when Wingsuit restarted.
      downloads.model(id: settings.values.localModel).map(downloads.download)
    }
  }

  private var firstMissingPermission: OnboardingStep? {
    [PermissionKind.screenRecording, .accessibility].first { !permissions.isGranted($0) }
      .map(OnboardingStep.init)
  }

  /// The settings know only one engine, so "both" is recognized by a model that's here or on its way.
  private func rememberedChoice() -> EngineChoice {
    if settings.values.engine == .custom { return plan.isChosen ? .plan : .other }
    if settings.values.engine == .local { return key.hasKey ? .both : .local }
    let hasModel = downloads.models.contains {
      switch downloads.state(of: $0) {
      case .paused, .downloading, .installed: true
      default: false
      }
    }
    return hasModel ? .both : .claude
  }

  // MARK: Moving

  var canGoBack: Bool { step != steps.first && !tryIt.isRunning && !isRelaunching }

  func next() {
    guard let index = steps.firstIndex(of: step) else { return }
    guard index + 1 < steps.count else { return finish() }
    go(to: steps[index + 1])
  }

  func back() {
    guard canGoBack, let index = steps.firstIndex(of: step), index > 0 else { return }
    go(to: steps[index - 1])
  }

  func canVisit(_ target: OnboardingStep) -> Bool {
    target.rawValue <= furthest.rawValue && !tryIt.isRunning && !isRelaunching
  }

  func visit(_ target: OnboardingStep) {
    if canVisit(target), steps.contains(target) { go(to: target) }
  }

  func choose(_ choice: EngineChoice) {
    guard !choice.usesLocal || downloads.isAvailable else { return }
    self.choice = choice
    switch choice {
    case .plan: if plan.isSignedIn { plan.use() }
    case .other: settings.set(\.engine, to: .custom)
    case .local: settings.set(\.engine, to: .local)
    case .claude, .both: settings.set(\.engine, to: .claude)
    }
  }

  func saveProvider() async {
    if await endpoint.save() { next() }
  }

  private func go(to target: OnboardingStep) {
    shortcut.cancelRecording()
    helping = nil
    if target != .key { key.cancel() }
    isGoingBack = target.rawValue < step.rawValue
    step = target
    if target.rawValue > furthest.rawValue { furthest = target }
    settings.set(\.onboardingStep, to: target.rawValue)
    // Everything is set up now, and the first task needs a working app behind it.
    if target == .tryIt || target == .done { settings.set(\.hasCompletedOnboarding, to: true) }
  }

  func finish() {
    settings.set(\.hasCompletedOnboarding, to: true)
    settings.set(\.onboardingStep, to: OnboardingStep.welcome.rawValue)
    finished()
  }

  /// Leaves nothing half-done behind when the window closes. Downloads go on.
  func windowClosed() {
    key.cancel()
    plan.cancel()
    shortcut.cancelRecording()
    helping = nil
    tryIt.stop()
  }

  // MARK: Permissions

  /// Shows the system's own question. For the two that need a switch in System Settings, help follows.
  func ask(for kind: PermissionKind) async {
    await permissions.ask(for: kind)
    if kind != .microphone, step.permission == kind, permissions.status(of: kind) == .denied {
      helping = kind
    }
  }

  func openSettings(for kind: PermissionKind) async {
    await permissions.openSettings(for: kind)
    if kind != .microphone, step.permission == kind { helping = kind }
  }

  func stopHelping() { helping = nil }

  /// Follows the permissions while the window is open. Restarts Wingsuit when Screen Recording has
  /// just been granted, because macOS applies it only to a new process.
  func followPermissions() async {
    let changes = permissions.service.changes()
    permissions.refresh()
    for await (kind, status) in changes {
      permissions.refresh()
      if kind == helping, status == .granted || status == .needsRelaunch { helping = nil }
      if kind == .screenRecording, status == .needsRelaunch, step == .screenRecording {
        await relaunch()
      }
    }
  }

  /// Restarts. `resume` then goes on with the next step, or comes back here if it's still off.
  func relaunch() async {
    guard !isRelaunching else { return }
    isRelaunching = true
    settings.set(\.onboardingStep, to: OnboardingStep.screenRecording.rawValue)
    do { try await pause(Self.relaunchDelay) } catch {
      isRelaunching = false
      return
    }
    await permissions.service.relaunch()
    // Still here: restarting didn't work. The button lets the user try again.
    isRelaunching = false
  }

  // MARK: What's missing

  /// Steps that were skipped and that Wingsuit can't work without.
  var missing: [OnboardingStep] {
    var missing: [OnboardingStep] = []
    if choice == .claude || choice == .both && !downloads.isInstalled(settings.values.localModel),
      !key.hasKey
    {
      missing.append(.key)
    }
    if choice == .other, !endpoint.isConfigured { missing.append(.key) }
    if choice == .plan, !plan.isSignedIn { missing.append(.key) }
    if choice == .local, !downloads.isInstalled(settings.values.localModel) {
      missing.append(.download)
    }
    for kind in [PermissionKind.screenRecording, .accessibility]
    where !permissions.isGranted(kind) {
      missing.append(OnboardingStep(kind))
    }
    return missing
  }
}
