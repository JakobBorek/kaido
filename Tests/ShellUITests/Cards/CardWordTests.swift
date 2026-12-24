import Foundation
import Testing
import WingsuitCore

@testable import ShellUI

@MainActor
@Suite struct CardWordTests {
  private func request(
    _ kind: ReviewActionKind, _ summary: String, in bundle: String?, target: String = "Send"
  ) -> ReviewRequest {
    ReviewRequest(
      taskID: TaskID(), summary: summary, kind: kind, targetDescription: target,
      app: bundle.map { AppInfo(bundleID: $0, name: "App") }, source: .model)
  }

  @Test(arguments: [
    ("Send the itinerary to Anna", "com.apple.mail", "Send email"),
    ("Send the itinerary to Anna", "com.microsoft.Outlook", "Send email"),
    ("Send “see you” to Anna", "com.apple.MobileSMS", "Send message"),
    ("Send Anna's mail address to Tom", "net.whatsapp.WhatsApp", "Send message"),
    ("Send the email to Anna", "com.apple.Safari", "Send email"),
    ("Die E-Mail an Anna senden", "com.google.Chrome", "Send email"),
    ("Send the message to Anna", "com.apple.Safari", "Send message"),
  ])
  func aCardSaysWhatIsSent(_ summary: String, _ bundle: String, _ title: String) {
    let request = request(.send, summary, in: bundle)
    #expect(request.title == title)
    #expect((request.symbol == "envelope") == (title == "Send email"))
  }

  @Test func onlySendingCanBeAnEmail() {
    #expect(request(.delete, "Delete the email", in: "com.apple.mail").title == "Delete")
    #expect(request(.send, "Send it", in: nil).title == "Send message")
  }

  @Test func droppedFilesBecomeWords() {
    let one = URL(filePath: "/Users/a/My report.pdf")
    #expect(
      DroppedFiles.words(for: [one], isAnswer: true) == "Use this file: /Users/a/My report.pdf")
    #expect(
      DroppedFiles.words(for: [one, URL(filePath: "/b.pdf")], isAnswer: false)
        == "I'm giving you these files: /Users/a/My report.pdf, /b.pdf")
    #expect(DroppedFiles.words(for: [URL(string: "https://example.com")!], isAnswer: true) == nil)
  }

  @Test func theBudgetBarWarnsBeforeTheLimit() {
    #expect(BudgetBar.color(at: 10) == DesignTokens.Palette.skySignal)
    #expect(BudgetBar.color(at: 50) == DesignTokens.Palette.reviewAmber)
    #expect(BudgetBar.color(at: 100) == DesignTokens.Palette.markerRed)
  }
}
