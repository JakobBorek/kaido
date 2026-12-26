import Synchronization
import WingsuitCore

/// Everything a task needs from outside: the app's modules, what all tasks share, and the limits.
struct LoopEnvironment: Sendable {
  let dependencies: AgentDependencies
  let inputLock: any InputLocking
  let clock: LoopClock
  let tuning: LoopTuning
  let latency: LatencyRecorder
  let textReader: any NearbyTextReading
  /// Tests pass sessions with their own clock. The three seconds can't be skipped from here.
  let makeReview: @Sendable (ReviewRequest) -> ReviewSession

  let relay: TakeoverRelay
  let screen: SharedScreen
  let overlay: OverlayPort
  let board = TaskBoard()
  let inputLog = InputLog()
  let outage = Outage()
  let takeback = Takeback()
  let tools: [String: any AgentTool]
  /// The tools the model hears about, in the catalog's order.
  let catalog: [ToolDefinition]

  init(
    dependencies: AgentDependencies, inputLock: any InputLocking = FairInputLock(),
    clock: LoopClock = .system, tuning: LoopTuning = LoopTuning(),
    latency: LatencyRecorder = .shared, textReader: any NearbyTextReading = VisionTextReader(),
    makeReview: @escaping @Sendable (ReviewRequest) -> ReviewSession = {
      ReviewSession(request: $0)
    }
  ) {
    self.dependencies = dependencies
    self.inputLock = inputLock
    self.clock = clock
    self.tuning = tuning
    self.latency = latency
    self.textReader = textReader
    self.makeReview = makeReview
    relay = TakeoverRelay(
      actuator: dependencies.actuator, events: dependencies.events, latency: latency,
      now: clock.now)
    screen = SharedScreen(dependencies)
    overlay = OverlayPort(dependencies.overlay)
    let tools = Dictionary(
      dependencies.tools.map { ($0.definition.name, $0) }, uniquingKeysWith: { first, _ in first })
    self.tools = tools
    catalog = ToolCatalog.all.filter { Self.ownTools.contains($0.name) || tools[$0.name] != nil }
  }

  /// What "undo that" is about, if it's about something that was done without the screen.
  func takeback(_ text: String) -> DirectMove? {
    takeback.move(
      for: text, at: clock.now(), idle: dependencies.takeover.idleTime,
      app: dependencies.accessibility.cachedSnapshot?.app.bundleID)
  }

  /// What a task begins with: the user's settings, or with their plan while Claude's account can't pay.
  var taskSettings: WingsuitSettings {
    let settings = dependencies.settings.current
    return outage.isOn(at: clock.now()) ? settings.onBackupPlan ?? settings : settings
  }

  /// Gets the slow things out of the way before they're needed. Failures show up again, with a
  /// message, when a task really needs them.
  func warmUp() async {
    async let screen: Void? = try? screen.prepare()
    // A model on this Mac reads what's on it.
    if taskSettings.engine == .local { await screen }
    await connect()
    await screen
    // After the screen, because both are read from the app in front, one after the other.
    await dependencies.moves.prepare()
  }

  /// Opens the connection to the model, and has it read the instructions before the user has finished their
  /// first sentence.
  func connect() async {
    let settings = taskSettings
    guard let provider = try? await dependencies.provider(settings.engine) else { return }
    try? await provider.warmUp()
    guard await dependencies.usage.snapshot().fractionUsed < 1 else { return }
    var conversation = Conversation()
    // What's on the screen goes nowhere before the user has asked for something, except to a model on this Mac.
    if provider.descriptor.engine == .local {
      // It has one page in its head at a time, and a running task needs its own.
      guard !board.all.contains(where: \.state.isRunning) else { return }
      if let screen = await screenNow() {
        conversation.append(UserTurn(content: [.context(screen)]))
      }
    }
    let request = ModelRequest(
      taskID: TaskID(), turn: 1,
      system: SystemPrompt(base: "", customInstructions: settings.standingInstructions),
      tools: catalog, conversation: conversation, speed: settings.modelSpeed, effort: .low,
      modelOverride: ModelDefaults.override(settings, isRoutine: true))
    do {
      if let event = try await provider.readAhead(request) {
        await dependencies.usage.record(event)
      }
    } catch ProviderError.billing {
      // Known before the user has finished speaking, so the task needn't find out first.
      guard settings.onBackupPlan != nil, outage.hasBackup else { return }
      outage.begin(at: clock.now())
      await connect()
    } catch {}
  }

  /// The names of everything on the screen, as they'll stand at the beginning of the next request.
  private func screenNow() async -> String? {
    // The first picture comes a moment after the start.
    for _ in 0..<8 where dependencies.frames.latestFrame == nil {
      try? await clock.sleep(.milliseconds(50))
    }
    guard let frame = dependencies.frames.latestFrame else { return nil }
    let geometry = frame.geometry.resized(
      to: frame.geometry.imageSize.fitted(in: ImageEncodeOptions.screenshot.bounds))
    let list = await ElementList(self, task: "", isToBeRead: true).current(for: geometry)
    return list.map { ContextWriter(url: $0.snapshot.url, elements: $0.text).text() }
  }

  /// The tools that steer the loop, which it runs itself.
  static let ownTools: Set<String> = [
    "annotate", "draw", "quit_yourself", "take_dictation", "edit_drawing", "show_3d",
    "clear_annotations",
    "request_review", "say", "ask_user",
    "switch_display",
    "task_done",
  ]
}

/// The latest snapshot of every task, readable without waiting for a busy one.
final class TaskBoard: Sendable {
  private struct State {
    var order: [TaskID] = []
    var snapshots: [TaskID: TaskSnapshot] = [:]
  }

  private let state = Mutex(State())

  var all: [TaskSnapshot] {
    state.withLock { state in state.order.compactMap { state.snapshots[$0] } }
  }

  subscript(task: TaskID) -> TaskSnapshot? { state.withLock { $0.snapshots[task] } }

  func post(_ snapshot: TaskSnapshot) {
    state.withLock { state in
      if state.snapshots.updateValue(snapshot, forKey: snapshot.id) == nil {
        state.order.append(snapshot.id)
      }
    }
  }

  func remove(_ task: TaskID) {
    state.withLock { state in
      state.snapshots[task] = nil
      state.order.removeAll { $0 == task }
    }
  }
}

/// Who touched the screen last. A picture from before another task's click is out of date.
final class InputLog: Sendable {
  private struct Entry {
    var task: TaskID
    var at: MonotonicTime
  }

  private let last = Mutex<Entry?>(nil)

  func note(_ task: TaskID, at time: MonotonicTime) {
    last.withLock { $0 = Entry(task: task, at: time) }
  }

  func wasUsed(byOtherThan task: TaskID, since time: MonotonicTime) -> Bool {
    last.withLock { entry in entry.map { $0.task != task && $0.at >= time } ?? false }
  }
}

/// Runs jobs one after the other, without anybody waiting for them.
final class SerialWork: Sendable {
  typealias Job = @Sendable () async -> Void
  private let jobs: AsyncStream<Job>.Continuation

  init() {
    let (stream, continuation) = AsyncStream.makeStream(of: Job.self)
    jobs = continuation
    Task(priority: .utility) { for await job in stream { await job() } }
  }

  /// What was added before still runs.
  deinit { jobs.finish() }

  func add(_ job: @escaping Job) { jobs.yield(job) }

  /// Waits until everything added so far has run.
  func flush() async {
    await withCheckedContinuation { continuation in add { continuation.resume() } }
  }
}

/// Talks to the overlay in order, without making a task wait for the main thread.
final class OverlayPort: Sendable {
  typealias Job = @MainActor @Sendable (any OverlayPresenting) -> Void
  private let jobs: AsyncStream<Job>.Continuation

  init(_ overlay: any OverlayPresenting) {
    let (stream, continuation) = AsyncStream.makeStream(of: Job.self)
    jobs = continuation
    Task { @MainActor in for await job in stream { job(overlay) } }
  }

  deinit { jobs.finish() }

  func send(_ job: @escaping Job) { jobs.yield(job) }

  /// Returns when the cursor has arrived.
  func glide(to point: ScreenPoint, over duration: Duration) async {
    await withCheckedContinuation { continuation in
      send { overlay in
        Task {
          await overlay.glide(to: point, over: duration)
          continuation.resume()
        }
      }
    }
  }

  func marks() async -> [Annotation] {
    await withCheckedContinuation { continuation in
      send { continuation.resume(returning: $0.annotations) }
    }
  }
}

/// The one live picture all tasks share: which display is captured, and the wiring that lets the
/// watcher see it.
actor SharedScreen {
  private let frames: any FrameSource
  private let watcher: any ChangeWatching
  private let accessibility: any AccessibilityReading
  private let takeover: any TakeoverMonitoring
  private let displays: any DisplayManaging
  private let screenshots: any ScreenshotPrefetching
  private let overlay: any OverlayPresenting
  private var tap: FrameTap?
  private var pump: Task<Void, Never>?
  private var isTakeoverRunning = false
  private var lastNeeded = MonotonicTime.now()
  /// How the stream was set up before it was stopped.
  private var rested: CaptureConfiguration?
  /// Tasks waiting for a reply, for which the next picture is kept ready.
  private var waiting: Set<TaskID> = []

  init(_ dependencies: AgentDependencies) {
    frames = dependencies.frames
    watcher = dependencies.watcher
    accessibility = dependencies.accessibility
    takeover = dependencies.takeover
    displays = dependencies.displays
    screenshots = dependencies.screenshots
    overlay = dependencies.overlay
  }

  deinit { pump?.cancel() }

  /// Starts what's needed to see and be interrupted. Costs next to nothing when it already runs.
  func prepare() async throws {
    lastNeeded = .now()
    if tap == nil {
      tap = frames.addTap { [watcher] in watcher.ingest($0) }
      // A stream that already runs sends nothing until something changes, and that first change would
      // then count as how the screen always looked.
      if let now = frames.latestFrame { watcher.ingest(now) }
      let news = accessibility.events()
      pump = Task { [watcher] in for await event in news { watcher.ingest(event) } }
      let connected = displays.displays()
      await MainActor.run { [overlay] in overlay.configure(displays: connected) }
      await accessibility.startObserving()
    }
    if !isTakeoverRunning {
      // Without the permission nothing can be clicked either, and the first action says so.
      isTakeoverRunning = (try? await takeover.start()) != nil
    }
    if frames.configuration == nil || frames.latestFrame == nil {
      guard let display = await displays.activeDisplay() else {
        throw CaptureError.noFrameAvailable
      }
      try await show(display)
    }
  }

  /// Captures the display holding the front window, or the one under the pointer (§2.11).
  func followActiveDisplay() async throws {
    guard let display = await displays.activeDisplay() else { return }
    try await show(display)
  }

  func show(_ display: DisplayInfo) async throws {
    if frames.configuration?.displayID == display.id, frames.latestFrame != nil { return }
    // Someone may have set the stream up with special windows. Only the display changes.
    var configuration =
      frames.configuration ?? rested ?? CaptureConfiguration(displayID: display.id)
    configuration.displayID = display.id
    watcher.reset()
    try await frames.start(configuration)
  }

  /// Stops looking at the screen. `prepare` starts it anew. False when it was needed again in the
  /// meantime, and then it's worth asking once more.
  func rest(unusedFor time: Duration) async -> Bool {
    guard let configuration = frames.configuration else { return true }
    guard waiting.isEmpty, MonotonicTime.now() - lastNeeded >= time else { return false }
    rested = configuration
    await frames.stop()
    return true
  }

  func setWaiting(_ isWaiting: Bool, for task: TaskID) {
    let wasActive = !waiting.isEmpty
    if isWaiting { waiting.insert(task) } else { waiting.remove(task) }
    if waiting.isEmpty == wasActive { screenshots.setActive(!waiting.isEmpty) }
  }
}
