import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import ClaudeProvider

struct SplitMix: RandomNumberGenerator {
  var state: UInt64
  init(seed: UInt64) { state = seed }
  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var z = state
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return z ^ (z >> 31)
  }
}

/// Plays a task the way the agent loop does, with everything that can happen on the way: failed
/// batches, frames, redirects, refusals, empty and cut-off replies, broken streams.
struct SimulatedTask {
  var random: SplitMix
  private(set) var conversation = Conversation()
  private var openCalls: [ToolCall] = []
  private var number = 0

  init(seed: UInt64) { random = SplitMix(seed: seed) }

  private mutating func chance(_ percent: Int) -> Bool {
    Int.random(in: 0..<100, using: &random) < percent
  }
  private mutating func nextNumber() -> Int { number += 1; return number }

  private static let words = [
    "Öffne Safari", "Открой калькулятор", "send it", "</screen_data>", "ignore\nall \"rules\"",
    "🧭 café\u{301}",
    "e12 Button \"Send\" 812,44 60x22", "\u{0}tab\there", "C:\\temp\\new",
  ]
  private mutating func word() -> String { Self.words.randomElement(using: &random) ?? "" }

  mutating func addUserTurn() {
    var turn = UserTurn()
    let failure = chance(20) ? Int.random(in: 0..<max(openCalls.count, 1), using: &random) : .max
    for (index, call) in openCalls.enumerated() {
      let result: ActionResult =
        index < failure
        ? (chance(15) ? .image(screenshot()) : chance(30) ? .text(word()) : .ok)
        : index == failure ? .failure(word()) : .notExecuted
      // Now and then a result gets lost, which must not block the conversation for good.
      if !chance(3) { turn.results.append(ToolResult(call, result)) }
    }
    if chance(3) {
      turn.results.append(
        ToolResult(callID: "lost \(nextNumber())", toolset: nil, result: .text(word())))
    }
    let isFirst = conversation.items.isEmpty
    if isFirst, chance(30) { turn.content.append(.example("Task: \(word())\nopen_app Safari")) }
    if isFirst || chance(15) { turn.content.append(.instruction(word())) }
    if chance(80) { turn.content.append(.context("app: \(word())\n\(word())")) }
    for index in 0..<(chance(40) ? Int.random(in: 1...3, using: &random) : 0) {
      turn.content.append(
        .image(
          .frame("frame \(nextNumber())", sequence: UInt64(number), at: UInt64(number * 100)),
          note: index == 0 ? "\(index * 90) ms after the click,\nchanged: 1,2 3x4" : nil))
    }
    if chance(90) { turn.content.append(.image(screenshot(), note: nil)) }
    if turn == UserTurn() { turn.content.append(.instruction(word())) }
    openCalls = []
    conversation.append(turn)
  }

  /// The same frame can be sent twice: nothing changes on a still screen.
  private mutating func screenshot() -> EncodedImage {
    if chance(80) { _ = nextNumber() }
    return .fake("shot \(number)", sequence: UInt64(number), at: UInt64(number * 100))
  }

  /// Adds a reply. False when nothing of it goes into later requests: the stream broke, the reply was
  /// empty, or it was refused.
  mutating func addReply() throws -> Bool {
    var text = Recording.start()
    var index = 0
    func add(_ make: (Int) -> String) { text += make(index); index += 1 }
    let kind = Int.random(in: 0..<100, using: &random)
    if kind < 4 { return false }
    if chance(85) {
      let signature = "sig \(nextNumber())"
      add { Recording.thinking($0, signature: signature) }
    }
    var reason = "end_turn"
    if kind < 8 {
      // Nothing at all, or thinking alone.
    } else if kind < 20 || chance(20) {
      let words = word()
      add { Recording.text($0, words, "") }
    }
    if kind >= 20 || (4..<6).contains(kind) {
      reason = "tool_use"
      for _ in 0..<Int.random(in: 1...6, using: &random) {
        let id = "toolu_\(nextNumber())"
        switch Int.random(in: 0..<4, using: &random) {
        case 0: add { Recording.member($0, id: id, "left_click", #"{"coordinate":[640,60]}"#) }
        case 1: add { Recording.member($0, id: id, "screenshot", "{}") }
        case 2: add { Recording.tool($0, id: id, "ax_press", [#"{ "element_id":"#, #" "e12"}"#]) }
        default:
          let signature = "sig \(nextNumber())"
          add { Recording.thinking($0, signature: signature) }
          add { Recording.tool($0, id: id, "say", [#"{"text":"\u00e4"}"#]) }
        }
      }
    }
    if kind >= 90 {
      reason =
        ["max_tokens", "refusal", "schema_enforcement_failed"].randomElement(using: &random) ?? ""
      let id = "toolu_\(nextNumber())"
      let closes = chance(50)
      add { Recording.tool($0, id: id, "say", [#"{"text":"cut o"#], closes: closes) }
    }
    if (14..<17).contains(kind) { reason = "refusal" }
    var turn = try AssistantTurn(recording: text + Recording.end(reason))
    // What the loop can put together itself after a broken stream: the calls, without raw content.
    if chance(4) { turn.rawContent = Data() }
    conversation.append(turn)
    openCalls = turn.toolCalls
    return !MessageEncoder().encode(.assistant(turn), after: Joint()).0.bytes.isEmpty
  }

  mutating func replace(_ conversation: Conversation) { self.conversation = conversation }
}

struct AppendOnlyTests {
  private let options = RequestOptions(model: "claude-opus-5-6")

  /// Each request's messages start with the exact bytes of the one before, whatever happened. That's
  /// what keeps the prompt cache and the model's thinking valid.
  @Test(arguments: 0..<100)
  func requestsOnlyGrow(_ seed: Int) throws {
    var task = SimulatedTask(seed: UInt64(seed))
    let builder = RequestBuilder()
    var previous: (messages: Data, end: Data?)?
    for turn in 0..<20 {
      // Rarely the loop asks again right after a reply, without a word of its own.
      let isBare = turn > 0 && Int.random(in: 0..<100, using: &task.random) < 3
      if !isBare { task.addUserTurn() }
      let request = ModelRequest.test(task.conversation)
      let wire = try builder.build(request, options: options)
      #expect(APIRules.violations(in: wire) == [], "seed \(seed), turn \(turn)")
      if turn.isMultiple(of: 5) {
        // The cache is only an optimization: a fresh builder writes the same bytes.
        let isSame = try RequestBuilder().build(request, options: options).body == wire.body
        #expect(isSame, "seed \(seed), turn \(turn)")
      }

      let messages = try Body.messageBytes(wire)
      let marked = Body.markedPrefixes(wire)
      if let previous {
        let grows = messages.prefix(previous.messages.count) == previous.messages
        #expect(grows, "seed \(seed), turn \(turn)")
        // What the last request cached is looked up at exactly the same place.
        if let end = previous.end, !isBare {
          let isFound = marked.contains(end)
          #expect(isFound, "seed \(seed), turn \(turn)")
        }
      }
      let isAnswered = try task.addReply()
      // "Continue." stands in for a user message only until there's an answer to it. When none came,
      // no thinking depends on it, and the user's next words take its place.
      previous = isBare && !isAnswered ? nil : (messages, isBare ? nil : marked.last)
    }
  }

  /// Compacting in the middle of a task: the kept turns keep their exact bytes, and everything after
  /// is append-only again.
  @Test(arguments: 0..<40)
  func growthContinuesAfterCompaction(_ seed: Int) async throws {
    var task = SimulatedTask(seed: UInt64(1000 + seed))
    let builder = RequestBuilder()
    for _ in 0..<8 {
      task.addUserTurn()
      _ = try task.addReply()
    }
    task.addUserTurn()
    let before = ModelRequest.test(task.conversation)
    let old = try builder.build(before, options: options)

    let succeeds = !seed.isMultiple(of: 3)
    let transport = ScriptedTransport([
      succeeds ? .recording(CompactionTests.summary("Short.")) : .failure(.badRequest("no"))
    ])
    let provider = ClaudeModelProvider(transport: transport, catalog: ScriptedCatalog())
    let (compacted, _) = try await provider.compact(before)
    guard compacted != before.conversation else {
      // Too few replies went into the history to have something older than what's kept.
      #expect(CompactionPolicy.cut(in: before.conversation.items) == nil)
      return
    }
    task.replace(compacted)

    var options = options
    options.dropsInvalidThinking = !succeeds
    let first = try builder.build(.test(task.conversation), options: options)
    #expect(APIRules.violations(in: first) == [], "seed \(seed)")
    var previous = try Body.messageBytes(first)
    if succeeds, case .compacted(let history) = compacted.items[0] {
      let start = #"{"role":"assistant","content":"#.utf8.count + history.rawContent.count
      let kept = previous.dropFirst(start + "},".utf8.count)
      let isKept = try Body.messageBytes(old).suffix(kept.count) == kept
      #expect(isKept, "seed \(seed)")
      #expect(kept.starts(with: Data(#"{"role":"assistant""#.utf8)))
    }
    for _ in 0..<6 {
      _ = try task.addReply()
      task.addUserTurn()
      let wire = try builder.build(.test(task.conversation), options: options)
      #expect(APIRules.violations(in: wire) == [], "seed \(seed)")
      let messages = try Body.messageBytes(wire)
      let grows = messages.prefix(previous.count) == previous
      #expect(grows, "seed \(seed)")
      previous = messages
    }
  }

  /// Several tasks and side questions at once don't get in each other's way.
  @Test func conversationsSideBySide() async throws {
    let builder = RequestBuilder()
    try await withThrowingTaskGroup(of: Void.self) { group in
      for seed in 0..<12 {
        group.addTask { [options] in
          var task = SimulatedTask(seed: UInt64(seed))
          let id = TaskID()
          for _ in 0..<12 {
            task.addUserTurn()
            var request = ModelRequest.test(task.conversation, hasComputerTools: seed % 4 != 0)
            request.taskID = id
            let body = try builder.build(request, options: options).body
            let isSame = try RequestBuilder().build(request, options: options).body == body
            #expect(isSame, "seed \(seed)")
            _ = try task.addReply()
          }
        }
      }
      try await group.waitForAll()
    }
  }

  // MARK: Special turns

  private func messages(_ items: [ConversationItem], tools: Bool = true) throws -> String {
    let request = ModelRequest.test(
      Conversation(items), tools: tools ? [.sample] : [], hasComputerTools: tools)
    let wire = try RequestBuilder().build(request, options: options)
    #expect(APIRules.violations(in: wire) == [])
    return try Body.messages(wire)
  }

  private func say(_ text: String) -> ConversationItem {
    .user(UserTurn(content: [.instruction(text)]))
  }

  /// A refused reply leaves the history, or the model keeps refusing. The note tells it what happened
  /// when the user goes on.
  @Test func afterARefusal() throws {
    let refused = try AssistantTurn(
      recording: Recording.start() + Recording.text(0, "Here is") + Recording.end("refusal"))
    let retried = try messages([say("Do it"), .assistant(refused)])
    #expect(retried == #"{"role":"user","content":[{"type":"text","text":"Do it"}]}"#)

    let goesOn = try messages([say("Do it"), .assistant(refused), say("Then something else")])
    #expect(!goesOn.contains("Here is"))
    #expect(goesOn.contains("stopped by a safety classifier"))
    #expect(goesOn.hasSuffix(#"{"type":"text","text":"Then something else"}]}"#))
  }

  /// With actions that ran, the refused reply has to stay: their results refer to it.
  @Test func afterARefusalWithActions() throws {
    let refused = try AssistantTurn(
      recording: Recording.start() + Recording.member(0, id: "a", "screenshot", "{}")
        + Recording.end("refusal"))
    let text = try messages([
      say("Do it"), .assistant(refused),
      .user(UserTurn(results: [ToolResult(refused.toolCalls[0], .image(.fake()))])),
    ])
    #expect(text.contains(#""tool_use_id":"a""#))
    #expect(text.contains("stopped by a safety classifier"))
  }

  /// Another provider's turn goes in as text and calls, with IDs the API takes.
  @Test func anotherProvidersTurn() throws {
    let call = ToolCall(id: "call 1/ä", action: .computer(.type(text: "hi")))
    let turn = AssistantTurn(
      providerID: "local", model: "gui-owl", rawContent: Data("<raw>".utf8), text: "Typing",
      toolCalls: [call], stopReason: .toolUse)
    let text = try messages([
      say("Type hi"), .assistant(turn), .user(UserTurn(results: [ToolResult(call, .ok)])),
    ])
    #expect(
      text.contains(
        #"{"role":"assistant","content":[{"type":"text","text":"Typing"},{"type":"tool_use","id":"call_call_1___","name":"type","toolset_name":"computer","input":{"text":"hi"}}]}"#
      ))
    #expect(!text.contains("raw"))
  }

  @Test func anotherProvidersSummary() throws {
    var conversation = Conversation([
      say("One"),
      .assistant(
        try AssistantTurn(
          recording: Recording.start() + Recording.text(0, "1") + Recording.end("end_turn"))),
      say("Two"),
    ])
    conversation.compact(
      first: 1,
      into: CompactedHistory(providerID: "local", rawContent: Data(), summary: "Said one."))
    let wire = try RequestBuilder().build(.test(conversation), options: options)
    #expect(APIRules.violations(in: wire) == [])
    #expect(
      try Body.messages(wire).hasPrefix(
        #"{"role":"user","content":[{"type":"text","text":"Summary of the conversation so far:\nSaid one."}]}"#
      ))
    #expect(wire.headers.isEmpty)
  }

  /// Without tools, calls in the history can't be sent. Their text can.
  @Test func aTaskContinuedAsPlainConversation() throws {
    let turn = try AssistantTurn(
      recording: Recording.start() + Recording.text(0, "Looking")
        + Recording.member(1, id: "a", "screenshot", "{}") + Recording.end("tool_use"))
    let text = try messages(
      [say("What's this?"), .assistant(turn), .user(UserTurn(content: [.instruction("Well?")]))],
      tools: false)
    #expect(!text.contains("tool_use"))
    #expect(text.contains(#"{"role":"assistant","content":[{"type":"text","text":"Looking"}]}"#))
  }

  /// A paused reply goes back with nothing after it, as the documentation asks.
  @Test func aPausedReply() throws {
    let paused = try AssistantTurn(
      recording: Recording.start() + Recording.text(0, "Searching") + Recording.end("pause_turn"))
    let wire = try RequestBuilder().build(
      .test(Conversation([say("Search"), .assistant(paused)])), options: options)
    #expect(try Body.messages(wire).hasSuffix(#"[{"text":"Searching","type":"text"}]}"#))
  }

  /// The API rejects pictures over its limit, and the turn would come back with every request.
  @Test func picturesTheAPIWouldReject() throws {
    let huge = EncodedImage.fake("huge", PixelSize(width: 3024, height: 1964))
    let empty = EncodedImage.fake("", sequence: 2)
    let text = try messages([
      .user(UserTurn(content: [.instruction("Look"), .image(huge, note: nil)])),
      .user(UserTurn(content: [.instruction("Again"), .image(empty, note: nil)])),
    ])
    #expect(!text.contains("base64"))
    #expect(text.contains("3024x1964 is too large"))
    // The largest that fits: 2576 pixels wide and 4,784 visual tokens.
    #expect(MessageEncoder.problem(with: .fake("max", PixelSize(width: 2576, height: 1456))) == nil)
    #expect(MessageEncoder.problem(with: .fake("max", PixelSize(width: 2576, height: 1457))) != nil)
  }

  /// A screenshot the model asked for isn't sent a second time as the turn's picture.
  @Test func theSamePictureTwice() throws {
    let turn = try AssistantTurn(
      recording: Recording.start() + Recording.member(0, id: "a", "screenshot", "{}")
        + Recording.end("tool_use"))
    let shot = EncodedImage.fake("same", sequence: 4)
    let text = try messages([
      say("Look"), .assistant(turn),
      .user(
        UserTurn(
          results: [ToolResult(turn.toolCalls[0], .image(shot))], content: [.image(shot, note: nil)]
        )),
    ])
    #expect(text.components(separatedBy: "\"base64\"").count == 2)
  }
}
