import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import ClaudeProvider

@Suite(.timeLimit(.minutes(1))) struct SmallModelTests {
  private static let screen = """
    display: 1 of 1, picture 1232x800
    since your last reply:
    - it is Friday, 25 December 2026 at 15:21 GMT+1
    elements (x,y is the centre):
    app: Practice · window: "Kaido Practice"
    e1 Window "Kaido Practice" 616,347 668x507 focused
    e2 Group 616,360 668x481
    e3 StaticText "Workspace" 332,141 74x17
    e5 Button "Mail" 566,149 40x20
    e6 Button "Shop" 614,149 45x20
    e36 TextField placeholder "Name" 591,251 222x20
    e38 CheckBox "Enabled" ="off" 508,281 57x13
    e54 Button 295,107 13x13
    """
  private static let picture = EncodedImage.fake("screen", PixelSize(width: 1232, height: 800))

  private func request(_ conversation: Conversation) -> ModelRequest {
    ModelRequest(
      taskID: TaskID(), turn: 1, system: SystemPrompt(base: "", customInstructions: "Be kind."),
      tools: ToolCatalog.all, conversation: conversation)
  }

  @Test func itGetsNamesInPlaceOfPicturesAndOnlyWhatItNeeds() throws {
    var talk = Conversation()
    talk.append(
      UserTurn(content: [
        .context(Self.screen), .image(Self.picture, note: nil), .instruction("Go to the shop"),
      ]))
    let body = SmallModel.body(request(talk), model: "holo")
    let text = String(decoding: body.serialized(), as: UTF8.self)
    #expect(text.count < 6500, "\(text.count) characters take a second or two to read")
    #expect(!text.contains("image_url") && text.contains("Be kind."))
    let user = try #require(body["messages"]?[1]?["content"]?.stringValue)
    #expect(
      user == """
        On the screen, app: Practice · window: "Kaido Practice"
        e3 text "Workspace"
        e5 Button "Mail"
        e6 Button "Shop"
        e36 TextField placeholder "Name"
        e38 CheckBox "Enabled" ="off"

        To know:
        it is Friday, 25 December 2026 at 15:21 GMT+1

        Request: Go to the shop
        """)
    // What the loop knows how to do, and nothing else.
    let known = Set(ToolCatalog.all.map(\.name)).union([
      "type", "key", "scroll", "screenshot", "left_click",
    ])
    let offered = SmallModel.tools.compactMap { $0["function"]?["name"]?.stringValue }
    #expect(Set(offered).isSubset(of: known) && offered.contains("task_done"))
  }

  /// However long it takes, it's one page: the newest screen, the request, and what's done, in names that mean something later.
  @Test func itIsRemindedOfWhatIsDone() throws {
    var talk = Conversation()
    talk.append(UserTurn(content: [.context(Self.screen), .instruction("Go to the shop twice")]))
    func turn(_ calls: [ToolCall]) -> AssistantTurn {
      AssistantTurn(
        providerID: ChatMessages.providerID, model: "holo", rawContent: Data("{}".utf8), text: "",
        toolCalls: calls, stopReason: .toolUse)
    }
    talk.append(turn([ToolCall(id: "c1", action: .axPress("e6"))]))
    talk.append(
      UserTurn(
        results: [ToolResult(callID: "c1", toolset: nil, result: .text("Pressed Shop"))],
        content: [.context(Self.screen)]))
    talk.append(
      turn([ToolCall(id: "c2", action: .axPress("e6")), ToolCall(id: "c3", action: .axPress("e5"))])
    )
    talk.append(
      UserTurn(
        results: [
          ToolResult(callID: "c2", toolset: nil, result: .text("Pressed Shop")),
          ToolResult(callID: "c3", toolset: nil, result: .failure("It's gone.")),
        ],
        content: [
          .context(Self.screen.replacing("Workspace", with: "Cart")), .instruction("And hurry"),
        ]))
    let messages = SmallModel.messages(for: request(talk))
    #expect(messages.compactMap { $0["role"]?.stringValue } == ["system", "user"])
    let page = try #require(messages[1]["content"]?.stringValue)
    #expect(page.contains("Cart") && !page.contains("Workspace"))
    #expect(
      page.contains(
        """
        Request: Go to the shop twice
        Then the user said: And hurry

        Done so far:
        1. clicked "Shop", 2 times in all
        2. tried this, but it did not work: clicked "Mail". It's gone.
        """))
    #expect(page.contains("call task_done now"))
  }

  /// A game or a drawing has no names. Then it has to look.
  @Test func withoutNamesItSeesThePicture() throws {
    var talk = Conversation()
    talk.append(
      UserTurn(content: [
        .context("elements (x,y is the centre):\napp: Game"), .image(Self.picture, note: nil),
        .instruction("Jump"),
      ]))
    let parts = try #require(SmallModel.messages(for: request(talk))[1]["content"]?.arrayValue)
    #expect(parts.contains { $0["type"] == "image_url" })
  }

  @Test func itPointsFromZeroToAThousand() throws {
    let size = PixelSize(width: 1200, height: 800)
    var reader = SmallModel.Reader(picture: size, screen: .init())
    let click = reader.read(
      ToolCall(
        id: "a", toolset: "computer", name: "left_click", inputText: #"{"coordinate":[500,250]}"#))
    #expect(try JSONValue(parsing: Data(click.inputText.utf8))["coordinate"] == [600, 200])
    let scroll = reader.read(
      ToolCall(
        id: "a", toolset: "computer", name: "scroll", inputText: #"{"scroll_direction":"down"}"#))
    guard case .success = scroll.action else { return #expect(Bool(false), "\(scroll.action)") }
  }

  @Test(arguments: [
    (#"{"element_id":"Shop"}"#, "ax_press", "ax_press", "e6"),
    (#"{"element":"Mail","element_id":"e5"}"#, "ax_press", "ax_press", "e5"),
    (#"{"element":"Button \"Mail\"","element_id":"e5"}"#, "ax_press", "ax_press", "e5"),
    // The name counts more than the number.
    (#"{"element":"Shop","element_id":"e5"}"#, "ax_press", "ax_press", "e6"),
    (#"{"element":"Enabled","element_id":"e38","text":"on"}"#, "ax_set_value", "ax_press", "e38"),
    (
      #"{"element":"name","element_id":"e99","text":"Anna"}"#, "ax_set_value", "ax_set_value", "e36"
    ),
  ])
  func whatItMeansIsPutRight(_ input: String, _ name: String, _ meant: String, _ id: String) throws
  {
    var reader = SmallModel.Reader(picture: nil, screen: SmallModel.Screen(Self.screen))
    let call = reader.read(ToolCall(id: "a", toolset: nil, name: name, inputText: input))
    #expect(call.name == meant)
    #expect(try JSONValue(parsing: Data(call.inputText.utf8))["element_id"]?.stringValue == id)
    #expect(throws: Never.self) { try call.action.get() }
  }

  /// It picked the caption in place of the menu beside it, and said that it was done.
  @Test func theControlIsMeantAndNotItsCaption() throws {
    let screen = SmallModel.Screen(
      """
      elements (x,y is the centre):
      app: Practice
      e42 StaticText "Priority" 1,1 1x1
      e43 PopUpButton "Priority" ="Normal" 1,1 1x1
      e44 StaticText "Total" 1,1 1x1
      """)
    #expect(screen.meant(id: "e42", name: "Priority")?.id == "e43")
    #expect(screen.meant(id: "e43", name: "Priority")?.id == "e43")
    #expect(screen.meant(id: "e44", name: "Total")?.id == "e44", "there's nothing else")
  }

  /// "High" once went into the line for the address, and was reported as done.
  @Test func nothingIsWrittenWhereItDoesNotBelong() throws {
    let mail = SmallModel.Screen(
      """
      elements (x,y is the centre):
      app: Practice
      e4 Button "Controls" 1,1 1x1
      e60 TextField ="anna@example.invalid" 1,1 1x1
      e62 TextArea "Message" 1,1 1x1
      """)
    var reader = SmallModel.Reader(picture: nil, screen: mail)
    func ask(_ name: String, _ input: String) -> ToolCall {
      reader.read(
        ToolCall(id: "a", toolset: name == "type" ? "computer" : nil, name: name, inputText: input))
    }
    let wrong = ask("ax_set_value", #"{"element":"Priority","element_id":"e62","text":"High"}"#)
    guard case .failure(let error) = wrong.action else { return #expect(Bool(false)) }
    #expect(error.modelMessage.contains("Priority is not on this screen"))
    guard case .failure = ask("type", #"{"text":"I'm late"}"#).action else {
      return #expect(Bool(false), "nobody said which field")
    }
    // Clicked into the field first, it's clear.
    _ = ask("ax_press", #"{"element":"Message","element_id":"e62"}"#)
    #expect(throws: Never.self) { try ask("type", #"{"text":"I'm late"}"#).action.get() }
    // A field without a name of its own is known by its number.
    #expect(throws: Never.self) {
      try ask("ax_set_value", #"{"element":"To","element_id":"e60","text":"x"}"#).action.get()
    }
  }

  /// From the first word to the last over a real connection, with the address and the password known only once it's loaded.
  @Test func itAsksTheServerOnThisMac() async throws {
    let words =
      [
        #"{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","type":"function","function":{"name":"left_click","arguments":"{\"coordinate\":[1000,1000]}"}}]}}]}"#,
        #"{"choices":[{"delta":{},"finish_reason":"tool_calls"}]}"#,
      ].map { "data: \($0)\n\n" }.joined() + "data: [DONE]\n\n"
    let server = try LoopbackServer { _ in
      [
        .send(
          Array(
            "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\n\(words)"
              .utf8)),
        .close,
      ]
    }
    let port = server.port
    let provider = ChatModelProvider(onThisMac: "holo", name: "Holo 3.1 4B") {
      (URL(string: "http://127.0.0.1:\(port)/v1")!, "secret")
    }
    #expect(provider.descriptor.engine == .local && !provider.descriptor.isMetered)
    var talk = Conversation()
    talk.append(UserTurn(content: [.image(Self.picture, note: nil), .instruction("Click there")]))
    var calls: [ToolCall] = []
    for try await event in provider.stream(request(talk)) {
      if case .toolCall(let call) = event { calls.append(call) }
    }
    #expect(
      calls.first.map { $0.inputText.contains("1232") && $0.inputText.contains("800") } == true)
    #expect(server.requests.first?.headers["authorization"] == "Bearer secret")
  }
}
