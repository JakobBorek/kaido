import Foundation
import Testing
import WingsuitCore

@testable import LocalProvider

@Suite struct ActionReaderTests {
  private static let picture = PixelSize(width: 1280, height: 800)

  private func events(
    _ text: String, tools: Set<String> = [], position: (x: Double, y: Double)? = nil
  ) -> [ReaderEvent] {
    var reader = GUIOwlReader(picture: Self.picture, tools: tools, position: position)
    return reader.read(text) + reader.finish()
  }

  /// The one action a reply holds, after the same checks every model's calls go through.
  private func action(
    _ arguments: String, position: (x: Double, y: Double)? = nil
  ) throws -> AgentAction? {
    let reply = #"<tool_call>{"name": "computer_use", "arguments": \#(arguments)}</tool_call>"#
    let found = events(reply, position: position)
    guard found.count == 1, case .call(let toolset, let name, let input) = found[0] else {
      return nil
    }
    return try ToolCodec.decode(toolset: toolset, name: name, input: input)
  }

  @Test func readsTheFormatOfTheCookbook() {
    let reply = """
      Action: Click the Save button.
      <tool_call>
      {"name": "computer_use", "arguments": {"action": "left_click", "coordinate": [500, 250]}}
      </tool_call>
      """
    let expected: [ReaderEvent] = [
      .note("Click the Save button."),
      .call(
        toolset: "computer", name: "left_click", input: .object(["coordinate": [640.0, 200.0]])),
    ]
    #expect(events(reply) == expected)
    // It arrives in pieces of any size.
    for size in [1, 2, 3, 7, 40] {
      var reader = GUIOwlReader(picture: Self.picture)
      var all: [ReaderEvent] = []
      var rest = Substring(reply)
      while !rest.isEmpty {
        all += reader.read(String(rest.prefix(size)))
        rest = rest.dropFirst(size)
      }
      #expect(all + reader.finish() == expected, "pieces of \(size)")
    }
  }

  @Test func understandsEveryAction() throws {
    let corner = ImagePoint(x: 640, y: 200)
    let at = #""coordinate": [500, 250]"#
    #expect(
      try action(#"{"action": "right_click", \#(at)}"#)
        == .computer(
          .rightClick(at: corner, modifiers: [])))
    #expect(
      try action(#"{"action": "computer_double_click", \#(at)}"#)
        == .computer(
          .doubleClick(at: corner, modifiers: [])))
    #expect(
      try action(#"{"action": "triple_click", \#(at)}"#)
        == .computer(
          .tripleClick(at: corner, modifiers: [])))
    #expect(try action(#"{"action": "mouse_move", \#(at)}"#) == .computer(.mouseMove(to: corner)))
    #expect(
      try action(#"{"action": "left_click_drag", \#(at)}"#, position: (10, 20))
        == .computer(
          .leftClickDrag(from: ImagePoint(x: 10, y: 20), to: corner, modifiers: [])))
    #expect(
      try action(#"{"action": "scroll", "pixels": -5, \#(at)}"#)
        == .computer(
          .scroll(direction: .down, amount: 5, at: corner, modifiers: [])))
    #expect(
      try action(#"{"action": "scroll", "pixels": 300}"#)
        == .computer(
          .scroll(direction: .up, amount: 3, at: nil, modifiers: [])))
    #expect(
      try action(#"{"action": "type", "text": "Hi \"Ann\"\n"}"#)
        == .computer(
          .type(text: "Hi \"Ann\"\n")))
    #expect(
      try action(#"{"action": "key", "keys": ["cmd", "s"]}"#)
        == .computer(
          .key(chord: "cmd+s", count: 1)))
    #expect(try action(#"{"action": "wait", "time": 3}"#) == .computer(.wait(.seconds(3))))
    #expect(
      try action(#"{"action": "interact", "text": "Please sign in."}"#)
        == .askUser(question: "Please sign in."))
    #expect(
      try action(#"{"action": "answer", "text": "It's 42."}"#) == .taskDone(summary: "It's 42."))
    #expect(
      try action(#"{"action": "terminate", "status": "success"}"#) == .taskDone(summary: "Done."))
    #expect(
      try action(#"{"action": "terminate", "status": "failure"}"#)
        == .taskDone(summary: "I couldn't finish this on my own."))
  }

  @Test(arguments: [
    #"{"action": "left_click"}"#, #"{"action": "left_click", "coordinate": [500]}"#,
    #"{"action": "left_click", "coordinate": [1200, 10]}"#,
    #"{"action": "left_click", "coordinate": [-5, 10]}"#,
    #"{"action": "left_click", "coordinate": ["a", "b"]}"#,
    #"{"action": "left_click_drag", "coordinate": [5, 5]}"#,
    #"{"action": "scroll"}"#, #"{"action": "scroll", "pixels": 0}"#, #"{"action": "type"}"#,
    #"{"action": "key", "keys": []}"#, #"{"action": "key", "keys": ["nonsense"]}"#,
    #"{"action": "answer"}"#, #"{"action": "format_disk"}"#, #"{"text": "x"}"#, "{}",
  ])
  func neverGuesses(_ arguments: String) throws {
    #expect(try action(arguments) == nil)
  }

  @Test func forgivesSmallMistakes() throws {
    let call =
      #"{"name": "computer_use", "arguments": {"action": "left_click", "coordinate": [500, 250]"#
    let click = ReaderEvent.call(
      toolset: "computer", name: "left_click", input: .object(["coordinate": [640.0, 200.0]]))
    for reply in [
      "<tool_call>\(call)}}", "<tool_call>\(call)}", "<tool_call>\(call),}}</tool_call>",
      "```json\n\(call)}}\n```", "<tool_call>\n\(call)}}\n</tool_call> and more",
      #"<tool_call>{"name": "computer_use", "arguments": {"action": "Left Click", "coordinate": "[500, 250]"}}</tool_call>"#,
      #"<tool_call>{"name": "computer_use", "arguments": {"action": "click", "coordinate": [490, 240, 510, 260]}}</tool_call>"#,
    ] {
      #expect(events(reply).contains(click), "\(reply)")
    }
    // Text that breaks off could mean anything.
    let cut = #"<tool_call>{"name": "computer_use", "arguments": {"action": "type", "text": "rm -r"#
    guard case .unreadable? = events(cut).last else {
      Issue.record("ran half a text")
      return
    }
  }

  @Test func onlyOfferedToolsCount() {
    let call =
      #"<tool_call>{"name": "open_app", "arguments": {"name_or_bundle_id": "Notes"}}</tool_call>"#
    #expect(
      events(call, tools: ["open_app"]) == [
        .call(
          toolset: nil, name: "open_app", input: .object(["name_or_bundle_id": "Notes"]))
      ])
    guard case .unreadable? = events(call).first else {
      Issue.record("took a tool that wasn't offered")
      return
    }
  }

  @Test func nothingItReadsCanCrash() {
    let seed = """
      Action: Click it.
      <tool_call>{"name": "computer_use", "arguments": {"action": "left_click", "coordinate": [500, 250]}}</tool_call>
      """
    var state: UInt64 = 7
    func random(_ limit: Int) -> Int {
      state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      return Int(state >> 33) % limit
    }
    for _ in 0..<4000 {
      var text = Array(seed)
      for _ in 0...random(6) {
        guard !text.isEmpty else { break }
        let index = random(text.count)
        switch random(3) {
        case 0: text.remove(at: index)
        case 1: text.insert(Array("{}[]\"\\<>,0a\n")[random(12)], at: index)
        default: text = Array(text.prefix(index))
        }
      }
      for case .call(_, let name, let input) in events(String(text)) {
        guard name == "left_click" else { continue }
        let point = input.objectValue?["coordinate"]?.arrayValue?.compactMap(\.doubleValue) ?? []
        #expect(
          point.count == 2 && point[0] < 1280 && point[1] < 800 && point.allSatisfy { $0 >= 0 })
      }
    }
  }
}
