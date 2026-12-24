import Foundation
import WingsuitCore

/// What `CompactedHistory.rawContent` holds when Claude's provider made it.
enum HistoryRecord: Equatable {
  /// The content array of a compaction reply, exactly as the API sent it. Every request that carries
  /// it needs the compaction beta.
  case summary(content: Data)
  /// The older messages without pictures and element lists, for when there was no summary to get.
  /// `startsWithSummary` when an earlier summary is still at the front.
  case pruned(messages: Data, startsWithSummary: Bool)

  private static let prunedStart = Data("{\"pruned\":[".utf8)
  private static let prunedAfterSummaryStart = Data("{\"summary_and_pruned\":[".utf8)
  private static let prunedEnd = Data("]}".utf8)

  init?(_ data: Data) {
    if data.first == UInt8(ascii: "["), data.count > 2 {
      self = .summary(content: data)
      return
    }
    for (start, startsWithSummary) in [
      (Self.prunedStart, false), (Self.prunedAfterSummaryStart, true),
    ] where data.starts(with: start) && data.count > start.count + Self.prunedEnd.count {
      self = .pruned(
        messages: Data(data.dropFirst(start.count).dropLast(Self.prunedEnd.count)),
        startsWithSummary: startsWithSummary)
      return
    }
    return nil
  }

  var data: Data {
    switch self {
    case .summary(let content): content
    case .pruned(let messages, let startsWithSummary):
      (startsWithSummary ? Self.prunedAfterSummaryStart : Self.prunedStart) + messages
        + Self.prunedEnd
    }
  }

  /// The record at the start of a conversation, when Claude's provider made one.
  init?(startOf conversation: Conversation) {
    guard case .compacted(let history) = conversation.items.first,
      history.providerID == ClaudeModelProvider.providerID
    else { return nil }
    self.init(history.rawContent)
  }

  static func holdsSummary(_ conversation: Conversation) -> Bool {
    switch HistoryRecord(startOf: conversation) {
    case .summary: true
    case .pruned(_, let startsWithSummary): startsWithSummary
    case nil: false
    }
  }

  static func isPruned(_ conversation: Conversation) -> Bool {
    if case .pruned = HistoryRecord(startOf: conversation) { true } else { false }
  }
}

extension Conversation {
  /// The first `count` items as a conversation of their own.
  func prefix(_ count: Int) -> Conversation {
    var result = Conversation()
    for item in items.prefix(count) {
      switch item {
      case .compacted(let history): result.compact(first: 0, into: history)
      case .user(let turn): result.append(turn)
      case .assistant(let turn): result.append(turn)
      }
    }
    return result
  }

  /// What was said and done, in plain text without pictures. It lets another provider carry on after
  /// pruning.
  var transcript: String {
    items.compactMap { item -> String? in
      switch item {
      case .compacted(let history): return history.summary
      case .user(let turn):
        let words = turn.content.compactMap { content -> String? in
          if case .instruction(let text) = content { "User: \(text)" } else { nil }
        }
        return words.isEmpty ? nil : words.joined(separator: "\n")
      case .assistant(let turn):
        let steps = turn.toolCalls.map { "Did: \($0.name) \($0.inputText)" }
        let lines = (turn.text.isEmpty ? [] : ["Assistant: \(turn.text)"]) + steps
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
      }
    }.joined(separator: "\n")
  }
}

/// How big a conversation is, counted here. The API's own count is better, but it's missing before
/// the first reply and out of date right after a compaction.
struct ConversationSize: Equatable {
  /// Tools, the toolset and the system prompt.
  static let fixedTokens = 9_000

  var textBytes = 0
  var visualTokens = 0
  var pictures = 0
  /// As sent: Base64.
  var pictureBytes = 0

  init(_ conversation: Conversation) {
    for item in conversation.items {
      switch item {
      case .compacted(let history): textBytes += history.rawContent.count
      case .assistant(let turn): textBytes += max(turn.rawContent.count, turn.text.utf8.count)
      case .user(let turn):
        for result in turn.results {
          for content in result.result.content {
            switch content {
            case .text(let text): textBytes += text.utf8.count
            case .image(let image): add(image)
            }
          }
        }
        for content in turn.content {
          switch content {
          case .instruction(let text), .context(let text), .example(let text):
            textBytes += text.utf8.count
          case .image(let image, let note):
            add(image)
            textBytes += note?.utf8.count ?? 0
          }
        }
      }
    }
  }

  private mutating func add(_ image: EncodedImage) {
    visualTokens += image.size.visualTokens
    pictures += 1
    pictureBytes += (image.data.count + 2) / 3 * 4
  }

  /// About four bytes of text make a token.
  var tokenEstimate: Int { Self.fixedTokens + visualTokens + textBytes / 4 }

  /// More than it can be: coordinates and other dense text take a token for every byte and a half.
  var tokenCeiling: Int { Self.fixedTokens + visualTokens + textBytes * 2 / 3 }
}

/// When to compact and where to cut (D-009).
///
/// The context window holds a million tokens, but a long history is slow long before that: every
/// request uploads all of it, pictures included. So compaction is worth it early, at a quiet moment,
/// and only necessary near the API's limits.
enum CompactionPolicy {
  static let recommendedTokens = 100_000
  /// About 45 screenshots. On a 20 Mbit/s line that's three seconds of upload for each step.
  static let recommendedPictureBytes = 8_000_000
  /// Share of the context window that must stay free for the reply and for compacting itself.
  static let requiredShare = 0.8
  /// The API takes 128 MB per request.
  static let requiredPictureBytes = 110_000_000

  /// The newest user turns stay word for word, with their pictures. A summary has none.
  static let keptUserTurns = 2

  /// The documentation asks for at least 16,000: Opus 5.6 writes long summaries, and thinking counts.
  static let summaryTokens = 16_000
  static let longSummaryTokens = 64_000

  static func advice(
    for conversation: Conversation, lastUsage: TokenUsage?
  ) -> CompactionAdvice {
    let size = ConversationSize(conversation)
    // The reply is part of the next prompt too. Right after a compaction the last count still
    // describes the long history, which the ceiling gives away.
    let reported = lastUsage.map { $0.promptTokens + $0.output }
    let tokens = min(reported ?? size.tokenEstimate, size.tokenCeiling)
    let traits = ModelTraits(conversation.lastAssistantTurn?.model ?? "")
    if Double(tokens) >= Double(traits.contextWindow) * requiredShare
      || size.pictures >= traits.maximumPictures * 9 / 10
      || size.pictureBytes >= requiredPictureBytes
    {
      return cut(in: conversation.items) == nil ? .unnecessary : .required
    }
    if tokens >= min(recommendedTokens, traits.contextWindow / 2)
      || size.pictureBytes >= recommendedPictureBytes
    {
      return cut(in: conversation.items) == nil ? .unnecessary : .recommended
    }
    return .unnecessary
  }

  /// How many items to summarize, or nil when there's nothing worth it.
  ///
  /// The cut lies between a user turn and the reply to it: that's a request sent before, so no call
  /// is left open, the prompt cache still has it, and the thinking in the kept turns stays valid.
  static func cut(in items: [ConversationItem]) -> Int? {
    var userTurns = 0
    for index in items.indices.reversed() {
      if case .user = items[index] { userTurns += 1 }
      guard userTurns >= keptUserTurns, index > 0, case .user = items[index - 1],
        !MessageEncoder().encode(items[index], after: Joint()).0.bytes.isEmpty,
        case .assistant = items[index]
      else { continue }
      return index
    }
    return nil
  }
}

/// What Wingsuit has to know about a model that the API doesn't say in a reply.
struct ModelTraits: Equatable {
  /// Whether `computer_toolset_20260801` works on it.
  var takesComputerToolset: Bool
  var contextWindow: Int
  /// Pictures per request.
  var maximumPictures: Int { contextWindow > 200_000 ? 600 : 100 }

  /// Whether it can act without thinking first. The larger current models refuse that.
  var canSkipThinking = false

  /// `claude-opus-5-6` and the like. Unknown names count as current models: new ones keep coming.
  init(_ id: String) {
    let parts = id.split(separator: "-")
    let numbers = parts.compactMap { Int($0) }
    guard parts.first == "claude", parts.count > 1 else {
      (takesComputerToolset, contextWindow) = (true, 1_000_000)
      return
    }
    // `claude-3-5-sonnet-…`: the first generations had the version before the name.
    let isOldStyle = Int(parts[1]) != nil
    let major = numbers.first ?? .max
    // A date can follow: `claude-opus-4-20250514` is version 4.0.
    let minor = numbers.count > 1 && numbers[1] < 100 ? numbers[1] : 0
    let isBefore48 = major < 4 || (major == 4 && minor < 8)
    takesComputerToolset = !isOldStyle && !isBefore48 && id != "claude-mythos-preview"
    canSkipThinking = !isOldStyle && parts[1] == "haiku" && major >= 5
    contextWindow =
      isOldStyle || major < 4 || (major == 4 && minor < 6) ? 200_000 : 1_000_000
  }
}
