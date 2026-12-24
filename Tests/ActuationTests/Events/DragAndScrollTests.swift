import CoreGraphics
import Testing
import WingsuitCore

@testable import Actuation

@Suite struct DragTests {
  let start = ScreenPoint(x: 100, y: 100)
  let end = ScreenPoint(x: 700, y: 500)

  @Test func aDragPressesMovesAndReleases() async throws {
    let rig = Rig()
    let events = try await rig.run(.drag(from: start, to: end, modifiers: []))
    let log = events.map(\.description)
    #expect(log.prefix(2) == ["move@100,100", "left+1@100,100"])
    #expect(log.suffix(3) == ["drag@700,500", "left-1@700,500", "move@900,700"])
    #expect(log.dropFirst(2).dropLast(2).allSatisfy { $0.hasPrefix("drag@") })
    #expect(rig.actuator.cursorLocation == end)
    #expect(rig.sink.pointerLocation == Rig.home)
  }

  @Test(arguments: ActionSpeed.allCases) func thePathIsAStraightLineWithAHumanPace(
    _ speed: ActionSpeed
  ) async throws {
    let events = try await Rig().run(.drag(from: start, to: end, modifiers: []), speed)
    var points = events.filter { $0.type == .leftMouseDragged }.map(\.location)
    #expect(points.count >= 10)
    #expect(points.removeLast() == end, "one more update while the drag rests on its target")
    #expect(points.last == end)
    for point in points {
      // Distance from the line through both ends.
      let off = abs((point.x - 100) * 400 - (point.y - 100) * 600) / start.distance(to: end)
      #expect(off < 0.001)
    }
    let steps = zip([start] + points, points).map { $0.distance(to: $1) }
    let fastest = try #require(steps.max())
    #expect(steps[0] < fastest / 4, "starts slowly, so the app sees where the drag begins")
    #expect(steps[steps.count - 1] < fastest / 4, "and arrives slowly")
    let along = points.map { start.distance(to: $0) }
    #expect(zip(along, along.dropFirst()).allSatisfy { $0 < $1 }, "never goes back")
  }

  @Test(arguments: ActionSpeed.allCases) func dragTiming(_ speed: ActionSpeed) async throws {
    let pacing = Pacing(speed)
    let events = try await Rig().run(.drag(from: start, to: end, modifiers: []), speed)
    let press = try #require(events.first { $0.type == .leftMouseDown })
    let release = try #require(events.first { $0.type == .leftMouseUp })
    let moves = events.filter { $0.type == .leftMouseDragged }
    #expect(moves[0].at - press.at == pacing.grab)
    #expect(moves[1].at - moves[0].at == Pacing.frame)
    #expect(release.at - moves[moves.count - 2].at == pacing.drop)
    let moving = moves[moves.count - 2].at - moves[0].at
    #expect(moving <= pacing.drag.upperBound)
    #expect(moving >= pacing.drag.lowerBound - Pacing.frame * 2)
  }

  @Test func modifiersAreHeldUntilAfterTheRelease() async throws {
    let events = try await Rig().run(.drag(from: start, to: end, modifiers: .option))
    let log = events.map(\.description)
    #expect(log.prefix(3) == ["move@100,100", "58+", "left+1@100,100[⌥]"])
    #expect(log.suffix(3) == ["left-1@700,500[⌥]", "58-", "move@900,700"])
  }

  @Test func deltasAddUpToTheDistance() async throws {
    let events = try await Rig().run(.drag(from: start, to: end, modifiers: []))
    let moves = events.filter { $0.type == .leftMouseDragged }
    #expect(moves.map(\.dx).reduce(0, +) == 600)
    #expect(moves.map(\.dy).reduce(0, +) == 400)
  }

  @Test func aDragToTheSamePlaceIsAClick() async throws {
    #expect(
      try await Rig().log(.drag(from: start, to: start, modifiers: []))
        == "move@100,100 left+1@100,100 left-1@100,100 move@900,700")
  }

  @Test func aTinyDragHasNoMorePointsThanItNeeds() async throws {
    let near = ScreenPoint(x: 103, y: 100)
    let events = try await Rig().run(.drag(from: start, to: near, modifiers: []))
    #expect(events.filter { $0.type == .leftMouseDragged }.count <= 7)
  }

  @Test func draggingByHand() async throws {
    let rig = Rig()
    try await rig.run(.move(to: start))
    #expect(try await rig.log(.mouseDown) == "left+1@100,100")
    let first = try await rig.run(.move(to: end))
    #expect(first.allSatisfy { $0.type == .leftMouseDragged })
    #expect(first.count > 8)
    #expect(first.last?.location == end)
    let second = try await rig.run(.move(to: ScreenPoint(x: 700, y: 100)))
    #expect(second.allSatisfy { $0.location.x == 700 })
    #expect(try await rig.log(.mouseUp) == "left-1@700,100")
    #expect(rig.sink.pointerLocation == ScreenPoint(x: 700, y: 100), "a move moves for good")
  }

  @Test func aMoveMovesTheRealPointerForGood() async throws {
    let rig = Rig()
    let events = try await rig.run(.move(to: start))
    #expect(events.map(\.type) == [.mouseMoved, .mouseMoved])
    #expect(events[0].location.distance(to: start) <= 2.001, "enters close to the target")
    #expect(events[1].location == start)
    #expect(rig.sink.pointerLocation == start)
    #expect(rig.actuator.cursorLocation == start)
    // From now on a click goes back to the hovered spot, so the hover menu stays open.
    #expect(
      try await rig.log(.click(.left, count: 1, at: ScreenPoint(x: 120, y: 160), modifiers: []))
        == "move@120,160 left+1@120,160 left-1@120,160 move@100,100")
  }
}

@Suite struct ScrollTests {
  let point = ScreenPoint(x: 400, y: 300)

  /// Positive values show what's further up and further left, whatever "natural scrolling" says.
  @Test(arguments: [
    (ScrollDirection.up, 0, 300), (.down, 0, -300), (.left, 300, 0), (.right, -300, 0),
  ])
  func signAndAxis(_ direction: ScrollDirection, _ dx: Int64, _ dy: Int64) async throws {
    let events = try await Rig().run(.scroll(direction, amount: 5, at: point, modifiers: []))
    let scrolls = events.filter { $0.type == .scrollWheel }
    #expect(scrolls.map(\.dx).reduce(0, +) == dx)
    #expect(scrolls.map(\.dy).reduce(0, +) == dy)
    #expect(scrolls.allSatisfy { $0.location == point })
    #expect(events.first?.description == "move@400,300")
    #expect(events.last?.description == "move@900,700")
  }

  @Test(arguments: [1, 3, 10, 100], ActionSpeed.allCases)
  func scrollsSmoothlyAndExactly(_ amount: Int, _ speed: ActionSpeed) async throws {
    let events = try await Rig().run(
      .scroll(.down, amount: amount, at: point, modifiers: []), speed)
    let scrolls = events.filter { $0.type == .scrollWheel }
    #expect(scrolls.map(\.dy).reduce(0, +) == -Int64(amount * 60))
    #expect(scrolls.allSatisfy { $0.dy < 0 }, "never back, never empty")
    #expect(scrolls.count >= 4)
    let time = try #require(scrolls.last).at - scrolls[0].at
    #expect(time <= Pacing(speed).scroll.upperBound)
  }

  @Test func modifiersZoomInsteadOfScrolling() async throws {
    let events = try await Rig().run(.scroll(.up, amount: 2, at: point, modifiers: .control))
    #expect(events[1].description == "59+")
    let scrolls = events.filter { $0.type == .scrollWheel }
    #expect(scrolls.allSatisfy { $0.modifiers == .control })
    #expect(events.suffix(2).map(\.description) == ["59-", "move@900,700"])
  }

  @Test func nothingToScrollPostsNothing() async throws {
    #expect(try await Rig().log(.scroll(.down, amount: 0, at: point, modifiers: [])) == "")
    await #expect(throws: ActuationError.self) {
      try await Rig().run(.scroll(.down, amount: -3, at: point, modifiers: []))
    }
  }

  @Test func inTheMiddleOfADragThePointerStays() async throws {
    let rig = Rig()
    try await rig.run(.mouseDown)
    let events = try await rig.run(.scroll(.down, amount: 2, at: point, modifiers: []))
    #expect(events[0].description == "drag@400,300")
    #expect(events.dropFirst().allSatisfy { $0.type == .scrollWheel })
    #expect(rig.sink.pointerLocation == point)
  }
}
