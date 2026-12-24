import CoreGraphics
import Testing
import WingsuitCore

@testable import Actuation

@Suite struct ClickTests {
  let target = ScreenPoint(x: 100, y: 200)

  @Test func aClickGoesToTheTargetAndGivesThePointerBack() async throws {
    let rig = Rig()
    let log = try await rig.log(.click(.left, count: 1, at: target, modifiers: []))
    #expect(log == "move@100,200 left+1@100,200 left-1@100,200 move@900,700")
    #expect(rig.sink.pointerLocation == Rig.home)
    #expect(rig.actuator.cursorLocation == target)
  }

  @Test func eachClickOfASeriesCountsUp() async throws {
    #expect(
      try await Rig().log(.click(.left, count: 2, at: target, modifiers: []))
        == """
        move@100,200 left+1@100,200 left-1@100,200 left+2@100,200 left-2@100,200 move@900,700
        """)
    let triple = try await Rig().run(.click(.left, count: 3, at: target, modifiers: []))
    #expect(triple.filter { $0.type == .leftMouseDown }.map(\.clicks) == [1, 2, 3])
    #expect(triple.filter { $0.type == .leftMouseUp }.map(\.clicks) == [1, 2, 3])
  }

  @Test func twoSeparateClicksAreNotADoubleClick() async throws {
    let rig = Rig()
    let click = InputAction.click(.left, count: 1, at: target, modifiers: [])
    let events = try await rig.run(click) + rig.run(click)
    #expect(events.filter { $0.type == .leftMouseDown }.map(\.clicks) == [1, 1])
  }

  @Test func otherButtons() async throws {
    #expect(
      try await Rig().log(.click(.right, count: 1, at: target, modifiers: []))
        == "move@100,200 right+1@100,200 right-1@100,200 move@900,700")
    let middle = try await Rig().run(.click(.middle, count: 1, at: target, modifiers: []))
    #expect(
      middle.map(\.description)
        == ["move@100,200", "middle+1@100,200", "middle-1@100,200", "move@900,700"])
    #expect(middle[1].button == 2)
  }

  @Test func modifiersArePressedAsRealKeysAroundTheClick() async throws {
    #expect(
      try await Rig().log(.click(.left, count: 1, at: target, modifiers: [.command, .shift]))
        == """
        move@100,200 56+ 55+ left+1@100,200[⇧⌘] left-1@100,200[⇧⌘] 55- 56- move@900,700
        """)
  }

  @Test func withoutAPositionItClicksAtTheAgentsCursor() async throws {
    let rig = Rig()
    try await rig.run(.click(.left, count: 1, at: target, modifiers: []))
    // The user's pointer went home, the agent's cursor didn't.
    #expect(
      try await rig.log(.click(.right, count: 1, at: nil, modifiers: []))
        == "move@100,200 right+1@100,200 right-1@100,200 move@900,700")
  }

  @Test func beforeTheAgentHasACursorItClicksAtThePointer() async throws {
    #expect(
      try await Rig().log(.click(.left, count: 1, at: nil, modifiers: []))
        == "left+1@900,700 left-1@900,700")
    let lost = Rig(pointer: nil)
    await #expect(throws: ActuationError.self) {
      try await lost.run(.click(.left, count: 1, at: nil, modifiers: []))
    }
    #expect(lost.sink.events.isEmpty)
  }

  @Test func aPointerThatIsAlreadyThereDoesNotMove() async throws {
    #expect(
      try await Rig(pointer: target).log(.click(.left, count: 1, at: target, modifiers: []))
        == "left+1@100,200 left-1@100,200")
  }

  @Test func displaysLeftOfAndAboveTheMainOneWork() async throws {
    let far = ScreenPoint(x: -1500.5, y: -300.25)
    let events = try await Rig().run(.click(.left, count: 1, at: far, modifiers: []))
    #expect(events[1].location == far)
  }

  @Test(arguments: [0, 4, -1]) func otherCountsAreRefused(_ count: Int) async throws {
    let rig = Rig()
    await #expect(throws: ActuationError.failed("a click count must be from 1 to 3")) {
      try await rig.run(.click(.left, count: count, at: target, modifiers: []))
    }
    #expect(rig.sink.events.isEmpty)
  }

  @Test(arguments: ActionSpeed.allCases) func restsFollowTheSpeed(_ speed: ActionSpeed) async throws
  {
    let rig = Rig()
    let start = rig.clock.now()
    let pacing = Pacing(speed)
    let receipt = try await rig.actuator.perform(
      .click(.left, count: 1, at: target, modifiers: []), speed: speed)
    let times = rig.sink.events.map(\.at)
    #expect(times[0] == start, "the first event goes out at once")
    #expect(times[1] - times[0] == pacing.settle)
    #expect(times[2] - times[1] == pacing.press)
    #expect(times[3] - times[2] == pacing.linger)
    #expect(receipt == ActuationReceipt(firstEventAt: times[0], lastEventAt: times[2]))
    #expect(rig.clock.now() - times[2] == max(speed.pauseAfterAction, pacing.linger))
  }

  @Test func fasterSpeedsAreFaster() {
    let all = [ActionSpeed.deliberate, .balanced, .fast].map { Pacing($0) }
    for (slower, faster) in zip(all, all.dropFirst()) {
      for rest: KeyPath<Pacing, Duration> in [
        \.settle, \.press, \.betweenClicks, \.betweenChords, \.modifierLead, \.linger, \.grab,
        \.drop, \.typing,
      ] {
        #expect(slower[keyPath: rest] > faster[keyPath: rest])
        #expect(faster[keyPath: rest] > .zero)
      }
    }
  }

  @Test func pressingAndReleasingByHand() async throws {
    let rig = Rig()
    try await rig.run(.click(.left, count: 1, at: target, modifiers: []))
    #expect(try await rig.log(.mouseDown) == "move@100,200 left+1@100,200")
    #expect(rig.sink.pointerLocation == target, "the pointer stays while the button is down")
    #expect(try await rig.log(.mouseUp) == "left-1@100,200 move@900,700")
  }

  @Test func pressingTwiceOrReleasingNothingPostsNothing() async throws {
    let rig = Rig()
    #expect(try await rig.log(.mouseUp) == "")
    try await rig.run(.mouseDown)
    #expect(try await rig.log(.mouseDown) == "")
    #expect(try await rig.log(.mouseUp) == "left-1@900,700")
    #expect(try await rig.log(.mouseUp) == "")
  }

  @Test func aClickEndsADragThatWasLeftOpen() async throws {
    let rig = Rig()
    try await rig.run(.mouseDown)
    #expect(
      try await rig.log(.click(.left, count: 1, at: target, modifiers: []))
        == "left-1@900,700 move@100,200 left+1@100,200 left-1@100,200 move@900,700")
  }

  @Test func everyEventIsTaggedAndHasAPrivateSource() async throws {
    let rig = Rig()
    for sample in Sample.all {
      for action in sample.setup + [sample.action] { try await rig.run(action, .balanced) }
    }
    #expect(rig.sink.events.allSatisfy { $0.tag == SyntheticEvent.tag })
    // 0 and 1 are the session's and the hardware's own states.
    #expect(rig.sink.events.allSatisfy { $0.sourceState != 0 && $0.sourceState != 1 })
    #expect(Set(rig.sink.events.map(\.sourceState)).count == 1)
    #expect(stillPressed(after: rig.sink.events).isEmpty)
  }

  @Test func flagsHoldNothingButModifiersAndWhatTheKeyHasByItself() throws {
    let factory = EventFactory()
    let source = CGEventSource(stateID: .privateState)
    for code: UInt16 in 0..<128 where ModifierKey(rawValue: code) == nil && code != 0x39 {
      // What CoreGraphics itself gives the key, without the bit it adds to every keyboard event.
      let native = try #require(
        CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true))
      let expected = CGEventFlags(rawValue: native.flags.rawValue & ~0x2000_0000)
      let made = try factory.event(
        for: .keyDown(KeyPress(code), isRepeat: false), holding: HeldInputs(), pointer: nil,
        keyboardType: nil)
      #expect(made.flags == expected, "key \(code)")
    }
  }
}

/// One of everything the actuator can do.
struct Sample: Sendable, CustomTestStringConvertible {
  var testDescription: String
  var setup: [InputAction] = []
  var action: InputAction

  static let all: [Sample] = [
    Sample(
      testDescription: "click",
      action: .click(.left, count: 1, at: ScreenPoint(x: 100, y: 200), modifiers: [])),
    Sample(
      testDescription: "triple click with modifiers",
      action: .click(
        .left, count: 3, at: ScreenPoint(x: 10, y: 20), modifiers: [.command, .shift, .option])),
    Sample(
      testDescription: "right click",
      action: .click(.right, count: 1, at: ScreenPoint(x: 300, y: 20), modifiers: .control)),
    Sample(
      testDescription: "drag with option",
      action: .drag(
        from: ScreenPoint(x: 50, y: 50), to: ScreenPoint(x: 450, y: 350), modifiers: .option)),
    Sample(testDescription: "move", action: .move(to: ScreenPoint(x: 5, y: 5))),
    Sample(testDescription: "press the button", action: .mouseDown),
    Sample(
      testDescription: "drag by hand",
      setup: [.move(to: ScreenPoint(x: 60, y: 60)), .mouseDown],
      action: .move(to: ScreenPoint(x: 400, y: 60))),
    Sample(testDescription: "release the button", setup: [.mouseDown], action: .mouseUp),
    Sample(
      testDescription: "scroll with control",
      action: .scroll(.down, amount: 5, at: ScreenPoint(x: 200, y: 200), modifiers: .control)),
    Sample(testDescription: "type", action: .type("Hello, WORLD\tünïcödé 👩‍🚀\nשלום")),
    Sample(testDescription: "shortcut", action: .key(chord: "super+shift+4", count: 3)),
    Sample(testDescription: "media key", action: .key(chord: "XF86AudioRaiseVolume", count: 2)),
    Sample(testDescription: "hold two keys", action: .holdKey(chord: "w+d", duration: .seconds(1))),
    Sample(
      testDescription: "hold modifiers",
      action: .holdKey(chord: "shift+alt", duration: .milliseconds(700))),
  ]
}
