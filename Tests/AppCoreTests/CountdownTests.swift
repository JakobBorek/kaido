import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import AppCore

@Suite(.timeLimit(.minutes(1))) struct CountdownTests {
  private let file = FileManager.default.temporaryDirectory.appending(
    path: "timers-\(UUID().uuidString)/timers.json")

  private func keeper(_ rung: Locked<[String]>) -> Countdowns {
    Countdowns(file: file) { one in rung.update { $0.append(one.title ?? "-") } }
  }

  private func wait(_ condition: () async -> Bool) async {
    let end = ContinuousClock.now + .seconds(20)
    while await !condition(), ContinuousClock.now < end {
      try? await Task.sleep(for: .milliseconds(5))
    }
  }

  @Test func theyRingInTheirOrder() async {
    let rung = Locked<[String]>([])
    let timers = keeper(rung)
    await timers.add(Countdown(title: "second", endsAt: Date(timeIntervalSinceNow: 0.25)))
    await timers.add(Countdown(title: "first", endsAt: Date(timeIntervalSinceNow: 0.08)))
    await timers.add(Countdown(title: "never", endsAt: Date(timeIntervalSinceNow: 900)))
    #expect(await timers.all().map(\.title) == ["first", "second", "never"])
    await wait { rung.value.count == 2 }
    #expect(rung.value == ["first", "second"])
    #expect(await timers.all().map(\.title) == ["never"])
  }

  @Test func whatIsTakenAwayDoesntRing() async throws {
    let rung = Locked<[String]>([])
    let timers = keeper(rung)
    let one = Countdown(title: "pasta", endsAt: Date(timeIntervalSinceNow: 0.1))
    await timers.add(one)
    await timers.remove(one.id)
    try await Task.sleep(for: .milliseconds(250))
    #expect(rung.value.isEmpty)
  }

  @Test func aRestartForgetsNothing() async {
    let rung = Locked<[String]>([])
    let old = keeper(Locked([]))
    await old.add(Countdown(title: "tea", endsAt: Date(timeIntervalSinceNow: 0.15)))
    await old.add(Countdown(title: "cake", endsAt: Date(timeIntervalSinceNow: 1800)))
    let new = keeper(rung)
    await new.wake()
    #expect(await new.all().map(\.title) == ["tea", "cake"])
    await wait { rung.value == ["tea"] }
    #expect(rung.value == ["tea"])
  }

  @Test func theTimeThatsLeft() {
    let now = Date(timeIntervalSince1970: 1000)
    func left(_ seconds: Double) -> String {
      Countdown(endsAt: now.addingTimeInterval(seconds)).left(at: now)
    }
    #expect(
      left(581) == "9:41" && left(5) == "0:05" && left(3725) == "1:02:05" && left(-3) == "0:00")
  }
}
