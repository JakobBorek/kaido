import AppKit
import SwiftUI
import Testing
@_spi(Testing) import WingsuitCore
import WingsuitMocks
@testable import ShellUI

@MainActor
struct ReviewTests {
  private let time = Locked(MonotonicTime(nanoseconds: 0))

  private func make(_ title: String = "Send the note") -> ReviewSession {
    let request = ReviewRequest(
      taskID: TaskID(), summary: title, kind: .send,
      targetDescription: "Send", source: .model)
    return ReviewSession(request: request, now: { [time] in time.value })
  }

  private func advance(_ duration: Duration) {
    time.update { $0 = $0 + duration }
  }

  private func gate() -> ReviewInteraction {
    ReviewInteraction { [time] in Double(time.value.nanoseconds) / 1e9 }
  }

  @Test func aQueuedCardAndAReopenedCardEachGetAMoment() {
    let first = make()
    let second = make()
    let interaction = gate()
    interaction.show(first)
    advance(ReviewSession.minimumWait - .milliseconds(1))
    #expect(!interaction.ready(first))
    advance(.milliseconds(1))
    #expect(interaction.ready(first))
    #expect(!interaction.ready(second))
    first.cancel(.cancelButton)
    interaction.show(second)
    interaction.hide(first.id)
    #expect(interaction.progress(second) == 0)
    advance(ReviewSession.minimumWait - .milliseconds(100))
    interaction.hide(second.id)
    advance(.seconds(20))
    #expect(!interaction.ready(second))
    interaction.show(second)
    #expect(!interaction.ready(second))
    advance(.seconds(3))
    #expect(interaction.ready(second))
    second.cancel(.targetChanged)
    #expect(!interaction.ready(second))
  }

  @Test func presenterSharesAnOrderedQueueWithEvents() async {
    let state = ShellState()
    let presenter = ReviewPresenter(state: state) { state.isVisible = true }
    let one = make()
    let two = make()
    state.apply(.reviewOpened(one))
    let first = Task { await presenter.present(one) }
    let second = Task { await presenter.present(two) }
    for _ in 0..<100 where state.reviews.count != 2 || !state.isVisible { await Task.yield() }
    #expect(state.isVisible)
    #expect(state.reviews.map(\.id) == [one.id, two.id])
    second.cancel()
    #expect(await !second.value.isApproved)
    #expect(state.reviews.map(\.id) == [one.id])
    one.cancel(.cancelButton)
    #expect(await !first.value.isApproved)
    state.apply(.reviewOpened(one))
    #expect(state.reviews.isEmpty)
  }

  @Test func manufacturedReturnAndAnAccessibilityPressCannotApprove() throws {
    _ = NSApplication.shared
    let session = make()
    let interaction = gate()
    interaction.show(session)
    advance(.seconds(4))
    #expect(interaction.ready(session))
    for tagged in [true, false] {
      let cg = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 36, keyDown: true))
      if tagged { cg.setIntegerValueField(.eventSourceUserData, value: SyntheticEvent.tag) }
      let event = try #require(NSEvent(cgEvent: cg))
      #expect(interaction.handle(event, session: session))
      #expect(session.outcomeIfResolved == nil)
    }
    interaction.click(session)
    #expect(session.outcomeIfResolved == nil)
    let esc = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: true))
    let event = try #require(NSEvent(cgEvent: esc))
    #expect(interaction.handle(event, session: session))
    #expect(session.outcomeIfResolved?.isApproved == false)
  }

  @Test func aReceiptCanOnlyBeUsedOnce() throws {
    let session = make()
    #expect(throws: ReviewError.self) { try session.approve(via: .returnKey) }
    advance(.seconds(3))
    try session.approve(via: .approveButton)
    #expect(throws: ReviewError.alreadyResolved) { try session.approve(via: .returnKey) }
    guard case .approved(let receipt)? = session.outcomeIfResolved else {
      Issue.record("No receipt")
      return
    }
    try receipt.redeem(for: session.request)
    #expect(throws: ReviewError.receiptInvalid) { try receipt.redeem(for: session.request) }
  }

  @Test func hostileSummaryIsLiteralAndLongTextFits() {
    _ = NSApplication.shared
    let title = "[link](file:///tmp/x)\u{202e}pay"
    #expect(ReviewCard.literal(title) == "[link](file:///tmp/x)⟨U+202E⟩pay")
    let state = ShellState()
    state.apply(.reviewOpened(make(String(repeating: title, count: 100))))
    let view = NSHostingView(rootView: CardStack(state: state, actions: ShellActions()))
    #expect(view.fittingSize.width == 420)
    #expect(view.fittingSize.height > 100 && view.fittingSize.height < 410)
  }
}
