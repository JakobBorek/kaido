import ApplicationServices
import Carbon.HIToolbox
import Foundation
import Synchronization
import Testing
import WingsuitCore
import WingsuitMocks

@testable import Actuation

/// Does everything the real sink does except the last step, and notes the times.
private final class MeasuringSink: EventSink {
  let times = Locked<[MonotonicTime]>([])
  private let system = SystemEventSink()

  var isPermitted: Bool {
    _ = system.isPermitted
    return true
  }
  var isSecureInputActive: Bool {
    _ = system.isSecureInputActive
    return false
  }
  var pointerLocation: ScreenPoint? { system.pointerLocation }
  func post(_ event: CGEvent) { times.update { $0.append(.now()) } }
}

private struct Statistics: CustomStringConvertible {
  var sorted: [Double]
  init(_ values: [Double]) { sorted = values.sorted() }
  func percentile(_ share: Double) -> Double {
    sorted.isEmpty ? .nan : sorted[min(sorted.count - 1, Int(Double(sorted.count) * share))]
  }
  var median: Double { percentile(0.5) }
  var description: String {
    String(
      format: "p50 %.3f ms, p95 %.3f ms, max %.3f ms (%d)", median, percentile(0.95),
      sorted.last ?? .nan, sorted.count)
  }
}

/// Real times. Run them on a quiet Mac:
/// `WINGSUIT_TIMING_TESTS=1 scripts/quiet.sh scripts/test.sh --module Actuation --filter Timing`
@Suite(
  .serialized,
  .enabled(
    if: ProcessInfo.processInfo.environment["WINGSUIT_TIMING_TESTS"] == "1",
    "real timings need WINGSUIT_TIMING_TESTS=1"))
struct TimingTests {
  private func make() -> (MeasuringSink, EventActuator) {
    let sink = MeasuringSink()
    let actuator = EventActuator(
      sink: sink, clock: SystemActuationClock(), keyboards: SystemKeyboard.shared)
    return (sink, actuator)
  }

  @Test func fromTheCallToTheFirstEvent() async throws {
    let (sink, actuator) = make()
    let actions: [(String, InputAction)] = [
      ("click", .click(.left, count: 1, at: ScreenPoint(x: 100, y: 100), modifiers: [])),
      ("key", .key(chord: "super+s", count: 1)),
      ("type", .type("hello")),
      ("type 50,000 characters", .type(String(repeating: "lorem ", count: 8_333))),
    ]
    for (name, action) in actions {
      var delays: [Double] = []
      for _ in 0..<(name.contains("50,000") ? 20 : 200) {
        sink.times.value = []
        let called = MonotonicTime.now()
        let task = Task(priority: .userInitiated) {
          try await actuator.perform(action, speed: .fast)
        }
        while sink.times.value.isEmpty { try await Task.sleep(for: .microseconds(200)) }
        delays.append(sink.times.value[0].milliseconds(since: called))
        if name.contains("50,000") { actuator.interrupt() }
        _ = await task.result
      }
      let statistics = Statistics(delays)
      print("TIMING call to first event, \(name): \(statistics)")
      #expect(statistics.median < 2)
    }
  }

  @Test func fromTheInterruptionToTheRelease() async throws {
    let (sink, actuator) = make()
    var calls: [Double] = []
    var returns: [Double] = []
    for _ in 0..<200 {
      sink.times.value = []
      let task = Task(priority: .userInitiated) {
        _ = try? await actuator.perform(
          .holdKey(chord: "super+shift+a", duration: .seconds(30)), speed: .fast)
        return MonotonicTime.now()
      }
      while sink.times.value.count < 3 { try await Task.sleep(for: .microseconds(200)) }
      let start = MonotonicTime.now()
      actuator.interrupt()
      calls.append(MonotonicTime.now().milliseconds(since: start))
      returns.append(await task.value.milliseconds(since: start))
    }
    print("TIMING interrupt() with everything released: \(Statistics(calls))")
    print("TIMING interrupt() until perform has thrown: \(Statistics(returns))")
    #expect(Statistics(calls).median < 1)
    #expect(Statistics(returns).median < 4)
  }

  @Test(arguments: ActionSpeed.allCases) func typingPace(_ speed: ActionSpeed) async throws {
    let (sink, actuator) = make()
    let count = speed == .deliberate ? 60 : 200
    _ = try await actuator.perform(.type(String(repeating: "a", count: count)), speed: speed)
    let presses = stride(from: 0, to: sink.times.value.count, by: 2).map { sink.times.value[$0] }
    let gaps = zip(presses, presses.dropFirst()).map { $1.milliseconds(since: $0) }
    let average = gaps.reduce(0, +) / Double(gaps.count)
    print("TIMING typing, \(speed): average gap \(String(format: "%.2f", average)) ms")
    #expect(
      abs(average - speed.typingInterval.milliseconds) < speed.typingInterval.milliseconds * 0.15)
  }

  @Test func aLongText() async throws {
    let (_, actuator) = make()
    let text = String(repeating: "The quick brown fox jumps. ", count: 186)
    let receipt = try await actuator.perform(.type(text), speed: .fast)
    let time = receipt.lastEventAt.milliseconds(since: receipt.firstEventAt)
    print("TIMING \(text.count) characters at the fast speed: \(Int(time)) ms")
    #expect(time < 2500)
  }

  @Test(arguments: ActionSpeed.allCases) func wholeActions(_ speed: ActionSpeed) async throws {
    let (_, actuator) = make()
    for (name, action) in [
      ("click", InputAction.click(.left, count: 1, at: ScreenPoint(x: 9, y: 9), modifiers: [])),
      ("shortcut", .key(chord: "super+s", count: 1)),
      (
        "drag 600 pt",
        .drag(from: ScreenPoint(x: 0, y: 0), to: ScreenPoint(x: 600, y: 0), modifiers: [])
      ),
      ("scroll 5", .scroll(.down, amount: 5, at: ScreenPoint(x: 9, y: 9), modifiers: [])),
    ] {
      let start = MonotonicTime.now()
      let receipt = try await actuator.perform(action, speed: speed)
      let end = MonotonicTime.now()
      print(
        "TIMING \(name), \(speed): events \(Int(receipt.lastEventAt.milliseconds(since: receipt.firstEventAt))) ms, whole call \(Int(end.milliseconds(since: start))) ms"
      )
    }
  }
}
