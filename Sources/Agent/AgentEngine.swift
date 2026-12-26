import WingsuitCore

/// The heart of Wingsuit: takes requests and carries them out, turn by turn, until they're done.
///
/// Create one per app, right at launch: it costs nothing until the first task. It takes over the
/// takeover handler, feeds the change watcher, follows the voice pipeline and reports everything on
/// the event bus. Sounds, spoken replies and the text log belong to whoever listens there.
public final class AgentEngine: AgentControlling {
  private let environment: LoopEnvironment
  private let core: EngineCore
  private let pumps: [Task<Void, Never>]

  public convenience init(dependencies: AgentDependencies) {
    self.init(LoopEnvironment(dependencies: dependencies))
  }

  /// `inputLock` decides which task may use the mouse and keyboard.
  public convenience init(dependencies: AgentDependencies, inputLock: any InputLocking) {
    self.init(LoopEnvironment(dependencies: dependencies, inputLock: inputLock))
  }

  init(_ environment: LoopEnvironment) {
    let core = EngineCore(environment)
    self.environment = environment
    self.core = core
    let dependencies = environment.dependencies
    // On the event tap's own thread: gates and events first, everything slower afterwards.
    let relay = environment.relay
    dependencies.takeover.onTakeover { [weak core] input in
      if relay.userTouched(input) { Task { await core?.userTookOver() } }
    }
    let voice = dependencies.voice.events()
    let signals = dependencies.takeover.stopSignals()
    pumps = [
      Task { for await event in voice { await core.hear(event) } },
      Task {
        for await signal in signals {
          await Self.stop(
            nil, signal == .hardKill ? .hardKill : .escapeTwice, environment, core)
        }
      },
    ]
  }

  deinit {
    for pump in pumps { pump.cancel() }
    environment.relay.stop(nil)
    let core = core
    Task { await core.stop(nil, .quit) }
  }

  /// Starts capture and connects to the model ahead of the first task. Optional: tasks do it
  /// themselves, only later. Call it once the permissions are there.
  public func prepare() async { await environment.warmUp() }

  @discardableResult
  public func submit(_ request: TaskRequest) async -> TaskID { await core.submit(request) }

  public func extend(_ task: TaskID, with text: String, isDetailOnly: Bool) async {
    await core.extend(task, with: text, isDetailOnly: isDetailOnly)
  }

  public func closeInput(of task: TaskID) async { await core.closeInput(of: task) }

  public func pause(_ task: TaskID, reason: PauseReason) async {
    await core.pause(task, reason: reason)
  }

  public func resume(_ task: TaskID?) async { await core.resume(task) }

  public func stop(_ task: TaskID?, cause: StopCause) async {
    await Self.stop(task, cause, environment, core)
  }

  public func answer(_ task: TaskID, with text: String) async {
    await core.answer(task, with: text)
  }

  public func focus(_ task: TaskID) async { await core.focus(task) }

  public func resolveBudgetPause(continuing: Bool) async {
    await core.resolveBudgetPause(continuing: continuing)
  }

  public func tasks() async -> [TaskSnapshot] { environment.board.all }

  public func transcript(of task: TaskID) async -> ChatTranscript? {
    await core.transcript(of: task)
  }

  public func transcripts() async -> [ChatTranscript] { await core.allTranscripts() }
  /// What the next request hears of the last ones. For tests that answer faster than anybody can.
  func notes() async -> [String] { await core.notes }

  /// Stops the hands before anything else, from whatever thread this is called on. The actors catch
  /// up afterwards.
  private static func stop(
    _ task: TaskID?, _ cause: StopCause, _ environment: LoopEnvironment, _ core: EngineCore
  ) async {
    environment.relay.stop(task)
    if task == nil || environment.inputLock.holder == task {
      environment.dependencies.actuator.interrupt()
    }
    await core.stop(task, cause)
  }
}
