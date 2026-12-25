import CoreGraphics
import Testing
import WingsuitCore
import WingsuitMocks

@testable import Watcher

private let button = ScreenRect(x: 300, y: 300, width: 90, height: 28)
private let dialogRect = ScreenRect(x: 520, y: 320, width: 460, height: 240)

extension EffectVerdict {
  var reason: UnexpectedChange.Reason? {
    if case .unexpected(let change) = self { return change.reason }
    return nil
  }
  var isAsExpected: Bool {
    if case .asExpected = self { return true }
    return false
  }
}

extension Stage {
  fileprivate var settledTimes: [Double] {
    events.compactMap {
      if case .settled(let s) = $0 { s.at.milliseconds(since: start) } else { nil }
    }
  }
  fileprivate func count(_ matches: (ScreenEvent) -> Bool) -> Int { events.filter(matches).count }
}

struct SettlingTests {
  @Test func aStillScreenSaysNothing() {
    var stage = Stage()
    stage.wait(2000)
    #expect(stage.events.isEmpty && stage.engine.isSettled)
    #expect(stage.engine.settled(since: stage.start, at: stage.now) == .unchanged)
  }

  @Test(arguments: [DisplayInfo.macBook, .external])
  func oneChangeSettlesOnceWithinTheLimits(_ display: DisplayInfo) {
    var stage = Stage(display)
    stage.wait(500)
    let highlight = ScreenRect(
      x: display.frame.minX + 300, y: display.frame.minY + 300, width: 90, height: 28)
    let changedAt = stage.elapsed
    stage.show { context in
      Stage.document(context)
      Stage.box(context, highlight, 0.4)
    }
    stage.wait(1000)
    #expect(stage.settledTimes.count == 1)
    let delay = (stage.settledTimes.first ?? 0) - changedAt
    #expect(delay >= 115 && delay <= 400)
  }

  @Test func compressionNoiseIsNothing() {
    var stage = Stage()
    for step in 0..<40 {
      stage.wait(33)
      stage.show { context in
        Stage.document(context)
        for x in stride(from: 0.0, to: 1512, by: 40) {
          context.setFillColor(.init(gray: (Int(x) + step) % 2 == 0 ? 1 : 0, alpha: 0.012))
          context.fill(.init(x: x, y: 0, width: 40, height: 982))
        }
      }
    }
    #expect(stage.events.isEmpty)
  }

  @Test func pagesThatLoadInStagesMakeItPatient() {
    var stage = Stage()
    for round in 0..<4 {
      for part in 0..<4 {
        stage.wait(260)
        stage.show { context in
          Stage.document(context)
          for done in 0...part {
            Stage.lines(
              context, offset: Double(round * 5),
              in: ScreenRect(x: 200, y: 80 + Double(done) * 215, width: 1100, height: 215),
              seed: 11 + round)
          }
        }
      }
      stage.wait(1500)
    }
    // Settled in the middle of loading at first, but not in the last round.
    let lastRound = stage.settledTimes.filter { $0 > stage.elapsed - 1500 - 800 }
    #expect(lastRound.count == 1)
    #expect(stage.engine.settleThreshold <= .milliseconds(400))
  }

  @Test func aBlinkingCaretNeverUnsettles() {
    var stage = Stage()
    func caret(_ isOn: Bool) -> Stage.Drawing {
      { context in
        Stage.document(context)
        if isOn { Stage.box(context, ScreenRect(x: 640, y: 400, width: 1.5, height: 19), 0) }
      }
    }
    for blink in 0..<4 {
      stage.wait(530)
      stage.show(caret(blink % 2 == 0))
    }
    let before = stage.events.count
    for blink in 4..<20 {
      stage.wait(530)
      stage.show(caret(blink % 2 == 0))
    }
    #expect(stage.events.count == before)
  }

  @Test func aCaretIsKnownFromItsThirdBlink() {
    var stage = Stage()
    for blink in 0..<8 {
      stage.wait(500)
      stage.show {
        Stage.document($0)
        if blink % 2 == 0 { Stage.box($0, ScreenRect(x: 1320, y: 300, width: 3, height: 32), 0) }
      }
    }
    #expect(stage.count { if case .changed = $0 { true } else { false } } <= 2)
  }

  @Test func aClockIsLearnedAndRealChangesBesideItCount() {
    var stage = Stage()
    func clock(_ second: Int, _ extra: Bool = false) -> Stage.Drawing {
      { context in
        Stage.document(context)
        Stage.box(
          context, ScreenRect(x: 1440 + Double(second * 7 % 23), y: 8, width: 12, height: 12), 0.1)
        if extra { Stage.box(context, ScreenRect(x: 1300, y: 40, width: 120, height: 30), 0.2) }
      }
    }
    for second in 0..<12 {
      stage.wait(1000)
      stage.show(clock(second % 2))
    }
    let before = stage.events.count
    stage.wait(1000)
    stage.show(clock(0))
    #expect(stage.events.count == before)
    stage.wait(300)
    stage.show(clock(0, true))
    #expect(stage.count { if case .changed = $0 { true } else { false } } > 0)
    #expect(stage.events.count > before)
  }
}

struct LoadingTests {
  @Test func aSpinnerMeansLoadingAndItsEndIsNoticed() {
    var stage = Stage()
    for step in 0..<50 {
      stage.wait(66)
      stage.show {
        Stage.document($0); Stage.spinner($0, step)
      }
    }
    #expect(stage.engine.isLoading)
    // Loading doesn't keep the screen from being settled.
    #expect(stage.engine.isSettled)
    stage.wait(66)
    stage.show { Stage.lines($0, offset: 0, seed: 23) }
    #expect(!stage.engine.isSettled)
    stage.wait(1000)
    #expect(!stage.engine.isLoading && stage.engine.isSettled)
    #expect(stage.count { if case .loading(_, true, _) = $0 { true } else { false } } == 1)
    #expect(stage.count { if case .loading(_, false, _) = $0 { true } else { false } } == 1)
  }

  @Test func aVideoInTheCornerIsNoLoadingAndDoesntHideADialog() {
    var stage = Stage()
    func video(_ step: Int, dialog: Bool = false) -> Stage.Drawing {
      { context in
        Stage.document(context)
        for row in 0..<6 {
          for column in 0..<8 {
            Stage.box(
              context,
              ScreenRect(
                x: 1150 + Double(column) * 40, y: 700 + Double(row) * 40, width: 40, height: 40),
              Double((row * 7 + column * 3 + step * 5) % 17) / 17)
          }
        }
        if dialog { Stage.dialog(context, dialogRect) }
      }
    }
    for step in 0..<60 {
      stage.wait(33)
      stage.show(video(step))
    }
    #expect(stage.engine.isSettled && !stage.engine.isLoading)
    stage.expect(.nearTarget, near: button)
    for step in 60..<68 {
      stage.wait(33)
      stage.show(video(step, dialog: true))
    }
    #expect(stage.verdict().0.reason == .dialog)
  }
}

struct ScrollTests {
  @Test(arguments: [(1.0, ScrollDirection.down), (-1, .up)])
  func scrollingIsRecognizedWithItsDirection(_ sign: Double, _ direction: ScrollDirection) {
    var stage = Stage { Stage.lines($0, offset: 300) }
    stage.expect(.scroll)
    stage.animate(300) { context, share in Stage.lines(context, offset: 300 + sign * 160 * share) }
    let directions = stage.events.compactMap {
      if case .scrolling(_, let d, _) = $0 { d } else { nil }
    }
    #expect(!directions.isEmpty && Set(directions) == [direction], "\(directions)")
    #expect(stage.verdict().0.isAsExpected)
  }

  @Test func theDirectionIsRightAtEverySpeed() {
    for step in stride(from: 4.0, through: 120, by: 7.3) {
      for (sign, direction) in [(1.0, ScrollDirection.down), (-1, .up)] {
        var stage = Stage { Stage.lines($0, offset: 700) }
        for frame in 1...5 {
          stage.wait(33)
          stage.show { Stage.lines($0, offset: 700 + sign * step * Double(frame)) }
        }
        let seen = stage.events.compactMap {
          if case .scrolling(_, let direction, _) = $0 { direction } else { nil }
        }
        #expect(!seen.isEmpty && Set(seen) == [direction], "\(step) points: \(seen)")
      }
    }
  }

  @Test func newContentIsNoScrolling() {
    var stage = Stage()
    stage.show { Stage.lines($0, offset: 0, seed: 31) }
    #expect(stage.count { if case .scrolling = $0 { true } else { false } } == 0)
  }
}

struct VerdictTests {
  /// A counter that goes up with every click changes as quickly as a spinner.
  @Test(arguments: [120, 150, 240]) func clickingAgainAndAgainKeepsCounting(_ pause: Int) {
    var stage = Stage {
      Stage.document($0); Stage.box($0, button, 0.9)
    }
    for click in 1...24 {
      stage.expect(.nearTarget, near: button)
      stage.wait(35)
      stage.show { context in
        Stage.document(context)
        Stage.box(context, button, 0.9)
        Stage.text(context, "Count \(click)", 13, in: button)
      }
      let (verdict, _) = stage.verdict(timeout: 400)
      #expect(verdict.isAsExpected, "click \(click)")
      stage.engine.forget(1)
      stage.wait(max(5, pause - 105))
    }
  }

  @Test func switchingBackAndForthCountsEveryTime() {
    var stage = Stage()
    for flip in 0..<12 {
      stage.expect(.nearTarget, near: button)
      stage.wait(35)
      stage.show { context in
        Stage.document(context)
        if flip % 2 == 0 { Stage.box(context, button, 0.3) }
      }
      #expect(stage.verdict(timeout: 400).0.isAsExpected, "flip \(flip)")
      stage.engine.forget(1)
      stage.wait(400)
    }
  }

  @Test func everyDigitThatChangesIsSeen() {
    for size in [11.0, 13] {
      for from in 0..<10 {
        for to in 0..<10 where to != from {
          let place = ScreenRect(
            x: 600 + Double(from * 7 + to) * 1.3, y: 300 + Double(to * 3 + from) * 1.7, width: 90,
            height: 24)
          var stage = Stage(.macBook) { Stage.text($0, "Page \(from)", size, in: place) }
          stage.expect(.nearTarget, near: place)
          stage.wait(60)
          stage.show { Stage.text($0, "Page \(to)", size, in: place) }
          #expect(stage.verdict().0.isAsExpected, "\(from) to \(to) at \(size) pt")
        }
      }
    }
  }

  /// Pressing a tab swaps what's below it. The page around the controls stays white.
  @Test func newContentInAPaneIsNoWindow() {
    let tab = ScreenRect(x: 420, y: 170, width: 60, height: 24)
    func page(_ context: CGContext, isMail: Bool) {
      Stage.box(context, ScreenRect(x: 340, y: 110, width: 820, height: 590), 1)
      Stage.box(context, tab, isMail ? 0.75 : 0.9)
      let rows: [(Double, Double, Double)] =
        isMail
        ? [(225, 120, 18), (260, 550, 24), (300, 550, 170), (490, 60, 24)]
        : [(225, 140, 18), (262, 460, 24), (296, 550, 26), (332, 510, 20), (450, 230, 74)]
      for (y, width, height) in rows {
        Stage.box(context, ScreenRect(x: 580, y: y, width: width, height: height), 0.88)
        Stage.text(
          context, "Something to read", 13,
          in: ScreenRect(x: 590, y: y, width: width, height: 20))
      }
    }
    var stage = Stage(.macBook) { page($0, isMail: false) }
    stage.expect(.nearTarget, near: tab)
    stage.wait(60)
    stage.show { page($0, isMail: true) }
    #expect(stage.verdict().0.isAsExpected)
    #expect(stage.count { if case .appeared = $0 { true } else { false } } == 0)
  }

  @Test func aPressNearTheTargetIsQuicklyConfirmed() {
    var stage = Stage()
    stage.expect(.nearTarget, near: button)
    stage.wait(40)
    stage.show {
      Stage.document($0); Stage.box($0, button, 0.3)
    }
    let (verdict, took) = stage.verdict()
    #expect(verdict.isAsExpected && took < 250)
  }

  @Test func aMissedClickIsNoticed() {
    var stage = Stage()
    stage.expect(.nearTarget, near: button)
    let (verdict, took) = stage.verdict(timeout: 400)
    #expect(verdict == .noVisibleChange && took >= 400)
  }

  @Test func nothingExpectedIsAnsweredFast() {
    var stage = Stage()
    stage.expect(.nothing)
    let (verdict, took) = stage.verdict()
    #expect(verdict == .noVisibleChange && took <= 200)
  }

  @Test(arguments: [
    (AXEvent.Kind.sheetCreated, UnexpectedChange.Reason.dialog), (.dialogCreated, .dialog),
    (.systemPromptAppeared, .systemPrompt), (.windowClosed, .windowClosed),
  ])
  func surprisesFromAccessibilityAreImmediate(
    _ kind: AXEvent.Kind, _ reason: UnexpectedChange.Reason
  ) {
    var stage = Stage()
    stage.expect(.textEntry, near: button)
    stage.wait(100)
    stage.tell(kind, app: "Editor", title: "Save changes?", dialogRect)
    let (verdict, took) = stage.verdict()
    #expect(verdict.reason == reason && took == 0)
    if case .unexpected(let change) = verdict { #expect(change.summary.contains("Save changes?")) }
  }

  @Test func whatWasAskedForIsNoSurprise() {
    for kind in [ExpectedEffect.Kind.newContent, .anything] {
      var stage = Stage()
      stage.expect(kind)
      stage.tell(.sheetCreated, title: "Export", dialogRect)
      stage.wait(60)
      stage.show {
        Stage.document($0); Stage.dialog($0, dialogRect)
      }
      #expect(stage.verdict().0.isAsExpected)
    }
    var stage = Stage()
    stage.expect(.menu, near: button)
    stage.tell(.menuOpened, ScreenRect(x: 300, y: 330, width: 200, height: 260))
    stage.show {
      Stage.document($0); Stage.box($0, ScreenRect(x: 300, y: 330, width: 200, height: 260), 0.8)
    }
    #expect(stage.verdict().0.isAsExpected)
  }

  @Test func systemPromptsAlwaysCount() {
    var stage = Stage()
    stage.expect(.anything)
    stage.tell(.systemPromptAppeared, dialogRect)
    #expect(stage.verdict().0.reason == .systemPrompt)
  }

  @Test func aDialogOnlyThePixelsShowIsStillASurprise() {
    var stage = Stage()
    stage.expect(.textEntry, near: button)
    stage.wait(100)
    let appeared = stage.elapsed
    stage.show {
      Stage.document($0); Stage.dialog($0, dialogRect)
    }
    let (verdict, _) = stage.verdict()
    #expect(verdict.reason == .dialog && stage.elapsed - appeared <= 150)
    #expect(
      stage.count { if case .appeared(let w) = $0 { w.evidence == .pixels } else { false } } == 1)
    stage.wait(600)
    stage.show(Stage.document)
    #expect(stage.count { if case .disappeared = $0 { true } else { false } } == 1)
  }

  @Test func anotherAppInFrontIsASurpriseUnlessWanted() {
    for (kind, isSurprise) in [(ExpectedEffect.Kind.nearTarget, true), (.appSwitch, false)] {
      var stage = Stage()
      stage.tell(.appActivated, app: "Editor")
      stage.expect(kind, near: button)
      stage.wait(50)
      stage.tell(.appActivated, app: "Editor")
      #expect(stage.engine.verdict(1, at: stage.now, isFinal: false)?.reason == nil)
      stage.tell(.appActivated, app: "Chat")
      stage.wait(300)
      #expect((stage.verdict().0.reason == .appSwitched) == isSurprise)
    }
  }

  @Test func aPageThatNavigatesAwayStopsTheBatch() {
    var stage = Stage()
    stage.expect(.textEntry, near: button)
    stage.wait(200)
    stage.tell(.titleChanged, title: "Signed out")
    stage.show { Stage.lines($0, offset: 0, seed: 41) }
    #expect([.navigatedAway, .largeChange].contains(stage.verdict().0.reason))
    var link = Stage()
    link.expect(.newContent, near: button)
    link.wait(200)
    link.tell(.titleChanged, title: "Next page")
    link.show { Stage.lines($0, offset: 0, seed: 41) }
    #expect(link.verdict().0.isAsExpected)
  }

  @Test func typingWithSuggestionsIsNoSurprise() {
    var stage = Stage()
    let field = ScreenRect(x: 400, y: 300, width: 400, height: 28)
    stage.expect(.textEntry, near: field)
    for letters in 1...12 {
      stage.wait(35)
      stage.show { context in
        Stage.document(context)
        Stage.box(context, field, 1)
        for letter in 0..<letters {
          Stage.box(
            context, ScreenRect(x: 408 + Double(letter) * 10, y: 306, width: 7, height: 14), 0.1)
        }
        if letters > 5 {
          Stage.box(context, ScreenRect(x: 400, y: 330, width: 400, height: 150), 0.9)
        }
      }
      if letters == 6 {
        stage.tell(.windowCreated, ScreenRect(x: 400, y: 330, width: 400, height: 110))
      }
    }
    #expect(stage.verdict().0.isAsExpected)
  }

  @Test func notificationsAreNoEffect() {
    var stage = Stage()
    stage.expect(.nearTarget, near: button)
    stage.animate(200) { context, share in
      Stage.document(context)
      Stage.box(context, ScreenRect(x: 1512 - 360 * share, y: 40, width: 350, height: 80), 0.7)
    }
    #expect(stage.verdict(timeout: 500).0 == .noVisibleChange)
  }

  @Test func ourOwnWindowsAreIgnored() {
    var stage = Stage()
    stage.expect(.nearTarget, near: button)
    stage.tell(.windowCreated, dialogRect)
    var own = Stage()
    own.expect(.nearTarget, near: button)
    let event = AXEvent(
      kind: .windowCreated, app: AppInfo(bundleID: AppIdentity.bundleID, name: "Wingsuit"),
      frame: dialogRect,
      at: own.now)
    var engine = own.engine
    #expect(engine.news(event).isEmpty)
    #expect(engine.verdict(1, at: own.now, isFinal: true) == .noVisibleChange)
  }
}

struct PredictionTests {
  private func element(_ role: String, _ label: String = "", subrole: String? = nil) -> AXElement {
    AXElement(id: "e1", role: role, subrole: subrole, label: label, frame: button)
  }

  @Test(arguments: [
    ("Button", "Bold", ExpectedEffect.Kind.nearTarget), ("Button", "Export…", .newContent),
    ("Button", "Open", .newContent), ("PopUpButton", "Font", .menu), ("Link", "Home", .newContent),
    ("CheckBox", "Wrap", .nearTarget), ("TextField", "Name", .nearTarget),
    ("DockItem", "Mail", .appSwitch),
  ])
  func clicksDependOnTheControl(_ role: String, _ label: String, _ kind: ExpectedEffect.Kind) {
    let action = InputAction.click(.left, count: 1, at: button.center, modifiers: [])
    let effect = EffectPrediction.effect(of: action, target: element(role, label))
    #expect(effect.kind == kind && effect.target == button)
  }

  @Test(arguments: [
    ("super+c", ExpectedEffect.Kind.nothing), ("super+t", .newContent), ("super+Tab", .appSwitch),
    ("Page_Down", .scroll), ("a", .textEntry), ("Return", .newContent), ("super+v", .textEntry),
  ])
  func keysToo(_ chord: String, _ kind: ExpectedEffect.Kind) {
    #expect(EffectPrediction.effect(of: .key(chord: chord, count: 1), target: nil).kind == kind)
  }
}

/// The outer class, in real time but with generous limits.
struct EvidenceWatcherTests {
  @Test func waitersAreAnsweredWithoutNewFrames() async {
    let watcher = EvidenceWatcher()
    watcher.ingest(SyntheticFrame.make(sequence: 1, draw: Stage.document))
    let start = MonotonicTime.now()
    let token = watcher.expect(ExpectedEffect(kind: .nearTarget, target: button), from: start)
    watcher.ingest(
      SyntheticFrame.make(sequence: 2) {
        Stage.document($0); Stage.box($0, button, 0.3)
      })
    async let verdict = watcher.verdict(for: token, timeout: .seconds(5))
    async let settled = watcher.waitUntilSettled(since: start, timeout: .seconds(5))
    #expect(await verdict.isAsExpected)
    guard case .settled = await settled else {
      Issue.record("never settled")
      return
    }
    #expect(await watcher.verdict(for: token, timeout: .seconds(5)) == .noVisibleChange)
    #expect(watcher.status.isSettled)
  }

  @Test func cancellingEndsTheWait() async {
    let watcher = EvidenceWatcher()
    let token = watcher.expect(ExpectedEffect(kind: .nearTarget), from: .now())
    let task = Task { await watcher.verdict(for: token, timeout: .seconds(60)) }
    try? await Task.sleep(for: .milliseconds(30))
    task.cancel()
    #expect(await task.value == .noVisibleChange)
  }

  @Test func keyframesTellTheStoryWithoutTheNewestFrame() async throws {
    let watcher = EvidenceWatcher()
    watcher.ingest(SyntheticFrame.make(sequence: 1, draw: Stage.document))
    let start = MonotonicTime.now()
    for step in 2...7 {
      try await Task.sleep(for: .milliseconds(60))
      watcher.ingest(
        SyntheticFrame.make(sequence: UInt64(step)) { context in
          Stage.lines(context, offset: 0, seed: step * 13)
        })
    }
    let keyframes = watcher.keyframes(since: start, limit: 3)
    #expect(keyframes.count == 3)
    #expect(keyframes.map(\.frame.sequence) == keyframes.map(\.frame.sequence).sorted())
    #expect(
      keyframes.allSatisfy { $0.frame.sequence != 7 && $0.frame.geometry.imageSize.width <= 640 })
    #expect(watcher.keyframes(since: .now(), limit: 3).isEmpty)
  }

  @Test func aFrameCostsLittle() throws {
    let watcher = EvidenceWatcher()
    let native = PixelSize(width: 3024, height: 1964)
    let frames = (0..<2).map { index in
      SyntheticFrame.make(sequence: UInt64(index + 1), pixelSize: native) {
        Stage.lines($0, offset: Double(index) * 9)
      }
    }
    var times: [Double] = []
    for round in 0..<60 {
      var frame = frames[round % 2]
      frame.capturedAt = .now()
      frame.sequence = UInt64(round + 1)
      let start = MonotonicTime.now()
      watcher.ingest(frame)
      times.append(MonotonicTime.now().milliseconds(since: start))
    }
    times.sort()
    print("Watcher frame cost: median \(times[30]) ms, p90 \(times[54]) ms")
    // The quickest quarter: other tests run at the same time, and only slow this one down.
    #expect(times[15] < 8)
  }
}
