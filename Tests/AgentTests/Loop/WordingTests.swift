import CoreText
import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import Agent

@Suite struct WordingTests {
  @Test(arguments: [
    "How do I export this?", "how can I turn off notifications", "Hey, how do I add a chart?",
    "can you show me how to crop a photo", "Show me where the settings are",
    "Where is the Save button?",
    "where do I change my password", "teach me to use layers", "walk me through sharing a file",
    "Which button starts the recording?", "how to merge cells", "circle the button I need",
    "please tell me how do I rotate this", "What do I click to undo?", "don't click, just show me",
    "Wie mache ich einen Screenshot?", "Zeig mir, wie ich das exportiere",
    "Como faço para exportar?", "Onde fica o botão de guardar?", "¿Cómo puedo exportar esto?",
    "Comment faire une capture ?", "How do I get to the settings?", "Wo ist der Schalter dafür?",
  ])
  func asksToBeShown(_ text: String) { #expect(Wording.asksToBeShown(text)) }

  @Test(arguments: [
    "Export this as PDF", "Show me my downloads", "show me the weather", "find me a hotel",
    "How many unread mails do I have?", "how much is a flight to Lisbon", "open Safari",
    "How do I export this? Just do it for me", "what's the weather", "Write how the test went",
    "send Anna the file and tell her how it went", "search for how to cook rice",
    "book a table", "Abre o Safari", "how is Anna doing",
    // About the world, and maybe a map on the screen.
    "How do I get to the airport by car?", "where is the nearest pharmacy", "where are the jams",
    "Wo ist der Bahnhof?", "how do I get there",
  ])
  func asksToHaveItDone(_ text: String) { #expect(!Wording.asksToBeShown(text)) }

  /// The name of a creator was written down by ear, and it asks back instead of searching for it.
  @Test(arguments: [
    "Which garden video do you mean: a channel, a title, or should I search YouTube for “garden” and sort by date?",
    "I'm still not sure what you want, so I've stopped. The page shows results for “blue lamp”.",
    "I'm not sure what “with a SHI” means here. Could you say what you mean, for example a filter?",
    "I'm not sure what you want me to add to “garden.” Should I put a word into the search?",
    "I haven't changed anything. Could you tell me what “Was it there?” refers to?",
    "Ich bin nicht sicher, was du meinst.",
  ])
  func itAsksBack(_ said: String) { #expect(Wording.doesNotUnderstand(said)) }

  @Test(arguments: [
    "Your flight leaves at 06:55.", "The song is playing.",
    "I'm not sure when the shop closes today, the page doesn't say.",
    "Which file is newer? The one from Tuesday.", "Der Film beginnt um acht.",
  ])
  func itAnswers(_ said: String) { #expect(!Wording.doesNotUnderstand(said)) }

  @Test func puttingItRight() {
    #expect(Wording.putsRight("No, garden shit") && Wording.putsRight("I said Gardenshi"))
    #expect(Wording.putsRight("Garden shit is the name of the channel"))
    #expect(!Wording.putsRight("Now open Safari") && !Wording.putsRight("Notes should be short"))
  }

  @Test(arguments: [
    "stop", "Stop!", "stop it", "please stop", "Never mind.", "cancel that", "Stopp!", "para",
    "arrête", "stop, please",
  ])
  func isStop(_ text: String) { #expect(Wording.isStop(text)) }

  @Test(arguments: [
    "stop the music", "cancel my subscription", "stop at the first result", "don't stop",
    "write stop on the sign", "para casa", "never mind the first one, open the second",
  ])
  func isNotStop(_ text: String) { #expect(!Wording.isStop(text)) }

  @Test(arguments: [
    ("no, Chrome instead", true), ("wait, not that one", true), ("Actually use the blue one", true),
    ("I meant the other file", true), ("don't send it yet", true),
    ("não, o segundo ficheiro", true),
    ("and make it bold", false), ("also add a title", false), ("then save it", false),
    ("nothing else", false), ("now open Mail", false), ("notes should be short", false),
  ])
  func corrections(_ text: String, _ expected: Bool) {
    #expect(Wording.isCorrection(text) == expected)
  }

  @Test(arguments: [
    ("meanwhile, draft a reply in Mail", true), ("at the same time open Notes", true),
    ("Find the file in the background", true), ("wärenddessen", false),
    ("gleichzeitig Mail öffnen", true),
    ("draft a reply", false), ("keep the background blue", false),
    ("ao mesmo tempo abre o correio", true),
  ])
  func parallel(_ text: String, _ expected: Bool) {
    #expect(Wording.asksForParallelTask(text) == expected)
  }

  @Test(
    arguments: [
      ("yes", true), ("Yes, go ahead", true), ("ok", true), ("sure!", true), ("sim", true),
      ("sí", true), ("no", false), ("No thanks", false), ("don't", false), ("nein", false),
      ("ok no", false), ("maybe later", nil), ("the blue one", nil), ("", nil),
    ] as [(String, Bool?)])
  func agreement(_ text: String, _ expected: Bool?) {
    #expect(Wording.agreement(text) == expected)
  }

  @Test(arguments: [
    ("please open the first invoice in Mail", "Open the first"), ("Export", "Export"),
    ("can you write a poem, about rain", "Write a poem"), ("???", "Task"), ("", "Task"),
  ])
  func titles(_ request: String, _ title: String) { #expect(Wording.title(of: request) == title) }

  @Test func complexity() {
    #expect(!Wording.isComplex("open Safari"))
    #expect(!Wording.isComplex("write hello and save it"))
    #expect(Wording.isComplex("find all invoices, then open each and add the total to a table"))
  }
}

@Suite struct StatusWordsTests {
  @Test func plainWords() {
    #expect(StatusWords.doing(.openApp(name: "Safari")) == "Opening Safari")
    #expect(StatusWords.doing(.openURL("https://www.example.com/a?b=c")) == "Opening example.com")
    #expect(StatusWords.doing(.key("super+shift+s")) == "Pressing ⇧⌘S")
    #expect(StatusWords.doing(.key("ctrl+alt+Left")) == "Pressing ⌃⌥←")
    #expect(StatusWords.doing(.key("Return")) == "Pressing ↩")
    #expect(StatusWords.doing(.key("super++")) == "Pressing ⌘+")
    #expect(StatusWords.doing(.click("e1"), label: "Save") == "Clicking Save")
    #expect(StatusWords.doing(.type("top secret"), label: "Subject") == "Typing in Subject")
    #expect(StatusWords.doing(.attachFile(path: "/a/b/c.pdf", at: nil)) == "Attaching c.pdf")
  }

  @Test func labelsFromTheScreenAreTamed() {
    #expect(StatusWords.clean("  two\nlines\t ") == "two lines")
    #expect(StatusWords.clean("\u{202E}evil\u{0000}") == "evil")
    #expect(StatusWords.clean("\n") == nil)
    #expect(StatusWords.clean(String(repeating: "x", count: 90))?.count == 40)
    #expect(StatusWords.clean("שמור") == "\u{2068}שמור\u{2069}")
    #expect(StatusWords.doing(.click("e1"), label: "שמור") == "Clicking \u{2068}שמור\u{2069}")
  }

  @Test func everyActionHasWords() {
    let words = ComputerAction.allNames.compactMap(StatusWords.upcoming)
    #expect(!words.isEmpty)
    for reason in [
      PauseReason.userTookOver, .userPaused, .budget, .waitingForAnswer("x"),
      .missingPermission(.microphone), .userMustAct("Log in"), .connection("Offline"),
    ] {
      #expect(!StatusWords.paused(reason).isEmpty)
    }
  }
}

@Suite struct ActionMemoryTests {
  @Test func typedTextAddsUpPerField() {
    var typed = TypedText()
    #expect(typed.pending(after: .type("ab"), in: "f") == "ab")
    typed.record(.type("ab"), in: "f")
    typed.record(.key("c"), in: "f")
    typed.record(.key("space"), in: "f")
    #expect(typed.pending(after: .type("d"), in: "f") == "abc d")
    #expect(typed.pending(after: .type("d"), in: "g") == "d", "another field")
    typed.record(.key("BackSpace"), in: "f")
    #expect(typed.pending(after: .key("Return"), in: "f") == "abc")
    typed.record(.click("e1"), in: "f")
    #expect(typed.pending(after: .type("d"), in: "f") == "abcd", "a click in between hides nothing")
    typed.record(.axSetValue("f", text: "new"), in: "f")
    #expect(typed.pending(after: .type("!"), in: "f") == "new!")
    typed.record(.key("KP_1"), in: "digits")
    typed.record(.computer(.holdKey(chord: "KP_2", duration: .milliseconds(50))), in: "digits")
    #expect(typed.pending(after: .key("KP_3"), in: "digits") == "123")
    typed.record(.type("1234"), in: nil)
    typed.record(.key("Tab"), in: nil)
    #expect(typed.pending(after: .type("5678"), in: nil) == "5678", "probably another cell")
    #expect(typed.pending(after: .key("super+a"), in: "empty") == nil)
  }

  @Test func scenesMatchWhenOnlyLittleThingsChange() {
    let before = SceneFingerprint(.notes)
    #expect(before.matches(before))
    var edited = AXSnapshot.notes
    edited.windowTitle = "Untitled — Edited"
    edited.elements[1].value = "typed"
    #expect(before.matches(SceneFingerprint(edited)))
    var elsewhere = AXSnapshot.notes
    elsewhere.windowTitle = "Shopping"
    #expect(!before.matches(SceneFingerprint(elsewhere)))
    var otherApp = AXSnapshot.notes
    otherApp.app.bundleID = "com.apple.mail"
    #expect(!before.matches(SceneFingerprint(otherApp)))
    var otherPage = AXSnapshot.notes
    otherPage.url = "https://example.com"
    #expect(!before.matches(SceneFingerprint(otherPage)))
    var samePage = otherPage
    samePage.url = "https://example.com#part"
    #expect(SceneFingerprint(otherPage).matches(SceneFingerprint(samePage)))
    var rebuilt = AXSnapshot.notes
    rebuilt.elements = (0..<10).map {
      AXElement(id: AXElementID(rawValue: "n\($0)"), role: "Row", label: "Row \($0)", frame: .zero)
    }
    #expect(!before.matches(SceneFingerprint(rebuilt)))
  }

  @Test func contextKeepsScreenTextInItsPlace() {
    #expect(ContextWriter.quoted("a\"b\\c\nd\u{0007}e") == "\"a'b/c d e\"")
    #expect(ContextWriter.quoted(String(repeating: "x", count: 300)).count == 122)
    let text = ContextWriter(
      display: .macBook, displays: [.macBook, .external],
      picture: PixelSize(width: 1280, height: 831),
      notes: ["one"], elements: "app: X"
    ).text()
    #expect(
      text == """
        display: 0 of 2, picture 1280x831; others: 1 "External"
        since your last reply:
        - one
        elements (x,y is the centre):
        app: X
        """)
  }
}

@Suite struct GateAndLockTests {
  @Test func eachReasonHasToGo() throws {
    let gate = InputGate()
    try gate.pass()
    gate.close(.takeover)
    gate.close(.batch)
    gate.open(.batch)
    #expect(throws: InputGate.Closed.self) { try gate.pass() }
    gate.open(.takeover)
    try gate.pass()
  }

  @Test func onlyExposedTasksAreTakenOver() {
    let gate = InputGate()
    let isCancelled = Locked(false)
    gate.setAction { isCancelled.value = true }
    #expect(!gate.closeForTakeover())
    gate.setExposed(true)
    #expect(gate.closeForTakeover())
    #expect(isCancelled.value && !gate.isOpen)
    #expect(!gate.closeForTakeover(), "once is enough")
  }

  @Test func theLockGoesAroundFairly() async throws {
    let lock = FairInputLock()
    let tasks = (0..<4).map { _ in TaskID() }
    try await lock.acquire(for: tasks[0])
    try await lock.acquire(for: tasks[0])
    let order = Locked<[TaskID]>([])
    let waiting = Locked(0)
    let work = tasks.dropFirst().map { task in
      Task {
        waiting.update { $0 += 1 }
        try await lock.acquire(for: task)
        order.update { $0.append(task) }
        await lock.release(by: task)
      }
    }
    try await Task.sleep(for: .milliseconds(100))
    lock.setFocus(tasks[3])
    await lock.release(by: tasks[1])
    #expect(lock.holder == tasks[0], "only the holder can let go")
    await lock.release(by: tasks[0])
    for task in work { try await task.value }
    #expect(order.value.first == tasks[3], "the focused task goes first")
    #expect(lock.holder == nil)
  }

  @Test func cancelledWaitersLeaveTheQueue() async throws {
    let lock = FairInputLock()
    let (holder, waiter) = (TaskID(), TaskID())
    try await lock.acquire(for: holder)
    let work = Task { try await lock.acquire(for: waiter) }
    try await Task.sleep(for: .milliseconds(20))
    work.cancel()
    await #expect(throws: CancellationError.self) { try await work.value }
    await lock.release(by: holder)
    #expect(lock.holder == nil)
  }

  @Test func theLockIsNeverHeldTwiceNorLost() async throws {
    let lock = FairInputLock()
    let inside = Locked(0)
    await withTaskGroup { group in
      for number in 0..<400 {
        group.addTask {
          let task = TaskID()
          let work = Task {
            try await lock.acquire(for: task)
            let count = inside.update {
              $0 += 1; return $0
            }
            #expect(count == 1)
            await Task.yield()
            inside.update { $0 -= 1 }
            await lock.release(by: task)
          }
          if number % 3 == 0 { work.cancel() }
          _ = await work.result
          await lock.release(by: task)
        }
      }
    }
    #expect(lock.holder == nil && inside.value == 0)
  }

  @Test func waitingNeverOutlastsTheLimitOrACancellation() async {
    let clock = LoopClock.system
    let endless: @Sendable () async -> Int = {
      await withCheckedContinuation { continuation in
        DispatchQueue.global().asyncAfter(deadline: .now() + 5) {
          continuation.resume(returning: 1)
        }
      }
    }
    #expect(await clock.within(.milliseconds(20), endless) == nil)
    let work = Task { await clock.within(nil, endless) }
    work.cancel()
    #expect(await work.value == nil)
    #expect(await clock.within(.seconds(5)) { 7 } == 7)
  }
}

@Suite struct TextReadingTests {
  /// Draws a button with a title the way an app without accessibility labels would.
  private func frame(_ title: String, at point: ScreenPoint) -> Frame {
    SyntheticFrame.make(pixelSize: PixelSize(width: 3024, height: 1964)) { context in
      context.setFillColor(CGColor(red: 0.1, green: 0.4, blue: 1, alpha: 1))
      context.fill(CGRect(x: point.x - 50, y: point.y - 16, width: 100, height: 32))
      let text = NSAttributedString(
        string: title,
        attributes: [
          .init(kCTFontAttributeName as String): CTFontCreateWithName(
            "Helvetica-Bold" as CFString, 16, nil),
          .init(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1),
        ])
      let line = CTLineCreateWithAttributedString(text)
      let width = CTLineGetTypographicBounds(line, nil, nil, nil)
      // The canvas is flipped, so letters have to be flipped back.
      context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
      context.textPosition = CGPoint(x: point.x - width / 2, y: point.y + 6)
      CTLineDraw(line, context)
    }
  }

  @Test func buttonsWithoutLabelsCanBeRead() async {
    let point = ScreenPoint(x: 700, y: 500)
    let words = await VisionTextReader().text(around: point, in: frame("Send now", at: point))
    #expect(words.joined(separator: " ").contains("Send"), "read \(words)")
    let far = await VisionTextReader().text(
      around: ScreenPoint(x: 100, y: 100), in: frame("Send now", at: point))
    #expect(!far.joined().contains("Send"))
  }

  @Test func looksTellWhetherAButtonIsStillTheSame() throws {
    let point = ScreenPoint(x: 700, y: 500)
    let rect = ScreenRect(x: 640, y: 480, width: 120, height: 40)
    let send = try #require(RegionLook(of: rect, in: frame("Send", at: point)))
    #expect(send.resembles(try #require(RegionLook(of: rect, in: frame("Send", at: point)))))
    let empty = try #require(RegionLook(of: rect, in: SyntheticFrame.make()))
    #expect(!send.resembles(empty))
    #expect(
      RegionLook(of: ScreenRect(x: -500, y: -500, width: 9, height: 9), in: frame("x", at: point))
        == nil)
  }

  @Test func picturesGetAThought() {
    for text in ["Draw a moon", "can you paint me a cat", "Zeichne ein Haus"] {
      #expect(Wording.asksForPicture(text))
    }
    for text in [
      "withdraw the money", "open the drawer app", "draws near", "click send", "the male tab",
      "draw a circle around the button", "draw an arrow to the menu", "clear the drawing",
    ] {
      #expect(!Wording.asksForPicture(text))
    }
  }
}
