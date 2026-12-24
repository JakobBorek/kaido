import Foundation
import WingsuitCore

/// Input has already passed through acoustic echo cancellation. Detect near-end activity
/// here, before either recognizer has accumulated a complete model window. Do not remove
/// the samples that triggered interruption from the recognizer's input.
struct Interruption {
  private var floor: Float = 0.0007
  private var consecutive = 0

  mutating func detect(_ frame: AudioChunk, speaking: Bool) -> Bool {
    let level = frame.rms
    if !speaking || level < max(0.005, floor * 3.5) {
      consecutive = 0
      floor += (min(level, 0.01) - floor) * 0.04
      return false
    }
    consecutive += frame.samples.count
    if consecutive < 480 { return false }
    consecutive = 0
    return true
  }
}

/// Extra protection against residual synthesized speech that survives echo cancellation.
/// Match a contiguous span anywhere in a long reply, including clipped partial words.
/// An utterance that began during playback stays protected until its final update.
struct ReplyFilter {
  private var reply: [String] = []
  private var expiry: MonotonicTime?
  private var suppressing = false

  mutating func begin(_ text: String) {
    // Compare with the words actually spoken. A hidden link destination, for
    // example, must not break a match that spans the link and the following word.
    reply = Self.words(SpokenText.sentences(text).joined(separator: " "))
    expiry = nil
  }

  mutating func end(at time: MonotonicTime) {
    expiry = time + .milliseconds(500)
  }

  mutating func speechStarted(at time: MonotonicTime) {
    if let expiry, time > expiry { reply = [] }
    suppressing = !reply.isEmpty
  }

  mutating func allows(_ update: TranscriptUpdate) -> Bool {
    defer { if update.isFinal { suppressing = false } }
    guard suppressing else { return true }
    // A provisional transcription can hallucinate an entire word of the reply.
    // Wait for confirmed evidence of a different utterance before releasing any
    // of its partials, including to a speculative action.
    let incoming = Self.words(update.isFinal ? update.text : update.stableText)
    guard let first = incoming.first else { return false }
    let matching = reply.indices.contains { i in
      guard reply[i].hasPrefix(first), i + incoming.count <= reply.count else { return false }
      return incoming.indices.allSatisfy { j in
        let actual = incoming[j]
        let expected = reply[i + j]
        return actual == expected || (j == incoming.count - 1 && expected.hasPrefix(actual))
      }
    }
    return !matching
  }

  private static func words(_ text: String) -> [String] {
    text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
      .split { !$0.isLetter && !$0.isNumber }.map(String.init)
  }
}
