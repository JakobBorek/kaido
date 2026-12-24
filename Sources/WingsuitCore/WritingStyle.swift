import Foundation

/// How the user writes, so messages and emails written for them sound like them.
public struct WritingStyle: Sendable, Hashable, Codable {
  public var isOn = true
  /// A few lines in plain words. Learned from the samples, and the user's to change.
  public var summary = ""
  /// Texts of their own, newest last. They stay in the settings on this Mac.
  public var samples: [String] = []

  public static let mostSamples = 8
  public static let longestSample = 3000
  public static let longestSummary = 1500

  public init(isOn: Bool = true, summary: String = "", samples: [String] = []) {
    self.isOn = isOn
    self.summary = summary
    self.samples = samples
  }

  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    isOn = (try? values.decodeIfPresent(Bool.self, forKey: .isOn)) ?? true
    summary = (try? values.decodeIfPresent(String.self, forKey: .summary)) ?? ""
    samples = (try? values.decodeIfPresent([String].self, forKey: .samples)) ?? []
  }

  /// What the model reads. Every request carries it, so only the newest samples go along, and only their start.
  public var instructions: String? {
    let summary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
    guard isOn, !summary.isEmpty || !samples.isEmpty else { return nil }
    var parts = [
      """
      When you write something as the user (a message, an email, a post, a text), write it the way they write, \
      not the way you do: their greeting, length, punctuation, capitals and words, in the language that fits the \
      recipient. Nobody should notice that it wasn't them. What they dictate word for word stays as it is. This \
      isn't about how you talk to them.
      """
    ]
    if !summary.isEmpty { parts.append("Their style:\n\(summary)") }
    if !samples.isEmpty {
      let texts = samples.suffix(3).map { "<their_text>\n\($0.prefix(700))\n</their_text>" }
      parts.append(
        "Texts they wrote. Take over the style, never what's in them:\n"
          + texts.joined(separator: "\n"))
    }
    return parts.joined(separator: "\n")
  }
}

/// Reads the user's own texts and says how they write. Asks the chosen model once.
public protocol StyleLearning: Sendable {
  func describe(_ samples: [String]) async throws -> String
}

public enum StyleError: Error, Sendable, Equatable {
  /// The spending limit is reached.
  case limit
  case unavailable
}
