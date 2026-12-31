import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import Agent

@Suite struct SteeringTests {
  @Test func aRedirectWaitsForTheTurnBoundary() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("write a letter")
    let first = await provider.next()
    first.call(.type("a"))
    await rig.wait("typing") { rig.actuator.performed.value.count == 1 }
    #expect(await rig.run("and then make it friendlier") == task)
    first.call(.type("b"))
    await rig.wait("the batch to go on") { rig.actuator.performed.value.count == 2 }
    first.finish()
    let second = await provider.next()
    #expect(second.request.instructions == ["and then make it friendlier"])
    #expect(second.request.lastUserTurn?.results.map(\.result.isError) == [false, false])
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: task)
  }

  @Test func aCorrectionDropsTheRestOfThePlan() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("open the first note")
    let first = await provider.next()
    first.call(.type("a"))
    await rig.wait("typing") { rig.actuator.performed.value.count == 1 }
    await rig.run("no, the second one instead")
    first.call(.type("never"))
    let second = await provider.next()
    #expect(second.request.instructions == ["no, the second one instead"])
    #expect(rig.actuator.performed.value.count == 1)
    second.call(.done)
    second.finish()
    first.finish()
    await rig.waitForEnd(of: task)
  }

  @Test func detailsReachTheModelWithoutInterrupting() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("pick a colour")
    let first = await provider.next()
    await rig.engine.extend(task, with: "the blue one", isDetailOnly: true)
    try await Task.sleep(for: .milliseconds(20))
    #expect(!first.isCancelled.value)
    first.call(.type("a"))
    first.finish()
    let second = await provider.next()
    #expect(second.request.instructions == ["the blue one"])
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: task)
  }

  @Test func doneIsNotAcceptedWhileTheUserHasMoreToSay() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.engine.submit(
      TaskRequest(text: "write hello", origin: .voice, isOpenEnded: true))
    let first = await provider.next()
    first.call(.type("hello"))
    first.call(.done)
    first.finish()
    await rig.wait("typing") { rig.actuator.performed.value.count == 1 }
    try await Task.sleep(for: .milliseconds(30))
    #expect(await rig.state(of: task)?.isTerminal == false)
    await rig.engine.extend(task, with: "and make it bold", isDetailOnly: false)
    let second = await provider.next()
    #expect(second.request.instructions == ["and make it bold"])
    #expect(second.request.lastUserTurn?.results.last?.result.text.contains("Not finished") == true)
    second.call(.done)
    second.finish()
    try await Task.sleep(for: .milliseconds(30))
    #expect(await rig.state(of: task)?.isTerminal == false)
    await rig.engine.closeInput(of: task)
    await rig.waitForEnd(of: task)
    #expect(await rig.state(of: task) == .finished(summary: "All done"))
  }

  @Test func wordsSurviveEveryKindOfPause() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("begin")
    for (index, reason) in [PauseReason.userPaused, .userMustAct("Log in"), .connection("x")]
      .enumerated()
    {
      let reply = await provider.next()
      reply.call(.type("a"))
      await rig.wait("typing") { rig.actuator.performed.value.count == index + 1 }
      await rig.engine.pause(task, reason: reason)
      #expect(await rig.state(of: task) == .paused(reason))
      await rig.engine.extend(task, with: "word \(index)", isDetailOnly: false)
      try await Task.sleep(for: .milliseconds(15))
      #expect(provider.requests.value.count == index + 1, "a paused task asks nothing")
      await rig.engine.resume(index == 1 ? nil : task)
      reply.finish()
    }
    let last = await provider.next()
    let all = provider.requests.value.flatMap(\.instructions)
    #expect(all == ["begin", "word 0", "word 1", "word 2"])
    for request in provider.requests.value {
      #expect(ConversationRules.problems(in: request.conversation) == [])
    }
    last.call(.done)
    last.finish()
    await rig.waitForEnd(of: task)
  }

  @Test func answersGoBackAsTheUsersWords() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("book a table")
    let first = await provider.next()
    first.call(.askUser(question: "For how many?"))
    first.call(.type("never"))
    first.finish()
    await rig.waitForState("the question", of: task) {
      $0 == .paused(.waitingForAnswer("For how many?"))
    }
    await rig.waitForEvent("the question") {
      if case .question(task, "For how many?") = $0 { true } else { false }
    }
    // What's typed while a question is open is the answer.
    #expect(await rig.run("four") == task)
    let second = await provider.next()
    #expect(second.request.instructions == ["four"])
    #expect(second.request.lastUserTurn?.results.map(\.result.isError) == [false, true])
    #expect(rig.actuator.performed.value.isEmpty)
    second.call(.askUser(question: "When?"))
    second.finish()
    await rig.waitForState("the second question", of: task) {
      $0 == .paused(.waitingForAnswer("When?"))
    }
    await rig.engine.resume(nil)
    try await Task.sleep(for: .milliseconds(15))
    #expect(await rig.state(of: task) == .paused(.waitingForAnswer("When?")), "it can't go on")
    await rig.engine.resume(task)
    let third = await provider.next()
    #expect(third.request.context.contains("without answering"))
    third.call(.done)
    third.finish()
    await rig.waitForEnd(of: task)
    let words = await rig.engine.transcript(of: task)?.messages.map(\.text)
    #expect(words == ["book a table", "For how many?", "four", "When?", "All done"])
  }

  @Test func typingStopStops() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("go")
    _ = await provider.next()
    await rig.run("Stop!")
    #expect(await rig.state(of: task) == .stopped(.stopButton))
  }

  @Test func anEmptyRequestDoesNothing() async throws {
    let rig = EngineRig(provider: MockProvider())
    _ = await rig.run("  \n ")
    #expect(await rig.engine.tasks().isEmpty)
  }

  @Test func eachTaskEndsOnceAndLeavesTheList() async throws {
    var tuning = LoopTuning()
    tuning.keepFinished = .seconds(5)
    let rig = EngineRig(provider: MockProvider(), tuning: tuning)
    let task = await rig.run("go")
    await rig.waitForEnd(of: task)
    await rig.wait("the chip to go") {
      rig.allEvents.contains { if case .taskRemoved(task) = $0 { true } else { false } }
    }
    #expect(await rig.engine.tasks().isEmpty)
    #expect(await rig.engine.transcript(of: task)?.messages.count == 2)
    let endings = rig.states(of: task).filter(\.isTerminal)
    #expect(endings.count == 1)
  }

  @Test func theNextTaskKnowsAboutTheLast() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let one = await rig.run("find the invoice")
    let first = await provider.next()
    first.call(.taskDone(summary: "It's invoice 42"))
    first.finish()
    await rig.waitForEnd(of: one)
    await rig.wait("the focus to move") {
      rig.allEvents.contains { if case .focusChanged(nil) = $0 { true } else { false } }
    }
    let two = await rig.run("now rename it")
    #expect(two != one)
    let second = await provider.next()
    #expect(second.request.context.contains("invoice 42"))
    second.call(.done)
    second.finish()
  }

  @Test(arguments: [
    "Quit Kaido", "Okay, quit the app Kairo.", "Hey Kaido, please quit yourself", "close yourself",
    "Yes I want you to stop operating my Mac", "quit Cairo", "Beende dich",
    "Kaido, shut yourself down",
    "just quit the Kaido app", "Quit Keto", "Kaido, quit",
  ])
  func quittingIsNeverDiscussed(_ words: String) async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    _ = await rig.run(words)
    await rig.wait("the end of the app") {
      rig.allEvents.contains { if case .quitRequested = $0 { true } else { false } }
    }
    #expect(provider.requests.value.isEmpty, "nobody is asked")
  }

  @Test(arguments: [
    "Quit Safari", "close the window", "close it", "stop", "end the call with Kai", "quit",
    "how do I quit Kaido", "write that Kaido should quit", "turn off the music",
  ])
  func otherThingsAreNotAboutTheApp(_ words: String) { #expect(!Wording.asksToQuit(words)) }

  @Test(arguments: [
    "Hey Kaido, hide", "hide", "Kaido, hide yourself please", "hide for now", "go away",
    "disappear",
    "Hey Kaido, versteck dich mal", "geh weg", "you can hide now", "get out of the way",
    "hide Kaido",
  ])
  func hidingIsNotQuitting(_ words: String) async {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    _ = await rig.run(words)
    await rig.wait("being sent away") {
      rig.allEvents.contains { if case .hideRequested = $0 { true } else { false } }
    }
    #expect(!rig.allEvents.contains { if case .quitRequested = $0 { true } else { false } })
    #expect(provider.requests.value.isEmpty, "nobody is asked")
  }

  @Test func onlyTheAppItselfIsMeant() {
    for words in [
      "hide this window", "hide the sidebar", "hide it", "hide others", "hide Safari",
      "show me the files", "show the desktop", "come back to the first page", "zeig mir das",
      "hide the second column and save",
    ] {
      #expect(!Wording.asksToHide(words) && !Wording.asksToShow(words), "\(words)")
    }
    for words in [
      "Hey Kaido, show again", "reveal", "Kaido, show yourself", "come back", "zeig dich wieder",
      "komm zurück", "show Kaido", "hey Kaido, reveal",
    ] {
      #expect(Wording.asksToShow(words) && !Wording.asksToHide(words), "\(words)")
    }
  }

  /// "Hey Kaido, show again" opens it. The words are no task.
  @Test func beingCalledIsNoTask() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    _ = await rig.run("Hey Kaido, show again")
    try await Task.sleep(for: .milliseconds(80))
    #expect(provider.requests.value.isEmpty)
    #expect(!rig.allEvents.contains { if case .taskAdded = $0 { true } else { false } })
  }

  @Test func theModelCanHideTheAppToo() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("I'd like to see the whole film without you in it")
    let reply = await provider.next()
    reply.call(.hideSelf)
    reply.call(.done)
    reply.finish()
    await rig.waitForEnd(of: task)
    #expect(rig.allEvents.contains { if case .hideRequested = $0 { true } else { false } })
  }

  @Test func theModelCanQuitTheAppToo() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("leave me alone for today")
    let reply = await provider.next()
    reply.call(.quitSelf)
    reply.finish()
    await rig.waitForEnd(of: task)
    await rig.wait("the end of the app") {
      rig.allEvents.contains { if case .quitRequested = $0 { true } else { false } }
    }
  }

  /// The cursor is in a field that's written in: Return, and nobody looks for a button.
  @Test(arguments: ["click send", "Press enter.", "send it"])
  func clickSendIsTheReturnKey(_ words: String) async throws {
    let provider = StagedProvider()
    var chat = AXSnapshot.notes
    let field = try #require(chat.elements.firstIndex { $0.isEditable })
    (chat.elements[field].value, chat.elements[field].isFocused) = ("See you tomorrow", true)
    chat.focusedID = chat.elements[field].id
    chat.app.bundleID = "net.whatsapp.WhatsApp"
    let rig = EngineRig(provider: provider, snapshot: chat)
    let task = await rig.run(words)
    await rig.waitForEnd(of: task)
    #expect(rig.instant.executed.value == [.press(chord: "Return")])
    #expect(provider.requests.value.isEmpty)
    #expect(!rig.allEvents.contains { if case .reviewOpened = $0 { true } else { false } })
  }

  /// A small model has one word for closing things, and says it about the app as well.
  @Test func closingItLikeAnotherAppIsQuitting() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("I'm done for today, get out and close Kaido")
    let reply = await provider.next()
    reply.call(.quitApps(QuitRequest(names: ["Kaido"])))
    reply.finish()
    await rig.waitForEnd(of: task)
    await rig.wait("the end of the app") {
      rig.allEvents.contains { if case .quitRequested = $0 { true } else { false } }
    }
    #expect(provider.requests.value.count == 1)
  }

  @Test func theModelHandsOverToDictation() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("go to the chat with Anna, I'll tell you what to write")
    let reply = await provider.next()
    reply.call(.takeDictation)
    reply.finish()
    await rig.waitForEnd(of: task)
    #expect(rig.allEvents.contains { if case .dictationRequested = $0 { true } else { false } })
  }

  @Test func whatFailedOrWasStoppedIsRememberedToo() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let one = await rig.run("close the big window")
    let first = await provider.next()
    first.call(.say(text: "There are two of them. The left or the right?"))
    await rig.wait("the answer") {
      rig.allEvents.contains { if case .reply = $0 { true } else { false } }
    }
    await rig.engine.stop(one, cause: .stopButton)
    await rig.waitForEnd(of: one)
    try await Task.sleep(for: .milliseconds(50))
    _ = await rig.run("the left one")
    let second = await provider.next()
    let context = second.request.context
    #expect(context.contains("the user said \"close the big window\""))
    #expect(context.contains("you said \"There are two of them. The left or the right?\""))
    #expect(context.contains("the user stopped you"))
    second.call(.done)
    second.finish()
  }

  @Test func aStrongerModelDrawsAndOnlyThat() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    rig.settings.update { $0.claudeModel = "claude-haiku-5-5" }
    /// The model, the effort and the room of the first request for these words.
    func ask(_ words: String, _ answer: [AgentAction] = [.done]) async throws -> ModelRequest {
      let task = await rig.run(words)
      let reply = await provider.next()
      for action in answer { reply.call(action) }
      reply.finish()
      await rig.waitForEnd(of: task)
      return reply.request
    }
    #expect(try await ask("tidy up the page").modelOverride == "claude-haiku-5-5")
    // Nothing is drawn yet, so "it" is something else.
    #expect(try await ask("make it wilder").modelOverride == "claude-haiku-5-5")
    let svg = "<svg viewBox='0 0 9 9'><path d='M0 0L9 9'/></svg>"
    let drawing = try await ask(
      "Draw a moon", [.draw(PictureRequest(name: "moon", svg: svg)), .done])
    #expect(drawing.modelOverride == ModelDefaults.drawing && drawing.effort == .medium)
    #expect(drawing.maxOutputTokens > 20_000)
    #expect(
      try await ask("Make it more detailed and wilder").modelOverride == ModelDefaults.drawing)
    #expect(try await ask("move it to the left").modelOverride == "claude-haiku-5-5")
    rig.settings.update { $0.drawsWithBetterModel = false }
    #expect(try await ask("Draw a cat").modelOverride == "claude-haiku-5-5")
    // Whoever has chosen a strong one keeps it.
    rig.settings.update {
      $0.drawsWithBetterModel = true
      $0.claudeModel = "claude-fable-5-2"
    }
    #expect(try await ask("Draw a dog").modelOverride == "claude-fable-5-2")
  }

  @Test(arguments: [
    ProviderError.modelUnavailable(ModelDefaults.drawing), .badRequest("no"),
    .dataRetentionRequired("no"),
  ])
  func withoutTheStrongerModelTheUsualOneDraws(_ error: ProviderError) async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    rig.settings.update { $0.claudeModel = "claude-haiku-5-5" }
    let task = await rig.run("Draw a moon")
    let first = await provider.next()
    #expect(first.request.modelOverride == ModelDefaults.drawing)
    first.fail(error)
    let second = await provider.next()
    #expect(second.request.modelOverride == "claude-haiku-5-5")
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: task)
  }

  @Test func aFreeDrawingReachesTheScreenInLayers() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("draw a moon")
    let svg = "<svg viewBox='0 0 9 9'><path d='M0 0L9 9'/></svg>"
    let first = await provider.next()
    let rect = ImageRect(x0: 100, y0: 100, x1: 400, y1: 300)
    first.call(.draw(PictureRequest(name: "moon", svg: svg, rect: rect)))
    first.call(.draw(PictureRequest(name: "moon", svg: svg, rect: rect, isAddition: true)))
    first.finish()
    let second = await provider.next()
    #expect(second.request.context.contains("\"moon\" group of 2"))
    second.call(.draw(PictureRequest(name: "moon", svg: svg)))
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: task)
    let marks = await rig.overlay.annotations
    #expect(marks.count == 1 && marks.first?.kind == .picture && marks.first?.group == "moon")
  }

  /// Seen with the real model: `computer.ax_set_value` was refused, and the task went astray.
  @Test func ownToolsFiledUnderTheToolsetRun() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("fill it in")
    let first = await provider.next()
    first.call(.axSetValue("e2", text: "80"), toolset: "computer")
    first.call(.axPress("e1"), toolset: "computer")
    first.finish()
    let second = await provider.next()
    #expect(rig.accessibility.actions.value == [.setValue("e2", "80"), .press("e1")])
    let results = second.request.lastUserTurn?.results ?? []
    #expect(results.map(\.toolset) == ["computer", "computer"])
    #expect(results.map(\.result.isError) == [false, false])
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: task)
  }
}

@Suite struct ConnectionTests {
  @Test(arguments: [
    ProviderError.network("offline"), .missingCredential, .invalidCredential, .overloaded,
    .rateLimited(retryAfter: .seconds(5)), .billing("x"), .server(status: 500, message: "x"),
    .modelUnavailable("m"), .localModelNotReady("Download the model first."),
    .streamInterrupted("x"),
  ])
  func beforeAnyCallTheTaskPausesAndContinueTriesAgain(_ error: ProviderError) async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("go")
    let first = await provider.next()
    first.fail(error)
    await rig.waitForState("the pause", of: task) {
      if case .paused(.connection(let message)) = $0 { !message.isEmpty } else { false }
    }
    await rig.engine.resume(task)
    let second = await provider.next()
    #expect(second.request.instructions == ["go"])
    #expect(second.request.conversation.items.count == 1)
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: task)
  }

  @Test(arguments: 1...3)
  func afterCallsTheModelLearnsWhatRan(_ delivered: Int) async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("go")
    let first = await provider.next()
    first.send(.text("Let me type."))
    for number in 0..<delivered { first.call(.type("t\(number)")) }
    first.fail(.streamInterrupted("cut"))
    let second = await provider.next()
    #expect(rig.actuator.performed.value.count == delivered, "each call ran once")
    #expect(second.request.lastUserTurn?.results.count == delivered)
    #expect(ConversationRules.problems(in: second.request.conversation) == [])
    guard case .assistant(let turn) = second.request.conversation.items[1] else {
      Issue.record("the broken reply is missing")
      return
    }
    #expect(turn.providerID == AssistantTurn.cutOffProviderID)
    #expect(turn.text == "Let me type." && turn.toolCalls.count == delivered)
    #expect(second.request.context.contains("broke off"))
    #expect(second.request.pictures.count == 1)
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: task)
  }

  @Test func aConnectionThatKeepsBreakingPauses() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("go")
    for _ in 0..<3 {
      let reply = await provider.next()
      reply.call(.type("x"))
      reply.fail(.streamInterrupted("cut"))
    }
    await rig.waitForState("the pause", of: task) {
      if case .paused(.connection) = $0 { true } else { false }
    }
    #expect(provider.requests.value.count == 3)
    await rig.engine.stop(task, cause: .stopButton)
  }

  @Test func aReplyThatHangsAfterAFailureIsCutOff() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("go")
    let first = await provider.next()
    rig.actuator.errors.value = [.failed("no")]
    first.call(.type("x"))
    // It never finishes by itself.
    let second = await provider.next()
    #expect(first.isCancelled.value)
    #expect(second.request.lastUserTurn?.results.count == 1)
    #expect(ConversationRules.problems(in: second.request.conversation) == [])
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: task)
  }

  @Test func aRejectedConversationStartsOverOnce() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("write hello")
    let first = await provider.next()
    first.call(.type("hello"))
    first.finish()
    let second = await provider.next()
    second.fail(.badRequest("thinking blocks don't match"))
    let third = await provider.next()
    #expect(third.request.conversation.items.count == 1)
    #expect(third.request.instructions == ["write hello"])
    #expect(third.request.context.contains("Typing"))
    third.fail(.badRequest("again"))
    await rig.waitForEnd(of: task)
    guard case .failed = await rig.state(of: task) else {
      Issue.record("a second rejection ends the task")
      return
    }
  }

  @Test func missingPermissionsPauseUntilTheyreGranted() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("go")
    let first = await provider.next()
    rig.permissions.statuses.value[.accessibility] = .denied
    rig.actuator.errors.value = [.notPermitted]
    first.call(.type("x"))
    first.finish()
    await rig.waitForState("the pause", of: task) {
      $0 == .paused(.missingPermission(.accessibility))
    }
    await rig.engine.resume(task)
    #expect(await rig.state(of: task) == .paused(.missingPermission(.accessibility)))
    await rig.wait("someone to listen for the permission") {
      rig.permissions.set(.accessibility, to: .granted)
      return await rig.state(of: task)?.isRunning == true
    }
    let second = await provider.next()
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: task)
  }

  @Test func withoutScreenRecordingNothingStarts() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    rig.frames.startError.value = .permissionDenied
    let task = await rig.run("go")
    await rig.waitForState("the pause", of: task) {
      $0 == .paused(.missingPermission(.screenRecording))
    }
    #expect(provider.requests.value.isEmpty)
    rig.frames.startError.value = nil
    await rig.engine.resume(task)
    let first = await provider.next()
    first.call(.done)
    first.finish()
    await rig.waitForEnd(of: task)
  }
}
