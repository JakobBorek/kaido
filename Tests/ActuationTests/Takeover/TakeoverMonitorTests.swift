import CoreGraphics
import Foundation
import Synchronization
import Testing
import WingsuitCore

@testable import Actuation

/// Feeds events straight into the monitor. Nothing is posted, so no permission is needed.
struct TakeoverMonitorTests {
  private func mouse(_ type: CGEventType, x: Double = 100, dx: Int64 = 20) throws -> CGEvent {
    let event = try #require(
      CGEvent(
        mouseEventSource: nil, mouseType: type, mouseCursorPosition: CGPoint(x: x, y: 50),
        mouseButton: .left))
    event.setIntegerValueField(.mouseEventDeltaX, value: dx)
    event.setIntegerValueField(.eventSourceUnixProcessID, value: 0)
    return event
  }

  private func key(_ code: UInt16) throws -> CGEvent {
    let event = try #require(CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true))
    event.setIntegerValueField(.eventSourceUnixProcessID, value: 0)
    return event
  }

  @Test func theHandlerRunsAtOnceOnTheSameThread() throws {
    let monitor = TakeoverMonitor()
    let seen = Mutex<[(UserInput, Thread)]>([])
    monitor.onTakeover { input in seen.withLock { $0.append((input, Thread.current)) } }
    monitor.handle(.mouseMoved, try mouse(.mouseMoved))
    #expect(seen.withLock { $0.isEmpty }, "moving the pointer stops nothing")
    monitor.handle(.leftMouseDown, try mouse(.leftMouseDown))
    let first = try #require(seen.withLock { $0 }.first)
    #expect(
      first.0.kind == .mouseDown(.left, clicks: 1) && first.0.location == ScreenPoint(x: 100, y: 50)
    )
    #expect(first.1 === Thread.current)
  }

  @Test func whatIsMeantForTheAppStopsNothing() throws {
    let monitor = TakeoverMonitor()
    let count = Mutex(0)
    monitor.onTakeover { _ in count.withLock { $0 += 1 } }
    monitor.setOwnInput { _, _ in true }
    monitor.handle(.leftMouseDown, try mouse(.leftMouseDown))
    monitor.handle(.leftMouseDragged, try mouse(.leftMouseDragged))
    monitor.handle(.keyDown, try key(126))
    #expect(count.withLock { $0 } == 0, "a click on the bar, dragging it, its shortcut")
    monitor.clickedElsewhere(try mouse(.leftMouseDown))
    #expect(count.withLock { $0 } == 1, "through a transparent part, to another app")
    monitor.clickedElsewhere(try mouse(.leftMouseDown))
    #expect(count.withLock { $0 } == 1, "a click that already counted")
  }

  @Test func taggedEventsAreIgnored() throws {
    let monitor = TakeoverMonitor()
    let count = Mutex(0)
    monitor.onTakeover { _ in count.withLock { $0 += 1 } }
    let tagged = try mouse(.leftMouseDown)
    tagged.setIntegerValueField(.eventSourceUserData, value: SyntheticEvent.tag)
    monitor.handle(.leftMouseDown, tagged)
    #expect(count.withLock { $0 } == 0)
    // The tag got lost, but the event came from this process.
    let own = try mouse(.leftMouseDown)
    own.setIntegerValueField(.eventSourceUnixProcessID, value: Int64(getpid()))
    monitor.handle(.leftMouseDown, own)
    #expect(count.withLock { $0 } == 0)
    monitor.handle(.leftMouseDown, try mouse(.leftMouseDown))
    #expect(count.withLock { $0 } == 1)
  }

  @Test func inputsReachListenersWithTheirCharacters() async throws {
    let monitor = TakeoverMonitor()
    var inputs = monitor.inputs().makeAsyncIterator()
    let event = try key(0)
    let letter: [UniChar] = Array("ф".utf16)
    event.keyboardSetUnicodeString(stringLength: letter.count, unicodeString: letter)
    monitor.handle(.keyDown, event)
    let input = try #require(await inputs.next())
    guard case .keyDown(let code, let characters, false) = input.kind else {
      Issue.record("unexpected \(input)")
      return
    }
    // Nil while something on this Mac has secure input on.
    #expect(code == 0 && (characters == "ф" || characters == nil))
  }

  @Test func stopSignalsArrive() async throws {
    let monitor = TakeoverMonitor()
    var signals = monitor.stopSignals().makeAsyncIterator()
    monitor.handle(.keyDown, try key(53))
    monitor.handle(.keyDown, try key(53))
    #expect(await signals.next() == .escapeTwice)
    monitor.hardKill()
    #expect(await signals.next() == .hardKill)
  }

  @Test func modifiersKnowPressFromRelease() throws {
    let press = try key(55)
    press.flags = .maskCommand
    let pressed = ObservedEvent(.flagsChanged, press, previousModifiers: [])
    #expect(pressed?.kind == .modifiersChanged(isPress: true))
    let release = try key(55)
    release.flags = []
    let released = ObservedEvent(.flagsChanged, release, previousModifiers: .command)
    #expect(released?.kind == .modifiersChanged(isPress: false))
  }

  @Test func timestampsReadAsNanosecondsOrTicks() throws {
    let now = MonotonicTime.now()
    let event = try key(0)
    event.timestamp = CGEventTimestamp(now.nanoseconds)
    #expect(abs(MonotonicTime(of: event).milliseconds(since: now)) < 1)
    event.timestamp = CGEventTimestamp(mach_absolute_time())
    #expect(abs(MonotonicTime(of: event).milliseconds(since: .now())) < 50)
    event.timestamp = 0
    #expect(abs(MonotonicTime(of: event).milliseconds(since: .now())) < 50)
  }

  @Test func handlingIsFarBelowOneFrame() throws {
    let monitor = TakeoverMonitor()
    let last = Mutex(MonotonicTime.now())
    monitor.onTakeover { _ in last.withLock { $0 = .now() } }
    let event = try mouse(.mouseMoved)
    let ours = try mouse(.leftMouseDown)
    ours.setIntegerValueField(.eventSourceUserData, value: SyntheticEvent.tag)
    var times: [Double] = []
    for _ in 0..<500 {
      monitor.handle(.leftMouseDown, ours)
      let before = MonotonicTime.now()
      monitor.handle(.mouseMoved, event)
      times.append(last.withLock { $0 }.milliseconds(since: before))
    }
    let median = times.sorted()[times.count / 2]
    #expect(median < 2)
  }

  /// Needs permission, so it only checks that the answer is honest either way.
  @Test func startingReportsAMissingPermission() async {
    let monitor = TakeoverMonitor()
    do {
      try await monitor.start()
      await monitor.stop()
    } catch {
      #expect(error as? ActuationError == .notPermitted)
    }
    #expect(monitor.idleTime >= .zero)
  }
}
