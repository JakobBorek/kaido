import CryptoKit
import Foundation
import WingsuitCore

/// The messages one conversation item became: serialized, joined by commas, without the brackets
/// around the whole list. Empty when the item has nothing to send.
struct Segment: Sendable, Equatable {
  var bytes = Data()
  /// Where a cache marker goes to cover everything up to the end of this item. Only user turns have
  /// one, because each request ends with a user turn and that's what the next one can reuse.
  var markerOffset: Int?
}

/// What the messages so far leave open. It decides how the next item is written.
struct Joint: Sendable, Equatable {
  enum Role: Sendable { case user, assistant }

  struct Call: Sendable, Equatable {
    /// As Wingsuit knows it, and as it stands in the messages.
    var id: String
    var wireID: String
    var toolset: String?
    var name: String
  }

  var lastRole: Role?
  /// Calls of the last assistant message that have no result yet.
  var openCalls: [Call] = []
  /// A safety classifier stopped the last reply.
  var followsRefusal = false
  /// The API paused its own reply and wants it back with nothing after it.
  var isPaused = false
  /// IDs of screenshot calls Wingsuit wrote itself. They must not repeat.
  var ownCallIDs: [String] = []
}

/// Turns conversation items into the entries of the `messages` array.
///
/// The same items always give the same bytes, and a longer conversation starts with the bytes of the
/// shorter one. The prompt cache saves money because of that, and the 5.6 models insist on it: they
/// reject a request whose earlier turns changed.
///
/// Everything read from the screen travels inside tool results, where the model expects data and not
/// instructions. That's the documentation's advice against prompt injection. It also asks not to put
/// text after tool results as a habit, because the model then learns to end its turn there; only the
/// user's own words go there.
struct MessageEncoder: Sendable, Hashable {
  /// The request declares the computer toolset.
  var hasComputerTools = true
  /// The request declares any tools. Without them, calls in the history can't be sent.
  var hasTools = true
  /// Leaves out pictures and element lists, for the pruning that stands in for compaction.
  var omitsScreen = false
  /// Turns without a tool result to carry the screen get a `screenshot` call written by Wingsuit
  /// itself, and the screen is its result. The documentation describes this for untrusted text
  /// ("Write the tool call yourself"). Turned off, the screen goes into the user message.
  var answersOwnScreenshot = true

  /// Image limits of the models that take the toolset. The API rejects larger pictures in tool
  /// results instead of scaling them, and a rejected turn would block the conversation for good.
  static let longestEdge = 2576
  static let maximumVisualTokens = 4784
  /// The API's limit is 10 MB of Base64.
  static let maximumImageBytes = 7_500_000

  static let screenLeftOut = "[The screen at this point was left out to save space.]"

  // MARK: Items

  func encode(_ item: ConversationItem, after joint: Joint) -> (Segment, Joint) {
    switch item {
    case .compacted(let history): encode(history)
    case .assistant(let turn): encode(turn, after: joint)
    case .user(let turn): encode(turn, after: joint)
    }
  }

  /// What a request needs after its last item: it has to end with a user message that answers every
  /// call. The agent loop sees to that; this covers a turn it couldn't complete.
  func closing(after joint: Joint) -> Segment {
    guard joint.lastRole == .assistant, !joint.isPaused else { return Segment() }
    var list = MessageList()
    writeBridge(after: joint, into: &list)
    return Segment(bytes: list.data)
  }

  private func encode(_ history: CompactedHistory) -> (Segment, Joint) {
    var joint = Joint()
    guard history.providerID == ClaudeModelProvider.providerID,
      let record = HistoryRecord(history.rawContent)
    else {
      // Another provider's summary. Its text is all there is.
      let summary = history.summary.flatMap(Self.usable) ?? "Not available."
      var list = MessageList()
      list.user { $0.text("Summary of the conversation so far:\n\(summary)") }
      joint.lastRole = .user
      return (Segment(bytes: list.data), joint)
    }
    switch record {
    case .summary(let content):
      var list = MessageList()
      list.assistant(content)
      // The block stands where user messages were, so a reply may follow it directly.
      joint.lastRole = .user
      return (Segment(bytes: list.data), joint)
    case .pruned(let messages, _):
      joint.lastRole = .user
      return (Segment(bytes: messages), joint)
    }
  }

  // MARK: Assistant turns

  private func encode(_ turn: AssistantTurn, after joint: Joint) -> (Segment, Joint) {
    var next = joint
    next.followsRefusal = if case .refusal = turn.stopReason { true } else { false }
    guard let (content, calls) = content(of: turn) else { return (Segment(), next) }
    var list = MessageList()
    writeBridge(after: joint, into: &list)
    list.assistant(content)
    next.lastRole = .assistant
    next.openCalls = calls
    next.isPaused = turn.stopReason == .pauseTurn
    return (Segment(bytes: list.data), next)
  }

  /// The content array to send back, or nil when there's nothing the API would take.
  private func content(of turn: AssistantTurn) -> (Data, [Joint.Call])? {
    let isOurs = turn.providerID == ClaudeModelProvider.providerID
    if hasTools || turn.toolCalls.isEmpty {
      // A refused reply without actions leaves the history: while it's there, the model keeps
      // refusing. With actions it has to stay, because their results refer to it.
      if case .refusal = turn.stopReason, turn.toolCalls.isEmpty { return nil }
      if isOurs, turn.rawContent.first == UInt8(ascii: "["), turn.rawContent.count > 2 {
        let calls = turn.toolCalls.map {
          Joint.Call(id: $0.id, wireID: $0.id, toolset: $0.toolset, name: $0.name)
        }
        return (turn.rawContent, calls)
      }
    }
    // Written by another provider, or a reply that broke off and was put together from its calls.
    // Its text and calls can be sent; they don't disturb Claude's own earlier thinking.
    var blocks = BlockList()
    if let text = Self.usable(turn.text) { blocks.text(text) }
    var calls: [Joint.Call] = []
    if hasTools {
      for call in turn.toolCalls {
        let written = Joint.Call(
          id: call.id, wireID: Self.wireID(call.id), toolset: call.toolset, name: call.name)
        blocks.toolUse(written, input: Self.input(of: call))
        calls.append(written)
      }
    }
    return blocks.isEmpty ? nil : (blocks.array, calls)
  }

  private static func input(of call: ToolCall) -> Data {
    if case .success(let action) = call.action {
      return ToolCodec.encodeInput(action).serialized()
    }
    return ReplyAssembler.validInput(call.inputText) ?? Data("{}".utf8)
  }

  /// IDs may only hold letters, digits, `_` and `-`.
  static func wireID(_ id: String) -> String {
    let isAllowed = { (byte: UInt8) in
      switch byte {
      case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
        UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "_"), UInt8(ascii: "-"):
        true
      default: false
      }
    }
    if !id.isEmpty, id.utf8.allSatisfy(isAllowed) { return id }
    return String(
      decoding: Array("call_".utf8) + id.utf8.map { isAllowed($0) ? $0 : UInt8(ascii: "_") },
      as: UTF8.self)
  }

  /// Answers calls nobody answered, or stands between two replies in a row.
  private func writeBridge(after joint: Joint, into list: inout MessageList) {
    guard joint.lastRole == .assistant, !joint.isPaused else { return }
    list.user { blocks in
      if joint.openCalls.isEmpty {
        blocks.text(Prompts.goOn)
      } else {
        for call in joint.openCalls {
          blocks.toolResult(call, isError: true) { $0.text(ActionResult.notExecutedMessage) }
        }
      }
    }
  }

  // MARK: User turns

  private func encode(_ turn: UserTurn, after joint: Joint) -> (Segment, Joint) {
    var next = joint
    next.openCalls = []
    next.followsRefusal = false
    next.isPaused = false

    let answers = joint.openCalls.map { call in
      // The API wants every call answered. A missing result means the action didn't run.
      (call, turn.results.first { $0.callID == call.id }?.result ?? .notExecuted)
    }
    var screen = Screen(turn, encoder: self)
    // Results of calls that aren't in the history, after a reply that broke off.
    for result in turn.results where !joint.openCalls.contains(where: { $0.id == result.callID }) {
      screen.addStray(result.result)
    }

    var words = BlockList()
    for case .example(let text) in turn.content where Self.usable(text) != nil {
      words.text(ScreenData.wrap(text, tag: ScreenData.exampleTag))
    }
    if joint.followsRefusal { words.text(Prompts.afterRefusal) }
    let instructions = turn.content.compactMap { content -> String? in
      if case .instruction(let text) = content { Self.usable(text) } else { nil }
    }

    var list = MessageList()
    let isCarriedByResult = answers.last.map { !$0.1.isError } ?? false
    let isAnswerToOwnCall =
      !isCarriedByResult && screen.hasPictures && hasComputerTools && answersOwnScreenshot
      && !(joint.lastRole == nil && instructions.isEmpty && words.isEmpty)

    let hasUserMessage =
      !answers.isEmpty || !words.isEmpty || !instructions.isEmpty
      || (!isAnswerToOwnCall && !screen.isEmpty)
    if hasUserMessage {
      list.user { blocks in
        for index in answers.indices {
          let (call, result) = answers[index]
          let carried = index == answers.count - 1 && isCarriedByResult ? screen : nil
          write(result, of: call, with: carried, into: &blocks)
        }
        // Without a result to carry it, the screen goes before the user's words: the question
        // belongs at the end.
        if !isCarriedByResult, !isAnswerToOwnCall { screen.write(into: &blocks) }
        blocks.append(words)
        for text in instructions { blocks.text(text) }
      }
    }
    if isAnswerToOwnCall {
      var id = screen.callID(after: instructions)
      while next.ownCallIDs.contains(id) { id += "_" }
      next.ownCallIDs.append(id)
      let call = Joint.Call(
        id: id, wireID: id, toolset: ToolCodec.toolsetName, name: ComputerAction.screenshot.name)
      var use = BlockList()
      use.toolUse(call, input: Data("{}".utf8))
      list.assistant(use.array)
      list.user { blocks in
        blocks.toolResult(call, isError: false) { screen.write(into: &$0) }
      }
    }
    guard !list.isEmpty else { return (Segment(), next) }
    next.lastRole = .user
    // Every user message ends with `}]}`, and the marker goes inside the last block.
    return (Segment(bytes: list.data, markerOffset: list.data.count - 3), next)
  }

  private func write(
    _ result: ActionResult, of call: Joint.Call, with screen: Screen?, into blocks: inout BlockList
  ) {
    let texts = result.content.compactMap { content -> String? in
      if case .text(let text) = content { Self.usable(text) } else { nil }
    }
    let pictures = result.content.compactMap { content -> EncodedImage? in
      if case .image(let image) = content { image } else { nil }
    }
    if result.isError {
      // The API takes nothing but text in a failed result.
      let message = texts.isEmpty ? "Failed." : texts.joined(separator: "\n")
      blocks.toolResult(call, isError: true) { $0.text(message) }
      return
    }
    blocks.toolResult(call, isError: false) { content in
      for text in texts { content.text(text) }
      if texts.isEmpty, pictures.isEmpty { content.text("OK") }
      let screen = screen ?? Screen(encoder: self)
      let label = call.name == ComputerAction.zoom(region: .unit).name ? "Close-up" : nil
      screen.write(into: &content, afterPictures: pictures, labelled: label)
    }
  }

  /// The text as the API takes it: without NUL characters, or nil when only blanks remain.
  static func usable(_ text: String) -> String? {
    let text = text.utf8.contains(0) ? text.replacing("\0", with: "") : text
    return text.contains { !$0.isWhitespace } ? text : nil
  }

  /// Why a picture can't be sent, or nil.
  static func problem(with image: EncodedImage) -> String? {
    let size = image.size
    if image.data.isEmpty { return "it's empty" }
    if size.longEdge > longestEdge || size.visualTokens > maximumVisualTokens
      || image.data.count > maximumImageBytes
    {
      return "\(size.width)x\(size.height) is too large"
    }
    return nil
  }
}

extension ImageRect {
  fileprivate static let unit = ImageRect(x0: 0, y0: 0, x1: 1, y1: 1)
}

// MARK: - The screen

/// What the Mac looked like when a turn was sent: facts such as the element list, the frames that show
/// how it got there, and the newest full screenshot.
private struct Screen {
  var encoder: MessageEncoder
  var facts: [String] = []
  var frames: [(image: EncodedImage, note: String?)] = []
  var now: (image: EncodedImage, note: String?)?

  init(encoder: MessageEncoder) { self.encoder = encoder }

  init(_ turn: UserTurn, encoder: MessageEncoder) {
    self.encoder = encoder
    var pictures: [(image: EncodedImage, note: String?)] = []
    for content in turn.content {
      switch content {
      case .context(let text):
        if let text = MessageEncoder.usable(text) { facts.append(text) }
      case .image(let image, let note): pictures.append((image, note))
      case .instruction, .example: break
      }
    }
    // The model's coordinates refer to the largest picture, as in `Conversation.coordinateGeometry`.
    // The smaller ones show motion and come first, in the order they happened.
    guard let width = pictures.map(\.image.size.width).max(),
      let newest = pictures.lastIndex(where: { $0.image.size.width == width })
    else { return }
    now = pictures.remove(at: newest)
    frames = pictures
  }

  var isEmpty: Bool { facts.isEmpty && !hasPictures }
  var hasPictures: Bool { now != nil || !frames.isEmpty }

  /// Adds the result of an action whose reply broke off before it could be recorded.
  mutating func addStray(_ result: ActionResult) {
    let outcome = result.isError ? "failed" : "ran"
    let text = result.text.isEmpty ? "" : ": \(result.text)"
    facts.append("An action from the reply that broke off \(outcome)\(text)")
    guard now == nil else { return }
    for case .image(let image) in result.content { now = (image, nil) }
  }

  func write(into blocks: inout BlockList) {
    write(into: &blocks, afterPictures: [], labelled: nil)
  }

  /// `own` are pictures that belong to the result itself, such as the answer to `screenshot`. They're
  /// newer than the frames, so they come after them.
  func write(into blocks: inout BlockList, afterPictures own: [EncodedImage], labelled: String?) {
    if encoder.omitsScreen {
      if !isEmpty || !own.isEmpty { blocks.text(MessageEncoder.screenLeftOut) }
      return
    }
    if !facts.isEmpty { blocks.text(ScreenData.wrap(facts.joined(separator: "\n\n"))) }
    for (index, frame) in frames.enumerated() {
      let note = Self.line(frame.note) ?? Self.age(of: frame.image, before: now?.image ?? own.last)
      write(
        frame.image,
        label: "Frame \(index + 1)/\(frames.count) on the way" + (note.map { ": \($0)" } ?? ""),
        into: &blocks)
    }
    // The answer to `screenshot` and the picture attached to the turn are often the same frame.
    let isRepeated = own.contains { image in
      image.frameSequence == now?.image.frameSequence && image.geometry == now?.image.geometry
    }
    let current = isRepeated ? nil : now
    let count = frames.count + own.count + (current == nil ? 0 : 1)
    for image in own {
      write(
        image, label: labelled ?? (count > 1 ? Self.title(of: image) : nil), into: &blocks)
    }
    if let current {
      let title = count > 1 ? Self.title(of: current.image) : nil
      let label = [title, Self.line(current.note)].compactMap(\.self).joined(separator: ": ")
      write(current.image, label: label.isEmpty ? nil : label, into: &blocks)
    }
  }

  private func write(_ image: EncodedImage, label: String?, into blocks: inout BlockList) {
    if let problem = MessageEncoder.problem(with: image) {
      Log.provider.fault("left a picture out of a request: \(problem, privacy: .public)")
      blocks.text("[A picture is missing here: \(problem).]")
      return
    }
    if let label { blocks.text(label) }
    blocks.image(image)
  }

  private static func title(of image: EncodedImage) -> String {
    "Screen now, \(image.size.width)x\(image.size.height)"
  }

  private static func line(_ note: String?) -> String? {
    guard let note else { return nil }
    let line = note.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    return line.isEmpty ? nil : ScreenData.neutralized(line)
  }

  private static func age(of image: EncodedImage, before newer: EncodedImage?) -> String? {
    guard let newer, newer.capturedAt > image.capturedAt else { return nil }
    return "\(Int(newer.capturedAt.milliseconds(since: image.capturedAt))) ms before the screen now"
  }

  /// An ID for the screenshot call Wingsuit writes itself: the same turn always gets the same one.
  func callID(after instructions: [String]) -> String {
    var hash = SHA256()
    for text in instructions + facts {
      hash.update(data: Data(text.utf8))
      hash.update(data: [0])
    }
    for picture in frames.map(\.image) + [now?.image].compactMap(\.self) {
      hash.update(data: Data("\(picture.frameSequence) \(picture.capturedAt.nanoseconds)".utf8))
    }
    let code = hash.finalize().prefix(8)
      .map { byte in (byte < 16 ? "0" : "") + String(byte, radix: 16) }.joined()
    return "toolu_wingsuit_\(code)"
  }
}

// MARK: - Writing messages

/// Messages joined by commas.
private struct MessageList {
  private var json = JSONWriter()

  var data: Data { json.data }
  var isEmpty: Bool { json.data.isEmpty }

  mutating func user(_ body: (inout BlockList) -> Void) {
    var blocks = BlockList()
    body(&blocks)
    guard !blocks.isEmpty else { return }
    if !isEmpty { json.raw(",") }
    json.raw("{\"role\":\"user\",\"content\":")
    json.raw(blocks.array)
    json.raw("}")
  }

  /// `content` is a whole content array.
  mutating func assistant(_ content: Data) {
    if !isEmpty { json.raw(",") }
    json.raw("{\"role\":\"assistant\",\"content\":")
    json.raw(content)
    json.raw("}")
  }
}

/// Content blocks joined by commas.
private struct BlockList {
  private var json = JSONWriter()

  var isEmpty: Bool { json.data.isEmpty }

  var array: Data {
    var result = JSONWriter(capacity: json.data.count + 2)
    result.raw("[")
    result.raw(json.data)
    result.raw("]")
    return result.data
  }

  mutating func append(_ other: BlockList) {
    guard !other.isEmpty else { return }
    separate()
    json.raw(other.json.data)
  }

  mutating func text(_ text: String) {
    separate()
    json.raw("{\"type\":\"text\",\"text\":")
    json.string(text)
    json.raw("}")
  }

  mutating func image(_ image: EncodedImage) {
    separate()
    json.raw("{\"type\":\"image\",\"source\":{\"type\":\"base64\",\"media_type\":")
    json.string(image.format.mediaType)
    json.raw(",\"data\":")
    json.base64(image.data)
    json.raw("}}")
  }

  mutating func toolUse(_ call: Joint.Call, input: Data) {
    separate()
    json.raw("{\"type\":\"tool_use\",\"id\":")
    json.string(call.wireID)
    json.raw(",\"name\":")
    json.string(call.name)
    if let toolset = call.toolset {
      json.raw(",\"toolset_name\":")
      json.string(toolset)
    }
    json.raw(",\"input\":")
    json.raw(input)
    json.raw("}")
  }

  mutating func toolResult(
    _ call: Joint.Call, isError: Bool, _ content: (inout BlockList) -> Void
  ) {
    var blocks = BlockList()
    content(&blocks)
    separate()
    json.raw("{\"type\":\"tool_result\",\"tool_use_id\":")
    json.string(call.wireID)
    if let toolset = call.toolset {
      json.raw(",\"toolset_name\":")
      json.string(toolset)
    }
    if isError { json.raw(",\"is_error\":true") }
    json.raw(",\"content\":")
    json.raw(blocks.array)
    json.raw("}")
  }

  private mutating func separate() {
    if !isEmpty { json.raw(",") }
  }
}
