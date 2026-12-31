import Foundation

/// Why a tool call can't run as sent. `modelMessage` goes back to the model so it can fix the call.
public enum ToolInputError: Error, Sendable, Hashable {
  case unknownTool(String)
  case missing(tool: String, field: String)
  case invalid(tool: String, field: String, reason: String)
  case malformedJSON(String)
  case outOfBounds(x: Double, y: Double, size: PixelSize)
  /// Something was named that can't be seen. It may still be in a menu.
  case notOnScreen(name: String)

  public var modelMessage: String {
    switch self {
    case .unknownTool(let name): "Unknown tool \"\(name)\"."
    case .missing(let tool, let field): "\(tool) needs \"\(field)\"."
    case .invalid(let tool, let field, let reason): "\(tool): \"\(field)\" \(reason)."
    // The docs ask for exactly this shape when streamed input isn't valid JSON.
    case .malformedJSON(let text): JSONValue.object(["INVALID_JSON": .string(text)]).jsonString
    case .notOnScreen(let name):
      // Word for word what the lessons of the small model say.
      "ax_press: \"element\" \(name) is not on this screen. First press what leads there, such as another tab.."
    case .outOfBounds(let x, let y, let size):
      "(\(Int(x)), \(Int(y))) is outside the \(size.width)x\(size.height) screenshot."
    }
  }
}

/// Converts tool calls between JSON and `AgentAction`. Every provider goes through this, so tool
/// inputs are validated in one place, whatever model wrote them.
public enum ToolCodec {
  /// `toolset_name` on calls to, and results of, the computer toolset.
  public static let toolsetName = "computer"

  /// The longest `wait` or `hold_key` the toolset allows.
  public static let maximumDuration = Duration.seconds(300)

  /// Toolset members come first, so a custom tool can never shadow one. Models sometimes file one of
  /// Wingsuit's own tools under the toolset (`computer.ax_set_value`): that means the same tool.
  public static func decode(
    toolset: String?, name: String, input: JSONValue
  ) throws(ToolInputError) -> AgentAction {
    guard case .object(let object) = input else {
      throw .invalid(tool: name, field: "input", reason: "must be an object")
    }
    let fields = Fields(tool: name, object: object)
    if let toolset {
      guard toolset == toolsetName else { throw .unknownTool("\(toolset).\(name)") }
      if ComputerAction.allNames.contains(name) || ToolCatalog.definition(named: name) == nil {
        return .computer(try decodeComputer(name, fields))
      }
    }
    return try decodeCustom(name, fields)
  }

  /// Parses streamed input text first. Empty text counts as `{}`: tools without inputs send that.
  public static func decode(
    toolset: String?, name: String, inputText: String
  ) throws(ToolInputError) -> AgentAction {
    let text = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let input = text.isEmpty ? .object([:]) : try? JSONValue(parsing: text) else {
      throw .malformedJSON(inputText)
    }
    return try decode(toolset: toolset, name: name, input: input)
  }

  private static func decodeComputer(
    _ name: String, _ fields: Fields
  ) throws(ToolInputError) -> ComputerAction {
    switch name {
    case "screenshot": return .screenshot
    case "zoom":
      let numbers = try fields.numbers("region", count: 4)
      let region = ImageRect(x0: numbers[0], y0: numbers[1], x1: numbers[2], y1: numbers[3])
      guard region.width >= 1, region.height >= 1 else {
        throw .invalid(tool: name, field: "region", reason: "is empty")
      }
      return .zoom(region: region)
    case "left_click":
      return .leftClick(
        at: try fields.optionalPoint("coordinate"), modifiers: try fields.modifiers())
    case "right_click":
      return .rightClick(
        at: try fields.optionalPoint("coordinate"), modifiers: try fields.modifiers())
    case "middle_click":
      return .middleClick(
        at: try fields.optionalPoint("coordinate"), modifiers: try fields.modifiers())
    case "double_click":
      return .doubleClick(
        at: try fields.optionalPoint("coordinate"), modifiers: try fields.modifiers())
    case "triple_click":
      return .tripleClick(
        at: try fields.optionalPoint("coordinate"), modifiers: try fields.modifiers())
    case "left_click_drag":
      return .leftClickDrag(
        from: try fields.point("start_coordinate"), to: try fields.point("coordinate"),
        modifiers: try fields.modifiers())
    case "mouse_move": return .mouseMove(to: try fields.point("coordinate"))
    case "left_mouse_down": return .leftMouseDown
    case "left_mouse_up": return .leftMouseUp
    case "cursor_position": return .cursorPosition
    case "scroll":
      let raw = try fields.string("scroll_direction")
      guard let direction = ScrollDirection(rawValue: raw.lowercased()) else {
        throw .invalid(
          tool: name, field: "scroll_direction", reason: "must be up, down, left or right")
      }
      let amount = try fields.int("scroll_amount")
      guard amount >= 0 else {
        throw .invalid(tool: name, field: "scroll_amount", reason: "must not be negative")
      }
      return .scroll(
        direction: direction, amount: min(amount, 100),
        at: try fields.optionalPoint("coordinate"), modifiers: try fields.modifiers())
    case "type": return .type(text: try fields.string("text", allowsEmpty: true))
    case "key":
      let count = try fields.optionalInt("repeat") ?? 1
      guard (1...100).contains(count) else {
        throw .invalid(tool: name, field: "repeat", reason: "must be from 1 to 100")
      }
      return .key(chord: try fields.string("text"), count: count)
    case "hold_key":
      return .holdKey(
        chord: try fields.string("text"), duration: try fields.duration("duration"))
    case "wait": return .wait(try fields.duration("duration"))
    default: throw .unknownTool("\(toolsetName).\(name)")
    }
  }

  private static func decodeCustom(
    _ name: String, _ fields: Fields
  ) throws(ToolInputError) -> AgentAction {
    switch name {
    case "annotate":
      guard let values = fields.object["shapes"]?.arrayValue else {
        throw .missing(tool: name, field: "shapes")
      }
      var shapes: [AnnotationShape] = []
      for value in values {
        guard let object = value.objectValue else {
          throw .invalid(tool: name, field: "shapes", reason: "must hold objects")
        }
        shapes.append(try decodeShape(Fields(tool: name, object: object)))
      }
      return .annotate(
        AnnotateRequest(shapes: shapes, replace: fields.object["replace"]?.boolValue ?? false))
    case "edit_drawing":
      var edit = DrawingEdit()
      if let value = fields.object["names"], !value.isNull {
        guard let names = value.arrayValue?.compactMap(\.stringValue) else {
          throw .invalid(tool: name, field: "names", reason: "must be a list of strings")
        }
        edit.names = names.isEmpty ? nil : names
      }
      if let value = fields.object["move"], !value.isNull {
        let move = try fields.numbers("move", count: 2)
        (edit.moveX, edit.moveY) = (move[0], move[1])
      }
      edit.center = try fields.optionalPoint("to")
      if let scale = fields.object["scale"]?.doubleValue {
        guard (0.05...20).contains(scale) else {
          throw .invalid(tool: name, field: "scale", reason: "must be from 0.05 to 20")
        }
        edit.scale = scale
      }
      edit.degrees = fields.object["rotate"]?.doubleValue ?? 0
      edit.color = try fields.optionalString("color")
      edit.fill = try fields.optionalString("fill")
      if let value = fields.object["turn"], !value.isNull {
        let turn = try fields.numbers("turn", count: 2)
        (edit.around, edit.tilt) = (turn[0], turn[1])
      }
      edit.spins = fields.object["spin"]?.boolValue
      if let value = fields.object["path"], !value.isNull {
        let points = (value.arrayValue ?? []).compactMap { pair -> ImagePoint? in
          guard let numbers = pair.arrayValue?.compactMap(\.doubleValue), numbers.count == 2,
            numbers.allSatisfy({ abs($0) < 20_000 })
          else { return nil }
          return ImagePoint(x: numbers[0], y: numbers[1])
        }
        guard (1...60).contains(points.count), points.count == value.arrayValue?.count else {
          throw .invalid(tool: name, field: "path", reason: "must be a list of 1 to 60 [x, y]")
        }
        edit.path = points
        edit.seconds = min(max(fields.object["seconds"]?.doubleValue ?? 3, 0.2), 60)
        edit.repeats = fields.object["repeat"]?.boolValue ?? false
        edit.front = try fields.optionalString("front").flatMap(Flight.Front.init)
      }
      for (field, text) in [("color", edit.color), ("fill", edit.fill)] {
        if let text, AnnotationColor(parsing: text) == nil {
          throw .invalid(tool: name, field: field, reason: "isn't a colour I know")
        }
      }
      guard
        edit.movesAnything || edit.turnsModels || edit.color != nil || edit.fill != nil
          || edit.path != nil
      else {
        throw .missing(
          tool: name, field: "move, to, scale, rotate, path, turn, spin, color or fill")
      }
      return .editDrawing(edit)
    case "show_3d":
      guard let items = fields.object["parts"]?.arrayValue, !items.isEmpty else {
        throw .missing(tool: name, field: "parts")
      }
      guard items.count <= SpatialModel.mostParts else {
        throw .invalid(
          tool: name, field: "parts", reason: "has more than \(SpatialModel.mostParts) parts")
      }
      var parts: [SpatialModel.Part] = []
      for item in items {
        guard let object = item.objectValue else {
          throw .invalid(tool: name, field: "parts", reason: "must be a list of objects")
        }
        parts.append(try decodePart(Fields(tool: name, object: object)))
      }
      var request = SpatialRequest(name: try fields.string("name"), parts: parts)
      request.center = try fields.optionalPoint("at")
      if let size = fields.object["size"]?.doubleValue {
        guard (20...10_000).contains(size) else {
          throw .invalid(tool: name, field: "size", reason: "must be from 20 to 10000")
        }
        request.size = size
      }
      if let value = fields.object["turn"], !value.isNull {
        let turn = try fields.numbers("turn", count: 2)
        (request.around, request.tilt) = (turn[0], turn[1])
      }
      request.isSpinning = fields.object["spin"]?.boolValue ?? false
      return .showModel(request)
    case "clear_annotations":
      guard let value = fields.object["ids"], !value.isNull else {
        return .clearAnnotations(ids: nil)
      }
      guard let ids = value.arrayValue?.compactMap(\.stringValue) else {
        throw .invalid(tool: name, field: "ids", reason: "must be a list of strings")
      }
      return .clearAnnotations(ids: ids.map { AnnotationID(rawValue: $0) })
    case "request_review":
      let raw = try fields.string("action_kind")
      guard let kind = ReviewActionKind(rawValue: raw) else {
        let allowed = ReviewActionKind.allCases.map(\.rawValue).joined(separator: ", ")
        throw .invalid(tool: name, field: "action_kind", reason: "must be one of \(allowed)")
      }
      return .requestReview(
        ReviewDeclaration(
          summary: try fields.string("summary"), kind: kind,
          targetDescription: try fields.string("target_description", allowsEmpty: true)))
    case "say": return .say(text: try fields.string("text"))
    case "ask_user": return .askUser(question: try fields.string("question"))
    case "open_app": return .openApp(name: try fields.string("name_or_bundle_id"))
    case "open_url": return .openURL(try fields.string("url"))
    case "ax_press": return .axPress(AXElementID(rawValue: try fields.string("element_id")))
    case "ax_set_value":
      return .axSetValue(
        AXElementID(rawValue: try fields.string("element_id")),
        text: try fields.string("text", allowsEmpty: true))
    case "switch_display": return .switchDisplay(index: try fields.int("display_index"))
    case "task_done": return .taskDone(summary: try fields.string("summary", allowsEmpty: true))
    case "find_files":
      let raw = try fields.optionalString("kind") ?? "any"
      guard let kind = FileKind(rawValue: raw) else {
        let allowed = FileKind.allCases.map(\.rawValue).joined(separator: ", ")
        throw .invalid(tool: name, field: "kind", reason: "must be one of \(allowed)")
      }
      return .findFiles(
        FileQuery(
          text: try fields.string("query", allowsEmpty: true), kind: kind,
          withinDays: try fields.optionalInt("within_days"),
          folder: try fields.optionalString("folder")))
    case "reveal_in_finder": return .revealInFinder(path: try fields.string("path"))
    case "attach_file":
      return .attachFile(
        path: try fields.string("path"), at: try fields.optionalPoint("coordinate"))
    case "ask_model":
      return .askModel(
        question: try fields.string("question"), context: try fields.optionalString("context"))
    case "quit_yourself":
      return fields.object["only_hide"]?.boolValue == true ? .hideSelf : .quitSelf
    case "take_dictation": return .takeDictation
    case "coding_project":
      let project = try fields.optionalString("project")
      switch try fields.string("action") {
      case "start":
        return .coding(
          .start(
            CodingOrder(
              goal: try fields.string("goal"), folder: try fields.optionalString("folder"),
              name: try fields.optionalString("name"))))
      case "status": return .coding(.status(project: project))
      case "change":
        return .coding(.change(project: project, words: try fields.string("words")))
      case "stop": return .coding(.stop(project: project))
      case "continue": return .coding(.goOn(project: project))
      case "open": return .coding(.open(project: project))
      default:
        throw .invalid(
          tool: name, field: "action",
          reason: "must be start, status, change, open, stop or continue")
      }
    case "quit_app":
      func list(_ key: String) -> [String] {
        fields.object[key]?.arrayValue?.compactMap(\.stringValue)
          ?? fields.object[key]?.stringValue.map { [$0] } ?? []
      }
      let request = QuitRequest(
        names: list("names") + list("name"), isAll: fields.object["all"]?.boolValue ?? false,
        except: list("except"))
      guard request.isAll || !request.names.isEmpty else {
        throw .missing(tool: name, field: "names or all")
      }
      return .quitApps(request)
    case "media":
      let action = try fields.string("action")
      let seconds = fields.object["seconds"]?.doubleValue
      switch action {
      case "play" where !(try fields.optionalString("query") ?? "").isEmpty:
        return .direct(
          .play(try fields.string("query"), app: try fields.optionalString("app")))
      case "play_pause", "play", "pause": return .media(.playPause)
      case "next": return .media(.next)
      case "previous": return .media(.previous)
      case "seek", "skip":
        guard let seconds else { throw .missing(tool: name, field: "seconds") }
        guard abs(seconds) < 100_000 else {
          throw .invalid(tool: name, field: "seconds", reason: "is too large")
        }
        return .media(action == "seek" ? .seek(max(0, seconds)) : .skip(seconds))
      case "search":
        return .direct(
          .search(
            try fields.string("query"), place: try fields.optionalString("app") ?? "Spotify"))
      default:
        throw .invalid(
          tool: name, field: "action",
          reason: "must be play, play_pause, next, previous, seek or skip")
      }
    case "mac":
      let written = try fields.string("change")
      guard let change = MacChange(written: written) else {
        throw .invalid(
          tool: name, field: "change",
          reason: "must be one of \(MacChange.allCases.map(\.rawValue).joined(separator: ", "))")
      }
      let value = fields.object["value"]
      let text =
        value?.stringValue ?? value?.boolValue.map { $0 ? "on" : "off" }
        ?? value?.doubleValue.map { String(Int($0.rounded())) }
      return .direct(
        .change(change, to: try change.read(text), app: try fields.optionalString("app")))
    case "search":
      return .direct(
        .search(try fields.string("query"), place: try fields.optionalString("place")))
    case "go_to":
      return .direct(
        .go(
          try fields.string("name"),
          kind: try fields.optionalString("kind").flatMap { PlaceKind(rawValue: $0.lowercased()) }))
    case "look_at": return .direct(.look(LookRequest(try fields.optionalString("name"))))
    case "menu":
      return .direct(
        .menu(try fields.string("command"), app: try fields.optionalString("app")))
    case "read":
      return .direct(
        .read(
          ReadRequest(
            file: try fields.optionalString("file"), about: try fields.optionalString("about"),
            part: try fields.optionalInt("part"))))
    case "files": return .direct(.files(try fileJob(fields)))
    case "calendar": return .direct(.plan(try plan(fields)))
    case "set_volume":
      if let percent = try fields.optionalInt("percent") {
        guard (0...100).contains(percent) else {
          throw .invalid(tool: name, field: "percent", reason: "must be from 0 to 100")
        }
        return .changeVolume(.to(percent))
      }
      if let change = try fields.optionalInt("change"), change != 0 {
        guard (-100...100).contains(change) else {
          throw .invalid(tool: name, field: "change", reason: "must be from -100 to 100")
        }
        return .changeVolume(.by(change))
      }
      if let isMuted = fields.object["muted"]?.boolValue { return .changeVolume(.muted(isMuted)) }
      throw .missing(tool: name, field: "percent, change or muted")
    case "draw":
      var request = PictureRequest(
        name: try fields.string("name"), svg: try fields.string("svg"),
        isAddition: fields.object["add"]?.boolValue ?? false)
      if let value = fields.object["rect"], !value.isNull {
        let numbers = try fields.numbers("rect", count: 4)
        let rect = ImageRect(x0: numbers[0], y0: numbers[1], x1: numbers[2], y1: numbers[3])
        guard rect.width >= 4, rect.height >= 4 else {
          throw .invalid(tool: name, field: "rect", reason: "is empty")
        }
        request.rect = rect
      }
      if let problem = request.problem {
        throw .invalid(tool: name, field: "svg", reason: problem)
      }
      return .draw(request)
    default: throw .unknownTool(name)
    }
  }

  private static func decodePart(_ fields: Fields) throws(ToolInputError) -> SpatialModel.Part {
    func choice<Choice: RawRepresentable & CaseIterable>(
      _ key: String, _ text: String
    ) throws(ToolInputError) -> Choice where Choice.RawValue == String {
      if let choice = Choice(rawValue: text) { return choice }
      let allowed = Choice.allCases.map(\.rawValue).joined(separator: ", ")
      throw .invalid(tool: fields.tool, field: key, reason: "must be one of \(allowed)")
    }
    func vector(_ key: String) throws(ToolInputError) -> SIMD3<Double> {
      let numbers = try fields.numbers(key, count: 3)
      guard numbers.allSatisfy({ abs($0) <= 1e6 }) else {
        throw .invalid(tool: fields.tool, field: key, reason: "is too large")
      }
      return SIMD3(numbers[0], numbers[1], numbers[2])
    }
    var part = SpatialModel.Part(try choice("form", try fields.string("form")))
    part.center = try vector("at")
    part.size = try vector("size")
    guard part.size.min() > 0 else {
      throw .invalid(tool: fields.tool, field: "size", reason: "must be more than 0 on each side")
    }
    if let value = fields.object["turn"], !value.isNull { part.degrees = try vector("turn") }
    guard let color = AnnotationColor(parsing: try fields.string("color")) else {
      throw .invalid(
        tool: fields.tool, field: "color", reason: "isn't a colour I know, use #RRGGBB")
    }
    part.color = color
    part.name = try fields.optionalString("name")
    if let finish = try fields.optionalString("finish") {
      part.finish = try choice("finish", finish)
    }
    if part.form == .outline {
      for pair in fields.object["points"]?.arrayValue ?? [] {
        guard let numbers = pair.arrayValue?.compactMap(\.doubleValue), numbers.count == 2 else {
          throw .invalid(tool: fields.tool, field: "points", reason: "must be a list of [x, y]")
        }
        part.points.append(SIMD2(numbers[0], numbers[1]))
      }
      guard part.points.count > 2 else {
        throw .invalid(
          tool: fields.tool, field: "points", reason: "needs at least three for an outline")
      }
    }
    return part
  }

  private static func encodePart(_ part: SpatialModel.Part) -> JSONValue {
    func list(_ vector: SIMD3<Double>) -> JSONValue {
      .array([number(vector.x), number(vector.y), number(vector.z)])
    }
    var object: [String: JSONValue] = [
      "form": .string(part.form.rawValue), "at": list(part.center), "size": list(part.size),
      "color": .string(part.color.rgba.hexString),
    ]
    if part.degrees != .zero { object["turn"] = list(part.degrees) }
    if part.finish != .matte { object["finish"] = .string(part.finish.rawValue) }
    if let name = part.name { object["name"] = .string(name) }
    if !part.points.isEmpty {
      object["points"] = .array(part.points.map { .array([number($0.x), number($0.y)]) })
    }
    return .object(object)
  }

  private static func decodeShape(_ fields: Fields) throws(ToolInputError) -> AnnotationShape {
    let raw = try fields.string("kind")
    guard let kind = AnnotationKind(rawValue: raw), AnnotationKind.drawn.contains(kind) else {
      let allowed = AnnotationKind.drawn.map(\.rawValue).joined(separator: ", ")
      throw .invalid(tool: fields.tool, field: "kind", reason: "must be one of \(allowed)")
    }
    var shape = AnnotationShape(kind: kind)
    if let id = try fields.optionalString("id") { shape.id = AnnotationID(rawValue: id) }
    shape.text = try fields.optionalString("text")
    shape.color = try fields.optionalString("color")
    shape.background = try fields.optionalString("background")
    shape.group = try fields.optionalString("group")
    shape.isSmooth = fields.object["smooth"]?.boolValue ?? false
    shape.from = try fields.optionalPoint("from")
    shape.to = try fields.optionalPoint("to")
    if let value = fields.object["rect"], !value.isNull {
      let numbers = try fields.numbers("rect", count: 4)
      shape.rect = ImageRect(x0: numbers[0], y0: numbers[1], x1: numbers[2], y1: numbers[3])
    }
    if let value = fields.object["points"], !value.isNull {
      guard let pairs = value.arrayValue else {
        throw .invalid(tool: fields.tool, field: "points", reason: "must be a list of [x, y]")
      }
      var points: [ImagePoint] = []
      for pair in pairs {
        guard let numbers = pair.arrayValue?.compactMap(\.doubleValue), numbers.count == 2 else {
          throw .invalid(tool: fields.tool, field: "points", reason: "must be a list of [x, y]")
        }
        points.append(ImagePoint(x: numbers[0], y: numbers[1]))
      }
      shape.points = points
    }
    if let problem = shape.problem {
      throw .invalid(tool: fields.tool, field: "shapes", reason: problem)
    }
    return shape
  }

  /// The JSON a model would send for this action. Inverse of `decode`. Used by mocks, the training
  /// set and few-shot examples.
  public static func encodeInput(_ action: AgentAction) -> JSONValue {
    var object: [String: JSONValue] = [:]
    func set(_ key: String, _ point: ImagePoint?) {
      if let point { object[key] = .array([number(point.x), number(point.y)]) }
    }
    func set(_ modifiers: KeyModifiers) {
      if !modifiers.isEmpty { object["text"] = .string(modifiers.names.joined(separator: "+")) }
    }
    switch action {
    case .computer(let action):
      switch action {
      case .screenshot, .leftMouseDown, .leftMouseUp, .cursorPosition: break
      case .zoom(let region):
        object["region"] = .array(
          [region.x0, region.y0, region.x1, region.y1].map { number($0) })
      case .leftClick(let at, let modifiers), .rightClick(let at, let modifiers),
        .middleClick(let at, let modifiers), .doubleClick(let at, let modifiers),
        .tripleClick(let at, let modifiers):
        set("coordinate", at)
        set(modifiers)
      case .leftClickDrag(let from, let to, let modifiers):
        set("start_coordinate", from)
        set("coordinate", to)
        set(modifiers)
      case .mouseMove(let to): set("coordinate", to)
      case .scroll(let direction, let amount, let at, let modifiers):
        object["scroll_direction"] = .string(direction.rawValue)
        object["scroll_amount"] = .int(amount)
        set("coordinate", at)
        set(modifiers)
      case .type(let text): object["text"] = .string(text)
      case .key(let chord, let count):
        object["text"] = .string(chord)
        if count != 1 { object["repeat"] = .int(count) }
      case .holdKey(let chord, let duration):
        object["text"] = .string(chord)
        object["duration"] = number(duration.seconds)
      case .wait(let duration): object["duration"] = number(duration.seconds)
      }
    case .annotate(let request):
      object["shapes"] = .array(request.shapes.map(encodeShape))
      if request.replace { object["replace"] = true }
    case .editDrawing(let edit):
      if let names = edit.names { object["names"] = .array(names.map { .string($0) }) }
      if edit.moveX != 0 || edit.moveY != 0 {
        object["move"] = .array([number(edit.moveX), number(edit.moveY)])
      }
      set("to", edit.center)
      if edit.scale != 1 { object["scale"] = number(edit.scale) }
      if edit.degrees != 0 { object["rotate"] = number(edit.degrees) }
      if let color = edit.color { object["color"] = .string(color) }
      if let fill = edit.fill { object["fill"] = .string(fill) }
      if edit.around != 0 || edit.tilt != 0 {
        object["turn"] = .array([number(edit.around), number(edit.tilt)])
      }
      if let spins = edit.spins { object["spin"] = .bool(spins) }
      if let path = edit.path {
        object["path"] = .array(path.map { .array([number($0.x), number($0.y)]) })
        object["seconds"] = number(edit.seconds)
        if edit.repeats { object["repeat"] = true }
        if let front = edit.front { object["front"] = .string(front.rawValue) }
      }
    case .hideSelf: object["only_hide"] = true
    case .coding(let request):
      func set(_ key: String, _ value: String?) { if let value { object[key] = .string(value) } }
      switch request {
      case .start(let order):
        object["action"] = "start"
        set("goal", order.goal)
        set("folder", order.folder)
        set("name", order.name)
      case .status(let project):
        object["action"] = "status"
        set("project", project)
      case .change(let project, let words):
        object["action"] = "change"
        set("project", project)
        set("words", words)
      case .stop(let project):
        object["action"] = "stop"
        set("project", project)
      case .goOn(let project):
        object["action"] = "continue"
        set("project", project)
      case .open(let project):
        object["action"] = "open"
        set("project", project)
      }
    case .quitSelf, .takeDictation: break
    case .quitApps(let request):
      if !request.names.isEmpty { object["names"] = .array(request.names.map { .string($0) }) }
      if request.isAll { object["all"] = true }
      if !request.except.isEmpty { object["except"] = .array(request.except.map { .string($0) }) }
    case .media(let command):
      switch command {
      case .playPause: object["action"] = "play_pause"
      case .next: object["action"] = "next"
      case .previous: object["action"] = "previous"
      case .seek(let seconds):
        object["action"] = "seek"
        object["seconds"] = number(seconds)
      case .skip(let seconds):
        object["action"] = "skip"
        object["seconds"] = number(seconds)
      }
    case .direct(let move):
      switch move {
      case .change(let change, let value, let app):
        object["change"] = .string(change.rawValue)
        if let value { object["value"] = .string(value) }
        if let app { object["app"] = .string(app) }
      case .search(let query, let place):
        object["query"] = .string(query)
        if let place { object["place"] = .string(place) }
      case .play(let query, let app):
        object["action"] = "play"
        object["query"] = .string(query)
        if let app { object["app"] = .string(app) }
      case .go(let name, let kind):
        object["name"] = .string(name)
        if let kind { object["kind"] = .string(kind.rawValue) }
      case .look(let request): if let name = request.name { object["name"] = .string(name) }
      case .menu(let command, let app):
        object["command"] = .string(command)
        if let app { object["app"] = .string(app) }
      case .read(let request):
        if let file = request.file { object["file"] = .string(file) }
        if let about = request.about { object["about"] = .string(about) }
        if let part = request.part { object["part"] = .int(part) }
      case .files(let job): object = encode(job)
      case .plan(let request): object = encode(request)
      }
    case .changeVolume(let change):
      switch change {
      case .to(let percent): object["percent"] = .int(percent)
      case .by(let points): object["change"] = .int(points)
      case .muted(let isMuted): object["muted"] = .bool(isMuted)
      }
    case .draw(let request):
      object["name"] = .string(request.name)
      object["svg"] = .string(request.svg)
      if let rect = request.rect {
        object["rect"] = .array([rect.x0, rect.y0, rect.x1, rect.y1].map { number($0) })
      }
      if request.isAddition { object["add"] = .bool(true) }
    case .showModel(let request):
      object["name"] = .string(request.name)
      object["parts"] = .array(request.parts.map(encodePart))
      set("at", request.center)
      if let size = request.size { object["size"] = number(size) }
      if request.around != nil || request.tilt != nil {
        object["turn"] = .array([number(request.around ?? 30), number(request.tilt ?? 20)])
      }
      if request.isSpinning { object["spin"] = .bool(true) }
    case .clearAnnotations(let ids):
      if let ids { object["ids"] = .array(ids.map { .string($0.rawValue) }) }
    case .requestReview(let review):
      object["summary"] = .string(review.summary)
      object["action_kind"] = .string(review.kind.rawValue)
      object["target_description"] = .string(review.targetDescription)
    case .say(let text): object["text"] = .string(text)
    case .askUser(let question): object["question"] = .string(question)
    case .openApp(let name): object["name_or_bundle_id"] = .string(name)
    case .openURL(let url): object["url"] = .string(url)
    case .axPress(let id): object["element_id"] = .string(id.rawValue)
    case .axSetValue(let id, let text):
      object["element_id"] = .string(id.rawValue)
      object["text"] = .string(text)
    case .switchDisplay(let index): object["display_index"] = .int(index)
    case .taskDone(let summary): object["summary"] = .string(summary)
    case .findFiles(let query):
      object["query"] = .string(query.text)
      if query.kind != .any { object["kind"] = .string(query.kind.rawValue) }
      if let days = query.withinDays { object["within_days"] = .int(days) }
      if let folder = query.folder { object["folder"] = .string(folder) }
    case .revealInFinder(let path): object["path"] = .string(path)
    case .attachFile(let path, let at):
      object["path"] = .string(path)
      set("coordinate", at)
    case .askModel(let question, let context):
      object["question"] = .string(question)
      if let context { object["context"] = .string(context) }
    }
    return .object(object)
  }

  private static func encodeShape(_ shape: AnnotationShape) -> JSONValue {
    var object: [String: JSONValue] = ["kind": .string(shape.kind.rawValue)]
    func pair(_ point: ImagePoint) -> JSONValue { .array([number(point.x), number(point.y)]) }
    if let id = shape.id { object["id"] = .string(id.rawValue) }
    if let text = shape.text { object["text"] = .string(text) }
    if let color = shape.color { object["color"] = .string(color) }
    if let background = shape.background { object["background"] = .string(background) }
    if let from = shape.from { object["from"] = pair(from) }
    if let to = shape.to { object["to"] = pair(to) }
    if let rect = shape.rect {
      object["rect"] = .array([rect.x0, rect.y0, rect.x1, rect.y1].map { number($0) })
    }
    if let points = shape.points { object["points"] = .array(points.map(pair)) }
    if let group = shape.group { object["group"] = .string(group) }
    if shape.isSmooth { object["smooth"] = .bool(true) }
    return .object(object)
  }

  /// Whole numbers are written without a fraction, as models do.
  private static func number(_ value: Double) -> JSONValue {
    value == value.rounded() && abs(value) < 1e15 ? .int(Int(value)) : .double(value)
  }

  fileprivate struct Fields {
    var tool: String
    var object: [String: JSONValue]

    func string(_ key: String, allowsEmpty: Bool = false) throws(ToolInputError) -> String {
      guard let value = object[key], !value.isNull else { throw .missing(tool: tool, field: key) }
      guard let text = value.stringValue else {
        throw .invalid(tool: tool, field: key, reason: "must be text")
      }
      guard allowsEmpty || !text.isEmpty else {
        throw .invalid(tool: tool, field: key, reason: "must not be empty")
      }
      return text
    }

    /// Nil when the field is absent, null or empty.
    func optionalString(_ key: String) throws(ToolInputError) -> String? {
      guard let value = object[key], !value.isNull else { return nil }
      guard let text = value.stringValue else {
        throw .invalid(tool: tool, field: key, reason: "must be text")
      }
      return text.isEmpty ? nil : text
    }

    func int(_ key: String) throws(ToolInputError) -> Int {
      guard let value = try optionalInt(key) else { throw .missing(tool: tool, field: key) }
      return value
    }

    func optionalInt(_ key: String) throws(ToolInputError) -> Int? {
      guard let value = object[key], !value.isNull else { return nil }
      guard let number = value.intValue else {
        throw .invalid(tool: tool, field: key, reason: "must be a number")
      }
      return number
    }

    func numbers(_ key: String, count: Int) throws(ToolInputError) -> [Double] {
      guard let value = object[key], !value.isNull else { throw .missing(tool: tool, field: key) }
      guard let numbers = value.arrayValue?.compactMap(\.doubleValue), numbers.count == count,
        value.arrayValue?.count == count
      else {
        throw .invalid(tool: tool, field: key, reason: "must be a list of \(count) numbers")
      }
      return numbers
    }

    func point(_ key: String) throws(ToolInputError) -> ImagePoint {
      let numbers = try numbers(key, count: 2)
      return ImagePoint(x: numbers[0], y: numbers[1])
    }

    func optionalPoint(_ key: String) throws(ToolInputError) -> ImagePoint? {
      guard let value = object[key], !value.isNull else { return nil }
      return try point(key)
    }

    /// Clicks and scrolls carry held modifiers in `text`.
    func modifiers() throws(ToolInputError) -> KeyModifiers {
      guard let names = try optionalString("text") else { return [] }
      guard let modifiers = KeyModifiers(names: names) else {
        throw .invalid(
          tool: tool, field: "text", reason: "must be shift, ctrl, alt or super, joined by +")
      }
      return modifiers
    }

    func duration(_ key: String) throws(ToolInputError) -> Duration {
      guard let value = object[key], !value.isNull else { throw .missing(tool: tool, field: key) }
      guard let seconds = value.doubleValue, seconds >= 0, seconds.isFinite else {
        throw .invalid(tool: tool, field: key, reason: "must be a number of seconds")
      }
      return min(.seconds(seconds), ToolCodec.maximumDuration)
    }
  }
}

// MARK: - Files and the calendar

extension ToolCodec {
  fileprivate static func fileJob(_ fields: Fields) throws(ToolInputError) -> FileJob {
    let action = try fields.string("action")
    guard let deed = FileJob.Deed(rawValue: action.lowercased().replacing(" ", with: "_")) else {
      throw .invalid(
        tool: "files", field: "action",
        reason: "must be one of \(FileJob.Deed.allCases.map(\.rawValue).joined(separator: ", "))")
    }
    var job = FileJob(
      deed, folder: try fields.optionalString("folder"),
      // Nothing, in place of what `find` has found, takes it out.
      to: fields.object["to"]?.stringValue,
      find: try fields.optionalString("find"))
    // One name on its own is meant as a list of one.
    job.files =
      fields.object["files"]?.arrayValue?.compactMap(\.stringValue)
      ?? fields.object["files"]?.stringValue.map { [$0] } ?? []
    job.pairs = (fields.object["pairs"]?.arrayValue ?? []).compactMap { pair in
      guard let from = pair["from"]?.stringValue, let to = pair["to"]?.stringValue else {
        return nil
      }
      return FileJob.Pair(from: from, to: to)
    }
    if let order = try fields.optionalString("order") {
      job.order = FileJob.Order(rawValue: order.lowercased()) ?? .name
    }
    if [.rename, .move, .copy, .trash, .zip].contains(deed), job.files.isEmpty, job.pairs.isEmpty {
      throw .missing(tool: "files", field: "files")
    }
    return job
  }

  fileprivate static func encode(_ job: FileJob) -> [String: JSONValue] {
    var object: [String: JSONValue] = ["action": .string(job.deed.rawValue)]
    if let folder = job.folder { object["folder"] = .string(folder) }
    if !job.files.isEmpty { object["files"] = .array(job.files.map { .string($0) }) }
    if let to = job.to { object["to"] = .string(to) }
    if let find = job.find { object["find"] = .string(find) }
    if !job.pairs.isEmpty {
      object["pairs"] = .array(
        job.pairs.map { .object(["from": .string($0.from), "to": .string($0.to)]) })
    }
    if job.order != .name { object["order"] = .string(job.order.rawValue) }
    return object
  }

  fileprivate static func plan(_ fields: Fields) throws(ToolInputError) -> PlanRequest {
    let action = try fields.string("action")
    guard let deed = PlanRequest.Deed(rawValue: action.lowercased().replacing(" ", with: "_"))
    else {
      throw .invalid(
        tool: "calendar", field: "action",
        reason:
          "must be one of \(PlanRequest.Deed.allCases.map(\.rawValue).joined(separator: ", "))"
      )
    }
    func time(_ field: String) throws(ToolInputError) -> PlanTime? {
      guard let text = try fields.optionalString(field) else { return nil }
      guard let time = PlanTime(written: text) else {
        throw .invalid(
          tool: "calendar", field: field,
          reason: "must be like 2026-12-27T15:00, 2026-12-27, or 15:00 to keep the day")
      }
      return time
    }
    return PlanRequest(
      deed, title: try fields.optionalString("title"), start: try time("start"),
      end: try time("end"), minutes: fields.object["minutes"]?.doubleValue,
      place: try fields.optionalString("place"), notes: try fields.optionalString("notes"),
      list: try fields.optionalString("list"),
      repeats: try fields.optionalString("repeat").flatMap {
        PlanRequest.Repeat(rawValue: $0.lowercased())
      }, id: try fields.optionalString("id"), isDone: fields.object["done"]?.boolValue)
  }

  fileprivate static func encode(_ request: PlanRequest) -> [String: JSONValue] {
    var object: [String: JSONValue] = ["action": .string(request.deed.rawValue)]
    let texts = [
      "title": request.title, "start": request.start?.written, "end": request.end?.written,
      "place": request.place, "notes": request.notes, "list": request.list,
      "repeat": request.repeats?.rawValue, "id": request.id,
    ]
    for (key, text) in texts { if let text { object[key] = .string(text) } }
    if let minutes = request.minutes { object["minutes"] = .double(minutes) }
    if let isDone = request.isDone { object["done"] = .bool(isDone) }
    return object
  }
}
