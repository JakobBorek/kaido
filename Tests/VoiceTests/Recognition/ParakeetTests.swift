import Foundation
import Testing
import WingsuitCore
@testable import Voice

@Test func revisionAndCommitment() {
  var words = WordCommitment()
  words.update("Open the")
  words.update("Open Safari")
  #expect(words.stable.isEmpty)
  words.update("Open Safari and")
  #expect(words.stable == ["Open"])
  words.update("Open Safari and go")
  #expect(words.stable == ["Open", "Safari"])
  words.update("Open Safari then go")
  #expect(words.text == "Open Safari then go")
  words.update("Open")
  #expect(words.text == "Open Safari then go")
}

@Test func noImplicitDownload() async throws {
  let folder = AppPaths.models.appending(path: UUID().uuidString)
  let engine = ParakeetEngine(folder: folder)
  #expect(await !engine.isInstalled)
  await #expect(throws: VoiceError.modelNotInstalled) {
    try await engine.prepareInstalled()
  }
  #expect(!FileManager.default.fileExists(atPath: folder.path))
  await engine.unload()
}

@Test func agreementSurvivesLongDictation() {
  var words = WordCommitment()
  var sentence = ""
  for i in 1...250 {
    let previous = words.stable
    sentence += (i == 1 ? "" : " ") + "word\(i)"
    words.update(sentence)
    #expect(words.stable.starts(with: previous))
    #expect(words.text == sentence)
    #expect(!words.draft.isEmpty)
  }
}

@Test func rollingWindowNeverDemotesStableWords() {
  var words = WordCommitment()
  for tail in ["today", "tomorrow", "next week"] {
    words.update("Open the calendar and show me \(tail)")
  }
  let stable = words.stable
  let text = words.text
  let prefix = words.removePrefix(3)
  #expect(prefix + " " + words.text == text)
  #expect(words.stable == Array(stable.dropFirst(3)))
  words.update("And show me next month")
  #expect(words.stable == Array(stable.dropFirst(3)))
  #expect(prefix + " " + words.text == "Open the calendar and show me next month")
}

/// What the recognizer really heard when someone paused after "to".
@Test func aPauseConfirmsNothing() {
  var words = WordCommitment()
  for text in ["Sent a report.", "Send a report to the first.", "Send a report to"] {
    words.update(text)
  }
  words.update("Send a report to", isPause: true)
  #expect(words.stable.isEmpty && words.text == "Send a report to")
  for text in ["Send the report to", "Send the report to the", "Send the report to the printer."] {
    words.update(text)
  }
  #expect(words.stable == ["Send", "the", "report", "to"])
  words.update("Send the report to the printer.", isPause: true)
  #expect(words.text == "Send the report to the printer.")
}

/// The words settled halfway through a sentence kept their mistakes to the end.
@Test func theWholeSentenceIsReadOnceMoreAtTheEnd() {
  var words = WordCommitment()
  for text in [
    "Open Cairo and", "Open Cairo and go", "Open Cairo and go to", "Open Cairo and go to the",
  ] {
    words.update(text)
  }
  #expect(words.stable.starts(with: ["Open", "Cairo"]))
  words.update("Open Kaido and go to the settings.", isPause: true)
  #expect(words.final == "Open Kaido and go to the settings.")
  _ = words.removePrefix(2)
  #expect(words.final == words.text)
}
