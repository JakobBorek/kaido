import Testing
import WingsuitCore
import WingsuitMocks

@testable import Agent

/// A model on this Mac reads the screen while the user is still talking, so only their sentence is left to read.
@Suite(.timeLimit(.minutes(1))) struct ReadAheadTests {
  @Test(arguments: EngineKind.allCases)
  func nobodyElseSeesTheScreenBeforeTheyAreAsked(_ engine: EngineKind) async throws {
    let provider = StagedProvider(engine: engine)
    let rig = EngineRig(provider: provider)
    rig.settings.update { $0.engine = engine }
    rig.voice.send(.speechStarted(at: .now()))
    await rig.wait("it gets ready") { !provider.ahead.value.isEmpty }
    let given = try #require(provider.ahead.value.first)
    #expect(given.conversation.items.isEmpty == (engine != .local))
    #expect(given.context.contains("Send") == (engine == .local))
    #expect(provider.requests.value.isEmpty, "nobody has asked for anything")
  }

  /// It has one page in its head at a time.
  @Test func aRunningTaskIsNotDisturbed() async throws {
    let provider = StagedProvider(engine: .local)
    let rig = EngineRig(provider: provider)
    rig.settings.update { $0.engine = .local }
    let task = await rig.run("finish it")
    let reply = await provider.next()
    let before = provider.ahead.value.count
    await rig.engine.prepare()
    #expect(provider.ahead.value.count == before)
    reply.call(.done)
    reply.finish()
    await rig.waitForEnd(of: task)
    await rig.engine.prepare()
    #expect(provider.ahead.value.count == before + 1)
  }
}
