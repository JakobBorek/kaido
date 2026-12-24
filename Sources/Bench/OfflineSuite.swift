import Agent
import BenchKit
import CoreGraphics
import Foundation
import InstantLayer
import Perception
import Safety
import WingsuitCore
import WingsuitMocks

struct OfflineSuite: BenchSuite {
  let name = "Offline components"
  enum Failure: Error { case noOutput, commandMismatch, timeout, missedInterruption }

  func measure() async throws -> [BenchResult] {
    var results: [BenchResult] = []
    let display = DisplayInfo.macBook
    let frame = SyntheticFrame.make(display: display, pixelSize: display.pixelSize) { context in
      for index in 0..<540 {
        context.setFillColor(CGColor(gray: CGFloat(index % 7) / 8, alpha: 1))
        context.fill(
          CGRect(
            x: (index % 12) * 124 + 10, y: (index / 12) * 21 + 10,
            width: 60 + (index * 17) % 54, height: 12))
      }
    }
    let encoder = FrameEncoder()
    let elements = (0..<120).map { index in
      AXElement(
        id: .init(rawValue: "e\(index)"), role: "Button", label: "Item \(index)",
        frame: ScreenRect(
          x: 12 + Double(index % 4) * 180, y: Double(index / 4) * 28,
          width: 150, height: 22), isPressable: true)
    }
    let tree = AXSnapshot(
      app: AppInfo(bundleID: AppIdentity.fixtureBundleID, name: "Practice", pid: 0),
      elements: elements)
    let compactor = ElementListCompactor()
    let input = MockActuator()
    let layer = InstantCommands(catalog: MockAppCatalog(), actuator: input, clearDrawings: {})
    var encode: [Double] = [], compact: [Double] = [], command: [Double] = []
    for index in -5..<60 {
      let start = MonotonicTime.now()
      let image = try encoder.encode(frame, options: .screenshot)
      let end = MonotonicTime.now()
      let list = compactor.compact(tree, geometry: image.geometry, options: AXCompactOptions())
      let listed = MonotonicTime.now()
      guard !list.isEmpty, !image.data.isEmpty else { throw Failure.noOutput }
      let began = MonotonicTime.now()
      guard let parsed = layer.parse("new tab"), parsed.command == .newTab else {
        throw Failure.commandMismatch
      }
      try await layer.execute(parsed.command)
      let posted = MonotonicTime.now()
      guard input.performed.value.last == .key(chord: "super+t", count: 1) else {
        throw Failure.commandMismatch
      }
      if index >= 0 {
        encode.append(end.milliseconds(since: start))
        compact.append(listed.milliseconds(since: end))
        command.append(posted.milliseconds(since: began))
      }
    }
    results.append(
      .init(metric: .frameEncode, samples: encode, label: "Synthetic 3024 × 1964 frame encode"))
    results.append(
      .init(
        metric: .axSnapshot, samples: compact,
        label: "Compact 120 supplied elements, excluding AX read"))
    results.append(
      .init(metric: .instantCommand, samples: command, label: "Parse new tab to mock key post"))
    var pauses: [Double] = []
    for index in -5..<60 {
      let elapsed = try await takeover()
      if index >= 0 { pauses.append(elapsed) }
    }
    results.append(
      .init(metric: .takeoverToPause, samples: pauses, label: "Simulated motion to engine pause"))
    return results
  }

  private func takeover() async throws -> Double {
    let provider = MockProvider([
      MockTurn(actions: [.computer(.type(text: "Practice note"))]), .done(),
    ])
    var dependencies = AgentDependencies.mock(provider: provider)
    let input = MockActuator(duration: .seconds(10))
    let monitor = MockTakeoverMonitor()
    dependencies.actuator = input
    dependencies.takeover = monitor
    dependencies.safety = SafetyRules()
    let engine = AgentEngine(dependencies: dependencies)
    let id = await engine.submit(TaskRequest(text: "Type a practice note", origin: .bench))
    func wait(for state: TaskState) async throws {
      let until = ContinuousClock.now + .seconds(2)
      while await engine.tasks().first(where: { $0.id == id })?.state != state {
        guard ContinuousClock.now < until else { throw Failure.timeout }
        await Task.yield()
      }
    }
    do {
      try await wait(for: .acting)
      try await Task.sleep(for: .milliseconds(5))
      let before = input.interruptions.value
      let start = MonotonicTime.now()
      monitor.simulate(
        UserInput(kind: .mouseDown(.left, clicks: 1), location: .init(x: 1, y: 1), at: start))
      guard input.interruptions.value > before else { throw Failure.missedInterruption }
      try await wait(for: .paused(.userTookOver))
      let elapsed = MonotonicTime.now().milliseconds(since: start)
      await engine.stop(nil, cause: .quit)
      return elapsed
    } catch {
      await engine.stop(nil, cause: .quit)
      throw error
    }
  }
}
