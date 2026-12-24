import Testing
import WingsuitCore

@testable import Actuation

struct TakeoverLogicTests {
  private let start = MonotonicTime(nanoseconds: 1_000_000_000_000)

  private func at(_ milliseconds: Int) -> MonotonicTime { start + .milliseconds(milliseconds) }

  private func event(
    _ kind: ObservedEvent.Kind, _ milliseconds: Int, ours: Bool = false,
    modifiers: KeyModifiers = []
  ) -> ObservedEvent {
    ObservedEvent(kind: kind, modifiers: modifiers, isOurs: ours, at: at(milliseconds))
  }

  @Test(arguments: [
    ObservedEvent.Kind.mouseDown(.left, clicks: 1), .dragged(.left),
    .keyDown(keyCode: 0, isRepeat: false),
  ])
  func theFirstTouchTakesOver(_ kind: ObservedEvent.Kind) {
    var logic = TakeoverLogic()
    #expect(logic.handle(event(kind, 0)) == [.takeover, .activity])
  }

  @Test(arguments: [
    ObservedEvent.Kind.moved(distance: 1), .scrolled(dx: 0, dy: -8, isMomentum: true),
    .scrolled(dx: 0, dy: 0, isMomentum: false),
  ])
  func bumpsAndCoastingDont(_ kind: ObservedEvent.Kind) {
    var logic = TakeoverLogic()
    #expect(logic.handle(event(kind, 0)).isEmpty)
    #expect(logic.lastInputAt == nil)
  }

  @Test func ourOwnEventsNeverCount() {
    var logic = TakeoverLogic()
    for step in 0..<50 {
      #expect(logic.handle(event(.mouseDown(.left, clicks: 1), step, ours: true)).isEmpty)
      #expect(logic.handle(event(.keyDown(keyCode: 53, isRepeat: false), step, ours: true)).isEmpty)
    }
    #expect(logic.lastInputAt == nil)
  }

  /// "When I move my cursor once, it immediately stops the whole action."
  @Test(arguments: [
    ObservedEvent.Kind.moved(distance: 400), .scrolled(dx: 0, dy: -40, isMomentum: false),
    .modifiersChanged(isPress: true),
  ])
  func movingAndScrollingNeverStopAnything(_ kind: ObservedEvent.Kind) {
    var logic = TakeoverLogic()
    for step in 0..<100 {
      if step % 7 == 0 { _ = logic.handle(event(.keyUp(keyCode: 0), step * 20, ours: true)) }
      #expect(logic.handle(event(kind, step * 20 + 5)) == .activity)
    }
  }

  @Test func bumpsFarApartNeverAddUp() {
    var logic = TakeoverLogic()
    for step in 0..<20 {
      #expect(logic.handle(event(.moved(distance: 2), step * 1000)).isEmpty)
    }
  }

  @Test func aClickStopsItEvenWhileThePointerMoves() {
    var logic = TakeoverLogic()
    #expect(logic.handle(event(.mouseDown(.left, clicks: 1), 0)).contains(.takeover))
    for step in 1..<100 { _ = logic.handle(event(.moved(distance: 8), step * 10)) }
    #expect(!logic.handle(event(.moved(distance: 8), 1000)).contains(.takeover))
    #expect(logic.handle(event(.mouseDown(.left, clicks: 1), 1005)).contains(.takeover))
  }

  @Test func theNextClickCountsOnceTheAgentActsAgain() {
    var logic = TakeoverLogic()
    _ = logic.handle(event(.mouseDown(.left, clicks: 1), 0))
    #expect(!logic.handle(event(.mouseDown(.left, clicks: 2), 40)).contains(.takeover))
    _ = logic.handle(event(.mouseDown(.left, clicks: 1), 60, ours: true))
    #expect(logic.handle(event(.mouseDown(.left, clicks: 1), 80)).contains(.takeover))
  }

  @Test func heldKeysAreActivityButNoNewTakeover() {
    var logic = TakeoverLogic()
    _ = logic.handle(event(.keyDown(keyCode: 0, isRepeat: false), 0))
    let verdict = logic.handle(event(.keyDown(keyCode: 0, isRepeat: true), 500))
    #expect(verdict == .activity)
    #expect(logic.lastInputAt == at(500))
  }

  @Test func escapeTwiceWithinASecondStops() {
    var logic = TakeoverLogic()
    let escape = ObservedEvent.Kind.keyDown(keyCode: 53, isRepeat: false)
    #expect(!logic.handle(event(escape, 0)).contains(.escapeTwice))
    #expect(logic.handle(event(escape, 999)).contains(.escapeTwice))
    // A third press starts over.
    #expect(!logic.handle(event(escape, 1200)).contains(.escapeTwice))
    #expect(!logic.handle(event(escape, 2300)).contains(.escapeTwice))
  }

  @Test func otherKeysHeldKeysModifiersAndDraftsBreakTheDoubleEscape() {
    let escape = ObservedEvent.Kind.keyDown(keyCode: 53, isRepeat: false)
    var logic = TakeoverLogic()
    _ = logic.handle(event(escape, 0))
    _ = logic.handle(event(.keyDown(keyCode: 0, isRepeat: false), 100))
    #expect(!logic.handle(event(escape, 200)).contains(.escapeTwice))

    logic = TakeoverLogic()
    _ = logic.handle(event(escape, 0))
    #expect(!logic.handle(event(.keyDown(keyCode: 53, isRepeat: true), 100)).contains(.escapeTwice))

    logic = TakeoverLogic()
    _ = logic.handle(event(escape, 0, modifiers: .command))
    #expect(!logic.handle(event(escape, 100, modifiers: .command)).contains(.escapeTwice))

    logic = TakeoverLogic()
    logic.textFieldHasDraft = true
    _ = logic.handle(event(escape, 0))
    logic.textFieldHasDraft = false
    #expect(!logic.handle(event(escape, 100)).contains(.escapeTwice))
    #expect(logic.handle(event(escape, 200)).contains(.escapeTwice))
  }

  @Test func randomInputKeepsTheRules() {
    var generator = SystemRandomNumberGenerator()
    for _ in 0..<200 {
      var logic = TakeoverLogic()
      var time = 0
      for _ in 0..<100 {
        time += Int.random(in: 0...400, using: &generator)
        let ours = Bool.random(using: &generator)
        let kinds: [ObservedEvent.Kind] = [
          .moved(distance: .random(in: 0...6, using: &generator)), .mouseDown(.left, clicks: 1),
          .mouseUp(.left), .keyDown(keyCode: 53, isRepeat: false),
          .keyDown(keyCode: 1, isRepeat: Bool.random(using: &generator)),
        ]
        let verdict = logic.handle(
          event(kinds.randomElement() ?? .mouseUp(.left), time, ours: ours))
        #expect(!ours || verdict.isEmpty)
        #expect(!verdict.contains(.takeover) || verdict.contains(.activity))
      }
    }
  }
}
