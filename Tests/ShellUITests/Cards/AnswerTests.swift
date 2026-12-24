import AppKit
import SwiftUI
import Testing
import WingsuitCore
@testable import ShellUI

@Suite struct AnswerTests {
  @Test func incompleteCodeIsLiteralAndTablesKeepBlankCells() {
    let source = """
      # Steps
      - [x] One
      - [ ] Two
      > Caution
      1. Start
      | Value | Note |
      |:--- | ---:|
      | 10 | |
      ~~~swift
      [link](file:///tmp)
        let x = 1
      """
    #expect(
      AnswerMarkdown.blocks(source) == [
        .heading("Steps", 1), .task("One", true), .task("Two", false), .quote("Caution"),
        .item("Start", "1."), .table([["Value", "Note"], ["10", ""]]),
        .code("[link](file:///tmp)\n  let x = 1"),
      ])
  }

  @Test func onlyWebAddressesSurviveMarkdown() {
    let text =
      "[file](file:///tmp/a) [help](https://example.com/help) [run](javascript:alert) [mail](mailto:a@example.com) [login](https://name:password@example.com)"
    let value = AnswerMarkdown.inline(text)
    #expect(value.runs.compactMap { $0.link?.absoluteString } == ["https://example.com/help"])
    #expect(String(value.characters).contains("file"))
    #expect(AnswerMarkdown.inline("[open](custom:run)").runs.allSatisfy { $0.link == nil })
    #expect(AnswerMarkdown.blocks("| a | b |\nnot a separator").count == 2)
  }

  /// The pill hugs a short answer and grows with a long one, up to half the screen.
  @Test @MainActor func thePillGrowsWithTheText() {
    _ = NSApplication.shared
    func size(_ text: String) -> CGSize {
      let model = BarModel(state: ShellState(), actions: ShellActions())
      let renderer = ImageRenderer(content: SpeechPill(model: model, text: text))
      // With plenty of room around it, as on the screen: it must not fill it.
      renderer.proposedSize = ProposedViewSize(width: 400, height: 900)
      return renderer.nsImage?.size ?? .zero
    }
    let short = size("Hi!")
    let medium = size(String(repeating: "A few more words. ", count: 14))
    let long = size(String(repeating: "A long answer to read.\n", count: 200))
    #expect(short.height < 45 && medium.height > 1.8 * short.height && long.height > medium.height)
    #expect(long.height <= (NSScreen.main?.visibleFrame.height ?? 800) * 0.45 + 40)
  }
}
