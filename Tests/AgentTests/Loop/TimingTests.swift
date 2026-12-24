import Foundation
import Synchronization
import Testing
import WingsuitCore
import WingsuitMocks

@testable import Agent

private let isTiming = ProcessInfo.processInfo.environment["WINGSUIT_TIMING_TESTS"] == "1"

/// Takes as long as a real accessibility walk, and forgets its tree after every action.
private final class SlowAccessibility: AccessibilityReading {
  let inner: MockAccessibility
  private let cache = Locked<AXSnapshot?>(nil)
  private let news = Broadcaster<AXEvent>()
  init(_ inner: MockAccessibility) { self.inner = inner }

  var isTrusted: Bool { true }
  var cachedSnapshot: AXSnapshot? { cache.value }
  func frontmostApp() async -> AppInfo? { await inner.frontmostApp() }
  func snapshot(_ options: AXSnapshotOptions) async throws -> AXSnapshot {
    if options.allowsCached, let cached = cache.value { return cached }
    try await Task.sleep(for: .milliseconds(60))
    var snapshot = try await inner.snapshot(options)
    snapshot.generation = UInt64.random(in: 1...(.max))
    cache.value = snapshot
    return snapshot
  }
  func element(at point: ScreenPoint) async -> AXElement? { await inner.element(at: point) }
  func focusedElement() async -> AXElement? { await inner.focusedElement() }
  func isSecureInputActive() async -> Bool { false }
  func events() -> AsyncStream<AXEvent> { news.subscribe() }
  func startObserving() async {}
  func stopObserving() async {}

  /// The app has changed something.
  func invalidate() {
    cache.value = nil
    news.send(AXEvent(kind: .layoutChanged))
  }
}

/// Settles 150 ms after the last action, like a real screen.
private final class SettlingWatcher: ChangeWatching {
  let settledAt = Locked<MonotonicTime?>(nil)
  func ingest(_ frame: Frame) {}
  func ingest(_ event: AXEvent) {}
  func reset() {}
  func events() -> AsyncStream<ScreenEvent> { AsyncStream { _ in } }
  var status: WatcherStatus { WatcherStatus() }
  func predictEffect(of action: InputAction, target: AXElement?) -> ExpectedEffect {
    ExpectedEffect(kind: .nearTarget)
  }
  func expect(_ effect: ExpectedEffect, from time: MonotonicTime) -> ExpectationToken {
    ExpectationToken(id: 1)
  }
  func verdict(for token: ExpectationToken, timeout: Duration) async -> EffectVerdict {
    .asExpected(at: .now())
  }
  func waitUntilSettled(since time: MonotonicTime, timeout: Duration) async -> SettleOutcome {
    try? await Task.sleep(for: .milliseconds(150))
    let now = MonotonicTime.now()
    settledAt.value = now
    return .settled(ScreenSettled(at: now, lastChangeAt: nil, frameSequence: 1))
  }
  func keyframes(since time: MonotonicTime, limit: Int) -> [Keyframe] { [] }
}

private func summary(_ metric: LatencyMetric, _ samples: [Double]) -> String {
  guard let summary = LatencySummary(metric: metric, samples: samples) else { return "no samples" }
  return String(
    format: "p50 %.3f ms, p90 %.3f ms, max %.3f ms (%d samples)", summary.p50, summary.p90,
    summary.maximum, summary.count)
}

/// Real time on a quiet machine: `WINGSUIT_TIMING_TESTS=1 scripts/test.sh …`
@Suite(.serialized, .enabled(if: isTiming, "set WINGSUIT_TIMING_TESTS=1")) struct TimingTests {
  @Test func takeoverStopsTheHandsWithinAFrame() async throws {
    var untilInterrupted: [Double] = []
    var untilPaused: [Double] = []
    for _ in 0..<60 {
      let provider = StagedProvider()
      let rig = EngineRig(provider: provider, clock: FastClock(scale: 1))
      rig.actuator.duration.value = .seconds(30)
      let task = await rig.run("type")
      let reply = await provider.next()
      reply.call(.type("a long text"))
      await rig.wait("typing") { rig.actuator.begun.value > 0 }
      let before = rig.actuator.interruptions.value
      let start = MonotonicTime.now()
      rig.monitor.simulate(
        UserInput(kind: .mouseDown(.left, clicks: 1), location: ScreenPoint(x: 1, y: 1), at: start))
      untilInterrupted.append(MonotonicTime.now().milliseconds(since: start))
      #expect(rig.actuator.interruptions.value == before + 1)
      while await rig.state(of: task) != .paused(.userTookOver) {
        try #require(MonotonicTime.now() - start < .seconds(5))
        await Task.yield()
      }
      untilPaused.append(MonotonicTime.now().milliseconds(since: start))
      await rig.engine.stop(nil, cause: .quit)
    }
    print("takeover, touch to interrupted: \(summary(.takeoverToPause, untilInterrupted))")
    print("takeover, touch to paused:      \(summary(.takeoverToPause, untilPaused))")
    #expect((LatencySummary(metric: .takeoverToPause, samples: untilPaused)?.p90 ?? 99) <= 16)
  }

  @Test func theNextRequestIsReadyWhenTheScreenIs() async throws {
    let snapshot = AXSnapshot(
      app: AppInfo(bundleID: "com.example.big", name: "Big", pid: 1),
      elements: (0..<400).map {
        AXElement(
          id: AXElementID(rawValue: "e\($0)"), role: "Button", label: "Button number \($0)",
          value: "value \($0)", frame: ScreenRect(x: Double($0), y: 100, width: 40, height: 20),
          isPressable: true)
      })
    let provider = StagedProvider()
    let watcher = SettlingWatcher()
    let slow = Locked<SlowAccessibility?>(nil)
    let rig = EngineRig(
      provider: provider, clock: FastClock(scale: 1), snapshot: snapshot,
      adjust: { dependencies in
        guard let inner = dependencies.accessibility as? MockAccessibility else { return }
        let accessibility = SlowAccessibility(inner)
        slow.value = accessibility
        dependencies.accessibility = accessibility
        dependencies.watcher = watcher
      })
    let task = await rig.run("work")
    var waits: [Double] = []
    var reply = await provider.next()
    for number in 0..<60 {
      reply.call(.type("\(number)"))
      await rig.wait("typing") { rig.actuator.performed.value.count == number + 1 }
      slow.value?.invalidate()
      reply.finish()
      reply = await provider.next()
      let now = MonotonicTime.now()
      if let settled = watcher.settledAt.value { waits.append(now.milliseconds(since: settled)) }
      #expect(reply.request.context.contains("Button number"))
    }
    print("screen settled to request out:  \(summary(.requestBuild, waits))")
    print(
      "  as the engine records it:     \(summary(.requestBuild, rig.latency.samples(for: .requestBuild)))"
    )
    #expect((LatencySummary(metric: .requestBuild, samples: waits)?.p50 ?? 99) <= 5)
    await rig.engine.stop(task, cause: .quit)
  }

  @Test func aCallReachesTheActuatorAtOnce() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider, clock: FastClock(scale: 1))
    let task = await rig.run("work")
    let reply = await provider.next()
    var waits: [Double] = []
    for number in 0..<200 {
      let start = MonotonicTime.now()
      reply.call(.type("\(number)"))
      while rig.actuator.performed.value.count <= number { await Task.yield() }
      waits.append(MonotonicTime.now().milliseconds(since: start))
    }
    print("call arrived to action posted:  \(summary(.requestBuild, waits))")
    #expect((LatencySummary(metric: .requestBuild, samples: waits)?.p50 ?? 99) <= 5)
    await rig.engine.stop(task, cause: .quit)
  }
}
