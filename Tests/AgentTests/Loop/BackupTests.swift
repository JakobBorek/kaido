import Testing
import WingsuitCore
import WingsuitMocks

@testable import Agent

/// Claude's account can't pay, and the user is signed in with a plan.
@Suite(.timeLimit(.minutes(1))) struct BackupTests {
  private let claude = StagedProvider()
  private let plan = StagedProvider()

  private func rig(hasPlan: Bool = true, usesIt: Bool = true) -> EngineRig {
    var settings = WingsuitSettings()
    settings.usesPlanAsBackup = usesIt
    if hasPlan { settings.customEndpoint = ChatGPTPlan.endpoint(model: "gpt-6.1-terra") }
    return EngineRig(
      provider: claude, settings: settings,
      adjust: { [claude, plan] parts in parts.provider = { $0 == .claude ? claude : plan } })
  }

  private func problems(_ rig: EngineRig) -> [String] {
    rig.allEvents.compactMap { if case .problem(_, let text) = $0 { text } else { nil } }
  }

  @Test func thePlanDoesItAndTheUserIsToldOnce() async throws {
    let rig = rig()
    let task = await rig.run("go")
    await claude.next().fail(.billing("Your credit balance is too low."))
    let reply = await plan.next()
    #expect(reply.request.instructions == ["go"])
    #expect(reply.request.conversation.items.count == 1, "nothing of the failed try is left")
    #expect(reply.request.modelOverride?.contains("claude") != true)
    reply.call(.done)
    reply.finish()
    await rig.waitForEnd(of: task)
    #expect(problems(rig) == [ProblemWords.backup])

    // The next one doesn't ask Claude first.
    let next = await rig.run("and again")
    let second = await plan.next()
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: next)
    #expect(claude.requests.value.count == 1 && problems(rig).count == 1)
    #expect(rig.settings.current.engine == .claude, "the user's choice stays")
  }

  @Test(arguments: [(false, true), (true, false)])
  func withoutAPlanOrAgainstTheUsersWishItStops(_ hasPlan: Bool, _ usesIt: Bool) async throws {
    let rig = rig(hasPlan: hasPlan, usesIt: usesIt)
    let task = await rig.run("go")
    await claude.next().fail(.billing("Your credit balance is too low."))
    await rig.waitForState("the pause", of: task) {
      if case .paused(.connection(let message)) = $0 {
        message.contains("no credit")
      } else {
        false
      }
    }
    #expect(plan.requests.value.isEmpty)
  }

  @Test func signedOutThereItSaysWhatIsReallyWrong() async throws {
    let rig = rig()
    let task = await rig.run("go")
    await claude.next().fail(.billing("Your credit balance is too low."))
    await plan.next().fail(.missingCredential)
    await rig.waitForState("the pause", of: task) {
      if case .paused(.connection(let message)) = $0 {
        message.contains("no credit")
      } else {
        false
      }
    }
    // From now on it's Claude's turn again, and nobody goes in circles.
    _ = await rig.engine.stop(task, cause: .stopButton)
    await rig.run("again")
    await claude.next().fail(.billing("Your credit balance is too low."))
    await rig.wait("the second pause") {
      problems(rig).count(where: { $0.contains("no credit") }) == 2
    }
    #expect(plan.requests.value.count == 1)
  }

  @Test func aSpendingLimitIsNoEmptyAccount() {
    let words = ProblemWords.describe(
      .billing(
        "You have reached your specified API usage limits. You will regain access on 2027-01-01 at 00:00 UTC."
      ))
    #expect(
      words.contains("spending limit") && words.contains("2027-01-01") && !words.contains("credit"))
    #expect(
      ProblemWords.describe(.billing("Your credit balance is too low to access the Anthropic API."))
        .contains("no credit"))
  }
}
