import Foundation
import Synchronization
import WingsuitCore

/// Watches the screen by weighing several kinds of evidence. `EvidenceEngine` decides; this class feeds it frames, news
/// and time, and wakes whoever waits for an answer.
public final class EvidenceWatcher: ChangeWatching {
  private enum Question {
    case verdict(id: UInt64, CheckedContinuation<EffectVerdict, Never>)
    case settled(since: MonotonicTime, CheckedContinuation<SettleOutcome, Never>)
  }

  private struct Waiter {
    var question: Question
    var deadline: MonotonicTime
  }

  private struct State {
    var engine = EvidenceEngine()
    var waiters: [UInt64: Waiter] = [:]
    var nextID: UInt64 = 1
    var frameCost = 0.0
    var lastKeyframeAt: MonotonicTime?
  }

  /// Buffers that are reused for every frame. Only `ingest(_ frame:)` touches them.
  private struct Sampling {
    var sampler = SenseSampler()
    var next = Sense()
  }

  private let sampling = Mutex(Sampling())
  private let state = Mutex(State())
  private let feed = Broadcaster<ScreenEvent>()
  private let keyframeStore = KeyframeStore()
  private let queue = DispatchQueue(label: "dev.wingsuit.watcher", qos: .userInteractive)
  private let timer: any DispatchSourceTimer

  public init() {
    timer = DispatchSource.makeTimerSource(queue: queue)
    timer.setEventHandler { [weak self] in self?.update { _ in [] } }
    timer.schedule(deadline: .distantFuture)
    timer.activate()
  }

  deinit {
    timer.cancel()
    for waiter in state.withLock({ $0.waiters.values }) { Self.giveUp(waiter.question) }
  }

  // MARK: Input

  public func ingest(_ frame: Frame) {
    let start = MonotonicTime.now()
    sampling.withLock { sampling in
      guard sampling.sampler.read(frame.pixels.buffer, into: &sampling.next) else { return }
      update { state in
        let events = state.engine.frame(
          &sampling.next, (frame.sequence, frame.capturedAt, frame.geometry),
          dirty: frame.dirtyRects)
        self.keep(frame, events, &state)
        return events
      }
    }
    let cost = MonotonicTime.now().milliseconds(since: start)
    state.withLock { $0.frameCost = $0.frameCost == 0 ? cost : $0.frameCost * 0.9 + cost * 0.1 }
    LatencyRecorder.shared.record(.watcherFrame, milliseconds: cost)
  }

  public func ingest(_ event: AXEvent) { update { $0.engine.news(event) } }

  public func reset() {
    keyframeStore.removeAll()
    update { state in
      state.engine.reset()
      return []
    }
  }

  private func keep(_ frame: Frame, _ events: [ScreenEvent], _ state: inout State) {
    for case .changed(let change) in events {
      let isSoon =
        state.lastKeyframeAt.map { frame.capturedAt.milliseconds(since: $0) < 45 } ?? false
      guard !isSoon else { continue }
      state.lastKeyframeAt = frame.capturedAt
      keyframeStore.add(frame, region: change.region, signature: state.engine.signature)
    }
  }

  // MARK: Output

  public func events() -> AsyncStream<ScreenEvent> { feed.subscribe() }

  public var status: WatcherStatus {
    state.withLock { state in
      WatcherStatus(
        isSettled: state.engine.isSettled, isLoading: state.engine.isLoading,
        lastChangeAt: state.engine.lastChangeAt, settleThreshold: state.engine.settleThreshold,
        averageFrameCost: .milliseconds(state.frameCost))
    }
  }

  public func predictEffect(of action: InputAction, target: AXElement?) -> ExpectedEffect {
    EffectPrediction.effect(of: action, target: target)
  }

  public func expect(_ effect: ExpectedEffect, from time: MonotonicTime) -> ExpectationToken {
    state.withLock { state in
      defer { state.nextID += 1 }
      state.engine.expect(effect, from: time, id: state.nextID)
      return ExpectationToken(id: state.nextID)
    }
  }

  public func verdict(for token: ExpectationToken, timeout: Duration) async -> EffectVerdict {
    await wait(timeout) { .verdict(id: token.id, $0) }
  }

  public func waitUntilSettled(since time: MonotonicTime, timeout: Duration) async -> SettleOutcome
  {
    await wait(timeout) { .settled(since: time, $0) }
  }

  public func keyframes(since time: MonotonicTime, limit: Int) -> [Keyframe] {
    keyframeStore.best(
      since: time, limit: limit, excluding: state.withLock { $0.engine.frameSequence })
  }

  // MARK: Waiting

  private func wait<Answer: Sendable>(
    _ timeout: Duration, _ question: (CheckedContinuation<Answer, Never>) -> Question
  ) async -> Answer {
    let id = state.withLock { state in
      defer { state.nextID += 1 }
      return state.nextID
    }
    return await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        let waiter = Waiter(question: question(continuation), deadline: .now() + timeout)
        update { state in
          state.waiters[id] = waiter
          return []
        }
        if Task.isCancelled { cancel(id) }
      }
    } onCancel: {
      cancel(id)
    }
  }

  private func cancel(_ id: UInt64) {
    let waiter = state.withLock { state in
      let waiter = state.waiters.removeValue(forKey: id)
      if case .verdict(let token, _)? = waiter?.question { state.engine.forget(token) }
      return waiter
    }
    if let waiter { Self.giveUp(waiter.question) }
  }

  private static func giveUp(_ question: Question) {
    switch question {
    case .verdict(_, let continuation): continuation.resume(returning: .noVisibleChange)
    case .settled(_, let continuation): continuation.resume(returning: .timedOut)
    }
  }

  /// Applies a change, lets time pass, answers what can be answered and sets the next alarm.
  private func update(_ change: (inout State) -> [ScreenEvent]) {
    let now = MonotonicTime.now()
    let (events, answers) = state.withLock { state -> ([ScreenEvent], [@Sendable () -> Void]) in
      let events = change(&state) + state.engine.advance(to: now)
      var answers: [@Sendable () -> Void] = []
      for (id, waiter) in state.waiters {
        let isFinal = now >= waiter.deadline
        switch waiter.question {
        case .verdict(let token, let continuation):
          guard let verdict = state.engine.verdict(token, at: now, isFinal: isFinal) else {
            continue
          }
          state.engine.forget(token)
          answers.append { continuation.resume(returning: verdict) }
        case .settled(let since, let continuation):
          guard
            let outcome = state.engine.settled(since: since, at: now) ?? (isFinal ? .timedOut : nil)
          else { continue }
          answers.append { continuation.resume(returning: outcome) }
        }
        state.waiters[id] = nil
      }
      schedule(state, now)
      return (events, answers)
    }
    for answer in answers { answer() }
    for event in events { feed.send(event) }
  }

  private func schedule(_ state: borrowing State, _ now: MonotonicTime) {
    var next = state.engine.nextDeadline
    func consider(_ time: MonotonicTime?) {
      guard let time else { return }
      next = min(next ?? time, time)
    }
    for waiter in state.waiters.values {
      consider(waiter.deadline)
      switch waiter.question {
      case .verdict(let token, _): consider(state.engine.verdictDeadline(token))
      case .settled(let since, _): consider(since + state.engine.settleThreshold)
      }
    }
    guard let next else {
      timer.schedule(deadline: .distantFuture)
      return
    }
    // Something that should have been decided by now gets another look very soon.
    let wait = next > now ? next.milliseconds(since: now) + 0.5 : 8
    timer.schedule(deadline: .now() + .microseconds(Int(wait * 1000)), leeway: .microseconds(500))
  }
}
