import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import ClaudeProvider

/// The model that was trained for this app: what it's asked, and how its lines are read.
@Suite(.timeLimit(.minutes(1))) struct ShortLinesTests {
  private static let screen = """
    display: 1 of 1, picture 1232x800
    since your last reply:
    - it is Friday, 25 December 2026 at 15:21 GMT+1
    elements (x,y is the centre):
    app: Practice · window: "Kaido Practice"
    e3 StaticText "Workspace" 332,141 74x17
    e5 Button "Mail" 566,149 40x20
    e6 Button "Shop" 614,149 45x20
    e60 TextField ="anna@example.invalid" 591,251 222x20
    e62 TextArea "Message" 591,300 222x90
    e64 Button "Send" 591,400 40x20
    """
  private static let picture = EncodedImage.fake("screen", PixelSize(width: 1232, height: 800))

  private func request(_ conversation: Conversation, wishes: String = "") -> ModelRequest {
    ModelRequest(
      taskID: TaskID(), turn: 1, system: SystemPrompt(base: "", customInstructions: wishes),
      tools: ToolCatalog.all, conversation: conversation)
  }

  private func asked(_ screen: String = Self.screen) -> Conversation {
    var talk = Conversation()
    talk.append(
      UserTurn(content: [
        .context(screen), .image(Self.picture, note: nil), .instruction("Write to Anna: I'm late"),
      ]))
    return talk
  }

  /// The training pages look like this. Another line or word, and the model reads something it has never seen.
  @Test func itsPageIsTheOneItWasTrainedOn() throws {
    let request = request(asked())
    #expect(SmallModel.form(for: request, isTrained: true) == .short)
    #expect(SmallModel.form(for: request, isTrained: false) == .full)
    let body = SmallModel.body(request, model: "holo", form: .short, isTrained: true)
    #expect(body["tools"] == nil && body["lora"] == nil)
    #expect(body["messages"]?[0]?["content"]?.stringValue == "Kaido")
    #expect(
      body["messages"]?[1]?["content"]?.stringValue == """
        On the screen, app: Practice · window: "Kaido Practice"
        e3 text "Workspace"
        e5 Button "Mail"
        e6 Button "Shop"
        e60 TextField ="anna@example.invalid"
        e62 TextArea "Message"
        e64 Button "Send"

        To know:
        it is Friday, 25 December 2026 at 15:21 GMT+1

        Request: Write to Anna: I'm late
        """)
    let source = try String(
      contentsOf: URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "research/tune/make_examples.py"), encoding: .utf8)
    #expect(source.contains("SYSTEM = \"\(ShortLines.system)\""))
    #expect(source.contains(#"head = f'On the screen, app: {s.name} · window: "{title}"'"#))
  }

  @Test func whatTheUserAlwaysWantsGoesAlong() {
    let body = SmallModel.body(
      request(asked(), wishes: "End every message with Jo."), model: "holo", form: .short)
    #expect(
      body["messages"]?[0]?["content"]?.stringValue
        == "Kaido\n\nWhat the user always wants, where it fits:\nEnd every message with Jo.")
  }

  /// Without names it looks at the picture, which it hasn't been trained for.
  @Test func withAPictureItsAskedLikeAnyOther() {
    let request = request(asked("elements (x,y is the centre):\napp: Chess"))
    #expect(SmallModel.form(for: request, isTrained: true) == .full)
    let body = SmallModel.body(request, model: "holo", form: .full, isTrained: true)
    #expect(body["tools"] != nil)
    #expect(body["lora"]?[0]?["scale"]?.doubleValue == 0, "what it learned is left out")
    #expect(SmallModel.body(request, model: "holo", form: .full)["lora"] == nil)
  }

  @Test(arguments: [
    (#"press "Mail" e5"#, "ax_press", #"{"element":"Mail","element_id":"e5"}"#),
    (
      #"set "Message" e62 I'm late.\nJo"#, "ax_set_value",
      #"{"element":"Message","element_id":"e62","text":"I'm late.\nJo"}"#
    ),
    (#"set "Message" e62"#, "ax_set_value", #"{"element":"Message","element_id":"e62","text":""}"#),
    (
      #"press "Say \"hi\", 14:05" e7"#, "ax_press",
      #"{"element":"Say \"hi\", 14:05","element_id":"e7"}"#
    ),
    ("open Visual Studio Code", "open_app", #"{"name_or_bundle_id":"Visual Studio Code"}"#),
    ("web https://example.com/?q=a+b", "open_url", #"{"url":"https://example.com/?q=a+b"}"#),
    ("key super+c", "key", #"{"text":"super+c"}"#),
    ("type hello you", "type", #"{"text":"hello you"}"#),
    ("scroll down", "scroll", #"{"scroll_direction":"down"}"#),
    ("ask Which one?", "ask_user", #"{"question":"Which one?"}"#),
    ("done It's sent.", "task_done", #"{"summary":"It's sent."}"#), ("look", "screenshot", "{}"),
  ])
  func aLineIsACall(_ line: String, _ name: String, _ input: String) throws {
    let call = try #require(ShortLines.call(line))
    #expect(call.name == name)
    #expect(JSONValue.object(call.input) == (try JSONValue(parsing: input)))
  }

  @Test(arguments: [
    "", "Sure, I'll do that.", "press Mail e5", "scroll sideways", "done", "look here",
  ])
  func otherWordsAreNone(_ line: String) { #expect(ShortLines.call(line) == nil) }

  /// Over a real connection, in pieces that don't care where a line ends. The first call is out before the second is written.
  @Test func theLinesArriveAsCalls() async throws {
    let pieces = [
      #"set \"Mess"#, #"age\" e62 I'm la"#, #"te.\npress \"Se"#,
      #"nd\" e64\npress \"Priority\" e9"#,
    ]
    let words =
      pieces.map { #"{"choices":[{"delta":{"content":"\#($0)"}}]}"# }
      + [#"{"choices":[{"delta":{},"finish_reason":"stop"}]}"#]
    let stream = words.map { "data: \($0)\n\n" }.joined() + "data: [DONE]\n\n"
    let server = try LoopbackServer { _ in
      [
        .send(
          Array(
            "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\n\(stream)"
              .utf8)),
        .close,
      ]
    }
    let port = server.port
    let provider = ChatModelProvider(onThisMac: "holo", name: "Holo", isTrained: true) {
      (URL(string: "http://127.0.0.1:\(port)/v1")!, "secret")
    }
    var calls: [ToolCall] = []
    var turn: AssistantTurn?
    for try await event in provider.stream(request(asked())) {
      switch event {
      case .toolCall(let call): calls.append(call)
      case .text(let text): Issue.record("\(text) isn't for the user")
      case .finished(let last): turn = last
      default: break
      }
    }
    #expect(calls.map(\.name) == ["ax_set_value", "ax_press", "ax_press"])
    #expect(try JSONValue(parsing: calls[0].inputText)["text"]?.stringValue == "I'm late.")
    #expect(try JSONValue(parsing: calls[1].inputText)["element_id"]?.stringValue == "e64")
    // The check behind it is the same as for every small model: there's no such thing on this screen.
    #expect(throws: ToolInputError.self) { try calls[2].action.get() }
    #expect(turn?.toolCalls.count == 3 && turn?.stopReason == .toolUse)
  }

  @Test func aCallIsReadyWithItsLine() {
    var lines = ShortLines()
    func calls(_ content: String, over: Bool = false) -> [String] {
      var choice: [String: JSONValue] = ["delta": .object(["content": .string(content)])]
      if over { choice["finish_reason"] = "stop" }
      let chunk = lines.translate(.object(["choices": .array([.object(choice)])]))
      return (chunk["choices"]?[0]?["delta"]?["tool_calls"]?.arrayValue ?? []).compactMap {
        $0["function"]?["name"]?.stringValue
      }
    }
    #expect(calls("press \"Mail\" e5").isEmpty)
    #expect(calls("\npre") == ["ax_press"])
    #expect(calls("ss \"Shop\" e6") == [])
    #expect(calls("", over: true) == ["ax_press"], "the last line needs no end")
    #expect(calls("", over: true).isEmpty)
  }
}
