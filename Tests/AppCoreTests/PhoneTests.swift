import Agent
import Foundation
import InstantLayer
import ShellUI
import SpeculationA
import Testing
import WingsuitCore
import WingsuitMocks

@testable import AppCore

@MainActor
private final class Screen: AppWindows {
  let state = ShellState()
  var projects: [UUID?] = []
  func install(actions: ShellActions) {}
  func showBar() { state.isVisible = true }
  func returnBar() { state.isVisible = true }
  func hideBar() { state.isVisible = false }
  var isBarInSight: Bool { state.isVisible }
  func showOnboarding() {}
  func openSettings() {}
  func openPage(_ page: OwnPage) {}
  func openProject(_ id: UUID?) { projects.append(id) }
  func openHistory(_ recent: [ChatTranscript]) {}
  func openLogFolder() {}
  func showDockIcon(_ visible: Bool) {}
}

/// The user is somewhere else and has only their phone.
@MainActor
@Suite(.timeLimit(.minutes(1))) struct PhoneTests {
  @MainActor
  private final class Rig {
    let phone: MockPhone
    let coding: MockCoding
    let agent: MockAgentController
    let screen = Screen()
    let photos = Locked(0)
    let dependencies: AgentDependencies
    let app: AppCoordinator

    init(
      answer: String? = nil, projects: [CodingProject] = [], takesTasks: Bool = true
    ) {
      var settings = WingsuitSettings()
      (settings.hasCompletedOnboarding, settings.phoneOnlyCodes) = (true, !takesTasks)
      var parts = AgentDependencies.mock(settings: settings)
      (phone, coding) = (MockPhone(answer: answer), MockCoding(projects))
      (parts.phone, parts.coding) = (phone, coding)
      dependencies = parts
      agent = MockAgentController(events: parts.events)
      app = AppCoordinator(
        dependencies: parts, agent: agent, hotkeys: MockHotkeys(), learning: MockLearningTrainer(),
        windows: screen)
      (app.phoneMoment, app.phonePatience) = (.zero, .milliseconds(20))
      app.photograph = { [photos] in
        photos.update { $0 += 1 }
        return URL(filePath: "/tmp/no-such-picture.jpg")
      }
      app.start()
    }

    var told: [String] { phone.news.value.map(\.text) }

    func wait(_ condition: () -> Bool, at location: SourceLocation = #_sourceLocation) async {
      let end = ContinuousClock.now + .seconds(30)
      while !condition() && ContinuousClock.now < end {
        try? await Task.sleep(for: .milliseconds(1))
      }
      #expect(condition(), sourceLocation: location)
    }

    func write(_ words: String) async {
      await wait { phone.listens.value }
      phone.write(words)
    }

    /// The task it has begun, once it knows that it came from the phone.
    func task() async -> TaskSnapshot? {
      await wait { !app.phoneTasks.isEmpty }
      return agent.snapshots.value.last
    }
  }

  @Test func anOrderFromThePhoneWorksWhileTheMacIsLocked() async {
    let rig = Rig(takesTasks: false)
    rig.app.set(.screenLocked, active: true)
    await rig.write("bau mir eine Webseite für meine Bäckerei")
    await rig.wait { !rig.told.isEmpty }
    #expect(rig.coding.orders.value.map(\.goal) == ["bau mir eine Webseite für meine Bäckerei"])
    #expect(rig.told[0].contains("Codex und Claude haben"))
    #expect(rig.agent.calls.value.isEmpty && !rig.screen.state.isVisible)
    await rig.app.shutdown()
  }

  /// Without permission for everything else, what's written is about the project.
  @Test func whatIsWrittenBelongsToTheProject() async {
    var project = CodingProject(goal: "a page", title: "Bakery", folder: "/tmp/bakery")
    project.phase = .done
    let rig = Rig(projects: [project], takesTasks: false)
    await rig.write("make the heading blue")
    await rig.wait { rig.coding.told.value == ["make the heading blue"] && !rig.told.isEmpty }
    #expect(rig.agent.calls.value.isEmpty)
    await rig.app.shutdown()

    let alone = Rig(takesTasks: false)
    await alone.write("open Safari")
    await alone.wait { !alone.told.isEmpty }
    #expect(alone.told[0].contains("Coding & Phone") && alone.agent.calls.value.isEmpty)
    await alone.app.shutdown()
  }

  /// People write in several messages.
  @Test func theNextMessageBelongsToTheOrder() async {
    let rig = Rig(takesTasks: true)
    await rig.write("build me a website for my bakery")
    await rig.wait { rig.coding.orders.value.count == 1 && rig.told.count == 1 }
    await rig.write("and it should have a contact form")
    await rig.wait { rig.coding.told.value == ["and it should have a contact form"] }
    #expect(rig.agent.calls.value.isEmpty)
    await rig.app.shutdown()
  }

  /// "Thanks" would have been a wish for the project, and an hour of somebody's allowance.
  @Test func smallTalkIsNoOrder() async throws {
    var project = CodingProject(goal: "a page", title: "Bakery", folder: "/tmp/bakery")
    (project.phase, project.summary) = (.done, "A page with prices.")
    project.finishedAt = Date()
    let rig = Rig(projects: [project], takesTasks: false)
    await rig.write("thanks, looks great!")
    await rig.write("hi")
    await rig.wait { rig.told.count == 1 }
    #expect(rig.told[0].contains("“Bakery” is finished") && rig.coding.told.value.isEmpty)
    await rig.app.shutdown()
  }

  /// They're holding a phone. A page that opens on the Mac at home shows them nothing.
  @Test func showMeSendsThePicture() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "show-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    for name in ["picture.png", "phone.png"] {
      try Data("x".utf8).write(to: folder.appending(path: name))
    }
    var project = CodingProject(goal: "a page", title: "Bakery", folder: "/tmp/bakery")
    (project.phase, project.picture) = (.done, folder.appending(path: "picture.png").path)
    project.finishedAt = Date()
    let rig = Rig(projects: [project], takesTasks: false)
    await rig.write("show me")
    await rig.wait { rig.phone.news.value.count == 2 }
    #expect(
      rig.phone.news.value.map { ($0.picture as NSString?)?.lastPathComponent }
        == ["picture.png", "phone.png"])
    #expect(rig.coding.opened.value.isEmpty && rig.coding.told.value.isEmpty)
    await rig.app.shutdown()
  }

  /// "It's just another input source instead of the microphone." A project that was finished this morning takes none of it.
  @Test(arguments: [
    "draw a circle on the screen", "Open Safari.", "make it bigger", "Kaido, scroll down",
    "what's the weather tomorrow", "click send", "Mach das Licht im Bildschirm heller",
  ])
  func everythingIsDoneAsIfItWasSaidThere(_ words: String) async throws {
    var project = CodingProject(goal: "a page", title: "Bakery", folder: "/tmp/bakery")
    (project.phase, project.finishedAt) = (.done, Date(timeIntervalSinceNow: -3 * 3600))
    let rig = Rig(projects: [project])
    await rig.write(words)
    await rig.wait { !rig.agent.calls.value.isEmpty }
    guard case .submit(let request) = rig.agent.calls.value.first else { return }
    #expect(request.text == words && request.origin == .phone && request.placement == .automatic)
    #expect(rig.coding.told.value.isEmpty && rig.told.isEmpty, "\(rig.told)")
    await rig.app.shutdown()
  }

  /// Whoever isn't there sees what came of it. A timer has nothing to see.
  @Test(arguments: [("open_app", true), ("draw", true), ("calendar", false), ("media", false)])
  func aPictureComesAlong(_ tool: String, _ isSeen: Bool) async throws {
    let rig = Rig()
    await rig.write("do something")
    var task = try #require(await rig.task())
    rig.dependencies.events.send(
      .actionFinished(
        task.id,
        ActionRecord(
          id: "1", toolName: tool, summary: "x", startedAt: .now(), finishedAt: .now(),
          outcome: .succeeded)))
    task.state = .finished(summary: "It's done.")
    rig.dependencies.events.send(.taskChanged(task))
    await rig.wait { rig.told == ["It's done."] }
    #expect(
      (rig.phone.news.value[0].picture != nil) == isSeen && rig.photos.value == (isSeen ? 1 : 0))
    await rig.app.shutdown()
  }

  @Test func theScreenIsSentWhenItsAskedFor() async {
    let rig = Rig()
    await rig.write("Send me a screenshot of my screen please")
    await rig.wait { rig.phone.news.value.count == 1 }
    #expect(rig.phone.news.value[0].picture != nil && rig.agent.calls.value.isEmpty)
    #expect(AppCoordinator.asksForTheScreen("what's on my screen right now?"))
    #expect(AppCoordinator.asksForTheScreen("Zeig mir mal den Bildschirm"))
    for words in [
      "draw a circle on the screen", "lock the screen", "make the screen brighter",
      "show me the news",
    ] {
      #expect(!AppCoordinator.asksForTheScreen(words), "\(words)")
    }
    await rig.app.shutdown()
  }

  /// They describe what they have in mind, and say afterwards who should do it.
  @Test func whatTheyHaveInMindIsBuilt() async {
    let idea =
      "I have an idea for an app. People can write down what they eat, and there should be a chart for the week and a big button."
    let rig = Rig()
    await rig.write(idea)
    await rig.wait { rig.coding.orders.value.count == 1 }
    #expect(rig.coding.orders.value[0].goal == idea && rig.coding.orders.value[0].only == nil)
    await rig.app.shutdown()

    let other = Rig()
    await other.write(
      "So it's about birds, and everybody can add the ones they have seen in their garden")
    await other.wait { !other.agent.calls.value.isEmpty }
    await other.write("Paste that into Claude and start a new session")
    await other.wait { other.coding.orders.value.count == 1 }
    #expect(other.coding.orders.value[0].goal.hasPrefix("So it's about birds"))
    #expect(other.coding.orders.value[0].only == .claude)
    await other.app.shutdown()
  }

  /// Nobody is there, so the display has gone dark. That isn't locked.
  @Test func aDarkScreenIsSwitchedOn() async {
    let rig = Rig()
    rig.app.set(.screensAsleep, active: true)
    rig.app.wakeDisplay = { [weak app = rig.app] in app?.set(.screensAsleep, active: false) }
    await rig.write("open Safari")
    await rig.wait { !rig.agent.calls.value.isEmpty }
    #expect(rig.told.isEmpty)
    await rig.app.shutdown()
  }

  /// It has to answer first, or nobody would know why it's silent from now on.
  @Test func quittingFromThePhone() async {
    let rig = Rig()
    let quits = Locked(0)
    rig.app.quit = { quits.update { $0 += 1 } }
    await rig.write("quit Kaido")
    await rig.wait { quits.value == 1 }
    #expect(rig.told.count == 1 && rig.agent.calls.value.isEmpty)
    await rig.app.shutdown()
  }

  /// The same with the real engine and the real quick commands behind it. Only the Mac itself is pretended.
  @Test(arguments: [
    ("open Safari", "Safari"), ("Öffne Safari", "Safari"), ("Set a timer for 5 minutes", "Done."),
  ])
  func everyMessageGetsItsAnswer(_ words: String, _ answer: String) async throws {
    var settings = WingsuitSettings()
    settings.hasCompletedOnboarding = true
    var parts = AgentDependencies.mock(settings: settings)
    let (phone, apps, moves) = (MockPhone(), MockAppCatalog(["Safari", "Mail"]), MockDirectMoves())
    (parts.phone, parts.apps, parts.moves) = (phone, apps, moves)
    parts.instant = InstantCommands(
      catalog: apps, actuator: parts.actuator, moves: moves, clearDrawings: {})
    parts.speculation = GrammarSpeculator(apps: apps.apps.value)
    let app = AppCoordinator(
      dependencies: parts, agent: AgentEngine(dependencies: parts), hotkeys: MockHotkeys(),
      learning: MockLearningTrainer(), windows: Screen())
    app.phoneMoment = .zero
    app.start()
    let end = ContinuousClock.now + .seconds(20)
    while !phone.listens.value, .now < end { try await Task.sleep(for: .milliseconds(2)) }
    phone.write(words)
    while phone.news.value.isEmpty, .now < end { try await Task.sleep(for: .milliseconds(5)) }
    #expect(phone.news.value.first?.text.contains(answer) == true, "\(phone.news.value)")
    await app.shutdown()
  }

  @Test func aTaskFromThePhoneIsDoneAndReportedThere() async throws {
    let rig = Rig()
    await rig.write("open Safari")
    var task = try #require(await rig.task())
    guard case .submit(let request) = rig.agent.calls.value.first else {
      Issue.record("nothing was begun")
      return
    }
    #expect(request.text == "open Safari" && request.origin == .phone)
    task.state = .finished(summary: "Safari is open.")
    rig.dependencies.events.send(.taskChanged(task))
    await rig.wait { rig.told == ["Safari is open."] }
    // Once, however often its state is said.
    rig.dependencies.events.send(.taskChanged(task))
    try await Task.sleep(for: .milliseconds(40))
    #expect(rig.told.count == 1 && rig.app.phoneTasks.isEmpty)
    await rig.app.shutdown()
  }

  /// They can't see that somebody has touched the mouse, or that the internet is gone.
  @Test func whoeverIsAwayHearsWhyItWaits() async throws {
    let rig = Rig()
    await rig.write("open Safari")
    var task = try #require(await rig.task())
    task.state = .paused(.userTookOver)
    for _ in 1...3 { rig.dependencies.events.send(.taskChanged(task)) }
    await rig.wait { rig.told.count == 1 }
    #expect(rig.told[0].contains("using the Mac"))
    (task.state, task.statusLine) = (.paused(.connection("No internet")), "No internet")
    rig.dependencies.events.send(.taskChanged(task))
    await rig.wait { rig.told.count == 2 }
    #expect(rig.told[1] == "No internet. Write “go on” and I continue.")
    await rig.write("Okay, go on")
    await rig.wait { rig.agent.calls.value.last == .resume(task.id) }
    task.state = .finished(summary: "Safari is open.")
    rig.dependencies.events.send(.taskChanged(task))
    await rig.wait { rig.told.last == "Safari is open." }
    await rig.app.shutdown()
  }

  @Test func whatItAsksIsAnsweredThere() async throws {
    let rig = Rig()
    await rig.write("write to Anna")
    let task = try #require(await rig.task())
    rig.dependencies.events.send(.question(task.id, "Which Anna?"))
    await rig.wait { rig.told == ["Which Anna?"] }
    await rig.write("the one from work")
    await rig.wait { rig.agent.calls.value.last == .answer(task.id, "the one from work") }
    await rig.app.shutdown()
  }

  @Test(arguments: [("Yes", true), ("No", false)])
  func aYesOnThePhoneCounts(_ answer: String, _ isApproved: Bool) async throws {
    let rig = Rig(answer: answer)
    await rig.write("send the invoice to Tom")
    let task = try #require(await rig.task())
    let review = ReviewSession(
      request: ReviewRequest(
        taskID: task.id, summary: "Send the invoice to Tom", kind: .send,
        targetDescription: "Send", source: .model))
    try await Task.sleep(for: review.remainingWait)
    rig.dependencies.events.send(.reviewOpened(review))
    #expect(await review.outcome().isApproved == isApproved)
    #expect(rig.phone.questions.value.map(\.text) == ["Send the invoice to Tom"])
    await rig.app.shutdown()
  }

  /// What was asked for at the Mac is nobody's business on the phone.
  @Test func otherTasksStayWhereTheyAre() async throws {
    let rig = Rig()
    let task = TaskSnapshot(title: "Mine", request: "mine", state: .finished(summary: "Secret."))
    rig.dependencies.events.send(.taskChanged(task))
    try await Task.sleep(for: .milliseconds(60))
    #expect(rig.told.isEmpty)
    await rig.app.shutdown()
  }

  @Test func aLockedMacSaysSo() async {
    let rig = Rig()
    rig.app.set(.screenLocked, active: true)
    if let instant = rig.dependencies.instant as? MockInstantLayer {
      instant.commands.update {
        $0["pause the music"] = InstantParse(command: .playPause)
      }
      await rig.write("pause the music")
      await rig.wait { rig.told == ["Done."] }
      #expect(instant.executed.value == [.playPause], "nobody needs a screen for that")
      rig.phone.news.update { $0 = [] }
    }
    await rig.write("open Safari")
    await rig.wait { !rig.told.isEmpty }
    #expect(rig.told[0].contains("locked") && rig.agent.calls.value.isEmpty)
    await rig.app.shutdown()
  }

  @Test func projectsAreShownAndAClickOpensThem() async {
    let old = CodingProject(goal: "a", title: "Old", folder: "/tmp/old")
    let rig = Rig(projects: [old])
    await rig.wait { rig.screen.state.projects.map(\.title) == ["Old"] }
    var new = CodingProject(goal: "b", title: "New", folder: "/tmp/new")
    rig.coding.change(new)
    await rig.wait { rig.screen.state.projects.map(\.title) == ["New", "Old"] }
    new.phase = .done
    rig.coding.change(new)
    await rig.wait { rig.screen.state.projects.first?.phase == .done }
    #expect(rig.screen.state.projects.count == 2)
    await rig.app.shutdown()
  }
}

/// In the bar and on the phone at the same time: the first answer counts.
@MainActor
@Suite(.timeLimit(.minutes(1))) struct OwnerTests {
  private func owner(_ phone: MockPhone, _ card: MockReviewer, shown: Locked<Int> = Locked(0))
    -> Owner
  {
    Owner(phone: phone, events: AgentEventBus(), reviews: card) { _ in shown.update { $0 += 1 } }
  }
  private let question = OwnerQuestion(text: "May it delete the old pictures?")

  @Test func thePhoneAnswersWhileTheCardIsStillOpen() async {
    let (phone, card) = (MockPhone(answer: "Yes"), MockReviewer(.ignore))
    #expect(await owner(phone, card).ask(question) == "Yes")
  }

  @Test func theCardAnswersWhileThePhoneIsSilent() async {
    let phone = MockPhone()
    #expect(await owner(phone, MockReviewer(.approve)).ask(question) == "Yes")
    #expect(await owner(phone, MockReviewer(.cancel)).ask(question) == "No")
    #expect(phone.questions.value.count == 2)
  }

  /// Nobody there: that's no yes.
  @Test func silenceIsNoYes() async {
    let phone = MockPhone()
    phone.connected.update { $0 = false }
    var short = question
    short.patience = .milliseconds(50)
    #expect(await owner(phone, MockReviewer(.ignore)).ask(short) == nil)
    #expect(phone.questions.value.isEmpty)
  }

  /// The microphone and the shortcuts hear of the card from the same events as of any other.
  @Test func theCardIsAnnounced() async {
    let events = AgentEventBus()
    let heard = Locked<[String]>([])
    let stream = events.subscribe()
    let listener = Task {
      for await event in stream {
        switch event {
        case .reviewOpened(let review): heard.update { $0.append(review.request.summary) }
        case .reviewClosed(_, let isApproved): heard.update { $0.append("\(isApproved)") }
        default: break
        }
      }
    }
    let owner = Owner(
      phone: MockPhone(), events: events, reviews: MockReviewer(.approve), show: { _ in })
    #expect(await owner.ask(question) == "Yes")
    let end = ContinuousClock.now + .seconds(10)
    while heard.value.count < 2, ContinuousClock.now < end { await Task.yield() }
    #expect(heard.value == ["May it delete the old pictures?", "true"])
    listener.cancel()
  }

  /// With a locked Mac the card closes at once. That isn't a no: the user is holding their phone.
  @Test func aLockedMacDoesntAnswer() async {
    let (phone, card) = (MockPhone(answer: "Yes"), MockReviewer(.lock))
    let isHere = Locked(true)
    phone.delay.update { $0 = .milliseconds(400) }
    let owner = Owner(
      phone: phone, events: AgentEventBus(), reviews: card, isHere: { isHere.value },
      show: { _ in })
    card.onLock.update { $0 = { isHere.update { $0 = false } } }
    #expect(await owner.ask(question) == "Yes")
    #expect(card.presented.value.count == 1, "nobody sees a card on a locked Mac")
  }

  /// Without a phone it waits, and opens again when they're back.
  @Test func theCardComesBackWithTheUser() async {
    let (phone, card) = (MockPhone(), MockReviewer(.approve))
    phone.connected.update { $0 = false }
    let isHere = Locked(false)
    let owner = Owner(
      phone: phone, events: AgentEventBus(), reviews: card, isHere: { isHere.value },
      show: { _ in })
    async let answer = owner.ask(question)
    try? await Task.sleep(for: .milliseconds(50))
    #expect(card.presented.value.isEmpty)
    isHere.update { $0 = true }
    #expect(await answer == "Yes")
  }

  /// "Stop" while the card is open is a no.
  @Test func stoppedIsNo() async {
    #expect(await owner(MockPhone(), MockReviewer(.lock)).ask(question) == "No")
  }

  @Test func newsGoToBoth() async {
    let (phone, shown) = (MockPhone(), Locked(0))
    await owner(phone, MockReviewer(), shown: shown).tell(OwnerNews(text: "Finished."))
    #expect(phone.news.value.map(\.text) == ["Finished."] && shown.value == 1)
  }
}
