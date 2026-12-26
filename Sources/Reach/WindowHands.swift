import AppKit
import ApplicationServices
import WingsuitCore

/// Moves, raises and closes windows by telling them to. One queue for all of it: an app that hangs would block whoever asks.
final class WindowHands: Sendable {
  private let queue = DispatchQueue(label: "dev.wingsuit.windows", qos: .userInitiated)

  /// The part of a screen a window may have, with y going down as in the rest of the app.
  struct Room: Sendable, Hashable {
    var frame: CGRect
  }

  @MainActor
  static func rooms() -> [Room] {
    guard let main = NSScreen.screens.first else { return [] }
    return NSScreen.screens.map { screen in
      let free = screen.visibleFrame
      return Room(
        frame: CGRect(
          x: free.minX, y: main.frame.height - free.maxY, width: free.width, height: free.height))
    }
  }

  func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { continuation in
      queue.async { continuation.resume(with: Result { try work() }) }
    }
  }

  // MARK: Where a window goes

  static func frame(_ place: WindowPlace, in room: CGRect, now: CGRect) -> CGRect? {
    func part(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> CGRect {
      CGRect(
        x: room.minX + room.width * x, y: room.minY + room.height * y, width: room.width * width,
        height: room.height * height
      ).integral
    }
    return switch place {
    case .left: part(0, 0, 0.5, 1)
    case .right: part(0.5, 0, 0.5, 1)
    case .top: part(0, 0, 1, 0.5)
    case .bottom: part(0, 0.5, 1, 0.5)
    case .full: room
    case .topLeft: part(0, 0, 0.5, 0.5)
    case .topRight: part(0.5, 0, 0.5, 0.5)
    case .bottomLeft: part(0, 0.5, 0.5, 0.5)
    case .bottomRight: part(0.5, 0.5, 0.5, 0.5)
    case .leftThird: part(0, 0, 1 / 3, 1)
    case .middleThird: part(1 / 3, 0, 1 / 3, 1)
    case .rightThird: part(2 / 3, 0, 1 / 3, 1)
    case .center:
      CGRect(
        x: room.midX - min(now.width, room.width) / 2,
        y: room.midY - min(now.height, room.height) / 2,
        width: min(now.width, room.width), height: min(now.height, room.height)
      ).integral
    case .nextDisplay, .minimize, .restore, .fullscreen, .close: nil
    }
  }

  /// The same place on another screen: a window on the left half stays on the left half.
  static func moved(_ now: CGRect, from old: CGRect, to new: CGRect) -> CGRect {
    let (width, height) = (
      min(new.width, now.width / old.width * new.width),
      min(new.height, now.height / old.height * new.height)
    )
    let x = new.minX + (now.minX - old.minX) / old.width * new.width
    let y = new.minY + (now.minY - old.minY) / old.height * new.height
    return CGRect(
      x: min(max(new.minX, x), new.maxX - width), y: min(max(new.minY, y), new.maxY - height),
      width: width, height: height
    ).integral
  }

  func put(_ place: WindowPlace, pid: pid_t, rooms: [Room]) async throws {
    try await run {
      let app = Self.app(pid)
      if place == .restore {
        let away = Self.elements(app, kAXWindowsAttribute).filter {
          Self.copy($0, kAXMinimizedAttribute) as? Bool == true
        }
        guard !away.isEmpty else {
          throw DirectMoveError.failed("None of its windows is minimized.")
        }
        for window in away {
          AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        return
      }
      guard let window = Self.front(app) else {
        throw DirectMoveError.failed("It has no window on this desktop.")
      }
      switch place {
      case .minimize:
        try Self.set(window, kAXMinimizedAttribute, kCFBooleanTrue)
      case .fullscreen:
        let isFull = Self.copy(window, "AXFullScreen") as? Bool == true
        try Self.set(window, "AXFullScreen", isFull ? kCFBooleanFalse : kCFBooleanTrue)
      case .close:
        guard let button = Self.element(window, kAXCloseButtonAttribute),
          AXUIElementPerformAction(button, kAXPressAction as CFString) != .invalidUIElement
        else { throw DirectMoveError.failed("This window can't be closed.") }
      default:
        guard let now = Self.frame(of: window), !rooms.isEmpty else {
          throw DirectMoveError.failed("This window can't be moved.")
        }
        let middle = CGPoint(x: now.midX, y: now.midY)
        let index = rooms.firstIndex { $0.frame.contains(middle) } ?? 0
        let target: CGRect
        if place == .nextDisplay {
          guard rooms.count > 1 else { throw DirectMoveError.failed("There's only one display.") }
          target = Self.moved(
            now, from: rooms[index].frame, to: rooms[(index + 1) % rooms.count].frame)
        } else {
          guard let frame = Self.frame(place, in: rooms[index].frame, now: now) else { return }
          target = frame
        }
        if Self.copy(window, "AXFullScreen") as? Bool == true {
          throw DirectMoveError.failed("It's in full screen. Leave that first.")
        }
        try Self.move(window, to: target)
      }
    }
  }

  /// Brings one window of an app to the front, also a minimized one.
  func raise(title: String, pid: pid_t) async throws {
    try await run {
      let windows = Self.elements(Self.app(pid), kAXWindowsAttribute)
      guard
        let window = windows.first(where: { Self.copy($0, kAXTitleAttribute) as? String == title })
          ?? (windows.count == 1 ? windows.first : nil)
      else { return }
      if Self.copy(window, kAXMinimizedAttribute) as? Bool == true {
        AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
      }
      AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
      AXUIElementPerformAction(window, kAXRaiseAction as CFString)
    }
  }

  // MARK: The accessibility API

  private static func app(_ pid: pid_t) -> AXUIElement {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 1.5)
    return app
  }

  private static func front(_ app: AXUIElement) -> AXUIElement? {
    element(app, kAXFocusedWindowAttribute) ?? element(app, kAXMainWindowAttribute)
      ?? elements(app, kAXWindowsAttribute).first {
        copy($0, kAXMinimizedAttribute) as? Bool != true
      }
  }

  private static func copy(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
      return nil
    }
    return value
  }

  private static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
    guard let value = copy(element, attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else {
      return nil
    }
    return unsafeDowncast(value, to: AXUIElement.self)
  }

  private static func elements(_ element: AXUIElement, _ attribute: String) -> [AXUIElement] {
    copy(element, attribute) as? [AXUIElement] ?? []
  }

  private static func set(_ element: AXUIElement, _ attribute: String, _ value: CFTypeRef) throws {
    guard AXUIElementSetAttributeValue(element, attribute as CFString, value) == .success else {
      throw DirectMoveError.failed("This window doesn't do that.")
    }
  }

  private static func frame(of window: AXUIElement) -> CGRect? {
    guard let position = copy(window, kAXPositionAttribute),
      let size = copy(window, kAXSizeAttribute),
      CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID()
    else { return nil }
    var (point, extent) = (CGPoint.zero, CGSize.zero)
    guard AXValueGetValue(unsafeDowncast(position, to: AXValue.self), .cgPoint, &point),
      AXValueGetValue(unsafeDowncast(size, to: AXValue.self), .cgSize, &extent)
    else { return nil }
    return CGRect(origin: point, size: extent)
  }

  /// Size, place, and size again: at its old place a window may not have the room for the new size.
  private static func move(_ window: AXUIElement, to frame: CGRect) throws {
    var (point, extent) = (frame.origin, frame.size)
    guard let position = AXValueCreate(.cgPoint, &point), let size = AXValueCreate(.cgSize, &extent)
    else { return }
    AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, size)
    try set(window, kAXPositionAttribute, position)
    AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, size)
  }
}
