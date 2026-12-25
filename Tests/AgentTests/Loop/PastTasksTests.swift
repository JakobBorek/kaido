import Foundation
import Synchronization
import Testing
import WingsuitCore
import WingsuitMocks

@testable import Agent

/// Tasks of earlier days: what's kept of one, and when one comes up again.
@Suite struct PastTasksTests {
  private final class Past: TaskRemembering {
    let kept = Mutex<[PastTask]>([])
    let asked = Mutex<[(words: String, before: String?)]>([])
    let known: @Sendable (String) -> [PastTask]
    init(_ known: @escaping @Sendable (String) -> [PastTask] = { _ in [] }) { self.known = known }

    func keep(_ task: PastTask) async { kept.withLock { $0.append(task) } }
    func recall(_ words: String, before: String?, limit: Int) async -> [PastTask] {
      asked.withLock { $0.append((words, before)) }
      return Array(known(words).prefix(limit))
    }
    func all() async -> [PastTask] { kept.withLock { $0 } }
    func forget(_ tasks: Set<UUID>?) async {}
    func warmUp() async {}
  }

  private static let flight = PastTask(
    request: "Book the flight to Lisbon", answer: "Booked, seat 12A.",
    at: Date(timeIntervalSince1970: 1_790_000_000))

  @Test func anEarlierTaskComesUpOnceAndTheNewOneIsKept() async throws {
    let past = Past { $0.contains("Portugal") ? [Self.flight] : [] }
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider, adjust: { $0.past = past })
    let task = await rig.run("what was the thing about Portugal")
    let first = await provider.next()
    let said = first.request.context
    #expect(said.contains("from an earlier task on"))
    #expect(
      said.contains(
        #"the user asked "Book the flight to Lisbon", you answered "Booked, seat 12A.""#))
    first.call(.type("a"))
    first.finish()
    let second = await provider.next()
    #expect(!second.request.context.contains("from an earlier task"), "once is enough")
    second.call(.taskDone(summary: "You fly on 14 March."))
    second.finish()
    await rig.waitForEnd(of: task)
    await rig.wait("keeping") { past.kept.withLock { $0.count } == 1 }
    let kept = try #require(past.kept.withLock { $0.first })
    #expect(kept.request == "what was the thing about Portugal")
    #expect(kept.answer == "You fly on 14 March.")
    #expect(past.asked.withLock { $0.count } == 1, "looked up for words, not for every step")
  }

  @Test func whatsSaidMeanwhileBringsUpMore() async {
    let past = Past { $0.contains("Portugal") ? [Self.flight] : [] }
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider, adjust: { $0.past = past })
    let task = await rig.run("open the first note")
    let first = await provider.next()
    #expect(!first.request.context.contains("from an earlier task"))
    first.call(.type("a"))
    await rig.wait("typing") { rig.actuator.performed.value.count == 1 }
    #expect(await rig.run("play the one about Portugal") == task)
    first.call(.type("never"))
    let second = await provider.next()
    #expect(second.request.context.contains("from an earlier task"))
    #expect(past.asked.withLock { $0.last?.before } == "open the first note")
    await rig.engine.stop(task, cause: .stopButton)
  }
}
