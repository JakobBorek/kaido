import Foundation
import WingsuitCore

/// Reaches the user in the bar and on their phone at the same time. Whichever they answer first counts.
public struct Owner: OwnerLine {
  private let phone: any PhoneTalking
  private let events: AgentEventBus
  private let reviews: any ReviewPresenting
  /// Says it in the bar, or keeps it until they're back.
  private let show: @MainActor @Sendable (String) -> Void
  /// Whether somebody could see a card. Not while the Mac is locked or asleep.
  private let isHere: @MainActor @Sendable () -> Bool

  public init(
    phone: any PhoneTalking, events: AgentEventBus, reviews: any ReviewPresenting,
    isHere: @escaping @MainActor @Sendable () -> Bool = { true },
    show: @escaping @MainActor @Sendable (String) -> Void
  ) {
    (self.phone, self.events, self.reviews) = (phone, events, reviews)
    (self.isHere, self.show) = (isHere, show)
  }

  public func tell(_ news: OwnerNews) async {
    await show(news.text)
    await phone.tell(news)
  }

  public func ask(_ question: OwnerQuestion) async -> String? {
    let isYesOrNo = question.answers == ["Yes", "No"]
    let hasPhone = await phone.isConnected
    return await withTaskGroup(of: String?.self) { group in
      if hasPhone { group.addTask { await phone.ask(question) } }
      if isYesOrNo { group.addTask { await card(for: question) } }
      group.addTask {
        try? await Task.sleep(for: question.patience)
        return ""
      }
      // The first answer, or nothing once the patience is over. A phone that can't be reached hasn't answered.
      for await answer in group {
        guard let answer else { continue }
        group.cancelAll()
        return answer.isEmpty ? nil : answer
      }
      return nil
    }
  }

  /// The card in the bar. While the Mac is locked nobody sees it, so it waits until they're back, and that it had to close then is no "no": they may be
  /// looking at their phone.
  private func card(for question: OwnerQuestion) async -> String? {
    while !Task.isCancelled {
      guard await isHere() else {
        try? await Task.sleep(for: .milliseconds(500))
        continue
      }
      let review = ReviewSession(
        request: ReviewRequest(
          taskID: TaskID(), summary: question.text, kind: .permission,
          targetDescription: "Coding project", source: .rule("coding")))
      // Then "yes" said out loud counts, too, as for any other card.
      events.send(.reviewOpened(review))
      let outcome = await reviews.present(review)
      events.send(.reviewClosed(review.id, isApproved: outcome.isApproved))
      if outcome.isApproved { return "Yes" }
      if case .cancelled(.taskStopped) = outcome {
        if Task.isCancelled { return nil }
        guard await isHere() else { continue }
      }
      return "No"
    }
    return nil
  }
}
