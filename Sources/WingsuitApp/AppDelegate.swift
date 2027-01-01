import Actuation
import Agent
import AgentTools
import AppCore
import AppKit
import ClaudeProvider
import Crew
import InstantLayer
import Learning
import LocalProvider
import OverlayA
import Perception
import Reach
import Safety
import SetupUI
import ShellUI
import Voice
import Watcher
import WingsuitCore

/// Creates every module once and connects them. The rest of the app only knows protocols.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  private let settings = UserDefaultsSettingsStore()
  /// A copy that's there to try something never sees the user's keys, and macOS doesn't ask them about it.
  private let secrets = KeychainStore(
    service: AppIdentity.bundleID + (AppPaths.isElsewhere ? ".elsewhere" : ""))
  private let chatGPT = ChatGPTAccount()
  private let permissions = PermissionService()
  private let hotkeys = HotkeyCenter()
  private let takeover = TakeoverMonitor()
  private let practice = Practice()
  /// Built when somebody opens onboarding or Settings. Most starts need neither.
  private lazy var setup = makeSetup()
  private var usage: (any UsageTracking)?
  private var safety: (any SafetyChecking)?
  private var log: (any ActionLogging)?
  /// Nil when the app was built without the local runtime.
  private lazy var localModels = LocalModels(settings: settings)
  /// Kaido's own account on the user's phone. The key is only read when there's one.
  private lazy var phone = PhoneLine(
    account: { [settings, secrets] in
      guard !AppPaths.isElsewhere, settings.current.phoneBot != nil,
        let key = (try? secrets.read(.phoneBotKey)) ?? nil
      else { return nil }
      return PhoneLine.Account(key: key, chat: settings.current.phoneChat)
    },
    paired: { [settings] chat in settings.update { $0.phoneChat = chat } },
    transcribe: { [weak self] sound in await self?.voice?.words(in: sound) })
  private var voice: VoiceController?
  private lazy var countdowns = Countdowns { [weak self] one in await self?.coordinator?.ring(one) }
  private var foreman: Foreman?
  private lazy var projects = ProjectsController(foreman ?? NoCoding() as any CodingLeading)
  private var chat: ChatWindowController?
  private var coordinator: AppCoordinator?
  private var engine: AgentEngine?
  private var windows: MacWindows?
  private var events: AgentEventBus?
  private var ownInput: OwnInput?
  private var recorder: EpisodeRecorder?
  private var past: TaskMemory?
  private var styleReader: StyleReader?

  /// Nobody's music stays quiet because the app has gone.
  func applicationWillTerminate(_ notification: Notification) {
    SoundDucker.shared.end()
    foreman?.close()
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    LaunchTrace.reached("did finish launching")
    SoundDucker.recover()
    let windows = MacWindows(
      onboarding: { [weak self] in self?.showSetup() },
      settings: { [weak self] in self?.setup.settings.show() },
      history: { [weak self] in self?.chat?.openHistory($0) })
    windows.hasModelHere = { [weak self] in self?.localModels?.installer.hasAny ?? false }
    windows.projects = { [weak self] in self?.projects.show($0) }
    windows.page = { [weak self] page in
      guard let self, self.coordinator?.isSetUp == true else { return self?.showSetup() ?? () }
      self.setup.settings.show(SettingsPane(rawValue: page.rawValue) ?? .about)
      if page == .updates {
        Task { [updates = self.setup.settings.updates] in await updates.check() }
      }
    }
    self.windows = windows
    let parts = dependencies(reviews: windows.reviewPresenter)
    (events, usage, log, safety) = (parts.events, parts.usage, parts.log, parts.safety)
    // Told to go, it goes, also when the main thread is stuck and never hears of it.
    let news = parts.events.subscribe()
    Task.detached(priority: .high) {
      for await event in news {
        if case .quitRequested = event { WayOut.atTheLatest(after: 1.2) }
      }
    }
    styleReader = StyleReader(parts)
    followAppearance()
    LaunchTrace.reached("modules")
    let engine = AgentEngine(dependencies: parts)
    self.engine = engine
    chat = ChatWindowController(dependencies: parts, agent: engine) { [weak windows] in
      windows?.state.budgetNotice
    }
    let coordinator = AppCoordinator(
      dependencies: parts, agent: engine, hotkeys: hotkeys, learning: NoTraining(),
      windows: windows)
    coordinator.isUnlocked = { PracticeProof.isGiven }
    coordinator.photograph = { await ScreenPhoto.take() }
    let polisher = TextPolisher(parts)
    coordinator.polish = { try await polisher.polish($0) }
    let names = NameChecker(parts)
    coordinator.lookUp = { try await names.names(for: $0, in: $1) }
    self.coordinator = coordinator
    Task.detached(priority: .utility) { Browsers.look() }
    LaunchTrace.reached("engine, chat and coordinator")
    practice.onStart = { [weak windows] in windows?.hideBar() }
    practice.onProven = { [weak coordinator] in coordinator?.accessChanged() }

    ownInput = OwnInput(takeover, settings: settings)
    KeychainStore.onWaiting { [weak windows] isWaiting in
      Task { @MainActor in windows?.state.isWaitingForKeychain = isWaiting }
    }
    hotkeys.onHardKill = { [takeover] in takeover.hardKill() }
    let opensBar = CommandLine.arguments.contains("--bar") || LaunchTrace.isPrinting
    coordinator.start(openingBar: opensBar)
    // Begun behind a locked screen, after an update for example. macOS only says when that changes.
    if MacLock.isLocked { coordinator.set(.screenLocked, active: true) }
    Task { [countdowns] in await countdowns.wake() }
    windows.installMenus(for: coordinator)
    LaunchTrace.reached("menus")
    // Loading speech recognition takes a moment. The bar is up by now.
    Task(priority: .utility) { [voice = parts.voice] in try? await voice.prepare() }
    windows.openUpdates = { [weak self] in self?.setup.settings.show(.about) }
    lookForModels()
    lookForUpdates(windows)
    if let installer = localModels?.installer {
      Task(priority: .utility) { [settings] in
        try? await Task.sleep(for: .seconds(8))
        while !Task.isCancelled {
          if settings.current.checksForUpdates { await installer.updateAddOns() }
          try? await Task.sleep(for: .seconds(6 * 60 * 60))
        }
      }
    }
    if !opensBar, coordinator.isSetUp { openSettings() }
    #if DEBUG
      TryOut.begin(coordinator)
    #endif
    Log.app.notice("Integrated app started")
  }

  /// Light, dark, or whatever the Mac is set to. Changes at once in every window.
  private func followAppearance() {
    func apply(_ appearance: AppAppearance) {
      let name: NSAppearance.Name? =
        switch appearance {
        case .system: nil
        case .light: .aqua
        case .dark: .darkAqua
        }
      NSApp.appearance = name.flatMap(NSAppearance.init(named:))
    }
    let changes = settings.changes()
    apply(settings.current.appearance)
    Task {
      for await settings in changes { apply(settings.appearance) }
    }
  }

  /// New models of the user's plan show up in the menu by themselves.
  private func lookForModels() {
    Task { [settings, chatGPT] in
      guard settings.current.customEndpoint?.usesPlan == true,
        let models = try? await chatGPT.models()
      else { return }
      settings.update { $0.customEndpoint?.offer(models.map(\.id)) }
    }
  }

  /// Once a day, and a moment after the start, when nobody waits for anything.
  private func lookForUpdates(_ windows: MacWindows) {
    Task { [weak self, weak windows, settings] in
      try? await Task.sleep(for: .seconds(20))
      while !Task.isCancelled, UpdateFeed.isOn {
        if settings.current.checksForUpdates, settings.current.hasCompletedOnboarding {
          guard let self, let windows else { return }
          let updates = self.setup.settings.updates
          await updates.check()
          windows.offerUpdate(updates.news?.version)
        }
        try? await Task.sleep(for: .seconds(24 * 60 * 60))
      }
    }
  }

  /// Settings, or what's left of setup.
  private func openSettings() {
    if coordinator?.isSetUp == true { setup.settings.show() } else { showSetup() }
  }

  private let parakeet = ParakeetEngine()
  private let ownVoice = OwnVoice()

  private func makeSetup() -> SetupWindows {
    guard let usage, let log, let safety else {
      preconditionFailure("Setup opened before the app started")
    }
    var services = SetupServices(
      settings: settings, secrets: secrets, credentials: CredentialValidator(), hotkeys: hotkeys,
      permissions: permissions, usage: usage, log: log)
    services.isSecret = { [safety] in safety.containsSecret($0) != nil }
    services.recorder = recorder
    services.past = past
    services.models = localModels?.installer
    if let installer = localModels?.installer {
      // Once for each model, and only for those from before the app could do it. Not while everything else is starting.
      Task(priority: .background) {
        guard (try? await Task.sleep(for: .seconds(90))) != nil else { return }
        await installer.slimInstalled()
      }
    }
    services.plan = chatGPT
    (services.coding, services.phone) = (foreman, phone)
    services.speechEngines = [parakeet, SystemSpeechEngine()]
    services.voiceLearning = VoiceTeacher(own: ownVoice, settings: settings)
    if UpdateFeed.isOn { services.updater = Updater() }
    services.styleLearner = styleReader
    services.events = events
    services.quiet = { [weak self] in self?.coordinator?.minimize() }
    if let usage = usage as? UsageTracker {
      services.weeklySpend = {
        await usage.weeklyTotals().map { WeeklySpend(start: $0.start, usd: $0.usd) }
      }
    }
    return SetupWindows(
      services: services,
      tryIt: { [weak self] in self?.firstTask() ?? AsyncStream { $0.finish() } },
      finished: { [weak self] in self?.coordinator?.openBar() })
  }

  /// Whatever still keeps Wingsuit from working: the rest of setup, or only the practice.
  private func showSetup() {
    let hasPermissions =
      permissions.status(of: .screenRecording) == .granted
      && permissions.status(of: .accessibility) == .granted
    if settings.current.hasCompletedOnboarding, hasPermissions, !PracticeProof.isGiven {
      // Not inside whatever called this: the question waits for an answer.
      Task { practice.offer() }
    } else {
      setup.onboarding.show()
    }
  }

  /// "Try it" at the end of onboarding. The approval is practised before anything real happens.
  private func firstTask() -> AsyncStream<TryItEvent> {
    AsyncStream { continuation in
      let work = Task {
        if !PracticeProof.isGiven {
          continuation.yield(.waiting("Practice first. " + Practice.invitation))
          guard await practice.run() else {
            continuation.yield(
              .failed("The practice ended without your approval. Please try again."))
            return continuation.finish()
          }
        }
        if let engine, let events, !Task.isCancelled {
          for await event in FirstTask.run(agent: engine, events: events) {
            continuation.yield(event)
          }
        }
        continuation.finish()
      }
      continuation.onTermination = { _ in work.cancel() }
    }
  }

  private func dependencies(reviews: any ReviewPresenting) -> AgentDependencies {
    let events = AgentEventBus()
    let frames = CaptureSource()
    let encoder = FrameEncoder()
    let accessibility = AccessibilityService()
    let catalog = AppCatalog()
    let actuator = GuardedActuator(EventActuator())
    let overlay = InkOverlay()
    let voice = VoiceController(
      settings: settings, parakeet: parakeet, own: ownVoice,
      isCommon: { AppCoordinator.isInDictionary($0) })
    self.voice = voice
    let controls = GuardedControls(accessibility)
    let reach = Reach(
      apps: catalog, actuator: actuator, controls: controls, reader: accessibility,
      countdowns: countdowns)
    let moves = GuardedMoves(reach)
    Task(priority: .utility) { await reach.prepare() }
    let safety = SafetyRules(pasteboard: { Clipboard.look() })
    let recorder = EpisodeRecorder(takeover: takeover, accessibility: accessibility) {
      safety.containsSecret($0) != nil
    }
    self.recorder = recorder
    let past = TaskMemory(
      file: AppPaths.home.appending(path: "past-tasks.jsonl"),
      meaning: Bundle.main.url(forResource: "meaning", withExtension: "bin"),
      isOn: { [settings] in settings.current.remembersTasks },
      isSecret: { safety.containsSecret($0) != nil })
    self.past = past
    Task(priority: .utility) { await past.warmUp() }
    var onThisMac: SwitchingProvider.Factory?
    if let models = localModels {
      onThisMac = {
        try await models.provider { model, place in
          ChatModelProvider(
            onThisMac: model.id, name: model.displayName, isTrained: model.actionFormat == .lines,
            place: place)
        }
      }
    }
    let provider = SwitchingProvider(
      events: events,
      claude: { [secrets, settings] in ClaudeModelProvider(secrets: secrets, settings: settings) },
      local: onThisMac,
      custom: { [secrets, settings, chatGPT] in
        guard let endpoint = settings.current.customEndpoint else {
          throw ProviderError.missingCredential
        }
        if endpoint.usesPlan == true {
          return ChatModelProvider(
            endpoint: endpoint, account: chatGPT, isFast: settings.current.usesFastPlan)
        }
        return try ChatModelProvider(endpoint: endpoint, secrets: secrets)
      })
    var parts = AgentDependencies(
      settings: settings, events: events, provider: { try await provider.provider(for: $0) },
      displays: DisplayManager(), frames: frames, encoder: encoder,
      screenshots: ScreenshotPrefetcher(source: frames, encoder: encoder),
      accessibility: accessibility, accessibilityActions: controls,
      compactor: ElementListCompactor(), watcher: EvidenceWatcher(), actuator: actuator,
      takeover: takeover, overlay: overlay,
      instant: InstantCommands(
        catalog: catalog, actuator: actuator, moves: moves,
        screen: { [accessibility] in
          // Only what's in front now. A tree from the app before says nothing about this one.
          guard let tree = accessibility.cachedSnapshot,
            tree.app.pid == NSWorkspace.shared.frontmostApplication?.processIdentifier
          else { return nil }
          return tree
        },
        clearDrawings: { await overlay.remove(nil) }),
      apps: catalog, tools: [], safety: safety, reviews: reviews,
      usage: UsageTracker(settings: settings), log: ActionLog(settings: settings),
      permissions: permissions, voice: voice, speculation: LiveSpeculation(catalog: catalog),
      sounds: SoundPlayer(settings: settings),
      recorder: recorder, examples: recorder)
    parts.past = past
    parts.moves = moves
    parts.pointer = accessibility
    parts.internet = InternetWatch()
    parakeet.endEarly { [instant = parts.instant] words in
      instant.parse(words).map { $0.remainder == nil && $0.command.isQuick } ?? false
    }
    let foreman = Foreman(
      home: AppPaths.home.appending(path: "projects"),
      place: { [settings] in
        #if DEBUG
          if let place = TryOut.place { return place }
        #endif
        return settings.current.codingPlace
      },
      owner: Owner(
        phone: phone, events: events, reviews: reviews,
        isHere: { [weak self] in self?.coordinator?.isHere ?? false },
        show: { [weak self] in self?.coordinator?.showNews($0) }),
      show: { url in
        await MainActor.run {
          if url.isFileURL, url.hasDirectoryPath || url.pathExtension.isEmpty {
            NSWorkspace.shared.activateFileViewerSelecting([url])
          } else {
            NSWorkspace.shared.open(url)
          }
        }
      })
    self.foreman = foreman
    (parts.coding, parts.phone, parts.countdowns) = (foreman, phone, countdowns)
    #if DEBUG
      if let paper = TryOut.phone { parts.phone = paper }
      TryOut.hear = { [weak voice] in await voice?.words(in: $0) }
    #endif
    // Before the engine exists: it tells the model only about tools that are there.
    parts.tools = AgentTools.all(parts)
    return parts
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
    // The shortcut opens the bar. Whoever clicks the app itself wants to change something. Opened twice
    // in a row, the second time arrives before the app has started, and starting opens Settings anyway.
    if coordinator != nil, !NSWindow.isReopeningApp { openSettings() }
    return false
  }

  func applicationDockMenu(_ sender: NSApplication) -> NSMenu? { windows?.dock.menu }

  /// Never "later": that waits in a run loop which, begun by a task, doesn't let any other task run.
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    WayOut.atTheLatest(after: 1)
    SoundDucker.shared.end()
    if let coordinator { WayOut.leave(coordinator) }
    return .terminateNow
  }
}

/// Another copy holds the data folder.
@MainActor
enum OlderCopy {
  static func offerToReplace(_ app: NSApplication) {
    app.setActivationPolicy(.regular)
    let others = NSRunningApplication.runningApplications(
      withBundleIdentifier: AppIdentity.bundleID
    )
    .filter { $0.processIdentifier != getpid() }
    let alert = NSAlert()
    alert.messageText = "\(AppIdentity.name) is already running"
    alert.informativeText =
      others.isEmpty
      ? "Its data folder is in use or can't be opened."
      : "Replace the running copy with this one? Whatever it's doing will stop."
    if others.isEmpty {
      alert.addButton(withTitle: "OK")
    } else {
      alert.addButton(withTitle: "Replace")
      alert.addButton(withTitle: "Cancel")
    }
    app.activate()
    guard alert.runModal() == .alertFirstButtonReturn, !others.isEmpty else { return }
    for other in others { other.terminate() }
    openAgain(after: others.map(\.processIdentifier) + [getpid()])
  }

  /// Opens this app once these processes are gone, so two copies never share the data folder.
  private static func openAgain(after pids: [pid_t]) {
    let wait = pids.map { "while kill -0 \($0) 2>/dev/null; do sleep 0.1; done" }
      .joined(separator: "; ")
    let process = Process()
    process.executableURL = URL(filePath: "/bin/sh")
    // The path is an argument, never part of the script.
    process.arguments = ["-c", wait + "; exec /usr/bin/open \"$1\"", "sh", Bundle.main.bundlePath]
    try? process.run()
  }
}
