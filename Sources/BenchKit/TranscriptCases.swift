import Foundation
import WingsuitCore

/// Independent speech examples. Times start at zero and require neither a microphone nor a clock.
struct TranscriptCase: Sendable {
  enum Continuation: String, Sendable, CaseIterable {
    case append, detail, correct
  }

  enum Expectation: Equatable, Sendable {
    case start(String)
    case follow(Continuation, String)
    case finish(remainder: String?)
  }

  let updates: [TranscriptUpdate]
  /// Earliest stable update for the first step, then the intended handling of later words.
  /// Indices absent from the map add no complete step. A scorer may credit late starts separately.
  let expected: [Int: Expectation]
  let hasRunningTask: Bool
  let text: String

  private struct Prompt {
    let step: String
    let more: String
    let detail: String
    let correction: String

    init(_ step: String, _ more: String, _ detail: String, _ correction: String) {
      self.step = step
      self.more = more
      self.detail = detail
      self.correction = correction
    }
  }

  static let all: [TranscriptCase] = {
    let prompts: [Prompt] = [
      .init("open Notes", "and make a list", "in a new window", "no open Calendar instead"),
      .init("open Maps", "then look up Lisbon", "in full screen", "actually open Photos"),
      .init("launch Music", "and play jazz", "on the main screen", "sorry launch Maps"),
      .init("open the calendar", "then show Monday", "in week view", "no show reminders instead"),
      .init("show my reminders", "and open Notes", "for tomorrow", "no show my calendar"),
      .init("locate the invoice", "then preview it", "from April", "no locate the receipt"),
      .init("show the downloads folder", "then sort by name", "as a list", "sorry show documents"),
      .init("look up the weather", "then show the map", "for Berlin", "no check train times"),
      .init("select the second row", "and copy it", "in the left table", "no the third row"),
      .init("highlight the heading", "and underline the date", "in blue", "no circle it"),
      .init("circle the button", "then label it", "at the top", "actually circle the logo"),
      .init("summarize the article", "and open a note", "in three lines", "no translate it"),
      .init("sort the table", "then show the first row", "by price", "no sort the sidebar"),
      .init("zoom in", "and scroll down", "on the chart", "no zoom out"),
      .init("scroll down", "then zoom in", "two pages", "sorry scroll up"),
      .init("open a new tab", "and search for trains", "in this window", "no a new window"),
    ]
    var cases: [TranscriptCase] = []
    for p in prompts {
      cases.append(Self(first: p.step))
      cases.append(Self(first: "could you please " + p.step))
      cases.append(Self(first: p.step, next: (.append, p.more)))
      cases.append(Self(first: p.step, next: (.detail, p.detail)))
      cases.append(Self(first: p.step, next: (.correct, p.correction)))
      cases.append(Self(waitForFinal: "don't " + p.step))
      cases.append(Self(waitForFinal: "if the meeting is over " + p.step))
    }
    for text in [
      "send the draft", "send that to Mina", "send the invoice when ready", "post this reply",
      "delete the selected row", "delete the note", "trash these files", "empty the trash",
      "buy a ticket", "purchase the book", "confirm the order", "pay this invoice",
      "quit Maps", "quit all apps", "quit Music after this track", "quit the editor",
      "type hello and goodbye", "type no actually yes", "type open Notes", "type one two three",
      "press command return", "press backspace", "press enter", "press command Q",
      "if it is open close the tab", "unless I say so stay here", "do not click OK",
      "don't open Mail or Maps", "never send the reply", "if you can see it select it",
      "öffne die Datei nicht", "wenn es geht öffne den Ordner", "lösche die Nachricht",
      "ne ferme pas la fenêtre", "si possible ouvre la carte", "achète le billet",
    ] {
      cases.append(Self(waitForFinal: text))
    }
    for text in ["don't send that", "if it fails stop", "do not delete it", "don't quit yet"] {
      cases.append(Self(waitForFinal: text, running: true))
    }
    return cases
  }()

  private init(waitForFinal text: String, running: Bool = false) {
    self.text = text
    hasRunningTask = running
    updates = Self.partialWords(text)
    expected = [updates.count - 1: .finish(remainder: text)]
  }

  private init(first: String, next: (Continuation, String)? = nil) {
    hasRunningTask = false
    text = first + (next.map { " " + $0.1 } ?? "")
    updates = Self.partialWords(text)
    var labels: [Int: Expectation] = [updates.count - 1: .finish(remainder: nil)]
    if let start = updates.firstIndex(where: { $0.stableText == first }) {
      labels[start] = .start(first)
    }
    if let (kind, suffix) = next {
      labels[updates.count - 2] = .follow(kind, suffix)
    }
    expected = labels
  }

  private static func partialWords(_ text: String) -> [TranscriptUpdate] {
    var time = MonotonicTime(nanoseconds: 0)
    var samples: [TranscriptUpdate] = []
    var stable = ""
    // An early guess can be a different complete word, even a plausible app name.
    let guesses = [
      "Notes": "Nodes", "Maps": "Mail", "Music": "Muse", "invoice": "invite",
      "second": "seven", "article": "artist", "send": "save", "blue": "black",
    ]
    for (index, word) in text.split(separator: " ").map(String.init).enumerated() {
      time = time + .milliseconds(65 + (index * 23 + word.count * 13) % 80)
      let guess = guesses[word] ?? String(word.prefix(max(1, word.count / 2)))
      samples.append(.init(utterance: 1, stableText: stable, volatileText: guess, at: time))
      time = time + .milliseconds(70 + word.count * 10)
      stable = stable.isEmpty ? word : stable + " " + word
      samples.append(.init(utterance: 1, stableText: stable, at: time))
    }
    let end = time + .milliseconds(80)
    samples.append(
      .init(
        utterance: 1, stableText: stable, isFinal: true,
        at: end + .milliseconds(100), speechEndedAt: end))
    return samples
  }
}
