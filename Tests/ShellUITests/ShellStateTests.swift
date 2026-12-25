import Testing
import WingsuitCore

@testable import ShellUI

@MainActor
struct ShellStateTests {
  private let state = ShellState()

  @Test func thePhaseFollowsTheFocusedTask() {
    #expect(state.phase == .idle)
    state.apply(.voice(.listening(true)))
    #expect(state.phase == .listening)
    var task = TaskSnapshot(title: "Open Safari", request: "Open Safari")
    state.apply(.taskAdded(task))
    #expect(state.phase == .thinking && state.showsStop && !state.showsContinue)
    task.state = .acting
    task.statusLine = "Opening Safari"
    task.step = 3
    state.apply(.taskChanged(task))
    #expect(state.statusLine == "Opening Safari · Step 3")
    task.state = .paused(.userTookOver)
    state.apply(.taskChanged(task))
    #expect(
      state.phase == .acting && !state.showsContinue,
      "it goes on by itself, so nothing looks stopped")
    task.state = .paused(.userPaused)
    state.apply(.taskChanged(task))
    #expect(state.phase == .paused && state.showsContinue && !state.showsStop)
    task.state = .finished(summary: "Safari is open")
    state.apply(.taskChanged(task))
    #expect(state.phase == .listening && !state.showsStop && !state.showsContinue)
  }

  @Test func aReviewWinsOverEverything() {
    let session = ReviewSession(
      request: ReviewRequest(
        taskID: TaskID(), summary: "Send", kind: .send, targetDescription: "Send", source: .model))
    state.apply(.reviewOpened(session))
    #expect(state.phase == .needsReview)
    state.apply(.reviewClosed(session.id, isApproved: false))
    #expect(state.phase == .idle)
  }

  @Test func pausingKeepsTheDraft() {
    state.draft = "and then"
    var task = TaskSnapshot(title: "A", request: "A")
    state.apply(.taskAdded(task))
    task.state = .paused(.userPaused)
    state.apply(.taskChanged(task))
    #expect(state.draft == "and then")
  }

  /// "It just shows my old response, even though I said something new."
  @Test func anAnswerIsNewerThanTheProblemBeforeIt() {
    let state = ShellState()
    state.apply(.problem(nil, "Something else does it for now."))
    #expect(state.problem != nil)
    state.apply(.reply(TaskID(), Reply(text: "It's sunny.")))
    #expect(state.problem == nil && state.reply?.text == "It's sunny.")
  }

  @Test func anOldAnswerGoesWhenSomethingNewIsDone() {
    var task = TaskSnapshot(title: "A", request: "A", state: .thinking)
    state.apply(.taskAdded(task))
    state.apply(.reply(task.id, Reply(text: "On the way: found two.")))
    task.state = .acting
    state.apply(.taskChanged(task))
    #expect(state.reply != nil, "it's about what's being done right now")
    state.apply(.voice(.transcript(.init(utterance: 2, stableText: "take", isFinal: false))))
    state.apply(.taskChanged(task))
    #expect(state.reply != nil, "only half a word so far")
    state.apply(
      .voice(.transcript(.init(utterance: 2, stableText: "take the first one", isFinal: true))))
    task.step = 2
    state.apply(.taskChanged(task))
    #expect(state.reply == nil)
    state.apply(.reply(task.id, Reply(text: "Done.")))
    task.state = .finished(summary: "Done.")
    state.apply(.taskChanged(task))
    #expect(state.reply?.text == "Done.")
  }

  @Test func mutingSilencesTheOrb() {
    state.apply(.voice(.listening(true)))
    state.apply(.voice(.level(0.8)))
    #expect(state.micLevel == 0.8)
    state.apply(.voice(.muted(true)))
    state.apply(.voice(.level(0.9)))
    #expect(state.micLevel == 0 && state.phase == .idle)
  }
}
