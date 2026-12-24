import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import Agent

@Suite struct TurnTests {
  @Test func aTaskRunsFromRequestToEnd() async throws {
    let provider = MockProvider([
      MockTurn(actions: [.click("e1"), .type("Hello")]), .done("Wrote hello"),
    ])
    let rig = EngineRig(provider: provider)
    let task = await rig.run("write hello")
    await rig.waitForEnd(of: task)

    #expect(await rig.state(of: task) == .finished(summary: "Wrote hello"))
    #expect(rig.actuator.performed.value.count == 2)
    #expect(rig.actuator.performed.value.last == .type("Hello"))
    let requests = provider.requests.value
    #expect(requests.count == 2)
    #expect(requests[0].instructions == ["write hello"])
    #expect(requests[0].turn == 1 && requests[1].turn == 2)
    #expect(requests[1].lastUserTurn?.results.map(\.result.isError) == [false, false])
    for request in requests {
      #expect(ConversationRules.problems(in: request.conversation) == [])
    }
    #expect(ConversationRules.isExtension(requests[1].conversation, of: requests[0].conversation))
  }

  @Test func callsRunWhileTheReplyIsStillArriving() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("go")
    let reply = await provider.next()
    reply.call(.type("one"))
    await rig.wait("the first call to run before the reply is over") {
      rig.actuator.performed.value == [.type("one")]
    }
    reply.call(.type("two"))
    reply.call(.type("three"))
    await rig.wait("the others") { rig.actuator.performed.value.count == 3 }
    #expect(rig.actuator.performed.value == [.type("one"), .type("two"), .type("three")])
    #expect(provider.requests.value.count == 1)
    reply.finish()
    let second = await provider.next()
    #expect(second.request.lastUserTurn?.results.map(\.callID) == ["r1c1", "r1c2", "r1c3"])
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: task)
  }

  @Test func callsNeverOverlap() async throws {
    let running = Locked((now: 0, most: 0))
    let provider = MockProvider([
      MockTurn(actions: (1...6).map { .openApp(name: "App \($0)") }), .done(),
    ])
    let rig = EngineRig(
      provider: provider,
      toolBodies: [
        "open_app": { _, _ in
          running.update {
            $0.now += 1; $0.most = max($0.most, $0.now)
          }
          try? await Task.sleep(for: .milliseconds(3))
          running.update { $0.now -= 1 }
          return .ok
        }
      ])
    let task = await rig.run("open everything")
    await rig.waitForEnd(of: task)
    #expect(running.value.most == 1)
    #expect(
      rig.tools["open_app"]?.runs.value == (1...6).map { .openApp(name: "App \($0)") })
  }

  @Test func afterAFailureTheRestIsNotExecuted() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("go")
    let reply = await provider.next()
    rig.actuator.errors.value = [.unknownKey("Foo")]
    reply.call(.key("Foo"))
    reply.call(.type("never"))
    await rig.wait("the failure") { rig.states(of: task).contains(.thinking) }
    reply.call(.click("e1"))
    reply.finish()

    let second = await provider.next()
    let results = second.request.lastUserTurn?.results ?? []
    #expect(results.count == 3)
    #expect(results[0].result.text.contains("Foo"))
    #expect(results[1].result == .notExecuted && results[2].result == .notExecuted)
    #expect(results.allSatisfy { $0.toolset == "computer" })
    #expect(rig.actuator.performed.value.isEmpty)
    // The picture can't go on an error result, so it comes separately.
    #expect(second.request.pictures.count == 1)
    #expect(results.allSatisfy { !$0.result.hasImage })
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: task)
  }

  @Test func theNewestPictureEndsEveryBatch() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    _ = await rig.run("look")
    let first = await provider.next()
    #expect(first.request.pictures.map(\.frameSequence) == [1])
    first.call(.computer(.screenshot))
    first.call(.type("x"))
    await rig.wait("typing") { !rig.actuator.performed.value.isEmpty }
    rig.frames.push(SyntheticFrame.make(sequence: 7))
    first.finish()

    let second = await provider.next()
    let results = second.request.lastUserTurn?.results ?? []
    #expect(results.count == 2)
    #expect(second.request.pictures.last?.frameSequence == 7)
    #expect(results.last?.result.hasImage == true)
    #expect(results.last?.result.text == "OK")

    // A batch that ends in a screenshot has its picture. It's brought up to date, not doubled.
    second.call(.computer(.screenshot))
    await rig.wait("the screenshot") {
      rig.allEvents.contains {
        if case .actionFinished(_, let record) = $0 { record.id == "r2c1" } else { false }
      }
    }
    rig.frames.push(SyntheticFrame.make(sequence: 9))
    second.finish()
    let third = await provider.next()
    #expect(third.request.pictures.map(\.frameSequence) == [9])
    third.call(.done)
    third.finish()
  }

  @Test func theFirstTurnCarriesExamplesRequestContextAndPicture() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    rig.examples.stored.value = [
      FewShotExample(
        task: "write a note", appName: "Notes", steps: ["open_app Notes", "type"], similarity: 0.9)
    ]
    rig.accessibility.tree.update { $0?.url = "https://example.com/\"quoted\"" }
    _ = await rig.run("write another note")
    let first = await provider.next()
    let content = first.request.lastUserTurn?.content ?? []
    #expect(content.count == 4)
    guard case .example(let example) = content[0] else {
      Issue.record("no example")
      return
    }
    #expect(example.contains("write a note") && example.contains("2. type"))
    #expect(content[1] == .instruction("write another note"))
    let context = first.request.context
    #expect(context.contains("display: 0 of 2"))
    #expect(context.contains("e3 Button \"Send\""))
    // What a page calls itself can't break out of its quotes.
    #expect(context.contains("address: \"https://example.com/'quoted'\""))
    first.call(.done)
    first.finish()
  }

  @Test func keyframesAreLabelledAndPrecedeThePicture() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    _ = await rig.run("open the menu")
    let first = await provider.next()
    first.call(.click("e1"))
    await rig.wait("the click") { rig.actuator.performed.value.count == 1 }
    let frame = SyntheticFrame.make(sequence: 5, at: rig.clock.now() + .milliseconds(240))
    rig.watcher.nextKeyframes.value = [
      Keyframe(frame: frame, changedRegion: ScreenRect(x: 200, y: 100, width: 100, height: 60))
    ]
    first.finish()
    let second = await provider.next()
    let notes = (second.request.lastUserTurn?.content ?? []).compactMap { content -> String? in
      if case .image(_, let note) = content { note } else { nil }
    }
    #expect(notes.count == 1)
    #expect(notes[0].contains("ms after click, changed: 125,65 50x30"))
    second.call(.done)
    second.finish()
  }

  @Test func textWithoutCallsIsTheAnswer() async throws {
    let provider = MockProvider([MockTurn(text: "It's 42.")])
    let rig = EngineRig(provider: provider)
    let task = await rig.run("what is six times seven")
    await rig.waitForEnd(of: task)
    #expect(await rig.state(of: task) == .finished(summary: "It's 42."))
    await rig.waitForEvent("the final answer") {
      if case .reply(task, let reply) = $0 { return reply.isFinal }
      return false
    }
    let final = rig.allEvents.compactMap { event -> Reply? in
      if case .reply(task, let reply) = event { reply } else { nil }
    }
    #expect(final == [Reply(text: "It's 42.", isFinal: true)])
  }

  @Test func emptyRepliesAreAskedAgainAndThenGivenUp() async throws {
    let provider = MockProvider(respond: { _ in MockTurn() })
    let rig = EngineRig(provider: provider)
    let task = await rig.run("do something")
    await rig.waitForEnd(of: task)
    guard case .failed = await rig.state(of: task) else {
      Issue.record("an endless silence should fail")
      return
    }
    let requests = provider.requests.value
    #expect(requests.count == 3)
    #expect(requests[1].context.contains("still open"))
  }

  @Test(arguments: [StopReason.maxTokens, .stopSequence, .other("new"), .endTurn])
  func callsAreHonouredWhateverTheStopReason(_ reason: StopReason) async throws {
    let provider = MockProvider([
      MockTurn(actions: [.type("a")], stopReason: reason), .done(),
    ])
    let rig = EngineRig(provider: provider)
    let task = await rig.run("go")
    await rig.waitForEnd(of: task)
    #expect(rig.actuator.performed.value == [.type("a")])
    #expect(provider.requests.value.count == 2)
  }

  @Test func aPausedReplyIsSentBackAsItIs() async throws {
    let provider = MockProvider([MockTurn(text: "Half", stopReason: .pauseTurn), .done()])
    let rig = EngineRig(provider: provider)
    let task = await rig.run("go")
    await rig.waitForEnd(of: task)
    let second = provider.requests.value[1]
    guard case .assistant(let turn)? = second.conversation.items.last else {
      Issue.record("no user message may follow a paused reply")
      return
    }
    #expect(turn.text == "Half")
  }

  @Test func unusableOutputIsRetriedThenGivenUp() async throws {
    let provider = MockProvider(respond: { _ in MockTurn(stopReason: .schemaEnforcementFailed) })
    let rig = EngineRig(provider: provider)
    let task = await rig.run("go")
    await rig.waitForEnd(of: task)
    #expect(provider.requests.value.count == 3)
    #expect(provider.requests.value.allSatisfy { $0.conversation.items.count == 1 })
  }

  @Test func aRefusalOffersAnotherModel() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    rig.settings.update { $0.claudeModel = "staged" }
    let task = await rig.run("something odd")
    let first = await provider.next()
    first.finish(stopReason: .refusal(category: "x", explanation: "I can't help with that."))
    await rig.waitForState("the offer", of: task) {
      if case .paused(.waitingForAnswer(let question)) = $0 {
        question.contains("I can't help with that.") && question.contains("Claude Sonnet 5.6")
      } else {
        false
      }
    }
    await rig.engine.answer(task, with: "yes please")
    let second = await provider.next()
    #expect(second.request.modelOverride == "claude-sonnet-5-6")
    #expect(second.request.instructions == ["something odd"])
    #expect(ConversationRules.problems(in: second.request.conversation) == [])
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: task)
  }

  @Test func planningASprawlingTaskGetsMoreThought() async throws {
    let provider = MockProvider([
      MockTurn(actions: [.type("a")]), .done(),
    ])
    let rig = EngineRig(provider: provider)
    let task = await rig.run(
      "download all 25 invoices, then put every amount in a spreadsheet and make a chart")
    await rig.waitForEnd(of: task)
    #expect(provider.requests.value.map(\.effort) == [.medium, .low])
  }

  @Test func coordinatesConvertExactly() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    _ = await rig.run("click")
    let first = await provider.next()
    first.call(.computer(.leftClick(at: ImagePoint(x: 378, y: 245.5), modifiers: [.shift])))
    first.call(.computer(.cursorPosition))
    first.call(.computer(.leftClick(at: ImagePoint(x: 5000, y: 5), modifiers: [])))
    first.finish()
    let second = await provider.next()
    #expect(
      rig.actuator.performed.value
        == [.click(.left, count: 1, at: ScreenPoint(x: 756, y: 491), modifiers: [.shift])])
    let results = second.request.lastUserTurn?.results ?? []
    #expect(results[1].result.text == "X=378,Y=246")
    #expect(results[2].result.text.contains("outside"))
    second.call(.done)
    second.finish()
  }

  @Test func anotherDisplayMakesPositionsVoidUntilItsSeen() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    _ = await rig.run("look at the other display")
    let first = await provider.next()
    first.call(.switchDisplay(index: 1))
    first.call(.click("e1"))
    first.finish()
    let second = await provider.next()
    let results = second.request.lastUserTurn?.results ?? []
    #expect(results[0].result.isError == false)
    #expect(results[1].result.text.contains("haven't seen"))
    #expect(rig.actuator.performed.value.isEmpty)
    #expect(rig.frames.configuration?.displayID == DisplayInfo.external.id)
    second.call(.switchDisplay(index: 9))
    second.finish()
    let third = await provider.next()
    #expect(third.request.lastUserTurn?.results[0].result.text.contains("Connected: 0, 1") == true)
    third.call(.done)
    third.finish()
  }
}
