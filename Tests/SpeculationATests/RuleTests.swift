import Foundation
import Testing
import WingsuitCore

@testable import SpeculationA

/// The rules of `SpeculativeStarting` that hold whatever the sentence is.
@Suite struct RuleTests {
  private let speculator = GrammarSpeculator(apps: installed)

  private func decide(
    _ settled: String, _ open: String = "", final: Bool = false, consumed: String = "",
    running: Bool = false
  ) -> SpeculationDecision {
    speculator.consider(
      TranscriptUpdate(utterance: 1, stableText: settled, volatileText: open, isFinal: final),
      context: SpeculationContext(
        started: consumed.isEmpty ? nil : .model(consumed), consumedText: consumed,
        hasRunningTask: running))
  }

  private func opens(_ decision: SpeculationDecision) -> String? {
    if case .start(.instant(.openApp(let app))) = decision { return app.name }
    return nil
  }

  @Test func opensAnAppAsSoonAsItsNameHasSettled() {
    #expect(decide("open", "Safari") == .wait)
    #expect(decide("open", "Safari and") == .wait)
    #expect(opens(decide("open Safari", "and")) == "Safari")
    #expect(opens(decide("open Safari")) == "Safari")
    #expect(opens(decide("could you please open Chrome", "and look")) == "Google Chrome")
    #expect(opens(decide("Öffne Safari", "und")) == "Safari")
  }

  @Test func neverStartsFromUnsettledWords() {
    #expect(decide("", "open Safari and search for hotels then stop there") == .wait)
    #expect(decide("open", "Saf") == .wait)
    #expect(decide("search for hotels", "and then") == .wait)
    #expect(decide("search for hotels and", "then") == .wait)
  }

  @Test func waitsWhileALongerNameIsPossible() {
    #expect(decide("open Visual Studio") == .wait)
    #expect(opens(decide("open Visual Studio Code")) == "Visual Studio Code")
    #expect(opens(decide("open Visual Studio and", "then")) == "Visual Studio")
    #expect(decide("open Photo") == .wait)
  }

  @Test func ordinaryWordsAreNotApps() {
    #expect(decide("open notes", "from") == .wait)
    #expect(decide("open notes from", "yesterday's meeting") == .wait)
    #expect(opens(decide("open Notes and", "create")) == "Notes")
    #expect(decide("open the photos from our", "trip to") == .wait)
  }

  /// What the app remembers is handled as a whole sentence.
  @Test(arguments: [
    "remember that my sister is Anna and open Mail", "forget the calendar and open Mail",
    "from now on open links in Firefox and then tell me",
    "what do you remember about me and my job",
    "hi how are you and what can you do",
  ])
  func memoryAndSmallTalkWaitForTheEnd(_ request: String) {
    let words = request.split(separator: " ").map(String.init)
    for count in 1...words.count {
      #expect(decide(words.prefix(count).joined(separator: " ")) == .wait, "after \(count) words")
    }
    #expect(decide(request, final: true) == .finish(remainder: request))
  }

  @Test(arguments: [
    "send Tom the report", "delete the old files", "buy the blue shoes", "quit Safari",
    "post this picture", "submit the form", "book the first flight", "pay the bill",
    "empty the trash", "share the folder", "install the update", "click send", "press delete",
    "move the file to the trash", "tap on buy now", "click on the send button",
    "show me my passwords", "turn off the firewall", "lösche den Ordner", "envoie la lettre",
    "supprime le dossier",
  ])
  func nothingWithConsequencesStartsEarly(_ request: String) {
    for next in ["", " and then open Safari", " then look for hotels in Rome"] {
      let words = (request + next).split(separator: " ").map(String.init)
      for count in 1...words.count {
        #expect(decide(words.prefix(count).joined(separator: " ")) == .wait)
      }
      // Not after something else has begun either.
      for count in 1...words.count {
        let all = "open Safari and " + words.prefix(count).joined(separator: " ")
        #expect(decide(all, consumed: "open Safari") == .wait)
      }
    }
    #expect(decide(request, final: true) == .finish(remainder: request))
  }

  @Test(arguments: [
    "don't open Safari", "do not open the file", "if it's raining open Weather",
    "when that's done open Safari", "unless it's late open Zoom", "never open Mail",
    "before you open Safari save it", "what does open Safari mean", "how do I open Safari",
    "type open Safari", "write open Safari", "say open Safari", "wenn es regnet öffne Safari",
    "si tu peux ouvre Safari", "open the file if it's new", "find the one that is not blue",
  ])
  func theWholeSentenceCounts(_ sentence: String) {
    let words = (sentence + " and then open Finder").split(separator: " ").map(String.init)
    for count in 1...words.count {
      #expect(decide(words.prefix(count).joined(separator: " ")) == .wait)
    }
  }

  @Test func tellsNewWorkDetailsAndCorrectionsApart() {
    func after(_ rest: String) -> SpeculationDecision {
      decide("open Safari " + rest, final: true, consumed: "open Safari")
    }
    #expect(after("and look for shoes") == .finish(remainder: "and look for shoes"))
    #expect(after("in a new window") == .detail("in a new window"))
    #expect(after("the blue one") == .detail("the blue one"))
    #expect(after("no Chrome instead") == .correct("no Chrome instead"))
    #expect(after("Chrome instead") == .correct("Chrome instead"))
    #expect(after("Mail and Notes") == .finish(remainder: "Mail and Notes"))
    #expect(after("please") == .detail("please"))
    #expect(after("") == .finish(remainder: nil))
    #expect(
      decide("open Safari and look for shoes and then", "sort", consumed: "open Safari")
        == .append("and look for shoes"))
    #expect(
      decide("open Safari in a new window and then", "look", consumed: "open Safari")
        == .detail("in a new window"))
  }

  @Test func aRunningTaskGetsDetailsAndCorrections() {
    #expect(decide("the blue one", final: true, running: true) == .detail("the blue one"))
    #expect(decide("no the other one", final: true, running: true) == .correct("no the other one"))
    #expect(decide("the blue one", final: true) == .finish(remainder: "the blue one"))
    #expect(decide("no wait") == .wait)
  }

  @Test func emptyAndStrangeTextIsHarmless() {
    for text in ["", " ", "…", "?!", "and", "then", "no", "open", "please", "and and and", "🙂 🙂"] {
      #expect(decide(text) == .wait)
      _ = decide(text, final: true)
      _ = decide(text, final: true, consumed: "open Safari")
      _ = decide(text, final: true, consumed: "something else entirely and more of it")
    }
    let endless = String(repeating: "search for hotels in Lisbon ", count: 400)
    #expect(decide(endless) == .wait)
  }

  /// Sentences nobody would say, with guesses that change until the last moment.
  @Test func noWordIsEverLostOrDoubled() {
    var dice = SystemRandomNumberGenerator()
    let pool =
      ("open launch Safari Chrome Notes Mail and then search for hotels in Lisbon no actually "
      + "instead the blue one send delete type if don't please um find Visual Studio Code , next "
      + "play sort by price wait make it bigger also Finder app my first und dann suche")
      .split(separator: " ").map(String.init).filter { $0 != "," }
    for round in 0..<3000 {
      let words = (0..<Int.random(in: 1...16, using: &dice)).map { _ -> String in
        let word = pool.randomElement(using: &dice) ?? "open"
        return Int.random(in: 0..<8, using: &dice) == 0 ? word + "," : word
      }
      var updates: [Transcript.Update] = []
      var settled = 0
      for count in 1...words.count {
        settled = Int.random(in: settled...count, using: &dice)
        var open = Array(words[settled..<count])
        if !open.isEmpty, Bool.random(using: &dice) {
          open[open.count - 1] = pool.randomElement(using: &dice) ?? ""
        }
        updates.append(
          .init(
            at: Double(count) * 300, stable: words[..<settled].joined(separator: " "),
            volatile: open.joined(separator: " "), final: false))
      }
      updates.append(
        .init(
          at: Double(words.count) * 300 + 200, stable: words.joined(separator: " "), volatile: "",
          final: true))
      let transcript = Transcript(
        id: round, language: "en", running: Bool.random(using: &dice),
        parts: [.init(kind: "s", text: words.joined(separator: " "), early: true)],
        spokenEnd: Double(words.count) * 300, updates: updates)
      let lost = Replay(transcript, speculator).mistakes.filter {
        $0.contains("lost") || $0.contains("never arrived") || $0.contains("wait at the end")
      }
      #expect(lost.isEmpty, "\(words.joined(separator: " ")): \(lost)")
    }
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["WINGSUIT_TIMING_TESTS"] == "1"))
  func decidesInAFractionOfAMillisecond() {
    var times: [Double] = []
    for _ in 0..<5 {
      for transcript in Transcript.all {
        for update in transcript.updates {
          let heard = TranscriptUpdate(
            utterance: 1, stableText: update.stable, volatileText: update.volatile,
            isFinal: update.final)
          let start = MonotonicTime.now()
          _ = speculator.consider(heard, context: SpeculationContext())
          times.append(MonotonicTime.now().milliseconds(since: start))
        }
      }
    }
    times.sort()
    print(
      String(
        format: "grammar timing: median %.3f ms, 99 %% below %.3f ms, worst %.3f ms, %d decisions",
        times[times.count / 2], times[times.count * 99 / 100], times[times.count - 1], times.count))
    #expect(times[times.count * 99 / 100] < 5)
  }
}
