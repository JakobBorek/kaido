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
  private static var withoutNotes: String {
    String(screen[(screen.range(of: "elements (")!.lowerBound)...])
  }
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
    // It asked for another picture 57 times, with one in front of it.
    func tools(_ request: ModelRequest) -> [String] {
      (SmallModel.body(request, model: "m")["tools"]?.arrayValue ?? []).compactMap {
        $0["function"]?["name"]?.stringValue
      }
    }
    #expect(
      !tools(request(talk)).contains("screenshot") && tools(request(talk)).contains("left_click"))
    var names = Conversation()
    names.append(UserTurn(content: [.context(Self.screen), .instruction("Go to the shop")]))
    #expect(tools(request(names)).contains("screenshot"))
  }

  /// While the user is still talking, everything but their sentence can be read. That only helps if it's the beginning of the later page,
  /// letter by letter.
  @Test(arguments: [SmallModel.Form.short, .full]) func whatIsReadAheadIsTheBeginningOfThePage(
    _ form: SmallModel.Form
  ) throws {
    var before = Conversation()
    before.append(UserTurn(content: [.context(Self.withoutNotes)]))
    var after = Conversation()
    after.append(
      UserTurn(content: [
        .context("since your last reply:\n- it is Friday\n" + Self.withoutNotes),
        .instruction("Go to the shop"),
      ]))
    let ahead = try #require(
      SmallModel.beginning(request(before), model: "m", form: form)["messages"]?.arrayValue)
    let page = SmallModel.messages(for: request(after), form: form)
    #expect(ahead[0] == page[0], "the same rules")
    let begun = try #require(ahead[1]["content"]?.stringValue)
    let whole = try #require(page[1]["content"]?.stringValue)
    #expect(begun.contains("Mail") && whole.hasPrefix(begun))
    #expect(whole.dropFirst(begun.count).contains("Go to the shop"))
    // Nothing on the screen yet, so only the rules.
    let empty = SmallModel.beginning(request(Conversation()), model: "m", form: form)
    #expect(empty["messages"]?[1]?["content"] == "Ready?")
  }

  /// "Turn off Bluetooth", and it was off. Holo pressed it, and it was on.
  @Test(
    arguments: [
      ("turn off Bluetooth", "Bluetooth", false), ("Mach Bluetooth aus", "Bluetooth", false),
      ("switch Wi-Fi on and turn off True Tone", "True Tone", false),
      ("switch Wi-Fi on and turn off True Tone", "Wi-Fi", true),
      ("turn on Bluetooth and Wi-Fi", "Wi-Fi", true),
      ("Bluetooth und WLAN aus", "Bluetooth", false),
      (
        "mach Automatisch abgleichen aus und stell Helligkeit auf 80", "Automatisch abgleichen",
        false
      ),
      ("Automatisch abgleichen einschalten", "Automatisch abgleichen", true),
      ("turn on Do Not Disturb", "Do Not Disturb", true),
      ("press Bluetooth", "Bluetooth", nil), ("don't turn off Bluetooth", "Bluetooth", nil),
      ("is Bluetooth on or off?", "Bluetooth", nil), ("turn it off", "Bluetooth", nil),
      ("set brightness to 40", "Bluetooth", nil),
    ] as [(String, String, Bool?)])
  func whatASwitchShouldBe(_ wish: String, _ label: String, _ wanted: Bool?) {
    #expect(SmallModel.wantedState(of: label, in: [wish]) == wanted)
  }

  /// "Reply to David", and Elif's mail was open.
  @Test(
    arguments: [
      ("Reply to David that dinner is ready", "Reply", "David Weber"),
      ("answer David's mail: I'm on my way", "Reply", "David Weber"),
      ("Archive the mail from David", "Archive", "David Weber"),
      ("Reply to Elif that dinner is ready", "Reply", nil),
      ("Reply that dinner is ready", "Reply", nil),
      ("Reply to Elif: David comes too", "Reply", nil),
      ("Reply to Mia that I'm late", "Reply", nil),
      ("reply to this and mention David", "Reply", nil), ("Reply to David", "Help", nil),
    ] as [(String, String, String?)])
  func whoseMailIsOpen(_ wish: String, _ button: String, _ first: String?) throws {
    let screen = SmallModel.Screen(
      """
      app: Mail · window: "Inbox"
      elements (x,y is the centre):
      e1 Row "David Weber, Lunch on Friday, 12:19" 10,10 20x20
      e2 Row "Elif Rossi, Your order, 10:42" selected 10,30 20x20
      e3 Button "Reply" 10,50 20x20
      e4 Button "Archive" 10,70 20x20
      e5 Button "Help" 10,90 20x20
      """)
    let pressed = try #require(screen.elements.first { $0.label == button })
    #expect(SmallModel.otherMail(for: pressed, on: screen, [wish]) == first)
  }

  @Test func nobodySendsAnEmptyMessage() {
    func conversation(_ message: String) -> ModelRequest {
      var talk = Conversation()
      talk.append(
        UserTurn(content: [
          .context(
            """
            app: Mail · window: "New Message"
            elements (x,y is the centre):
            e1 Button "Send" 10,10 20x20
            e2 TextField "To:" ="david@example.org" 10,40 20x20
            e3 TextArea "Message body"\(message) 10,70 20x20
            e4 Button "Discard" 10,90 20x20
            """), .instruction("Reply to David: until Friday"),
        ]))
      return request(talk)
    }
    func call(_ name: String, _ input: String) -> ToolCall {
      ToolCall(id: "c", toolset: nil, name: name, inputText: input)
    }
    let send = call("ax_press", #"{"element":"Send","element_id":"e1"}"#)
    var reader = SmallModel.Reader(conversation(""))
    guard case .failure(let problem) = reader.read(send).action else {
      Issue.record("an empty reply went out")
      return
    }
    #expect(ActionResult.failure(problem).text.contains("Message body is still empty"))
    // Not every app says what's in the field, so it's only told once.
    guard case .success = reader.read(send).action else {
      Issue.record("told twice")
      return
    }
    var full = SmallModel.Reader(conversation(#" ="Until Friday.""#))
    guard case .success = full.read(send).action else {
      Issue.record("it isn't empty")
      return
    }
    // Written and sent in one reply: the screen it saw was from before.
    var quick = SmallModel.Reader(conversation(""))
    _ = quick.read(
      call("ax_set_value", #"{"element":"Message body","element_id":"e3","text":"Until Friday."}"#))
    guard case .success = quick.read(send).action else {
      Issue.record("it has just been written")
      return
    }
  }

  /// Messages has no button to send. Holo looked for one, sixteen times.
  @Test func whereNoButtonSendsReturnDoes() {
    var talk = Conversation()
    talk.append(
      UserTurn(content: [
        .context(
          """
          app: Messages · window: "Tom"
          elements (x,y is the centre):
          e1 SearchField "Search" 10,10 20x20
          e2 Row "Tom, see you, 12:02" selected 10,40 20x20
          e3 TextArea "iMessage" 10,70 20x20
          e4 Button "New Message" 10,90 20x20
          """), .instruction("tell Tom I'm on my way"),
      ]))
    func call(_ name: String, _ input: String) -> ToolCall {
      ToolCall(id: "c", toolset: nil, name: name, inputText: input)
    }
    let send = call("ax_press", #"{"element":"Send","element_id":"e9"}"#)
    var early = SmallModel.Reader(request(talk))
    guard case .failure = early.read(send).action else {
      Issue.record("nothing has been written yet")
      return
    }
    var reader = SmallModel.Reader(request(talk))
    _ = reader.read(
      call("ax_set_value", #"{"element":"iMessage","element_id":"e3","text":"On my way."}"#))
    let sent = reader.read(send)
    #expect(reader.read(call("ax_press", #"{"element":"Return","element_id":"e9"}"#)).name == "key")
    #expect(sent.name == "key" && sent.inputText.contains("Return"))
    guard case .success = sent.action else {
      Issue.record("the app doesn't know what to do with it: \(sent.action)")
      return
    }
  }

  @Test(arguments: [
    ("Schreib Leyla, dass ich heute nicht komme", true), ("sag ihr ich bin da", true),
    ("Kannst du Leyla schreiben, dass ich mich freue?", true), ("let Anna know I'm late", true),
    ("tell her I don't need the car", true), ("Richte Tom aus, dass es später wird", true),
    ("Schreib Leyla, dass ich da bin, aber noch nicht abschicken", false),
    ("text Leyla that I'm late, but don't send it", false), ("what did Leyla write?", false),
    ("Kannst du mir sagen, wie spät es ist", false),
  ])
  func knowsWhatGoesOut(_ wish: String, _ goes: Bool) {
    #expect(SmallModel.isToBeSent([wish]) == goes)
  }

  /// "Ich habe mich verspickt", wrote Holo. What the user said is put into the right words by rule, and a name below it stays.
  @Test func germanIsNotLeftToTheModel() throws {
    var talk = Conversation()
    let screen = """
      app: WhatsApp · window: "Leyla"
      elements (x,y is the centre):
      e1 SearchField "Nachrichten suchen" 10,10 20x20
      e3 TextArea "Nachricht" 10,70 20x20
      """
    talk.append(
      UserTurn(content: [
        .context(screen), .instruction("Schreib Leyla, dass ich mich um zehn Minuten verspäte"),
      ]))
    let request = request(talk)
    func written(_ words: String, into id: String) throws -> String? {
      var reader = SmallModel.Reader(request)
      let call = reader.read(
        ToolCall(
          id: "w", toolset: nil, name: "ax_set_value",
          inputText: JSONValue.object(["element_id": .string(id), "text": .string(words)])
            .jsonString))
      return try JSONValue(parsing: Data(call.inputText.utf8)).objectValue?["text"]?.stringValue
    }
    #expect(
      try written("Ich habe mich verspickt.", into: "e3") == "Ich verspäte mich um zehn Minuten.")
    #expect(
      try written("Ich felt.\nLG Kim", into: "e3") == "Ich verspäte mich um zehn Minuten.\nLG Kim")
    #expect(try written("Leyla", into: "e1") == "Leyla")
  }

  @Test func anHonestEndingStaysAsItIs() {
    #expect(SmallModel.saysItIsUnsent("The message to Leyla is written. I haven't sent it."))
    #expect(
      SmallModel.saysItIsUnsent("Die Nachricht an Leyla steht. Abgeschickt habe ich sie nicht."))
    #expect(!SmallModel.saysItIsUnsent("Sent it to Leyla."))
    #expect(!SmallModel.saysItIsUnsent("Ist raus an Leyla."))
  }

  /// "Sent it to Leyla", said Holo, and the message was still in the field.
  @Test(arguments: [
    ("text Leyla that dinner is ready", false, "key"),
    ("text Leyla that dinner is ready", true, "ax_press"),
    ("ask Leyla when she's coming, but only write it", false, "task_done"),
    ("Schreib Leyla, dass das Essen fertig ist", false, "key"),
    ("Sag Leyla, das Essen ist fertig, aber schick es nicht ab", true, "task_done"),
    ("what did Leyla write?", false, "task_done"),
  ])
  func whatIsWrittenIsSentBeforeItIsDone(_ wish: String, _ hasButton: Bool, _ name: String) {
    func screen(_ message: String) -> UserContent {
      .context(
        """
        app: Messages · window: "Leyla"
        elements (x,y is the centre):
        e1 SearchField "Search" 10,10 20x20
        e2 Row "Leyla, see you, 12:02" selected 10,40 20x20
        e3 TextArea "iMessage"\(message) 10,70 20x20
        e4 Button "\(hasButton ? "Send" : "Emoji")" 10,90 20x20
        """)
    }
    let write = ToolCall(
      id: "w", toolset: nil, name: "ax_set_value",
      inputText: #"{"element_id":"e3","text":"Dinner is ready."}"#)
    var talk = Conversation()
    talk.append(UserTurn(content: [screen(""), .instruction(wish)]))
    talk.append(
      AssistantTurn(
        providerID: "test", model: "m", rawContent: Data("[]".utf8), text: "", toolCalls: [write],
        stopReason: .toolUse))
    talk.append(
      UserTurn(
        results: [ToolResult(write, .ok)],
        content: [screen(#" ="Dinner is ready.""#)]))
    var reader = SmallModel.Reader(request(talk))
    let done = reader.read(
      ToolCall(
        id: "d", toolset: nil, name: "task_done", inputText: #"{"summary":"Sent it to Leyla."}"#))
    #expect(done.name == name)
  }

  @Test func nobodySendsToNobody() throws {
    let screen = SmallModel.Screen(
      """
      app: Mail · window: "Fwd: Photos"
      elements (x,y is the centre):
      e1 Button "Send" 10,10 20x20
      e2 TextField "To:" 10,40 20x20
      e3 TextArea "Message body" ="Here they are." 10,70 20x20
      """)
    let empty = SmallModel.emptyMessage(for: try #require(screen.elements.first), on: screen)
    #expect(empty?.name == "To:" && empty?.isForWhom == true)
    let send = try #require(screen.elements.first)
    #expect(SmallModel.emptyMessage(for: send, on: screen, written: ["e3"])?.name == "To:")
    #expect(SmallModel.emptyMessage(for: send, on: screen, written: ["e2"]) == nil)
  }

  @Test func aQuestionFlipsNothing() {
    #expect(SmallModel.asksAbout("Bluetooth", in: ["Is Bluetooth on?"]))
    #expect(SmallModel.asksAbout("Bluetooth", in: ["Äh, ist Bluetooth an?"]))
    #expect(!SmallModel.asksAbout("Bluetooth", in: ["Is Bluetooth on?", "turn on Bluetooth"]))
    #expect(!SmallModel.asksAbout("Bluetooth", in: ["can you turn on Bluetooth?"]))
  }

  @Test func theLastWordAboutASwitchCounts() {
    #expect(
      SmallModel.wantedState(
        of: "Bluetooth", in: ["turn off Bluetooth", "no, leave Bluetooth on"]) == true)
  }

  @Test func aSwitchThatIsRightIsLeftAlone() throws {
    var talk = Conversation()
    talk.append(
      UserTurn(content: [
        .context(
          """
          app: Settings · window: "Bluetooth"
          elements (x,y is the centre):
          e1 Switch "Bluetooth" ="off" 10,10 20x20
          e2 Switch "Handoff" ="on" 10,40 20x20
          e3 Button "Help" 10,70 20x20
          e4 Button "Done" 10,90 20x20
          """), .instruction("turn off Bluetooth and turn off Handoff"),
      ]))
    var reader = SmallModel.Reader(request(talk))
    func press(_ id: String, _ name: String) -> ToolCall {
      reader.read(
        ToolCall(
          id: id, toolset: nil, name: "ax_press",
          inputText: #"{"element":"\#(name)","element_id":"\#(id)"}"#))
    }
    guard case .failure(let problem) = press("e1", "Bluetooth").action else {
      Issue.record("it would have been switched on")
      return
    }
    print("SAYS", ActionResult.failure(problem).text)
    #expect("\(ActionResult.failure(problem).text)".contains("already off"))
    guard case .success = press("e2", "Handoff").action else {
      Issue.record("that one is still on")
      return
    }
  }

  /// The weather: a lot to read and nothing to press. A trained model answers from that, without a picture.
  @Test func aTrainedOneReadsAPageWithoutControls() throws {
    var talk = Conversation()
    talk.append(
      UserTurn(content: [
        .context(
          """
          elements (x,y is the centre):
          app: Weather · window: "Hamburg"
          e3 Row "Hamburg, 4°" 100,20 80x20
          e8 StaticText "Today: cloudy, 5°" 100,40 80x20
          e9 StaticText "Sunday: heavy rain, 7°" 100,60 80x20
          """), .image(Self.picture, note: nil), .instruction("Do I need an umbrella tomorrow?"),
      ]))
    #expect(SmallModel.form(for: request(talk), isTrained: true) == .short)
    let page = SmallModel.messages(for: request(talk), form: .short)[1]["content"]?.stringValue
    #expect(page?.contains("heavy rain") == true)
    #expect(SmallModel.messages(for: request(talk))[1]["content"]?.arrayValue != nil, "others look")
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

  /// What was done without the screen stands on the page like everything else. The lessons say it word for word like this.
  @Test func directMovesAreRemembered() {
    var talk = Conversation()
    talk.append(UserTurn(content: [.context("app: Mail"), .instruction("play Drake")]))
    let moves: [DirectMove] = [
      .play("Drake", app: nil), .search("shoes", place: "Amazon"), .go("desktop 3", kind: nil),
      .menu("New Playlist", app: nil), .change(.darkMode, to: "on", app: nil),
      .change(.window, to: "left", app: "Safari"), .change(.lockScreen, to: nil, app: nil),
    ]
    let calls = moves.enumerated().map {
      ToolCall(id: "c\($0.offset)", action: .direct($0.element))
    }
    talk.append(
      AssistantTurn(
        providerID: "x", model: "x", rawContent: Data(), text: "", toolCalls: calls,
        stopReason: .toolUse))
    talk.append(
      UserTurn(results: calls.map { ToolResult($0, .ok) }, content: [.context("app: Mail")]))
    let request = ModelRequest(
      taskID: TaskID(), turn: 2, system: SystemPrompt(base: "", customInstructions: ""),
      tools: [], conversation: talk)
    let page = SmallModel.messages(for: request, form: .short)[1]["content"]?.stringValue ?? ""
    for line in [
      #"1. played "Drake""#, #"2. searched for "shoes" in Amazon"#, #"3. went to "desktop 3""#,
      #"4. chose "New Playlist" in the menus"#, "5. changed dark mode to on",
      "6. changed window to left for Safari", "7. changed lock screen",
    ] {
      #expect(page.contains(line), "\(line)")
    }
  }
}
