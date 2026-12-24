import CoreGraphics
import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import Watcher

private let button = ScreenRect(x: 300, y: 300, width: 90, height: 28)
private let field = ScreenRect(x: 400, y: 300, width: 400, height: 28)
private let middle = ScreenRect(x: 500, y: 330, width: 460, height: 230)

/// Plays a scene while someone waits for the judgement, like the agent does.
struct Play {
  private(set) var stage: Stage
  private(set) var verdict: (verdict: EffectVerdict, at: MonotonicTime)?
  /// When the last thing happened that matters, and when the surprise did.
  private(set) var lastReal: MonotonicTime?
  private(set) var surpriseAt: MonotonicTime?
  private var isWaiting = false

  init(_ first: @escaping Stage.Drawing = Stage.document) { stage = Stage(.macBook, first) }

  var now: MonotonicTime { stage.now }

  /// What was going on before the action.
  mutating func before(_ frames: Int, every pause: Int, _ drawing: (CGContext, Int) -> Void) {
    for frame in 0..<frames {
      stage.wait(pause)
      stage.show { drawing($0, frame) }
    }
  }

  mutating func act(_ kind: ExpectedEffect.Kind, near target: ScreenRect? = nil) {
    stage.expect(kind, near: target)
    isWaiting = true
  }

  mutating func wait(_ milliseconds: Int) {
    for _ in 0..<max(1, milliseconds / 5) {
      stage.wait(5)
      ask()
    }
  }

  /// Something on screen that has nothing to do with the action.
  mutating func noise(_ drawing: Stage.Drawing) {
    stage.show(drawing)
    ask()
  }

  mutating func show(_ drawing: Stage.Drawing) {
    stage.show(drawing)
    lastReal = now
    ask()
  }

  mutating func surprise(_ drawing: Stage.Drawing) {
    surpriseAt = surpriseAt ?? now
    show(drawing)
  }

  mutating func tell(
    _ kind: AXEvent.Kind, app: String? = nil, title: String? = nil, _ frame: ScreenRect? = nil,
    isSurprise: Bool = false
  ) {
    if isSurprise { surpriseAt = surpriseAt ?? now }
    stage.tell(kind, app: app, title: title, frame)
    ask()
  }

  private mutating func ask(isFinal: Bool = false) {
    guard isWaiting, verdict == nil else { return }
    if let answer = stage.engine.verdict(1, at: now, isFinal: isFinal) { verdict = (answer, now) }
  }

  mutating func finish() -> (EffectVerdict, MonotonicTime) {
    wait(700)
    ask(isFinal: true)
    return verdict ?? (.noVisibleChange, now)
  }
}

struct Scenario: Sendable, CustomTestStringConvertible {
  enum Outcome: Sendable {
    case unchanged, expected
    case abort(Set<UnexpectedChange.Reason>)
  }

  let name: String
  let outcome: Outcome
  let play: @Sendable () -> Play
  var testDescription: String { name }

  init(
    _ name: String, _ outcome: Outcome, before: @escaping @Sendable (inout Play) -> Void = { _ in },
    _ kind: ExpectedEffect.Kind, near target: ScreenRect? = nil,
    _ script: @escaping @Sendable (inout Play) -> Void
  ) {
    self.name = name
    self.outcome = outcome
    play = {
      var play = Play()
      before(&play)
      play.act(kind, near: target)
      play.wait(30)
      script(&play)
      return play
    }
  }
}

// MARK: Pieces of screens

private func caret(_ context: CGContext, _ isOn: Bool, x: Double = 620, y: Double = 520) {
  if isOn { Stage.box(context, ScreenRect(x: x, y: y, width: 2, height: 18), 0) }
}

private func clock(_ context: CGContext, _ second: Int) {
  Stage.box(context, ScreenRect(x: 1400, y: 4, width: 90, height: 18), 0.9)
  for digit in 0..<4 {
    let height = Double(4 + (second * 5 + digit * 3) % 11)
    Stage.box(
      context, ScreenRect(x: 1410 + Double(digit) * 18, y: 6, width: 10, height: height), 0.1)
  }
}

private func video(_ context: CGContext, _ step: Int) {
  for block in 0..<35 {
    let (row, column) = (block / 7, block % 7)
    let area = ScreenRect(
      x: 1180 + Double(column) * 40, y: 740 + Double(row) * 40, width: 40, height: 40)
    let gray = Double((row * 7 + column * 3 + step * 5) % 17) / 17
    Stage.box(context, area, gray)
  }
}

private func letters(_ context: CGContext, _ count: Int) {
  Stage.box(context, field, 1)
  for letter in 0..<count {
    Stage.box(context, ScreenRect(x: 408 + Double(letter) * 10, y: 306, width: 7, height: 14), 0.1)
  }
}

private func page(_ seed: Int) -> @Sendable (CGContext) -> Void {
  { Stage.lines($0, offset: 0, seed: seed) }
}

private let playingVideo: @Sendable (inout Play) -> Void = { play in
  play.before(45, every: 33) {
    Stage.document($0); video($0, $1)
  }
}

private let spinning: @Sendable (inout Play) -> Void = { play in
  play.before(24, every: 66) {
    Stage.document($0); Stage.spinner($0, $1)
  }
}

private let blinking: @Sendable (inout Play) -> Void = { play in
  play.before(6, every: 500) {
    Stage.document($0); caret($0, $1 % 2 == 0)
  }
}

private let ticking: @Sendable (inout Play) -> Void = { play in
  play.before(8, every: 1000) {
    Stage.document($0); clock($0, $1)
  }
}

private let quietScenes: [Scenario] = [
  Scenario("a missed click", .unchanged, .nearTarget, near: button) { _ in },
  Scenario("copying", .unchanged, .nothing) { _ in },
  Scenario("a click while a caret blinks", .unchanged, before: blinking, .nearTarget, near: button)
  { play in
    for blink in 0..<3 {
      play.wait(490)
      play.noise {
        Stage.document($0); caret($0, blink % 2 == 0)
      }
    }
  },
  Scenario("a click while the clock ticks", .unchanged, before: ticking, .nearTarget, near: button)
  { play in
    play.wait(400)
    play.noise {
      Stage.document($0); clock($0, 8)
    }
  },
  Scenario("a click while a spinner turns", .unchanged, before: spinning, .nearTarget, near: button)
  { play in
    for step in 24..<34 {
      play.wait(66)
      play.noise {
        Stage.document($0); Stage.spinner($0, step)
      }
    }
  },
  Scenario("a click beside a video", .unchanged, before: playingVideo, .nearTarget, near: button) {
    play in
    for step in 45..<65 {
      play.wait(33)
      play.noise {
        Stage.document($0); video($0, step)
      }
    }
  },
  Scenario("copying beside a video", .unchanged, before: playingVideo, .nothing) { play in
    for step in 45..<50 {
      play.wait(33)
      play.noise {
        Stage.document($0); video($0, step)
      }
    }
  },
  Scenario("a notification slides in", .unchanged, .nearTarget, near: button) { play in
    for step in 1...6 {
      play.wait(33)
      play.noise {
        Stage.document($0)
        Stage.box(
          $0, ScreenRect(x: 1512 - 60 * Double(step), y: 40, width: 350, height: 80), 0.7)
      }
    }
  },
  Scenario("compression noise", .unchanged, .nearTarget, near: button) { play in
    for step in 0..<8 {
      play.wait(33)
      play.noise {
        Stage.document($0)
        $0.setFillColor(CGColor(gray: step % 2 == 0 ? 0 : 1, alpha: 0.008))
        $0.fill(CGRect(x: 0, y: 0, width: 1512, height: 982))
      }
    }
  },
]

private let resultScenes: [Scenario] = [
  Scenario("a button is pressed", .expected, .nearTarget, near: button) { play in
    play.show {
      Stage.document($0); Stage.box($0, button, 0.3)
    }
  },
  Scenario("a small checkbox", .expected, .nearTarget, near: button) { play in
    play.show {
      Stage.document($0)
      Stage.box($0, ScreenRect(x: 304, y: 308, width: 14, height: 14), 0.1)
    }
  },
  Scenario("a switch slides over", .expected, .nearTarget, near: button) { play in
    for step in 1...6 {
      play.wait(33)
      play.show {
        Stage.document($0)
        Stage.box($0, button, 0.5)
        Stage.box(
          $0, ScreenRect(x: 300 + Double(step) * 10, y: 302, width: 24, height: 24), 1)
      }
    }
  },
  Scenario("a row is selected", .expected, .nearTarget, near: button) { play in
    play.show {
      Stage.document($0); Stage.box($0, ScreenRect(x: 220, y: 298, width: 1000, height: 30), 0.6)
    }
  },
  Scenario("a tooltip", .expected, .nearTarget, near: button) { play in
    play.wait(200)
    play.show {
      Stage.document($0); Stage.box($0, ScreenRect(x: 320, y: 335, width: 160, height: 22), 0.7)
    }
  },
  Scenario("a focus ring", .expected, .nearTarget, near: field) { play in
    play.show {
      Stage.document($0)
      Stage.box($0, field.insetBy(-4), 0.45)
      Stage.box($0, field, 1)
    }
  },
  Scenario("a section opens below the button", .expected, .nearTarget, near: button) { play in
    play.show {
      Stage.document($0); Stage.box($0, ScreenRect(x: 300, y: 330, width: 420, height: 90), 0.8)
    }
  },
  Scenario("a press beside a video", .expected, before: playingVideo, .nearTarget, near: button) {
    play in
    for step in 45..<52 {
      play.wait(33)
      play.show {
        Stage.document($0); video($0, step); Stage.box($0, button, 0.3)
      }
    }
  },
  Scenario(
    "a press while a spinner turns", .expected, before: spinning, .nearTarget, near: button
  ) { play in
    for step in 24..<28 {
      play.wait(66)
      play.show {
        Stage.document($0); Stage.spinner($0, step); Stage.box($0, button, 0.3)
      }
    }
  },
  Scenario("a press while a caret blinks", .expected, before: blinking, .nearTarget, near: button) {
    play in
    play.show {
      Stage.document($0); caret($0, true); Stage.box($0, button, 0.3)
    }
    play.wait(500)
    play.noise {
      Stage.document($0); Stage.box($0, button, 0.3)
    }
  },
  Scenario("one letter", .expected, .textEntry, near: field) { play in
    play.show {
      Stage.document($0); letters($0, 1)
    }
  },
  Scenario("a word", .expected, .textEntry, near: field) { play in
    for count in 1...8 {
      play.wait(40)
      play.show {
        Stage.document($0); letters($0, count)
      }
    }
  },
  Scenario(
    "a word is deleted", .expected,
    before: {
      $0.before(1, every: 100) { context, _ in
        Stage.document(context); letters(context, 9)
      }
      $0.wait(900)
    }, .textEntry, near: field
  ) { play in
    play.show {
      Stage.document($0); letters($0, 0)
    }
  },
  Scenario("typing brings up suggestions", .expected, .textEntry, near: field) { play in
    play.show {
      Stage.document($0); letters($0, 3)
    }
    play.wait(50)
    play.show {
      Stage.document($0); letters($0, 4)
      Stage.box($0, ScreenRect(x: 400, y: 330, width: 400, height: 110), 0.9)
    }
  },
  Scenario("a menu", .expected, .menu, near: button) { play in
    let area = ScreenRect(x: 300, y: 330, width: 210, height: 280)
    play.tell(.menuOpened, area)
    play.show {
      Stage.document($0); Stage.box($0, area, 0.8)
    }
  },
  Scenario("a menu only the pixels show", .expected, .menu, near: button) { play in
    play.show {
      Stage.document($0); Stage.box($0, ScreenRect(x: 300, y: 330, width: 210, height: 280), 0.8)
    }
  },
  Scenario("a link opens a page", .expected, .newContent, near: button) { play in
    play.wait(150)
    play.tell(.titleChanged, title: "Next")
    play.show(page(23))
  },
  Scenario("a page loads in stages", .expected, .newContent, near: button) { play in
    play.wait(100)
    play.show { Stage.box($0, ScreenRect(x: 200, y: 80, width: 1100, height: 860), 1) }
    play.wait(100)
    play.show {
      Stage.lines($0, offset: 0, in: ScreenRect(x: 200, y: 80, width: 1100, height: 400), seed: 23)
    }
    play.wait(110)
    play.show(page(23))
  },
  Scenario("a spinner, then the page", .expected, .newContent, near: button) { play in
    for step in 0..<14 {
      play.wait(66)
      play.show {
        Stage.box($0, ScreenRect(x: 200, y: 80, width: 1100, height: 860), 1);
        Stage.spinner($0, step)
      }
    }
    play.wait(66)
    play.show(page(23))
  },
  Scenario("a wanted sheet", .expected, .newContent, near: button) { play in
    play.tell(.sheetCreated, title: "Export", middle)
    play.show {
      Stage.document($0); Stage.dialog($0, middle)
    }
  },
  Scenario("a wanted window closes", .expected, .newContent, near: button) { play in
    play.tell(.windowClosed)
    play.show { Stage.box($0, ScreenRect(x: 0, y: 0, width: 1512, height: 982), 0.4) }
  },
  Scenario("a tab is switched", .expected, .newContent, near: button) { play in
    play.tell(.titleChanged, title: "Second tab")
    play.show(page(41))
  },
  Scenario("a wanted app", .expected, .appSwitch) { play in
    play.wait(100)
    play.tell(.appActivated, app: "Mail")
    play.show(page(31))
  },
  Scenario("scrolling down smoothly", .expected, .scroll) { play in
    for step in 1...10 {
      play.wait(33)
      play.show { Stage.lines($0, offset: Double(step) * 24) }
    }
  },
  Scenario("scrolling up smoothly", .expected, .scroll) { play in
    for step in 1...10 {
      play.wait(33)
      play.show { Stage.lines($0, offset: Double(step) * -31) }
    }
  },
  Scenario("jumping a page down", .expected, .scroll) { play in
    play.show { Stage.lines($0, offset: 780) }
  },
  Scenario("a drag redraws the canvas", .expected, .newContent, near: middle) { play in
    for step in 1...8 {
      play.wait(33)
      play.show {
        Stage.document($0)
        Stage.box($0, ScreenRect(x: 500 + Double(step) * 20, y: 400, width: 200, height: 140), 0.4)
      }
    }
  },
  Scenario("anything goes", .expected, .anything) { play in play.show(page(17)) },
]

private let surpriseScenes: [Scenario] = [
  Scenario("a sheet while typing", .abort([.dialog]), .textEntry, near: field) { play in
    play.show {
      Stage.document($0); letters($0, 2)
    }
    play.wait(20)
    play.tell(.sheetCreated, title: "Save?", middle, isSurprise: true)
    play.surprise {
      Stage.document($0); letters($0, 2); Stage.dialog($0, middle)
    }
  },
  Scenario("an alert after a click", .abort([.dialog]), .nearTarget, near: button) { play in
    play.wait(120)
    play.tell(.dialogCreated, title: "Can't open", middle, isSurprise: true)
    play.surprise {
      Stage.document($0); Stage.dialog($0, middle)
    }
  },
  Scenario("a dialog only the pixels show", .abort([.dialog]), .nearTarget, near: button) { play in
    play.wait(120)
    play.surprise {
      Stage.document($0); Stage.dialog($0, middle)
    }
  },
  Scenario("a dialog fades in", .abort([.dialog]), .textEntry, near: button) { play in
    for step in 1...4 {
      play.wait(33)
      play.surprise { context in
        Stage.document(context)
        context.setAlpha(Double(step) / 4)
        Stage.dialog(context, middle)
      }
    }
  },
  Scenario("a press and a dialog at once", .abort([.dialog]), .nearTarget, near: button) { play in
    play.surprise {
      Stage.document($0); Stage.box($0, button, 0.3); Stage.dialog($0, middle)
    }
  },
  Scenario(
    "a dialog beside a video", .abort([.dialog]), before: playingVideo, .nearTarget, near: button
  ) { play in
    for step in 45..<52 {
      play.wait(33)
      play.surprise {
        Stage.document($0); video($0, step); Stage.dialog($0, middle)
      }
    }
  },
  Scenario("a dialog while nothing is expected", .abort([.dialog]), .nothing) { play in
    play.tell(.dialogCreated, title: "Update", middle, isSurprise: true)
    play.surprise {
      Stage.document($0); Stage.dialog($0, middle)
    }
  },
  Scenario("a sheet while scrolling", .abort([.dialog]), .scroll) { play in
    play.show { Stage.lines($0, offset: 24) }
    play.wait(33)
    play.tell(.sheetCreated, title: "Session over", middle, isSurprise: true)
    play.surprise {
      Stage.lines($0, offset: 48); Stage.dialog($0, middle)
    }
  },
  Scenario("a permission prompt", .abort([.systemPrompt]), .nearTarget, near: button) { play in
    play.wait(80)
    play.tell(.systemPromptAppeared, middle, isSurprise: true)
    play.surprise {
      Stage.document($0); Stage.dialog($0, middle)
    }
  },
  Scenario("a permission prompt when anything goes", .abort([.systemPrompt]), .anything) { play in
    play.tell(.systemPromptAppeared, middle, isSurprise: true)
  },
  Scenario("a prompt while a page loads", .abort([.systemPrompt]), .newContent, near: button) {
    play in
    for step in 0..<9 {
      play.wait(66)
      play.show {
        Stage.document($0); Stage.spinner($0, step)
      }
    }
    play.tell(.systemPromptAppeared, middle, isSurprise: true)
    play.surprise {
      Stage.document($0); Stage.spinner($0, 9); Stage.dialog($0, middle)
    }
  },
  Scenario("another app comes to the front", .abort([.appSwitched]), .nearTarget, near: button) {
    play in
    play.wait(60)
    play.tell(.appActivated, app: "Chat", isSurprise: true)
    play.surprise(page(31))
  },
  Scenario("the window closes", .abort([.windowClosed]), .textEntry, near: field) { play in
    play.tell(.windowClosed, title: "Notes", isSurprise: true)
    play.surprise { Stage.box($0, ScreenRect(x: 0, y: 0, width: 1512, height: 982), 0.4) }
  },
  Scenario("the app quits", .abort([.windowClosed]), .nearTarget, near: button) { play in
    play.wait(90)
    play.tell(.appTerminated, app: "Notes", isSurprise: true)
  },
  Scenario(
    "signed out while typing", .abort([.navigatedAway, .largeChange]), .textEntry, near: field
  ) { play in
    play.wait(150)
    play.tell(.titleChanged, title: "Signed out")
    play.surprise(page(41))
  },
  Scenario(
    "the page changes without a title", .abort([.navigatedAway, .largeChange]), .nearTarget,
    near: button
  ) { play in
    play.wait(100)
    play.surprise(page(41))
  },
  Scenario(
    "the page changes while nothing is expected", .abort([.navigatedAway, .largeChange]), .nothing
  ) { play in play.surprise(page(41)) },
]

private func waited(_ settled: ScreenSettled) -> Double {
  settled.lastChangeAt.map { settled.at.milliseconds(since: $0) } ?? 0
}

struct ScenarioTests {
  private static let all = quietScenes + resultScenes + surpriseScenes

  @Test(arguments: all) func isJudgedRight(_ scenario: Scenario) {
    var play = scenario.play()
    let (verdict, at) = play.finish()
    switch scenario.outcome {
    case .unchanged: #expect(verdict == .noVisibleChange)
    case .expected: #expect(verdict.isAsExpected, "\(verdict)")
    case .abort(let reasons):
      guard let reason = verdict.reason, let surprise = play.surpriseAt else {
        Issue.record("not noticed: \(verdict)")
        return
      }
      #expect(reasons.contains(reason))
      // News is immediate. A window only the pixels show needs a moment to be told from the page.
      #expect(at.milliseconds(since: surprise) <= 150)
    }
  }

  @Test(arguments: resultScenes) func settlesSoonAfterTheLastChange(_ scenario: Scenario) throws {
    var play = scenario.play()
    _ = play.finish()
    let last = try #require(play.lastReal)
    let settled = try #require(
      play.stage.events.compactMap { if case .settled(let settled) = $0 { settled } else { nil } }
        .last)
    // Incidental animation goes on after the change that matters.
    if !scenario.name.contains("beside a video"), !scenario.name.contains("spinner turns") {
      #expect(settled.lastChangeAt == last)
    }
    #expect((120...405).contains(waited(settled)))
    #expect(play.stage.engine.isSettled)
  }

  @Test func ratesAcrossAllScenes() {
    var (alarms, rightAlarms, surprises) = (0, 0, 0)
    var delays: [Double] = []
    for scenario in Self.all {
      var play = scenario.play()
      let (verdict, at) = play.finish()
      let isAlarm = verdict.reason != nil
      if isAlarm { alarms += 1 }
      guard case .abort = scenario.outcome else { continue }
      surprises += 1
      guard isAlarm, let surprise = play.surpriseAt else { continue }
      rightAlarms += 1
      delays.append(at.milliseconds(since: surprise))
    }
    delays.sort()
    let (precision, recall) = (
      Double(rightAlarms) / Double(max(1, alarms)), Double(rightAlarms) / Double(surprises)
    )
    print(
      "Watcher scenes: \(Self.all.count), precision \(precision), recall \(recall),",
      "abort after \(delays[delays.count / 2]) ms (median), \(delays[delays.count - 1]) ms (worst)")
    #expect(Self.all.count >= 40 && precision == 1 && recall == 1)
  }
}

// MARK: Random input

struct FuzzTests {
  private struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
      state &+= 0x9E37_79B9_7F4A_7C15
      var z = state
      z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
      z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
      return z ^ (z >> 31)
    }
  }

  private static let kinds: [AXEvent.Kind] = [
    .windowCreated, .windowClosed, .dialogCreated, .sheetCreated, .menuOpened, .menuClosed,
    .systemPromptAppeared, .appActivated, .appTerminated, .titleChanged,
  ]
  private static let effects: [ExpectedEffect.Kind] = [
    .nothing, .nearTarget, .menu, .textEntry, .scroll, .newContent, .appSwitch, .anything,
  ]

  private static func rect(_ dice: inout Dice) -> ScreenRect {
    switch Int.random(in: 0..<12, using: &dice) {
    case 0: return .zero
    case 1: return ScreenRect(x: -1e9, y: -1e9, width: 2e9, height: 2e9)
    case 2: return ScreenRect(x: 5000, y: 5000, width: 10, height: 10)
    case 3: return ScreenRect(x: .nan, y: 0, width: .infinity, height: 10)
    default:
      return ScreenRect(
        x: .random(in: 0..<1400, using: &dice), y: .random(in: 0..<900, using: &dice),
        width: .random(in: 1..<1200, using: &dice), height: .random(in: 1..<800, using: &dice))
    }
  }

  @Test(arguments: 0..<48) func neverLosesTrack(_ seed: Int) {
    var dice = Dice(state: UInt64(seed) &* 7919 &+ 3)
    var engine = EvidenceEngine()
    var sampler = SenseSampler()
    var picture = Sense()
    var events: [ScreenEvent] = []
    var now = MonotonicTime(nanoseconds: 9_000_000_000_000)
    var boxes: [(ScreenRect, Double)] = []
    let screen = DisplayInfo.macBook.frame

    for step in 1...70 {
      now = now + .milliseconds(Int.random(in: 0..<(seed % 3 == 0 ? 40 : 260), using: &dice))
      switch Int.random(in: 0..<10, using: &dice) {
      case 0...5:
        for _ in 0..<Int.random(in: 0..<4, using: &dice) {
          let area = Self.rect(&dice)
          if area.width.isFinite, area.minX.isFinite {
            boxes.append((area, .random(in: 0...1, using: &dice)))
          }
        }
        if Bool.random(using: &dice), !boxes.isEmpty { boxes.removeFirst(boxes.count / 2) }
        let drawn = boxes
        let frame = SyntheticFrame.make(
          sequence: UInt64(step), at: now, pixelSize: PixelSize(width: 378, height: 246),
          draw: { context in for (area, gray) in drawn { Stage.box(context, area, gray) } })
        #expect(sampler.read(frame.pixels.buffer, into: &picture))
        events += engine.frame(&picture, (UInt64(step), now, frame.geometry))
      case 6, 7:
        let kind = Self.kinds.randomElement(using: &dice) ?? .titleChanged
        events += engine.news(
          AXEvent(
            kind: kind, app: Bool.random(using: &dice) ? AppInfo(bundleID: "a", name: "A") : nil,
            title: Bool.random(using: &dice) ? "Title" : nil,
            frame: Bool.random(using: &dice) ? Self.rect(&dice) : nil, at: now))
      case 8:
        let effect = ExpectedEffect(
          kind: Self.effects.randomElement(using: &dice) ?? .anything,
          target: Bool.random(using: &dice) ? Self.rect(&dice) : nil)
        engine.expect(effect, from: now, id: UInt64(step))
      default: if Int.random(in: 0..<8, using: &dice) == 0 { engine.reset() }
      }
      events += engine.advance(to: now)
      for id in 1...70 {
        if engine.verdict(UInt64(id), at: now, isFinal: false) != nil { engine.forget(UInt64(id)) }
      }
    }
    engine.expect(ExpectedEffect(kind: .nearTarget, target: button), from: now, id: 99)
    for _ in 0..<160 {
      now = now + .milliseconds(5)
      events += engine.advance(to: now)
    }
    // Everything comes to rest, everyone gets an answer, and no alarm stays set.
    #expect(engine.isSettled && !engine.isLoading && engine.nextDeadline == nil)
    #expect(engine.verdict(99, at: now, isFinal: true) == .noVisibleChange)

    for event in events {
      switch event {
      case .changed(let change):
        #expect(!change.tiles.isEmpty && (0...1).contains(change.magnitude))
        let (region, room) = (change.region, screen.insetBy(-1))
        #expect(region.minX >= room.minX && region.maxX <= room.maxX)
        #expect(region.minY >= room.minY && region.maxY <= room.maxY)
      case .settled(let settled):
        #expect(waited(settled) >= 120)
      default: break
      }
    }
  }
}
