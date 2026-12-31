import Foundation
import Testing

@testable import WingsuitCore

struct ToolCodecTests {
  static let point = ImagePoint(x: 512, y: 384)

  /// One of every action, including each optional part.
  static let actions: [AgentAction] = [
    .computer(.screenshot), .computer(.zoom(region: ImageRect(x0: 1, y0: 2, x1: 30, y1: 40))),
    .computer(.leftClick(at: point, modifiers: [])),
    .computer(.leftClick(at: nil, modifiers: [.shift, .command])),
    .computer(.rightClick(at: point, modifiers: .control)),
    .computer(.middleClick(at: point, modifiers: [])),
    .computer(.doubleClick(at: point, modifiers: .option)),
    .computer(.tripleClick(at: point, modifiers: [])),
    .computer(.leftClickDrag(from: point, to: ImagePoint(x: 1.5, y: 2), modifiers: .shift)),
    .computer(.mouseMove(to: point)), .computer(.leftMouseDown), .computer(.leftMouseUp),
    .computer(.cursorPosition),
    .computer(.scroll(direction: .down, amount: 5, at: point, modifiers: [])),
    .computer(.scroll(direction: .left, amount: 0, at: nil, modifiers: .shift)),
    .computer(.type(text: "Grüße \"quoted\"\n🙂")), .computer(.type(text: "")),
    .computer(.key(chord: "ctrl+s", count: 1)), .computer(.key(chord: "Tab", count: 12)),
    .computer(.holdKey(chord: "space", duration: .seconds(1.5))),
    .computer(.wait(.seconds(2))),
    .annotate(
      AnnotateRequest(
        shapes: [
          AnnotationShape(kind: .circle, rect: ImageRect(x0: 1, y0: 2, x1: 3, y1: 4)),
          AnnotationShape(
            id: "tip", kind: .note, from: point, text: "Click here", color: "yellow",
            background: "#000000"),
          AnnotationShape(kind: .arrow, from: point, to: ImagePoint(x: 5, y: 6)),
          AnnotationShape(kind: .stroke, points: [point, ImagePoint(x: 5, y: 6)]),
        ], replace: true)),
    .annotate(
      AnnotateRequest(shapes: [
        {
          var shape = AnnotationShape(
            kind: .shape, points: [point, ImagePoint(x: 5, y: 6), ImagePoint(x: 9, y: 1)],
            background: "red")
          (shape.group, shape.isSmooth) = ("house", true)
          return shape
        }()
      ])),
    .editDrawing(
      DrawingEdit(names: ["house"], moveX: 40, moveY: -3, scale: 1.5, degrees: 20, fill: "blue")),
    .editDrawing(DrawingEdit(center: point, color: "red")),
    .editDrawing(DrawingEdit(names: ["car"], around: 90, tilt: -10, spins: false)),
    .quitSelf, .hideSelf, .takeDictation,
    .coding(.start(CodingOrder(goal: "a page", folder: "/tmp/shop", name: "Shop"))),
    .coding(.start(CodingOrder(goal: "a page"))), .coding(.status(project: nil)),
    .coding(.change(project: "shop", words: "make it blue")), .coding(.stop(project: "shop")),
    .coding(.goOn(project: nil)), .coding(.open(project: "shop")),
    .draw(
      PictureRequest(
        name: "moon", svg: #"<svg viewBox="0 0 10 10"><path d="M1 1L9 9" fill="url(#g)"/></svg>"#,
        rect: ImageRect(x0: 1, y0: 2, x1: 301, y1: 202), isAddition: true)),
    .showModel(
      SpatialRequest(
        name: "car",
        parts: [
          .init(
            .cylinder, name: "wheels", at: [1, 0, -2], size: [1, 0.5, 1], degrees: [90, 0, 0],
            color: .markerRed, finish: .metal),
          .init(.outline, size: [2, 1, 1], color: .inkWhite, points: [[0, 0], [1, 0], [0, 1]]),
        ], center: point, size: 300, around: 10, tilt: 5, isSpinning: true)),
    .clearAnnotations(ids: nil), .clearAnnotations(ids: ["a", "b"]),
    .requestReview(
      ReviewDeclaration(
        summary: "Send the mail to Anna", kind: .submitPersonal, targetDescription: "Send button")),
    .say(text: "Hi"), .askUser(question: "Which one?"), .openApp(name: "Safari"),
    .openURL("https://example.com"), .axPress("e12"), .axSetValue("e12", text: ""),
    .quitApps(QuitRequest(names: ["Mail", "Notes"])),
    .quitApps(QuitRequest(isAll: true, except: ["Spotify"])),
    .media(.playPause), .media(.next), .media(.previous), .media(.seek(80)), .media(.skip(-10)),
    .direct(.play("chill music", app: "Spotify")), .direct(.play("jazz", app: nil)),
    .direct(.search("chill music", place: "Spotify")), .direct(.search("cats", place: nil)),
    .direct(.go("desktop 3", kind: .desktop)), .direct(.go("Budget 2026", kind: nil)),
    .direct(.menu("File > New Playlist", app: "Music")), .direct(.menu("Copy", app: nil)),
    .direct(.change(.darkMode, to: "on", app: nil)),
    .direct(.change(.brightness, to: "40", app: nil)),
    .direct(.change(.window, to: "left", app: "Safari")),
    .direct(.change(.lockScreen, to: nil, app: nil)),
    .direct(.read(ReadRequest())),
    .direct(.read(ReadRequest(file: "Contract.pdf", about: "the deposit", part: 2))),
    .direct(
      .files(
        FileJob(.rename, folder: "Downloads", files: ["*.jpg"], to: "Paris {n}", order: .date))),
    .direct(
      .files(FileJob(.rename, folder: "~/Scans", pairs: [.init(from: "a.pdf", to: "Bill")]))),
    .direct(.files(FileJob(.undo))), .direct(.files(FileJob(.list, folder: "Documents"))),
    .direct(.files(FileJob(.rename, files: ["*"], to: "", find: " draft"))),
    .direct(
      .plan(
        PlanRequest(
          .addEvent, title: "Lunch", start: PlanTime(written: "2027-01-01T13:00"), minutes: 90,
          place: "Mitte", repeats: .weekly))),
    .direct(.plan(PlanRequest(.timer, title: "Pasta", minutes: 8.5))),
    .direct(.plan(PlanRequest(.show, start: PlanTime(written: "2026-12-28")))),
    .direct(.plan(PlanRequest(.change, id: "r3", isDone: true))),
    .direct(.plan(PlanRequest(.remove, title: "Dentist"))),
    .direct(.look(LookRequest("Claude"))), .direct(.look(LookRequest())),
    .changeVolume(.to(40)), .changeVolume(.by(-10)), .changeVolume(.muted(true)),
    .switchDisplay(index: 1), .taskDone(summary: "Done"),
    .findFiles(FileQuery(text: "invoice", kind: .pdf, withinDays: 7, folder: "Downloads")),
    .findFiles(FileQuery(text: "")), .revealInFinder(path: "/tmp/a b"),
    .attachFile(path: "/tmp/a", at: point), .attachFile(path: "/tmp/a", at: nil),
    .askModel(question: "Why?", context: "Because"), .askModel(question: "Why?", context: nil),
  ]

  @Test(arguments: actions)
  func everyActionRoundTrips(action: AgentAction) throws {
    let input = ToolCodec.encodeInput(action)
    let text = input.jsonString
    let decoded = try ToolCodec.decode(
      toolset: action.toolsetName, name: action.toolName, inputText: text)
    #expect(decoded == action)
  }

  @Test func whatIsMissingOrWrongIsSaid() {
    func problem(_ tool: String, _ input: String) -> String {
      do {
        return "\(try ToolCodec.decode(toolset: nil, name: tool, inputText: input))"
      } catch { return "\(error)" }
    }
    #expect(problem("files", #"{"action": "rename", "to": "x"}"#).contains("files"))
    #expect(problem("files", #"{"action": "shred", "files": ["a"]}"#).contains("must be one of"))
    #expect(
      problem("calendar", #"{"action": "add_event", "title": "x", "start": "tomorrow"}"#)
        .contains("2026-12-27T15:00"))
    // One name alone is a list of one.
    #expect(problem("files", #"{"action": "trash", "files": "a.txt"}"#).contains("a.txt"))
  }

  @Test func everyToolIsCovered() {
    let custom = Set(Self.actions.filter { $0.toolsetName == nil }.map(\.toolName))
    #expect(custom == Set(ToolCatalog.all.map(\.name)))
    let members = Set(Self.actions.filter { $0.toolsetName != nil }.map(\.toolName))
    #expect(members == Set(ComputerAction.allNames))
    #expect(ComputerAction.allNames.count == 17)
  }

  @Test func toolsetAndCustomNamesNeverMix() {
    #expect(throws: ToolInputError.unknownTool("say.left_click")) {
      try ToolCodec.decode(toolset: "say", name: "left_click", input: [:])
    }
    #expect(throws: ToolInputError.unknownTool("screenshot")) {
      try ToolCodec.decode(toolset: nil, name: "screenshot", input: [:])
    }
    #expect(throws: ToolInputError.unknownTool("computer.fly")) {
      try ToolCodec.decode(toolset: "computer", name: "fly", input: [:])
    }
    #expect(Set(ToolCatalog.all.map(\.name)).isDisjoint(with: ComputerAction.allNames))
  }

  /// Seen with the real model: it asked for `ax_set_value` as a member of the computer toolset.
  @Test func ownToolsFiledUnderTheToolsetStillWork() throws {
    for action in Self.actions where action.toolsetName == nil {
      let call = ToolCall(
        id: "1", toolset: "computer", name: action.toolName,
        inputText: ToolCodec.encodeInput(action).jsonString)
      #expect(call.action == .success(action))
      #expect(ToolResult(call, .ok).toolset == "computer")
    }
  }

  @Test(arguments: [
    ("computer", "left_click", #"{"coordinate":[1]}"#),
    ("computer", "left_click", #"{"coordinate":["a","b"]}"#),
    ("computer", "left_click", #"{"coordinate":[1,2],"text":"hyper"}"#),
    ("computer", "zoom", #"{"region":[5,5,5,9]}"#), ("computer", "mouse_move", "{}"),
    ("computer", "scroll", #"{"scroll_direction":"sideways","scroll_amount":1}"#),
    ("computer", "scroll", #"{"scroll_direction":"up","scroll_amount":-1}"#),
    ("computer", "key", #"{"text":"a","repeat":101}"#), ("computer", "key", #"{"text":""}"#),
    ("computer", "wait", #"{"duration":-1}"#), ("computer", "type", "[]"),
    (nil, "annotate", #"{"shapes":[{"kind":"blob"}]}"#),
    (nil, "annotate", #"{"shapes":[{"kind":"circle"}]}"#),
    (nil, "annotate", #"{"shapes":[{"kind":"stroke","points":[[1,2]]}]}"#),
    (nil, "annotate", #"{"shapes":[{"kind":"note","from":[1,2]}]}"#),
    (nil, "request_review", #"{"summary":"x","action_kind":"nuke","target_description":"y"}"#),
    (nil, "open_app", "{}"), (nil, "open_app", #"{"name_or_bundle_id":7}"#),
  ])
  func badInputIsRejectedWithAnExplanation(toolset: String?, name: String, input: String) throws {
    let error = #expect(throws: ToolInputError.self) {
      try ToolCodec.decode(toolset: toolset, name: name, inputText: input)
    }
    #expect(try !#require(error).modelMessage.isEmpty)
  }

  @Test func malformedJSONIsReportedInTheDocumentedShape() {
    let call = ToolCall(id: "1", toolset: nil, name: "say", inputText: #"{"text": "Hel"#)
    guard case .failure(let error) = call.action else {
      Issue.record("expected a failure")
      return
    }
    #expect(error.modelMessage == #"{"INVALID_JSON":"{\"text\": \"Hel"}"#)
  }

  @Test func emptyInputMeansNoArguments() {
    let call = ToolCall(id: "1", toolset: "computer", name: "screenshot", inputText: "")
    #expect((try? call.action.get()) == .computer(.screenshot))
  }

  @Test func longWaitsAreCapped() throws {
    let action = try ToolCodec.decode(
      toolset: "computer", name: "wait", inputText: #"{"duration": 100000}"#)
    #expect(action == .computer(.wait(.seconds(300))))
  }

  @Test func positionsConvertToTheDesktop() throws {
    let geometry = FrameGeometry(
      displayID: 2, region: ScreenRect(x: 1512, y: 0, width: 1920, height: 1080),
      imageSize: PixelSize(width: 1280, height: 720))
    let input = try ComputerAction.doubleClick(at: ImagePoint(x: 640, y: 360), modifiers: .shift)
      .input(in: geometry)
    #expect(
      input
        == .click(.left, count: 2, at: ScreenPoint(x: 2472, y: 540), modifiers: .shift))
    #expect(try ComputerAction.screenshot.input(in: geometry) == nil)
    #expect(throws: ToolInputError.self) {
      try ComputerAction.mouseMove(to: ImagePoint(x: 1500, y: 0)).input(in: geometry)
    }
  }

  @Test func schemasStayWithinWhatStrictModeSupports() throws {
    let allowed: Set<String> = [
      "type", "properties", "required", "additionalProperties", "items", "enum", "description",
    ]
    func check(_ schema: JSONValue, _ path: String) throws {
      let object = try #require(schema.objectValue, "\(path) isn't an object")
      #expect(Set(object.keys).isSubset(of: allowed), "\(path) uses an unsupported keyword")
      if object["type"] == "object" {
        #expect(object["additionalProperties"] == false, "\(path) allows extra properties")
        let properties = object["properties"]?.objectValue ?? [:]
        let required = object["required"]?.arrayValue?.compactMap(\.stringValue) ?? []
        #expect(Set(required).isSubset(of: Set(properties.keys)))
        for (name, property) in properties { try check(property, "\(path).\(name)") }
      }
      if let items = object["items"] { try check(items, "\(path)[]") }
    }
    for tool in ToolCatalog.all { try check(tool.inputSchema, tool.name) }
  }

  @Test func schemasMatchTheDecoder() throws {
    // Every property the decoder can write must be announced, or models never use it.
    for action in Self.actions where action.toolsetName == nil {
      let tool = try #require(ToolCatalog.definition(named: action.toolName))
      let announced = Set(tool.inputSchema["properties"]?.objectValue?.keys.map { $0 } ?? [])
      let used = Set(ToolCodec.encodeInput(action).objectValue?.keys.map { $0 } ?? [])
      #expect(
        used.isSubset(of: announced), "\(action.toolName) hides \(used.subtracting(announced))")
    }
  }
}

struct JSONValueTests {
  @Test func serializationIsStableAndSorted() throws {
    let value: JSONValue = ["b": 1, "a": [true, nil, 1.5, "x\u{01}\"\\\n"], "c": [:]]
    #expect(value.jsonString == #"{"a":[true,null,1.5,"x\u0001\"\\\n"],"b":1,"c":{}}"#)
    #expect(try JSONValue(parsing: value.serialized()) == value)
  }

  @Test func numbersKeepTheirKind() throws {
    #expect(try JSONValue(parsing: "[1, 1.25, -3, 1e3]")[1] == 1.25)
    #expect(try JSONValue(parsing: "7") == .int(7))
    #expect(JSONValue.double(2.6).intValue == 3)
    #expect(JSONValue.double(.nan).jsonString == "null")
    #expect(JSONValue.bool(true).doubleValue == nil)
  }

  @Test func subscriptsAreSafe() {
    let value: JSONValue = ["list": ["a"]]
    #expect(value["list"]?[0] == "a")
    #expect(value["list"]?[3] == nil)
    #expect(value["nope"]?["deeper"] == nil)
  }
}
