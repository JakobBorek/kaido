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

  @Test func mutingSilencesTheOrb() {
    state.apply(.voice(.listening(true)))
    state.apply(.voice(.level(0.8)))
    #expect(state.micLevel == 0.8)
    state.apply(.voice(.muted(true)))
    state.apply(.voice(.level(0.9)))
    #expect(state.micLevel == 0 && state.phase == .idle)
  }
}
