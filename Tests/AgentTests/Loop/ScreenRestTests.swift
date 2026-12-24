import Testing
import WingsuitCore
import WingsuitMocks

@testable import Agent

/// The screen was watched for as long as the app ran, for a third of a processor core.
@Suite(.timeLimit(.minutes(1))) struct ScreenRestTests {
  private func rig(_ provider: StagedProvider = StagedProvider()) -> EngineRig {
    var tuning = LoopTuning.patient
    tuning.screenRest = .milliseconds(120)
    return EngineRig(provider: provider, tuning: tuning)
  }

  @Test func listeningAloneDoesNotLookAtTheScreen() async throws {
    let rig = rig()
    rig.voice.send(.listening(true))
    try await Task.sleep(for: .milliseconds(60))
    #expect(rig.frames.configuration == nil)
  }

  @Test func speakingLooksAndSilenceStopsLooking() async {
    let rig = rig()
    rig.voice.send(.speechStarted(at: .now()))
    await rig.wait("the picture") { rig.frames.configuration != nil }
    await rig.wait("the rest") { rig.frames.configuration == nil }
  }

  @Test func aTaskKeepsLookingAndItsEndStopsIt() async throws {
    let provider = StagedProvider()
    let rig = rig(provider)
    await rig.run("tidy up")
    let turn = await provider.next()
    try await Task.sleep(for: .milliseconds(400))
    #expect(rig.frames.configuration != nil, "the task is still thinking")
    turn.call(.done)
    turn.finish()
    await rig.wait("the rest") { rig.frames.configuration == nil }

    await rig.run("and again")
    let next = await provider.next()
    #expect(rig.frames.configuration != nil, "it looks again when it's needed")
    next.call(.done)
    next.finish()
  }

  /// A task that waited for the user kept the whole screen being copied and compressed.
  @Test func aPausedTaskDoesntLookAndLooksAgainWhenItGoesOn() async throws {
    let provider = StagedProvider()
    let rig = rig(provider)
    let task = await rig.run("tidy up")
    let turn = await provider.next()
    await rig.engine.pause(task, reason: .userPaused)
    await rig.wait("the rest") { rig.frames.configuration == nil }
    turn.finish()
    await rig.engine.resume(task)
    let next = await provider.next()
    #expect(rig.frames.configuration != nil)
    next.call(.done)
    next.finish()
    await rig.waitForEnd(of: task)
  }
}
