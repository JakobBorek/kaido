import AppKit
import WingsuitCore

/// A display as the bar sees it, in AppKit's coordinates (origin at the bottom left).
struct BarScreen: Equatable, Sendable {
  var id: DisplayID
  var frame: CGRect
  /// `frame` without the menu bar and the Dock.
  var visibleFrame: CGRect
  /// What the menu bar and the camera housing take at the top, even while the menu bar is hidden.
  /// The bar keeps clear of it, so it doesn't jump between normal and full-screen spaces.
  var topInset: CGFloat

  /// The top edge of the pill.
  var barTop: CGFloat {
    frame.maxY - max(topInset, frame.maxY - visibleFrame.maxY) - DesignTokens.Size.barMargin
  }
}

extension BarScreen {
  @MainActor init?(_ screen: NSScreen) {
    let key = NSDeviceDescriptionKey("NSScreenNumber")
    guard let number = screen.deviceDescription[key] as? NSNumber else { return nil }
    self.init(
      id: number.uint32Value, frame: screen.frame, visibleFrame: screen.visibleFrame,
      topInset: max(screen.safeAreaInsets.top, NSStatusBar.system.thickness))
  }

  /// For a display AppKit doesn't list.
  init(_ display: DisplayInfo, mainDisplayHeight: Double) {
    self.init(
      id: display.id, frame: display.frame.appKitRect(mainDisplayHeight: mainDisplayHeight),
      visibleFrame: display.visibleFrame.appKitRect(mainDisplayHeight: mainDisplayHeight),
      topInset: 0)
  }
}

/// One exact place for the bar.
struct BarPlace: Equatable {
  /// The middle of the icon.
  var icon: CGPoint
  /// Which way the rest has room: to both sides, or away from the edge of the display.
  var side: BarCorner
  /// Cards open upwards.
  var opensUp = false
}

/// Where the bar goes. Pure geometry.
enum BarPlacement {
  /// Half the round bar.
  private static let radius = DesignTokens.Size.barHeight / 2
  /// Let go this close to a corner or the top centre, the bar moves right into it.
  private static let pull = 26.0

  static func place(for corner: BarCorner, on screen: BarScreen) -> BarPlace {
    place(midX: midX(of: corner, on: screen), y: screen.barTop - radius, side: corner, on: screen)
  }

  private static func place(
    midX: CGFloat, y: CGFloat, side: BarCorner, opensUp: Bool = false, on screen: BarScreen
  ) -> BarPlace {
    let reach = width(on: screen) / 2 - radius
    let x =
      switch side {
      case .topLeft: midX - reach
      case .topCenter: midX
      case .topRight: midX + reach
      }
    return BarPlace(icon: CGPoint(x: x, y: y), side: side, opensUp: opensUp)
  }

  /// Anywhere on the display, but whole and clear of the menu bar and the Dock.
  static func place(at icon: CGPoint, on screen: BarScreen) -> BarPlace {
    let area = screen.visibleFrame
    let edge = radius + DesignTokens.Space.xs
    let top = screen.barTop + DesignTokens.Size.barMargin - edge
    let x = min(max(icon.x, area.minX + edge), max(area.minX + edge, area.maxX - edge))
    let y = min(max(icon.y, area.minY + edge), max(area.minY + edge, top))
    // Only for the buttons that come out on both sides of the icon.
    let half =
      radius + DesignTokens.Space.s + 2 * DesignTokens.Size.hitTarget + 2 * DesignTokens.Space.xs
    let side: BarCorner =
      if x - half >= area.minX, x + half <= area.maxX { .topCenter } else {
        x < area.midX ? .topLeft : .topRight
      }
    return BarPlace(icon: CGPoint(x: x, y: y), side: side, opensUp: y < area.midY)
  }

  static func place(for spot: BarSpot, on screen: BarScreen) -> BarPlace {
    place(
      at: CGPoint(
        x: screen.frame.minX + spot.x * screen.frame.width,
        y: screen.frame.maxY - spot.y * screen.frame.height), on: screen)
  }

  static func spot(of place: BarPlace, on screen: BarScreen) -> BarSpot {
    BarSpot(
      x: (place.icon.x - screen.frame.minX) / screen.frame.width,
      y: (screen.frame.maxY - place.icon.y) / screen.frame.height)
  }

  /// The corner that pulls in a bar let go here.
  static func corner(pulling place: BarPlace, on screen: BarScreen) -> BarCorner? {
    BarCorner.allCases.first {
      let home = Self.place(for: $0, on: screen).icon
      return hypot(home.x - place.icon.x, home.y - place.icon.y) < pull
    }
  }

  /// The middle of the space the field and the cards take: under the icon, and near the edge of the display only as far
  /// beside it as it has to be.
  static func midX(of place: BarPlace, on screen: BarScreen) -> CGFloat {
    let left = midX(of: .topLeft, on: screen)
    return min(max(place.icon.x, left), max(left, midX(of: .topRight, on: screen)))
  }

  /// How far the icon is beside the middle of that space. Nothing nearly everywhere.
  static func lean(of place: BarPlace, on screen: BarScreen) -> CGFloat {
    place.icon.x - midX(of: place, on: screen)
  }

  /// The panel with the bar at `place`. It always has the same size, so moving it is only moving it.
  /// What reaches past the display is transparent.
  static func panelFrame(for place: BarPlace, on screen: BarScreen) -> CGRect {
    let size = CGSize(
      width: width(on: screen) + 2 * BarMetrics.shadowRoom,
      height: screen.barTop + BarMetrics.shadowRoom - screen.visibleFrame.minY)
    let y =
      place.opensUp
      ? place.icon.y - radius - BarMetrics.shadowRoom
      : place.icon.y + radius + BarMetrics.shadowRoom - size.height
    return CGRect(
      origin: CGPoint(x: midX(of: place, on: screen) - size.width / 2, y: y), size: size
    ).integral
  }

  /// Where the icon is when the panel has this frame. The reverse of `panelFrame(for:on:)`.
  static func icon(in panel: CGRect, lean: CGFloat, opensUp: Bool) -> CGPoint {
    CGPoint(
      x: panel.midX + lean,
      y: opensUp
        ? panel.minY + BarMetrics.shadowRoom + radius : panel.maxY - BarMetrics.shadowRoom - radius)
  }

  /// What the bar covers. `height` includes the cards.
  static func occupied(_ place: BarPlace, on screen: BarScreen, height: CGFloat) -> CGRect {
    let width = width(on: screen)
    return CGRect(
      x: midX(of: place, on: screen) - width / 2,
      y: place.opensUp ? place.icon.y - radius : place.icon.y + radius - height, width: width,
      height: height)
  }

  /// The nearest place in the same row where the bar leaves `point` free. Nil when there's none, on a
  /// display hardly wider than the bar.
  static func place(
    clearing point: CGPoint, from place: BarPlace, on screen: BarScreen, height: CGFloat
  ) -> BarPlace? {
    let home = midX(of: place, on: screen)
    let margin = DesignTokens.Space.s
    return
      ([place]
      + BarCorner.allCases.map {
        Self.place(
          midX: midX(of: $0, on: screen), y: place.icon.y, side: $0, opensUp: place.opensUp,
          on: screen)
      })
      .filter {
        !occupied($0, on: screen, height: height).insetBy(dx: -margin, dy: -margin).contains(point)
      }
      .min { abs(midX(of: $0, on: screen) - home) < abs(midX(of: $1, on: screen) - home) }
  }

  /// Narrower than the design's 560 points only on a tiny display.
  static func width(on screen: BarScreen) -> CGFloat {
    min(DesignTokens.Size.barWidth, screen.visibleFrame.width - 2 * DesignTokens.Size.barMargin)
  }

  static func midX(of corner: BarCorner, on screen: BarScreen) -> CGFloat {
    let half = width(on: screen) / 2
    let margin = DesignTokens.Size.barMargin
    let left = screen.visibleFrame.minX + margin + half
    let right = screen.visibleFrame.maxX - margin - half
    switch corner {
    case .topLeft: return left
    // The middle of the display itself, even with the Dock on one side.
    case .topCenter: return min(max(screen.frame.midX, left), max(left, right))
    case .topRight: return right
    }
  }

  static func panelFrame(for corner: BarCorner, on screen: BarScreen) -> CGRect {
    panelFrame(for: place(for: corner, on: screen), on: screen)
  }
}

/// Follows the pointer while the bar is dragged.
struct BarDrag {
  private let grab: CGPoint
  private let start: CGPoint

  init(pointer: CGPoint, origin: CGPoint) {
    grab = pointer
    start = origin
  }

  /// The icon's new place.
  func move(to pointer: CGPoint) -> CGPoint {
    CGPoint(x: start.x + pointer.x - grab.x, y: start.y + pointer.y - grab.y)
  }
}
