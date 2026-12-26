import Foundation
import ShellUI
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
    let dependencies: AgentDependencies
    let app: AppCoordinator

    init(
      answer: String? = nil, projects: [CodingProject] = [], takesTasks: Bool = true
    ) {
      var settings = WingsuitSettings()
      (settings.hasCompletedOnboarding, settings.takesPhoneTasks) = (true, takesTasks)
      var parts = AgentDependencies.mock(settings: settings)
      (phone, coding) = (MockPhone(answer: answer), MockCoding(projects))
      (parts.phone, parts.coding) = (phone, coding)
      dependencies = parts
      agent = MockAgentController(events: parts.events)
      app = AppCoordinator(
        dependencies: parts, agent: agent, hotkeys: MockHotkeys(), learning: MockLearningTrainer(),
        windows: screen)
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
    let rig = Rig(projects: [project], takesTasks: false)
    await rig.write("show me")
    await rig.wait { rig.phone.news.value.count == 2 }
    #expect(
      rig.phone.news.value.map { ($0.picture as NSString?)?.lastPathComponent }
        == ["picture.png", "phone.png"])
    #expect(rig.coding.opened.value.isEmpty && rig.coding.told.value.isEmpty)
    await rig.app.shutdown()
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
