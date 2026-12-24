import Foundation
import Testing
import WingsuitCore

@testable import SpeculationA

/// One sentence from `Corpus/transcripts.json`. The README there explains the format.
struct Transcript: Decodable, Sendable, CustomTestStringConvertible {
  struct Part: Decodable, Sendable {
    var kind: String
    var text: String
    var early: Bool
  }
  struct Update: Decodable, Sendable {
    var at: Double
    var stable: String
    var volatile: String
    var final: Bool
  }
  var id: Int
  var language: String
  var running: Bool
  var parts: [Part]
  var spokenEnd: Double
  var updates: [Update]

  var testDescription: String { "\(id): " + parts.map(\.text).joined(separator: " ~ ") }

  static let all: [Transcript] = {
    let file = URL(filePath: #filePath).deletingLastPathComponent()
      .appending(path: "Corpus/transcripts.json")
    guard let data = try? Data(contentsOf: file) else { return [] }
    return (try? JSONDecoder().decode([Transcript].self, from: data)) ?? []
  }()
}

let installed = [
  "Safari", "Google Chrome", "Firefox", "Spotify", "Music", "Slack", "Discord", "Notes", "Mail",
  "Calendar", "Finder", "Photos", "Photo Booth", "Pages", "Numbers", "Keynote", "Maps", "Reminders",
  "Terminal", "Figma", "Xcode", "zoom.us", "Zoom", "Preview", "Notion", "TextEdit", "Calculator",
  "Messages", "Visual Studio Code", "Visual Studio", "Microsoft Word", "System Settings", "Books",
].map {
  AppCandidate(
    name: $0, bundleID: "test." + $0.lowercased(), url: URL(filePath: "/Applications/\($0).app"))
}

/// Plays a sentence to a speculator the way the engine does, and notes everything that goes wrong.
struct Replay {
  struct Handover {
    var decision: SpeculationDecision
    var words: Range<Int>
    var at: Double
    var isFinal: Bool
  }

  private(set) var handovers: [Handover] = []
  private(set) var mistakes: [String] = []
  /// Milliseconds and words between the first step and the end of the sentence.
  private(set) var lead: (milliseconds: Double, words: Int)?
  private(set) var slowest = 0.0
  let transcript: Transcript
  private let words: [String]

  init(_ transcript: Transcript, _ speculator: any SpeculativeStarting) {
    self.transcript = transcript
    words = Speech.tokens(transcript.parts.map(\.text).joined(separator: " "), isSettled: true)
      .map(\.key)
    speculator.reset()
    var (consumed, started, count) = ("", FirstStep?.none, 0)
    for (index, update) in transcript.updates.enumerated() {
      let heard = TranscriptUpdate(
        utterance: 1, stableText: update.stable, volatileText: update.volatile,
        isFinal: update.final,
        at: MonotonicTime(nanoseconds: UInt64(update.at * 1_000_000) + 1_000_000_000))
      let context = SpeculationContext(
        started: started, consumedText: consumed, hasRunningTask: transcript.running)
      let clock = MonotonicTime.now()
      let decision = speculator.consider(heard, context: context)
      slowest = max(slowest, MonotonicTime.now().milliseconds(since: clock))
      var text: String?
      switch decision {
      case .wait: if update.final { mistakes.append("says wait at the end") }
      case .start(let step):
        started = started ?? step
        switch step {
        case .model(let words): text = words
        case .instant(let command):
          text = Self.taken(by: command, from: heard.text, after: count)
          if text == nil { mistakes.append("starts something nobody named: \(command)") }
        }
      case .append(let words), .detail(let words), .correct(let words): text = words
      case .finish(let remainder): text = remainder
      }
      guard let text, !text.isEmpty else { continue }
      let new = Speech.tokens(text, isSettled: true).map(\.key)
      let range = count..<(count + new.count)
      if range.upperBound > words.count || Array(words[range]) != new {
        mistakes.append("words lost or doubled at update \(index): “\(text)”")
        return
      }
      handovers.append(
        Handover(decision: decision, words: range, at: update.at, isFinal: update.final))
      consumed += (consumed.isEmpty ? "" : " ") + text
      count = range.upperBound
    }
    if count != words.count { mistakes.append("\(words.count - count) words never arrived") }
    judge()
  }

  /// The engine asks the instant layer how much of the text a command took: up to the app's name, and
  /// the joint after it when more follows.
  private static func taken(
    by command: InstantCommand, from text: String, after count: Int
  ) -> String? {
    guard case .openApp(let app) = command else { return text }
    let tokens = Speech.tokens(text, isSettled: true).dropFirst(count)
    let name = Speech.tokens(app.name, isSettled: true).map(\.key)
    for start in name.indices {
      let wanted = Array(name[start...])
      guard
        let first = tokens.indices.first(where: {
          tokens[$0...].prefix(wanted.count).map(\.key) == wanted
        })
      else { continue }
      var end = first + wanted.count
      let joints: Set<String> = ["and", "then", "und", "dann", "et", "puis"]
      var next = end
      while next < tokens.endIndex, joints.contains(tokens[next].key) { next += 1 }
      if next < tokens.endIndex { end = next }
      return Speech.text(tokens[tokens.startIndex..<end])
    }
    return nil
  }

  private var partRanges: [Range<Int>] {
    var start = 0
    return transcript.parts.map { part in
      let count = Speech.tokens(part.text, isSettled: true).count
      defer { start += count }
      return start..<(start + count)
    }
  }

  private mutating func judge() {
    let ranges = partRanges
    let joints: Set<String> = ["and", "then", "und", "dann", "et", "puis"]
    for handover in handovers {
      // A joint taken along by an instant command belongs to the next part.
      var first = handover.words.lowerBound
      let said = words[handover.words]
      if first > 0, joints.contains(words[first - 1]),
        !ranges.contains(where: { $0.lowerBound == first })
      {
        first -= 1
      }
      guard let index = ranges.firstIndex(where: { $0.contains(first) }) else { continue }
      let part = transcript.parts[index]
      let phrase = said.joined(separator: " ")
      if !handover.isFinal {
        if !part.early { mistakes.append("too early: “\(phrase)”") }
        let end = handover.words.upperBound
        let isWhole = end == ranges[index].upperBound
        // Taking the next part's joint along is fine.
        let hasJoint =
          end > ranges[index].upperBound
          && words[ranges[index].upperBound..<end].allSatisfy(joints.contains)
        if !isWhole, !hasJoint { mistakes.append("cut off: “\(phrase)”") }
      }
      switch (handover.decision, part.kind) {
      case (.start(.instant), "i"), (.start(.model), "s"), (.start(.model), "i"): break
      case (.start(.model), "a") where index > 0: break
      case (.append, "a"), (.detail, "d"), (.correct, "c"): break
      case (.finish, "d"), (.finish, "c"):
        if transcript.parts[index...].count == 1 {
          mistakes.append("not recognized as \(part.kind): “\(phrase)”")
        }
      case (.finish, _): break
      default:
        mistakes.append(
          "taken for something else (\(part.kind)): “\(phrase)” as \(handover.decision)")
      }
    }
    if let first = handovers.first, !first.isFinal {
      lead = (transcript.spokenEnd - first.at, words.count - first.words.upperBound)
    }
  }
}
