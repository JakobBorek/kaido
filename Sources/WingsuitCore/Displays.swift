import Foundation

/// The system's identifier for a display (`CGDirectDisplayID`).
public typealias DisplayID = UInt32

/// One connected display.
public struct DisplayInfo: Sendable, Hashable, Codable, Identifiable {
  public var id: DisplayID
  /// The number the model uses with `switch_display`. 0 is the main display; the rest are ordered
  /// left to right, then top to bottom.
  public var index: Int
  public var name: String
  /// The whole display in global points.
  public var frame: ScreenRect
  /// `frame` without the menu bar and Dock.
  public var visibleFrame: ScreenRect
  /// Pixels per point: 2 on Retina displays, 1 otherwise.
  public var scale: Double
  public var isMain: Bool
  public var refreshRate: Double

  public init(
    id: DisplayID, index: Int, name: String, frame: ScreenRect, visibleFrame: ScreenRect? = nil,
    scale: Double, isMain: Bool, refreshRate: Double = 60
  ) {
    self.id = id
    self.index = index
    self.name = name
    self.frame = frame
    self.visibleFrame = visibleFrame ?? frame
    self.scale = scale
    self.isMain = isMain
    self.refreshRate = refreshRate
  }

  /// The main display is 0. The rest go left to right, then top to bottom.
  public static func numbered(_ displays: [DisplayInfo]) -> [DisplayInfo] {
    displays.sorted {
      ($0.isMain ? 0 : 1, $0.frame.x, $0.frame.y) < ($1.isMain ? 0 : 1, $1.frame.x, $1.frame.y)
    }.enumerated().map { index, display in
      var display = display
      display.index = index
      return display
    }
  }

  /// The display's native resolution.
  public var pixelSize: PixelSize {
    PixelSize(
      width: Int((frame.width * scale).rounded()), height: Int((frame.height * scale).rounded()))
  }

  /// Geometry of a full-display image at `size`, or at native resolution when nil.
  public func geometry(imageSize size: PixelSize? = nil) -> FrameGeometry {
    FrameGeometry(displayID: id, region: frame, imageSize: size ?? pixelSize)
  }
}

/// Knows the connected displays. Implemented in `Perception`.
public protocol DisplayManaging: Sendable {
  /// Every connected display, ordered by `index`. Never empty while the Mac has a screen.
  func displays() -> [DisplayInfo]

  /// The display a new task should act on: the one holding most of the frontmost app's focused
  /// window, or the one under the pointer when that can't be read.
  func activeDisplay() async -> DisplayInfo?

  /// Sends the new list whenever a display is added, removed, moved or changes resolution.
  func changes() -> AsyncStream<[DisplayInfo]>
}

extension DisplayManaging {
  public func display(id: DisplayID) -> DisplayInfo? {
    displays().first { $0.id == id }
  }

  public func display(index: Int) -> DisplayInfo? {
    displays().first { $0.index == index }
  }

  public func display(containing point: ScreenPoint) -> DisplayInfo? {
    displays().first { $0.frame.contains(point) }
  }
}

/// An app on the Mac, running or not.
public struct AppInfo: Sendable, Hashable, Codable {
  public var bundleID: String?
  public var name: String
  /// The process ID, or nil when it isn't running.
  public var pid: Int32?

  public init(bundleID: String?, name: String, pid: Int32? = nil) {
    self.bundleID = bundleID
    self.name = name
    self.pid = pid
  }
}
