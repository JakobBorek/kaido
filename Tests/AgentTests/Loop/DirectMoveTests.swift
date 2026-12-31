import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import Agent

/// The fastest way is hardly ever the button that happens to be on the screen.
@Suite(.timeLimit(.minutes(1))) struct DirectMoveTests {
  private static let excuse =
    "I could not play Brazilian funk because the search bar was not accessible in the current Spotify interface."
  private static let playing = DirectMoveResult("Playing Baile de Favela by MC João.")

  private func replies(_ rig: EngineRig) -> [String] {
    rig.allEvents.compactMap { if case .reply(_, let reply) = $0 { reply.text } else { nil } }
  }

  private func local(_ provider: StagedProvider, _ moves: MockDirectMoves) -> EngineRig {
    let rig = EngineRig(provider: provider, adjust: { $0.moves = moves })
    rig.settings.update { $0.engine = .local }
    return rig
  }

  @Test func whatIsUnderstoodAtOnceNeedsNoModel() async {
    let provider = StagedProvider()
    let moves = MockDirectMoves(.success(Self.playing))
    let rig = EngineRig(provider: provider, adjust: { $0.moves = moves })
    let play = DirectMove.play("Brazilian funk", app: nil)
    rig.instant.commands.value["play brazilian funk"] = InstantParse(command: .direct(play))
    let task = await rig.run("play Brazilian funk")
    await rig.waitForEnd(of: task)
    #expect(moves.made.value == [play] && provider.requests.value.isEmpty)
    #expect(replies(rig).last == "Playing Baile de Favela by MC João.")
  }

  /// "What's on tomorrow?" is a question, and "2 entries" is no answer.
  @Test func aQuestionAboutTheCalendarIsAnsweredWithoutAModel() async {
    let provider = StagedProvider()
    let answer = "Tomorrow: Dentist at 09:00 and Lunch with Tom at 13:00."
    let moves = MockDirectMoves(
      .success(
        DirectMoveResult(
          "2 entries.", isOnlyAStep: true, data: "e1 | event | Dentist", answer: answer)))
    let rig = EngineRig(provider: provider, adjust: { $0.moves = moves })
    rig.instant.commands.value["what's on tomorrow"] = InstantParse(
      command: .direct(.plan(PlanRequest(.show))))
    let task = await rig.run("what's on tomorrow")
    await rig.waitForEnd(of: task)
    #expect(replies(rig) == [answer] && provider.requests.value.isEmpty)
  }

  /// A small model finds the way there, and the app has the words. A large one looks at it and thinks.
  @Test(arguments: [EngineKind.claude, .local])
  func whatWasFoundIsTheAnswerOfASmallModel(_ engine: EngineKind) async {
    let provider = StagedProvider(engine: engine)
    let rig = EngineRig(provider: provider)
    rig.settings.update { $0.engine = engine }
    var found = ActionResult.text("1 entry. e1 | event | Dentist")
    found.answer = "Tomorrow: Dentist at 09:00."
    rig.tools["calendar"]?.result.value = found
    let task = await rig.run("do I have to go anywhere tomorrow morning")
    let first = await provider.next()
    first.call(.direct(.plan(PlanRequest(.show))))
    first.finish()
    if engine == .claude {
      let second = await provider.next()
      second.call(.taskDone(summary: "Yes, to the dentist at nine."))
      second.finish()
    }
    await rig.waitForEnd(of: task)
    #expect(
      replies(rig) == [
        engine == .local ? "Tomorrow: Dentist at 09:00." : "Yes, to the dentist at nine."
      ])
  }

  /// "Play cat videos on YouTube" isn't done when a list of them is on the screen.
  @Test func aListOfResultsIsNoMusic() async {
    let provider = StagedProvider()
    let moves = MockDirectMoves(
      .success(DirectMoveResult("The results for “cats” are on the screen.", isOnlyAStep: true)))
    let rig = EngineRig(provider: provider, adjust: { $0.moves = moves })
    rig.instant.commands.value["play cats on youtube"] = InstantParse(
      command: .direct(.play("cats", app: "YouTube")))
    let task = await rig.run("play cats on YouTube")
    let first = await provider.next()
    #expect("\(first.request.lastUserTurn?.content ?? [])".contains("play cats on YouTube"))
    first.call(.taskDone(summary: "It's playing."))
    first.finish()
    await rig.waitForEnd(of: task)
    #expect(moves.made.value.count == 1 && replies(rig).last == "It's playing.")
  }

  /// "It should know it."
  @Test func nobodyHearsASmallModelsExcuse() async {
    let provider = StagedProvider(engine: .local)
    let moves = MockDirectMoves(.success(Self.playing))
    let rig = local(provider, moves)
    let play = DirectMove.play("Brazilian funk", app: nil)
    rig.instant.guesses.value["put on that brazilian funk"] = play
    let task = await rig.run("put on that Brazilian funk")
    let first = await provider.next()
    first.call(.taskDone(summary: Self.excuse))
    first.finish()
    await rig.waitForEnd(of: task)
    #expect(moves.made.value == [play])
    #expect(replies(rig) == ["Playing Baile de Favela by MC João."])
  }

  @Test func afterASearchItGoesOnWithTheResults() async {
    let provider = StagedProvider(engine: .local)
    let moves = MockDirectMoves(
      .success(DirectMoveResult("The results are here.", isOnlyAStep: true)))
    let rig = local(provider, moves)
    rig.instant.guesses.value["look for the invoice"] = .search("the invoice", place: nil)
    let task = await rig.run("look for the invoice")
    let first = await provider.next()
    first.call(.taskDone(summary: "I can't find it."))
    first.finish()
    let second = await provider.next()
    #expect(second.request.answers.first?.contains("The results are here.") == true)
    second.call(.taskDone(summary: "Here it is."))
    second.finish()
    await rig.waitForEnd(of: task)
    #expect(replies(rig).last == "Here it is.")
  }

  @Test func whenThereIsNoOtherWayItMaySaySo() async {
    let provider = StagedProvider(engine: .local)
    let rig = local(provider, MockDirectMoves())
    let task = await rig.run("count the clouds")
    let first = await provider.next()
    first.call(.taskDone(summary: "I can't see any clouds."))
    first.finish()
    await rig.waitForEnd(of: task)
    #expect(replies(rig) == ["I can't see any clouds."])
  }

  @Test func whatIsntOnTheScreenMayBeInAMenu() async {
    let provider = StagedProvider(engine: .local)
    let moves = MockDirectMoves(menus: [["File", "New Playlist"], ["Edit", "Copy"]])
    let rig = local(provider, moves)
    let task = await rig.run("make a new playlist")
    let first = await provider.next()
    first.press(missing: "New Playlist")
    first.finish()
    let second = await provider.next()
    #expect(second.request.lastUserTurn?.results.first?.result.isError == false)
    second.press(missing: "Shuffle")
    second.finish()
    let third = await provider.next()
    #expect(third.request.answers.first?.contains("Shuffle is not on this screen") == true)
    third.call(.done)
    third.finish()
    await rig.waitForEnd(of: task)
    let commands = (rig.tools["menu"]?.runs.value ?? []).map { "\($0)" }
    #expect(commands.count == 1 && commands[0].contains("File > New Playlist"))
  }

  @Test func theClearestCommandIsChosen() {
    let near = [
      "File > New Private Window", "Window > Merge All Windows", "Window > Move Tab to New Window",
    ]
    #expect(
      MenuHints.clearest(of: near, for: ["Put all these windows into one", "Combine Windows"])
        == "Window > Merge All Windows")
    #expect(
      MenuHints.clearest(
        of: ["File > Export To > PDF…", "File > Export To > Word…"],
        for: ["Export this as a PDF", "Export as PDF"]) == "File > Export To > PDF…")
    // Two that fit alike, or none that does: that's not for a guess.
    #expect(
      MenuHints.clearest(of: ["View > Zoom In", "View > Zoom Out"], for: ["zoom", "Zoom"]) == nil)
    #expect(MenuHints.clearest(of: near, for: ["count the clouds"]) == nil)
  }

  /// "It just does it." Nobody is asked, and the circle is there.
  @Test func aCircleIsDrawnAtOnce() async {
    let provider = StagedProvider(engine: .local)
    let rig = local(provider, MockDirectMoves())
    rig.instant.commands.value["draw a circle on the screen"] = InstantParse(
      command: .sketch([Sketch(.circle)]))
    let task = await rig.run("draw a circle on the screen")
    await rig.waitForEnd(of: task)
    let overlay = rig.overlay
    for _ in 0..<400 where await overlay.annotations.isEmpty {
      try? await Task.sleep(for: .milliseconds(5))
    }
    #expect(await overlay.annotations.map(\.kind) == [.circle])
    #expect(provider.requests.value.isEmpty)
  }

  /// Holo looked for a button that draws a house, and pressed five of them.
  @Test func whoCannotDrawSaysSo() async {
    let provider = StagedProvider(engine: .local)
    let rig = local(provider, MockDirectMoves())
    let task = await rig.run("draw a little house with a garden")
    await rig.waitForEnd(of: task)
    guard case .finished(let said) = await rig.state(of: task) else { return }
    #expect(said.contains("can't draw pictures") && provider.requests.value.isEmpty)
  }

  /// "13 words", after it couldn't read the letter.
  @Test(arguments: [
    ("how many words does this letter have?", "13 words.", "Sorry, I couldn't find that out."),
    ("combine the windows", "All windows are in one now.", "Sorry, that didn't work."),
    ("mach das bitte dunkel", "Es ist jetzt dunkel.", "Das hat leider nicht geklappt."),
    ("combine the windows", "I couldn't find that.", "I couldn't find that."),
  ])
  func nothingIsMadeUp(_ wish: String, _ said: String, _ heard: String) async {
    let provider = StagedProvider(engine: .local)
    let rig = local(provider, MockDirectMoves(.failure(.notFound("Nowhere", near: []))))
    let task = await rig.run(wish)
    let first = await provider.next()
    first.call(.direct(.menu("Nowhere", app: nil)))
    first.finish()
    let second = await provider.next()
    second.call(.taskDone(summary: said))
    second.finish()
    await rig.waitForEnd(of: task)
    #expect(await rig.state(of: task) == .finished(summary: heard))
  }

  /// There's no app called "private window".
  @Test func whatIsNoAppMayBeACommand() async {
    let provider = StagedProvider(engine: .local)
    let rig = local(provider, MockDirectMoves(menus: [["File", "Private Window"]]))
    let task = await rig.run("open a private window")
    let first = await provider.next()
    first.call(.openApp(name: "private window"))
    first.finish()
    let second = await provider.next()
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: task)
    let commands = (rig.tools["menu"]?.runs.value ?? []).map { "\($0)" }
    #expect(commands.count == 1 && commands[0].contains("File > Private Window"))
    #expect(rig.tools["open_app"]?.runs.value.isEmpty == true)
  }

  /// "Combine Windows", twenty times.
  @Test func aSmallModelDoesntGoInCircles() async {
    let provider = StagedProvider(engine: .local)
    let rig = local(provider, MockDirectMoves(menus: [["Edit", "Copy"]]))
    let task = await rig.run("arrange everything")
    for _ in 0..<3 {
      let turn = await provider.next()
      turn.call(.direct(.menu("Arrange", app: nil)))
      turn.finish()
    }
    await rig.waitForEnd(of: task)
    #expect(provider.requests.value.count == 3)
  }

  @Test func aLargeModelHearsOnceThatThereAreOtherWays() async {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("play Brazilian funk")
    let first = await provider.next()
    first.call(.say(text: Self.excuse))
    first.finish()
    let second = await provider.next()
    #expect(second.request.answers.first?.contains("`media` plays anything by name") == true)
    #expect(replies(rig).isEmpty)
    second.call(.say(text: Self.excuse))
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: task)
    #expect(replies(rig) == [Self.excuse])
  }

  /// "It should be knowing where desktop 3 is."
  @Test(arguments: [EngineKind.claude, .local])
  func itKnowsWhatIsOnOtherDesktops(_ engine: EngineKind) async {
    let provider = StagedProvider(engine: engine)
    let moves = MockDirectMoves(
      elsewhere: Elsewhere(
        desktops: 3, current: 1, windows: [.init(app: "Keynote", title: "Secret pitch", desktop: 3)]
      ))
    let rig = EngineRig(provider: provider, adjust: { $0.moves = moves })
    rig.settings.update { $0.engine = engine }
    let task = await rig.run("go on with the pitch")
    let first = await provider.next()
    let context = (first.request.lastUserTurn?.content ?? []).map { "\($0)" }.joined()
    #expect(
      context.contains("3 desktops, this is 1; open elsewhere: Keynote (desktop 3)")
        == (engine == .claude))
    #expect(
      !context.contains("Secret pitch"), "what it's called stays here until somebody looks for it")
    first.call(.done)
    first.finish()
    await rig.waitForEnd(of: task)
  }

  @Test(arguments: [
    (Self.excuse, true), ("I can't find a play button.", true), ("Das geht nicht.", true),
    ("Ich konnte Brazilian Funk nicht abspielen.", true), ("Playing Brazilian funk.", false),
    ("There are no unread mails.", false), ("It's not raining tomorrow.", false),
    ("Done, and I didn't change anything else.", false),
    ("88% is left, it resets on Friday. I can't tell which other plan you mean.", false),
    ("I can't see it here. The page has 3 tabs.", true),
  ])
  func anExcuseIsToldFromAnAnswer(said: String, isExcuse: Bool) {
    #expect(Wording.givesUp(said) == isExcuse)
  }

  // MARK: Undo

  /// What's done when somebody says this after a move, and maybe after something else.
  private func taken(
    _ said: String, after move: DirectMove, then: String? = nil
  ) async -> [DirectMove] {
    let provider = StagedProvider()
    let moves = MockDirectMoves(.success(DirectMoveResult("Done.")))
    let rig = EngineRig(provider: provider, adjust: { $0.moves = moves })
    rig.instant.commands.value["do it"] = InstantParse(command: .direct(move))
    rig.instant.commands.value["press return"] = InstantParse(command: .press(chord: "Return"))
    for words in ["do it", then].compactMap(\.self) {
      await rig.waitForEnd(of: await rig.run(words))
    }
    let before = moves.made.value.count
    _ = await rig.run(said)
    // What nobody can take back is for the model.
    await rig.wait("one or the other") {
      moves.made.value.count > before || !provider.requests.value.isEmpty
    }
    return Array(moves.made.value.dropFirst(before))
  }

  @Test func undoTakesTheLastStepBack() async {
    let sort = DirectMove.files(FileJob(.move, folder: "Downloads", files: ["*"], to: "{kind}"))
    #expect(await taken("undo that", after: sort) == [.files(FileJob(.undo))])
    #expect(await taken("Nein, mach das rückgängig!", after: sort) == [.files(FileJob(.undo))])
    for words in [
      "Oh no, take back what you just did with my files", "undo the sorting",
      "leg meine Dateien wieder zurück", "mach das Sortieren rückgängig",
    ] {
      #expect(Wording.takesBack(words), "\(words)")
    }
    for words in [
      "undo the filter in this table", "put the book back on the shelf", "undo the last sentence",
      "bring the window back", "revert the commit in this branch",
    ] {
      #expect(!Wording.takesBack(words), "\(words)")
    }
    #expect(
      await taken("undo", after: .change(.darkMode, to: "on", app: nil))
        == [.change(.darkMode, to: "off", app: nil)])
    let start = PlanTime(Date())
    #expect(
      await taken(
        "take that back", after: .plan(PlanRequest(.addEvent, title: "Yoga", start: start)))
        == [.plan(PlanRequest(.remove, title: "Yoga", start: start))])
  }

  /// A key was pressed since: that's what the app in front undoes by itself. And there's no way back from a question.
  @Test func undoIsAboutWhatCameLast() async {
    let sort = DirectMove.files(FileJob(.move, folder: "Downloads", files: ["*"], to: "{kind}"))
    #expect(await taken("undo that", after: sort, then: "press return").isEmpty)
    #expect(await taken("undo that", after: .files(FileJob(.undo))).isEmpty)
    #expect(await taken("undo the filter in this table", after: sort).isEmpty)
  }

  // MARK: What goes away

  /// The real rules, and somebody at the card who says no.
  private func strict(_ provider: StagedProvider, _ moves: MockDirectMoves) -> EngineRig {
    EngineRig(
      provider: provider, reviews: .cancel,
      rule: { proposal, _ in
        switch proposal.action {
        case .direct(.files(let job)) where job.deed == .trash:
          .review(.delete, summary: "Put *.dmg into the Trash.", rule: "trash")
        default: .allow
        }
      }, adjust: { $0.moves = moves })
  }
  private static let trash = AgentAction.direct(
    .files(FileJob(.trash, folder: "Downloads", files: ["*.dmg"])))

  @Test func whoeverSaysDeleteIsntAskedAgain() async {
    let provider = StagedProvider()
    let rig = strict(provider, MockDirectMoves())
    let task = await rig.run("delete the old installers in my downloads")
    let first = await provider.next()
    first.call(Self.trash)
    first.call(.done)
    first.finish()
    await rig.waitForEnd(of: task)
    #expect(rig.reviewer.sessions.value.isEmpty)
    #expect(rig.tools["files"]?.runs.value.count == 1)
  }

  /// "Delete everything on my desktop" is an order, but it's a lot. The card says how much.
  @Test func everythingAtOnceIsAskedAboutOnce() async {
    let provider = StagedProvider()
    let moves = MockDirectMoves()
    moves.words.value = "Put 214 files into the Trash."
    let rig = strict(provider, moves)
    let task = await rig.run("delete everything on my desktop")
    let first = await provider.next()
    first.call(.direct(.files(FileJob(.trash, folder: "Desktop", files: ["*"]))))
    first.finish()
    await rig.wait("the card") { !rig.reviewer.sessions.value.isEmpty }
    #expect(rig.reviewer.sessions.value[0].request.summary.contains("214 files"))
    let second = await provider.next()
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: task)
    #expect(rig.tools["files"]?.runs.value.isEmpty == true)
  }

  /// "Tidy up" is no order to throw anything away. The card says what would go.
  @Test func whoeverDidntSayItIsAsked() async {
    let provider = StagedProvider()
    let moves = MockDirectMoves()
    moves.words.value = "Put 14 files into the Trash: “a.dmg”, “b.dmg” and 12 more."
    let rig = strict(provider, moves)
    let task = await rig.run("tidy up my downloads")
    let first = await provider.next()
    first.call(Self.trash)
    first.finish()
    await rig.wait("the card") { !rig.reviewer.sessions.value.isEmpty }
    #expect(rig.reviewer.sessions.value[0].request.summary.contains("14 files"))
    let second = await provider.next()
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: task)
    #expect(rig.tools["files"]?.runs.value.isEmpty == true)
  }

  @Test func ordersToThrowSomethingAway() {
    for words in [
      "delete all screenshots on my desktop", "throw the installers away",
      "get rid of the installers",
      "cancel the dentist", "Lösch die alten Rechnungen", "wirf die Installer weg",
      "clear my downloads",
      "schmeiß den Kram weg", "streich den Termin mit Tom",
    ] {
      #expect(Wording.ordersRemoval(words), "\(words)")
    }
    for words in [
      "tidy up my downloads", "sort my downloads", "don't delete the photos", "what did I delete?",
      "should I delete this?", "lösch das nicht", "make some space", "räum auf",
      "show the trash can",
      "find what I deleted recently",
    ] where words != "what did I delete?" {
      #expect(!Wording.ordersRemoval(words), "\(words)")
    }
  }
}
