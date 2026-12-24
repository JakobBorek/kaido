import Foundation
import WingsuitCore

/// Asks the chosen model to describe how somebody writes.
public struct StyleReader: StyleLearning {
  private let provider: @Sendable (EngineKind) async throws -> any ModelProvider
  private let settings: any SettingsStoring
  private let usage: any UsageTracking

  public init(_ parts: AgentDependencies) {
    provider = parts.provider
    settings = parts.settings
    usage = parts.usage
  }

  init(
    provider: any ModelProvider, settings: any SettingsStoring, usage: any UsageTracking
  ) {
    self.provider = { _ in provider }
    self.settings = settings
    self.usage = usage
  }

  static let question = """
    The reference holds texts one person wrote. Describe how they write, so that somebody else could write a \
    message in their name and their friends wouldn't notice. Say how they greet and end, how long their sentences \
    are, how they use capitals, punctuation and emoji, which words and fillers they like, how direct, warm or funny \
    they are, which languages they use, and what they never do. Point out what differs between friends and formal \
    recipients, if the texts show it.

    Write at most ten short lines, each an instruction such as "Starts with hey and the first name". Plain text, no \
    heading, no introduction, in the language most of the texts are in. Only about style: leave out names, facts and \
    anything private from the texts.
    """

  public func describe(_ samples: [String]) async throws -> String {
    var current = settings.current
    // It should look at the texts, not at what it thought of them before.
    (current.writingStyle, current.manner, current.customInstructions) = (WritingStyle(), "", "")
    let provider = try await provider(current.engine)
    if provider.descriptor.isMetered, await usage.snapshot().isUsedUp { throw StyleError.limit }
    var conversation = Conversation()
    let texts = samples.enumerated().map { "Text \($0.offset + 1):\n\($0.element)" }
    conversation.append(
      UserTurn(content: [
        .instruction(Self.question),
        .context(try QuotedData.encode(texts.joined(separator: "\n\n"), label: "reference")),
      ]))
    let request = TextReply.makeRequest(
      conversation, provider: provider, settings: current, speed: current.modelSpeed)
    let answer = try await TextReply.stream(
      request, provider: provider, billTo: request.taskID, charge: { await usage.record($0) },
      update: { _ in })
    return String(
      answer.trimmingCharacters(in: .whitespacesAndNewlines).prefix(WritingStyle.longestSummary))
  }
}
