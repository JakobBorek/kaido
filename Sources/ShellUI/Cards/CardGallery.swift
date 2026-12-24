import SwiftUI
import WingsuitCore

enum CardGallery {
  static let scenes: [GalleryScene] = [
    scene("budget-banner") { $0.budgetNotice = BudgetNotice(percent: 30, kind: .banner) },
    scene("budget-half") {
      $0.budgetNotice = BudgetNotice(percent: 50, kind: .pauseAndAsk)
      $0.usage = UsageSnapshot(weekUSD: 10.04, weeklyBudgetUSD: 20)
    },
    scene("budget-full") { $0.budgetNotice = BudgetNotice(percent: 100, kind: .exhausted) },
    review(
      "card-review", .send, "Send the revised itinerary to Anna.", "Send", "Mail", "com.apple.mail"),
    review(
      "card-review-message", .send, "Send “See you at eight” to Anna.", "Send", "Messages",
      "com.apple.MobileSMS"),
    review(
      "card-review-ready", .delete, "Move 12 receipts to the Trash.", "Move to Trash", "Finder",
      "com.apple.finder", wait: .milliseconds(3500)),
    review(
      "card-review-long", .share,
      "Share the project folder with everyone on the guest list. Anyone with the link will be able to read the files, including the unpublished photos and the notes from Monday’s meeting.",
      "Share folder", "Finder", "com.apple.finder"),
  ]

  private static func scene(
    _ name: String, configure: @escaping @MainActor @Sendable (ShellState) -> Void
  ) -> GalleryScene {
    GalleryScene(id: "card-" + name, size: CGSize(width: 540, height: 400)) {
      let state = ShellState()
      state.isVisible = true
      configure(state)
      return CardStack(state: state, actions: ShellActions()).padding(8)
    }
  }

  private static func review(
    _ id: String, _ kind: ReviewActionKind, _ summary: String, _ target: String,
    _ app: String, _ bundle: String, wait: Duration = .milliseconds(1100)
  ) -> GalleryScene {
    GalleryScene(id: id, size: CGSize(width: 540, height: 400), settle: wait) {
      let state = ShellState()
      let session = ReviewSession(
        request: ReviewRequest(
          taskID: TaskID(), summary: summary,
          kind: kind, targetDescription: target, app: AppInfo(bundleID: bundle, name: app),
          source: .model))
      state.isVisible = true
      state.apply(.reviewOpened(session))
      return CardStack(state: state, actions: ShellActions()).padding(8)
    }
  }
}
