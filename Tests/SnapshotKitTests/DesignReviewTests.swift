import AppKit
import SwiftUI
import Testing
import WingsuitCore

@testable import SnapshotKit

@MainActor @Suite struct DesignReviewTests {
  @Test func everyAnswerIsSavedAtOnce() throws {
    let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).md")
    defer { try? FileManager.default.removeItem(at: file) }
    let scenes = ["card-answer", "bar-listening"].map { id in GalleryScene(id: id) { Text("x") } }
    let reviewer = Reviewer(scenes, answers: file, isDark: false)
    #expect(Reviewer.title(of: "card-review-ready") == "Card review ready")
    reviewer.record(.init(isGood: true))
    #expect(
      try String(contentsOf: file, encoding: .utf8).contains("1 of 2 screens seen, 0 not good"))
    #expect(reviewer.index == 1 && !reviewer.isOver)
    reviewer.record(.init(isGood: false, comment: "Text too small"))
    #expect(reviewer.isOver)
    let report = try String(contentsOf: file, encoding: .utf8)
    #expect(report.contains("2 of 2 screens seen, 1 not good."))
    #expect(report.contains("- NOT GOOD `bar-listening`: Text too small"))
  }
}
