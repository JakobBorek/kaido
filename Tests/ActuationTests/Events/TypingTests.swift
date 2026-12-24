import CoreGraphics
import Testing
import WingsuitCore

@testable import Actuation

@Suite struct TypingTests {
  /// What a text field would hold afterwards.
  static func text(from events: [Posted]) -> String {
    events.filter { $0.type == .keyDown }
      .map { $0.keyCode == 0x24 ? "\n" : $0.keyCode == 0x30 ? "\t" : $0.text }.joined()
  }

  static let samples = [
    "Hello, world!", "Ünïcödé façade naïve", "👨‍👩‍👧‍👦 👩🏽‍🚀 🏴󠁧󠁢󠁥󠁮󠁧󠁿 🇵🇹 ❤️ 1️⃣", "𝒜𝓁𝑔𝑒𝒷𝓇𝒶 𝟙𝟚𝟛",
    "e\u{301}a\u{308}\u{323}",
    "Привет, мир! Как дела? 123", "שלום עולם", "नमस्ते दुनिया",
    "สวัสดีชาวโลก", "你好,世界。こんにちは 안녕하세요", "Zürich → “quoted” – 50 €\u{A0}/\u{2003}m²",
    "Mixed עברית and русский text", "\u{200F}right to left\u{200E}", "  two  spaces  ",
  ]

  @Test(arguments: samples, ["US", "Russian", "German", "Portuguese"])
  func anyTextArrivesUnchangedOnAnyLayout(_ sample: String, _ layout: String) async throws {
    let rig = Rig(try await Layouts.keyboard(layout))
    let events = try await rig.run(.type(sample))
    let typed = Self.text(from: events)
    // Compared unit by unit: `==` would take é for e with an accent.
    #expect(Array(typed.utf16) == Array(sample.utf16))
    #expect(events.filter { $0.type == .keyDown }.count == sample.count, "one press per character")
    #expect(stillPressed(after: events).isEmpty)
  }

  @Test func everyCharacterIsOnePress() async throws {
    let events = try await Rig().run(.type("👨‍👩‍👧‍👦é"))
    #expect(events.map(\.text) == ["👨‍👩‍👧‍👦", "👨‍👩‍👧‍👦", "é", "é"])
    #expect(events.map(\.type) == [.keyDown, .keyUp, .keyDown, .keyUp])
  }

  @Test func returnAndTabAreRealKeys() async throws {
    let log = try await Rig().log(.type("a\nb\tc\r\nd\re\u{85}f"))
    #expect(
      log == """
        0+ 0- 36+ 36- 11+ 11- 48+ 48- 8+ 8- 36+ 36- 2+ 2- 36+ 36- 14+ 14- 36+ 36- 3+ 3-
        """)
  }

  @Test func capitalsHoldShiftLikeAPerson() async throws {
    #expect(
      try await Rig().log(.type("aBC d!"))
        == "0+ 0- 56+ 11+[⇧] 11-[⇧] 8+[⇧] 8-[⇧] 56- 49+ 49- 2+ 2- 56+ 18+[⇧] 18-[⇧] 56-")
    #expect(try await Rig().log(.type("A\n")) == "56+ 0+[⇧] 0-[⇧] 56- 36+ 36-")
  }

  @Test func keyCodesFollowTheLayout() async throws {
    let russian = Rig(try await Layouts.keyboard("Russian"))
    // Russian letters have their own keys, Latin ones those of the layout behind it.
    #expect(try await russian.run(.type("ыф")).map(\.keyCode) == [1, 1, 0, 0])
    #expect(try await russian.log(.type("sA")) == "1+ 1- 56+ 0+[⇧] 0-[⇧] 56-")
    let german = Rig(try await Layouts.keyboard("German"))
    #expect(try await german.run(.type("yz")).map(\.keyCode) == [6, 6, 16, 16])
    // ⌥ would mean a command in some apps, so characters behind it come without.
    let at = try await german.run(.type("@"))
    #expect(at.map(\.text) == ["@", "@"])
    #expect(at.allSatisfy { $0.modifiers.isEmpty })
  }

  @Test func aPileOfAccentsIsSplitBetweenCodePoints() async throws {
    let zalgo = "Z" + String(repeating: "\u{301}\u{323}", count: 30) + "!"
    let events = try await Rig().run(.type(zalgo))
    let pieces = events.filter { $0.type == .keyDown }.map(\.text)
    #expect(pieces.allSatisfy { $0.utf16.count <= 20 })
    #expect(Array(pieces.joined().unicodeScalars) == Array(zalgo.unicodeScalars))
    let hearts = String(repeating: "❤️‍🔥", count: 80)
    let burst = try await Rig().run(.type(String(repeating: hearts, count: 3)))
    #expect(Self.text(from: burst) == String(repeating: hearts, count: 3))
  }

  @Test(arguments: ActionSpeed.allCases) func thePaceIsTheSpeedsWithSmallVariations(
    _ speed: ActionSpeed
  ) async throws {
    // Below the length at which the fast speed changes to bursts.
    var gaps: [Double] = []
    for _ in 0..<10 {
      let events = try await Rig().run(.type(String(repeating: "a", count: 200)), speed)
      let presses = events.filter { $0.type == .keyDown }.map(\.at)
      gaps += zip(presses, presses.dropFirst()).map { ($1 - $0).milliseconds }
    }
    let average = gaps.reduce(0, +) / Double(gaps.count)
    let target = speed.typingInterval.milliseconds
    #expect(abs(average - target) < target * 0.03)
    #expect(gaps.allSatisfy { $0 >= target * 0.69 && $0 <= target * 1.31 })
    #expect(Set(gaps.map { ($0 * 1000).rounded() }).count > 50, "not a metronome")
  }

  @Test func theFirstKeyGoesOutAtOnce() async throws {
    for speed in ActionSpeed.allCases {
      let rig = Rig()
      let start = rig.clock.now()
      #expect(try await rig.run(.type("hello"), speed).first?.at == start)
    }
  }

  @Test func longTextIsQuickAtTheFastSpeed() async throws {
    let paragraph = "The quick brown fox – 🦊 – jumps over the lazy dog. שלום! "
    let text = String(repeating: paragraph, count: 90) + "\nEnd"
    let rig = Rig()
    let events = try await rig.run(.type(text), .fast)
    #expect(text.count > 5000)
    #expect(Self.text(from: events) == text)
    let presses = events.filter { $0.type == .keyDown }
    #expect(presses.allSatisfy { $0.text.utf16.count <= 20 })
    let time = try #require(events.last).at - events[0].at
    #expect(time < .seconds(2), "took \(time)")
    // The other speeds keep their rhythm however long the text is.
    let calm = try await Rig().run(.type(String(repeating: "ab ", count: 200)), .balanced)
    #expect(calm.filter { $0.type == .keyDown }.count == 600)
  }

  @Test func aTabGivesTheNextFieldTimeToAppear() async throws {
    let events = try await Rig().run(.type("a\tb"), .fast)
    let tab = try #require(events.first { $0.keyCode == 0x30 && $0.type == .keyUp })
    let next = try #require(events.first { $0.keyCode == 11 })
    #expect(next.at - tab.at == Pacing.focusChange)
  }

  @Test(arguments: ["\u{1B}", "a\u{7F}", "\u{8}", "x\u{F700}y", "\u{0}", "\u{3}", "\u{9B}"])
  func textCannotPressKeys(_ text: String) async throws {
    let rig = Rig()
    let error = await #expect(throws: ActuationError.self) { try await rig.run(.type(text)) }
    guard case .failed = error else {
      Issue.record("gave \(String(describing: error))")
      return
    }
    #expect(rig.sink.events.isEmpty)
  }

  @Test func anEmptyTextIsDoneAtOnce() async throws {
    let rig = Rig()
    let receipt = try await rig.actuator.perform(.type(""), speed: .deliberate)
    #expect(rig.sink.events.isEmpty)
    #expect(receipt.firstEventAt == receipt.lastEventAt)
    #expect(
      rig.clock.now() == receipt.lastEventAt, "nothing happened, so there's nothing to rest from")
  }
}

@Suite struct GuardTests {
  @Test func withoutPermissionNothingIsPosted() async throws {
    let rig = Rig()
    rig.sink.isPermitted = false
    for sample in Sample.all {
      await #expect(throws: ActuationError.notPermitted) { try await rig.run(sample.action) }
    }
    #expect(rig.sink.events.isEmpty)
    rig.sink.isPermitted = true
    #expect(try await !rig.run(.mouseDown).isEmpty)
  }

  @Test(arguments: [
    InputAction.type("secret"), .type("\n"), .key(chord: "a", count: 1),
    .key(chord: "shift+a", count: 1), .key(chord: "space", count: 1), .key(chord: "KP_4", count: 1),
    .key(chord: "alt+e", count: 1), .holdKey(chord: "b", duration: .seconds(1)),
    .key(chord: "super+v", count: 1), .key(chord: "super+shift+V", count: 1),
  ])
  func nothingIsTypedIntoAPasswordField(_ action: InputAction) async throws {
    let rig = Rig()
    rig.sink.isSecureInputActive = true
    await #expect(throws: ActuationError.secureInputActive) { try await rig.run(action) }
    #expect(rig.sink.events.isEmpty)
  }

  @Test(arguments: ["Return", "Tab", "Escape", "BackSpace", "Down", "super+a", "super+Tab", "F5"])
  func keysThatTypeNothingStillWork(_ chord: String) async throws {
    let rig = Rig()
    rig.sink.isSecureInputActive = true
    #expect(try await !rig.run(.key(chord: chord, count: 1)).isEmpty)
    #expect(try await !rig.run(.click(.left, count: 1, at: nil, modifiers: [])).isEmpty)
  }

  @Test(arguments: ActionSpeed.allCases)
  func aTabIntoAPasswordFieldEndsTheTyping(_ speed: ActionSpeed) async throws {
    let rig = Rig()
    // "ANNA" with ⇧ is 10 events, Tab 2. The field then has the focus.
    rig.sink.secureInput(afterEvents: 12)
    await #expect(throws: ActuationError.secureInputActive) {
      try await rig.run(.type("ANNA\tSecret123\n"), speed)
    }
    #expect(TypingTests.text(from: rig.sink.events) == "ANNA\t")
    #expect(stillPressed(after: rig.sink.events).isEmpty)
  }

  @Test func secureInputInTheMiddleOfACapitalReleasesShift() async throws {
    let rig = Rig()
    rig.sink.secureInput(afterEvents: 2)
    await #expect(throws: ActuationError.secureInputActive) { try await rig.run(.type("AB")) }
    #expect(rig.sink.log == "56+ 0+[⇧] 0-[⇧] 56-")
  }

  @Test func aCancelledTaskPostsNothing() async throws {
    let rig = Rig()
    let task = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return try await rig.run(.type("hello"))
    }
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(rig.sink.events.isEmpty)
  }
}
