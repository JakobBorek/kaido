import Foundation
import Testing
@_spi(Testing) import WingsuitCore
import WingsuitMocks

@testable import Agent

@Suite struct ReviewTests {
  private let declaration = ReviewDeclaration(
    summary: "Send the note to Anna", kind: .send, targetDescription: "the Send button in Notes")

  private func isReviewing(_ state: TaskState) -> Bool {
    if case .needsReview = state { true } else { false }
  }

  /// Deciding takes longer than the accessibility tree stays in memory.
  @Test func anApprovalStillCountsWhenTheTreeInMemoryIsGone() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider, reviews: .ignore)
    let task = await rig.run("finish it")
    let first = await provider.next()
    first.call(.click("e3"))
    first.finish()
    await rig.waitForState("the card", of: task, isReviewing)
    rig.accessibility.forgetsTree.value = true
    let session = try #require(await rig.openReview())
    await rig.wait("the three seconds") { session.canApprove }
    try session.approve(via: .approveButton)
    await rig.wait("the click") { rig.actuator.performed.value.count == 1 }
    let second = await provider.next()
    #expect(second.request.lastUserTurn?.results.map(\.result.isError) == [false])
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: task)
  }

  /// Something makes the control look different after every approval.
  @Test func nobodyIsAskedForTheSameThingForever() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider, reviews: .ignore)
    let task = await rig.run("finish it")
    for round in 1...4 {
      let reply = await provider.next()
      if round > 1 {
        #expect(reply.request.lastUserTurn?.results.map(\.result.isError) == [true])
      }
      rig.accessibility.tree.value = .notes
      reply.call(.click("e3"))
      reply.finish()
      guard round <= 2 else { continue }
      await rig.wait("card \(round)") { rig.reviewer.sessions.value.count == round }
      let session = try #require(rig.reviewer.sessions.value.last)
      await rig.wait("the three seconds") { session.canApprove }
      rig.accessibility.tree.value = nil
      try session.approve(via: .approveButton)
    }
    let last = await provider.next()
    #expect(rig.reviewer.sessions.value.count == 2)
    #expect(rig.actuator.performed.value.isEmpty)
    last.call(.done)
    last.finish()
    await rig.waitForEnd(of: task)
  }

  @Test func theRulesCatchWhatTheModelDidntDeclare() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider, reviews: .ignore)
    let task = await rig.run("finish it")
    let first = await provider.next()
    first.call(.click("e3"))
    first.finish()
    await rig.waitForState("the card", of: task, isReviewing)
    #expect(rig.actuator.performed.value.isEmpty)

    let session = try #require(await rig.openReview())
    #expect(session.request.kind == .send)
    #expect(session.request.source == .rule("Send"))
    #expect(session.request.targetDescription == "Send")
    #expect(session.request.targetRect == AXSnapshot.notes["e3"]?.frame)
    #expect(session.request.thumbnail != nil)
    // Not even a real press counts in the first three seconds. On a very busy Mac they can be over
    // by now, and then it rightly counts.
    if session.remainingWait > .milliseconds(500) {
      #expect(throws: ReviewError.self) { try session.approve(via: .returnKey) }
      #expect(rig.actuator.performed.value.isEmpty)
    }

    await rig.wait("the three seconds") { session.canApprove }
    try session.approve(via: .returnKey)
    await rig.wait("the click") { rig.actuator.performed.value.count == 1 }
    guard case .approved(let receipt)? = session.outcomeIfResolved else {
      Issue.record("not approved")
      return
    }
    #expect(throws: ReviewError.receiptInvalid, "the receipt is used up") {
      try receipt.redeem(for: session.request)
    }
    let second = await provider.next()
    #expect(second.request.lastUserTurn?.results.map(\.result.isError) == [false])
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: task)
    await rig.waitForEvent("the end of the review") {
      if case .reviewClosed(session.id, isApproved: true) = $0 { true } else { false }
    }
    await MainActor.run {
      let outlines = rig.overlay.calls.filter {
        if case .highlight = $0 { true } else { false }
      }
      #expect(outlines.prefix(2) == [.highlight(AXSnapshot.notes["e3"]?.frame), .highlight(nil)])
    }
  }

  @Test func aDeclaredReviewCoversExactlyOneAction() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("finish it")
    let first = await provider.next()
    first.call(.requestReview(declaration))
    first.call(.click("e3"))
    first.call(.click("e3"))
    first.finish()
    let second = await provider.next()
    #expect(second.request.lastUserTurn?.results.first?.result.text == "approved")
    #expect(rig.actuator.performed.value.count == 2)
    let sources = rig.reviewer.sessions.value.map(\.request.source)
    #expect(sources == [.model, .rule("Send")], "the second click needs its own approval")
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: task)
  }

  @Test func aHarmlessActionDoesntUseUpTheApproval() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    _ = await rig.run("finish it")
    let first = await provider.next()
    first.call(.requestReview(declaration))
    first.call(.click("e1"))
    first.call(.computer(.mouseMove(to: ImagePoint(x: 10, y: 10))))
    first.call(.click("e3"))
    first.finish()
    let second = await provider.next()
    #expect(rig.actuator.performed.value.count == 3)
    #expect(rig.reviewer.sessions.value.count == 1)
    second.call(.done)
    second.finish()
  }

  @Test func anApprovalForSomethingElseDoesntCount() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider, reviews: .approve)
    _ = await rig.run("finish it")
    let first = await provider.next()
    first.call(
      .requestReview(
        ReviewDeclaration(summary: "Delete", kind: .delete, targetDescription: "Delete button")))
    await rig.wait("the first review") {
      rig.reviewer.sessions.value.first?.outcomeIfResolved != nil
    }
    rig.reviewer.answer.value = .cancel
    first.call(.click("e3"))
    first.finish()
    let second = await provider.next()
    #expect(rig.actuator.performed.value.isEmpty)
    #expect(rig.reviewer.sessions.value.count == 2)
    #expect(second.request.lastUserTurn?.results.last?.result.text.contains("said no") == true)
    second.call(.done)
    second.finish()
  }

  @Test func cancellingEndsTheBatchAndTellsTheModel() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider, reviews: .cancel)
    let task = await rig.run("finish it")
    let first = await provider.next()
    first.call(.requestReview(declaration))
    first.call(.click("e3"))
    first.finish()
    let second = await provider.next()
    let results = second.request.lastUserTurn?.results ?? []
    #expect(results[0].result.text == "cancelled")
    #expect(results[1].result == .notExecuted)
    #expect(rig.actuator.performed.value.isEmpty)
    second.call(.click("e3"))
    second.finish()
    let third = await provider.next()
    #expect(third.request.lastUserTurn?.results[0].result.text.contains("said no") == true)
    // Asking again and again is a way of wearing someone down.
    third.call(.click("e3"))
    third.finish()
    let fourth = await provider.next()
    #expect(rig.reviewer.sessions.value.count == 2)
    #expect(fourth.request.lastUserTurn?.results[0].result.text.contains("more than once") == true)
    fourth.call(.done)
    fourth.finish()
    await rig.waitForEnd(of: task)
    #expect(rig.actuator.performed.value.isEmpty)
  }

  @Test func nothingHappensWhenTheControlChangedAfterTheApproval() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider, reviews: .ignore)
    let task = await rig.run("finish it")
    let first = await provider.next()
    first.call(.click("e3"))
    first.finish()
    await rig.waitForState("the card", of: task, isReviewing)
    let session = try #require(await rig.openReview())
    await rig.wait("the three seconds") { session.canApprove }
    // The page moves on without the watcher noticing.
    rig.accessibility.tree.update { $0?.elements[2].label = "Delete" }
    try session.approve(via: .approveButton)
    let second = await provider.next()
    #expect(rig.actuator.performed.value.isEmpty)
    #expect(second.request.lastUserTurn?.results[0].result.text.contains("has changed") == true)
    second.call(.done)
    second.finish()
  }

  @Test func theCardClosesWhenItsControlDisappears() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider, reviews: .ignore)
    let task = await rig.run("finish it")
    let first = await provider.next()
    first.call(.click("e3"))
    first.finish()
    await rig.waitForState("the card", of: task, isReviewing)
    let session = try #require(await rig.openReview())
    rig.accessibility.tree.update { $0?.elements.remove(at: 2) }
    let frame = ScreenRect(x: 190, y: 190, width: 90, height: 40)
    rig.watcher.send(
      .changed(
        ScreenChange(
          region: frame, tiles: TileSet([1]), magnitude: 0.5, frameSequence: 2,
          at: rig.clock.now())))
    await rig.wait("the card to close") { session.outcomeIfResolved != nil }
    guard case .cancelled(.targetChanged)? = session.outcomeIfResolved else {
      Issue.record("closed for another reason")
      return
    }
    let second = await provider.next()
    #expect(rig.actuator.performed.value.isEmpty)
    second.call(.done)
    second.finish()
  }

  @Test func unlabelledButtonsAreReadFromThePixels() async throws {
    let provider = StagedProvider()
    let bare = AXSnapshot(
      app: AppInfo(bundleID: "com.example.canvas", name: "Canvas", pid: 7),
      elements: [
        AXElement(
          id: "e9", role: "Group", frame: ScreenRect(x: 0, y: 0, width: 1512, height: 900))
      ])
    let rig = EngineRig(provider: provider, reviews: .cancel, snapshot: bare)
    rig.nearby.value = ["Send"]
    _ = await rig.run("finish it")
    let first = await provider.next()
    first.call(.computer(.leftClick(at: ImagePoint(x: 300, y: 300), modifiers: [])))
    first.finish()
    let second = await provider.next()
    #expect(rig.reviewer.sessions.value.count == 1)
    #expect(rig.actuator.performed.value.isEmpty)
    second.call(.done)
    second.finish()
  }

  @Test func theUsersOwnClicksDontPauseAReview() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider, reviews: .ignore)
    let task = await rig.run("finish it")
    let first = await provider.next()
    first.call(.click("e3"))
    first.finish()
    await rig.waitForState("the card", of: task, isReviewing)
    rig.touchMouse()
    let session = try #require(await rig.openReview())
    await rig.wait("the three seconds") { session.canApprove }
    #expect(await rig.state(of: task).map(isReviewing) == true)
    try session.approve(via: .approveButton)
    rig.letGo()
    await rig.wait("the click") { rig.actuator.performed.value.count == 1 }
    let second = await provider.next()
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: task)
  }
}

@Suite struct SecretTests {
  private func outcome(
    of actions: [AgentAction], _ prepare: (EngineRig) -> Void = { _ in }
  ) async -> (rig: EngineRig, task: TaskID, reply: StagedProvider.Reply) {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    prepare(rig)
    let task = await rig.run("log in")
    let reply = await provider.next()
    for action in actions { reply.call(action) }
    reply.finish()
    return (rig, task, reply)
  }

  private func handsOver(_ rig: EngineRig, _ task: TaskID) async {
    await rig.waitForState("the user to be asked", of: task) {
      if case .paused(.userMustAct) = $0 { true } else { false }
    }
  }

  @Test func secretsAreNeverTyped() async throws {
    let (rig, task, _) = await outcome(of: [.type("my secret word"), .type("more")])
    await handsOver(rig, task)
    #expect(rig.actuator.performed.value.isEmpty)
  }

  @Test func secretsInPiecesAreNoticed() async throws {
    let (rig, task, _) = await outcome(of: [
      .type("sec"), .key("r"), .key("shift+e"), .type("t123"), .type("more"),
    ])
    await handsOver(rig, task)
    #expect(rig.actuator.performed.value.count == 3, "everything up to the last piece is harmless")
  }

  @Test func setValueCountsAsTyping() async throws {
    let (rig, task, _) = await outcome(of: [.axSetValue("e2", text: "the secret")])
    await handsOver(rig, task)
    #expect(rig.accessibility.actions.value.isEmpty)
  }

  @Test func passwordFieldsAreLeftToTheUser() async throws {
    for action in [AgentAction.type("abc"), .key("a"), .key("super+v")] {
      let (rig, task, _) = await outcome(of: [action]) { $0.accessibility.secureInput.value = true }
      await handsOver(rig, task)
      #expect(rig.actuator.performed.value.isEmpty)
    }
    let (rig, task, _) = await outcome(of: [.axSetValue("e4", text: "abc")])
    await handsOver(rig, task)
    #expect(rig.accessibility.actions.value.isEmpty)
  }

  @Test func otherKeysWorkInPasswordFields() async throws {
    let (rig, _, _) = await outcome(of: [.key("Return")]) {
      $0.accessibility.secureInput.value = true
    }
    await rig.wait("Return") { rig.actuator.performed.value.count == 1 }
  }

  @Test func theUserDoesItAndTheTaskGoesOn() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("log in")
    let first = await provider.next()
    first.call(.type("secret"))
    first.finish()
    await handsOver(rig, task)
    await rig.engine.resume(task)
    let second = await provider.next()
    #expect(second.request.lastUserTurn?.results[0].result.text.contains("never types") == true)
    #expect(second.request.pictures.count == 1)
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: task)
  }

  @Test func typedTextNeverShowsUpInEvents() async throws {
    let (rig, _, _) = await outcome(of: [.type("private words"), .axSetValue("e2", text: "hidden")])
    await rig.wait("both") { rig.accessibility.actions.value.count == 1 }
    for event in rig.allEvents {
      switch event {
      case .actionStarted(_, let record), .actionFinished(_, let record):
        #expect(!record.summary.contains("private") && !record.summary.contains("hidden"))
      default: break
      }
    }
  }

  @Test func rulesCanRefuse() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(
      provider: provider,
      rule: { proposal, _ in
        proposal.action == .key("super+q")
          ? .refuse(modelMessage: "Not allowed: settings.", userMustAct: nil) : .allow
      })
    _ = await rig.run("go")
    let first = await provider.next()
    first.call(.key("super+q"))
    first.call(.type("x"))
    first.finish()
    let second = await provider.next()
    #expect(second.request.lastUserTurn?.results[0].result.text == "Not allowed: settings.")
    #expect(rig.actuator.performed.value.isEmpty)
    second.call(.done)
    second.finish()
  }
}
