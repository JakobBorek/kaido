import Foundation
import Testing
@_spi(Testing) import WingsuitCore
import WingsuitMocks

@testable import Agent

/// Without internet nobody looks at "Thinking" for a minute, and nobody has to press anything when it's back.
@Suite(.timeLimit(.minutes(1))) struct InternetTests {
  private final class Internet: InternetWatching {
    private let state = Locked(false)
    private let feed = Broadcaster<Bool>()
    var isThere: Bool { state.value }
    func changes() -> AsyncStream<Bool> { feed.subscribe() }
    func turn(_ isOn: Bool) {
      state.value = isOn
      feed.send(isOn)
    }
  }

  private func problems(_ rig: EngineRig) -> [String] {
    rig.allEvents.compactMap { if case .problem(_, let text) = $0 { text } else { nil } }
  }

  @Test func itSaysSoAtOnceAndGoesOnByItself() async throws {
    let provider = StagedProvider()
    let internet = Internet()
    let rig = EngineRig(provider: provider, adjust: { $0.internet = internet })
    let task = await rig.run("find the last mail from Anna")
    await rig.wait("the news") { problems(rig).contains { $0.contains("No internet") } }
    #expect(provider.requests.value.isEmpty)
    internet.turn(true)
    let first = await provider.next()
    #expect(first.request.instructions == ["find the last mail from Anna"], "nothing is lost")
    first.call(.done)
    first.finish()
    await rig.waitForEnd(of: task)
  }

  @Test func theModelOnThisMacNeedsNone() async throws {
    let provider = StagedProvider(engine: .local)
    let rig = EngineRig(provider: provider, adjust: { $0.internet = Internet() })
    rig.settings.update { $0.engine = .local }
    let task = await rig.run("find the last mail from Anna")
    let first = await provider.next()
    first.call(.done)
    first.finish()
    await rig.waitForEnd(of: task)
    #expect(problems(rig).isEmpty)
  }

  /// There's internet, but the connection broke off.
  @Test func aBrokenConnectionIsTriedAgain() async throws {
    let provider = MockProvider([
      MockTurn(failure: (afterCalls: 0, error: .network("gone"))),
      MockTurn(failure: (afterCalls: 0, error: .network("gone"))), .done("There it is."),
    ])
    let rig = EngineRig(provider: provider)
    let task = await rig.run("find the last mail from Anna")
    await rig.waitForEnd(of: task)
    #expect(await rig.state(of: task) == .finished(summary: "There it is."))
    #expect(provider.requests.value.count == 3 && problems(rig).isEmpty, "nobody has to be told")
  }

  @Test func afterAFewTriesTheUserHearsAboutIt() async throws {
    let provider = MockProvider(
      Array(repeating: MockTurn(failure: (afterCalls: 0, error: .network("gone"))), count: 9))
    let rig = EngineRig(provider: provider)
    let task = await rig.run("find the last mail from Anna")
    await rig.wait("the news") { problems(rig).contains { $0.contains("no connection") } }
    #expect(provider.requests.value.count == 4)
    await rig.engine.stop(task, cause: .stopButton)
  }
}
