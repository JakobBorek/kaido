import Foundation

public struct AnnotationID: Sendable, Hashable, Codable, RawRepresentable,
  ExpressibleByStringLiteral, CustomStringConvertible
{
  public var rawValue: String
  public init(rawValue: String) { self.rawValue = rawValue }
  public init(stringLiteral value: String) { rawValue = value }
  public static func unique() -> AnnotationID { AnnotationID(rawValue: "a-\(UUID().uuidString)") }
  public var description: String { rawValue }
}

public enum AnnotationKind: String, Sendable, Hashable, Codable, CaseIterable {
  case circle, rect, arrow, stroke, underline, highlight, badge, text, note
  /// Handwriting straight on the page, like somebody filled it in with a pencil.
  case pencil
  /// Any closed outline, with an optional fill. Several of them in a group make an object.
  case shape
  /// An object in space. It has its own tool, `show_3d`.
  case model
  /// A free drawing. It has its own tool, `draw`.
  case picture

  /// The kinds `annotate` draws.
  public static let drawn = allCases.filter { $0 != .model && $0 != .picture }
}

/// A mark as the model described it, in image pixels. `color` and `background` are the model's
/// words, not yet parsed.
public struct AnnotationShape: Sendable, Hashable {
  public var id: AnnotationID?
  public var kind: AnnotationKind
  public var points: [ImagePoint]?
  public var rect: ImageRect?
  public var from: ImagePoint?
  public var to: ImagePoint?
  public var text: String?
  public var color: String?
  public var background: String?
  /// Marks with the same group name are one object and change together.
  public var group: String?
  /// Rounds a shape through its points. Without it, the points are corners.
  public var isSmooth = false

  public init(
    id: AnnotationID? = nil, kind: AnnotationKind, points: [ImagePoint]? = nil,
    rect: ImageRect? = nil, from: ImagePoint? = nil, to: ImagePoint? = nil, text: String? = nil,
    color: String? = nil, background: String? = nil
  ) {
    self.id = id
    self.kind = kind
    self.points = points
    self.rect = rect
    self.from = from
    self.to = to
    self.text = text
    self.color = color
    self.background = background
  }

  /// Where a badge, text or note goes: `from`, else the first point, else the rectangle's corner.
  public var anchor: ImagePoint? {
    from ?? points?.first ?? rect.map { ImagePoint(x: $0.x0, y: $0.y0) }
  }

  /// What's missing to draw it, phrased for the model. Nil when it's complete.
  public var problem: String? {
    switch kind {
    case .circle, .rect, .underline, .highlight:
      rect == nil ? "needs rect for a \(kind.rawValue)" : nil
    case .arrow: from == nil || to == nil ? "needs from and to for an arrow" : nil
    case .shape: (points?.count ?? 0) < 3 ? "needs at least three points for a shape" : nil
    case .model: "can't draw 3D objects, use show_3d for them"
    case .picture: "can't take pictures, use draw for them"
    case .stroke: (points?.count ?? 0) < 2 ? "needs at least two points for a stroke" : nil
    case .badge, .text, .note, .pencil:
      anchor == nil || (text ?? "").isEmpty
        ? "needs from and text for a \(kind.rawValue)" : nil
    }
  }
}

public struct AnnotateRequest: Sendable, Hashable {
  public var shapes: [AnnotationShape]
  /// Clear earlier marks first.
  public var replace: Bool

  public init(shapes: [AnnotationShape], replace: Bool = false) {
    self.shapes = shapes
    self.replace = replace
  }
}

/// A mark's colour. Anything a person or model might say resolves here.
public struct AnnotationColor: Sendable, Hashable, Codable {
  public var rgba: RGBAColor

  public init(_ rgba: RGBAColor) { self.rgba = rgba }

  public static let markerRed = AnnotationColor(DesignTokens.Palette.markerRed)
  public static let highlighterYellow = AnnotationColor(DesignTokens.Palette.highlighterYellow)
  public static let inkWhite = AnnotationColor(DesignTokens.Palette.inkWhite)
  public static let skySignal = AnnotationColor(DesignTokens.Palette.skySignal)
  public static let graphite = AnnotationColor(RGBAColor(hex: 0x4B4C52))

  /// Accepts common colour words and `#RGB`, `#RRGGBB` or `#RRGGBBAA`.
  public init?(parsing text: String) {
    let text = text.trimmingCharacters(in: .whitespaces).lowercased()
    if text.hasPrefix("#") {
      guard let color = RGBAColor(hex: text) else { return nil }
      self.init(color)
      return
    }
    switch text {
    case "red", "marker red": self = .markerRed
    case "yellow", "highlighter yellow", "highlighter": self = .highlighterYellow
    case "white", "ink white", "ink": self = .inkWhite
    case "blue", "sky", "sky signal", "accent": self = .skySignal
    case "green": self.init(RGBAColor(hex: 0x34C759))
    case "orange": self.init(RGBAColor(hex: 0xFF9500))
    case "purple": self.init(RGBAColor(hex: 0xAF52DE))
    case "pink": self.init(RGBAColor(hex: 0xFF2D55))
    case "teal", "cyan", "turquoise": self.init(RGBAColor(hex: 0x30B0C7))
    case "black": self.init(RGBAColor(hex: 0x1C1C1E))
    case "gray", "grey": self.init(RGBAColor(hex: 0x8E8E93))
    case "brown": self.init(RGBAColor(hex: 0xA2845E))
    default: return nil
    }
  }
}

/// A mark ready to draw, in desktop coordinates.
public struct Annotation: Sendable, Hashable, Identifiable {
  public enum Geometry: Sendable, Hashable {
    case rect(ScreenRect)
    case line(from: ScreenPoint, to: ScreenPoint)
    case path([ScreenPoint])
    /// Top-left corner of text and notes, centre of a badge.
    case anchor(ScreenPoint)
  }

  public var id: AnnotationID
  public var kind: AnnotationKind
  public var geometry: Geometry
  public var text: String?
  public var color: AnnotationColor
  public var background: AnnotationColor?
  public var displayID: DisplayID
  public var taskID: TaskID?
  public var group: String?
  public var isSmooth = false
  public var transform = DrawingTransform.identity
  /// What a mark of the kind `model` shows.
  public var model: SpatialModel?
  /// The SVG of a mark of the kind `picture`.
  public var picture: String?

  public init(
    id: AnnotationID = .unique(), kind: AnnotationKind, geometry: Geometry, text: String? = nil,
    color: AnnotationColor = .markerRed, background: AnnotationColor? = nil,
    displayID: DisplayID, taskID: TaskID? = nil
  ) {
    self.id = id
    self.kind = kind
    self.geometry = geometry
    self.text = text
    self.color = color
    self.background = background
    self.displayID = displayID
    self.taskID = taskID
  }

  /// Resolves a model's shape. Nil when it lacks what its kind needs (`shape.problem` says what).
  /// `defaultColor` is what the user asked for in words, else marker red.
  public init?(
    _ shape: AnnotationShape, geometry frame: FrameGeometry, taskID: TaskID? = nil,
    defaultColor: AnnotationColor = .markerRed
  ) {
    guard shape.problem == nil else { return nil }
    switch shape.kind {
    case .circle, .rect, .underline, .highlight:
      guard let rect = shape.rect else { return nil }
      geometry = .rect(frame.screenRect(for: rect))
    case .arrow:
      guard let from = shape.from, let to = shape.to else { return nil }
      geometry = .line(from: frame.screenPoint(for: from), to: frame.screenPoint(for: to))
    case .stroke, .shape:
      geometry = .path((shape.points ?? []).map { frame.screenPoint(for: $0) })
    case .model, .picture: return nil
    case .badge, .text, .note, .pencil:
      if shape.kind == .pencil, let rect = shape.rect {
        // As high as the print it continues, and on the same line.
        geometry = .rect(frame.screenRect(for: rect))
      } else {
        guard let anchor = shape.anchor else { return nil }
        geometry = .anchor(frame.screenPoint(for: anchor))
      }
    }
    id = shape.id ?? .unique()
    kind = shape.kind
    text = shape.text
    color =
      shape.color.flatMap { AnnotationColor(parsing: $0) }
      // A highlighter is yellow unless someone asks for another colour.
      ?? (shape.kind == .highlight && defaultColor == .markerRed
        ? .highlighterYellow : shape.kind == .pencil ? .graphite : defaultColor)
    background = shape.background.flatMap { AnnotationColor(parsing: $0) }
    displayID = frame.displayID
    self.taskID = taskID
    group = shape.group
    isSmooth = shape.isSmooth
  }

  /// Where it is now, with everything that has moved, turned or resized it.
  public var bounds: ScreenRect { transform.bounds(of: geometryBounds) }

  /// Bounds of the geometry alone. Drawn strokes and text extend past it.
  public var geometryBounds: ScreenRect {
    switch geometry {
    case .rect(let rect): rect
    case .line(let from, let to):
      ScreenRect(
        x: min(from.x, to.x), y: min(from.y, to.y), width: abs(from.x - to.x),
        height: abs(from.y - to.y))
    case .path(let points):
      ScreenRect(
        x: points.map(\.x).min() ?? 0, y: points.map(\.y).min() ?? 0,
        width: (points.map(\.x).max() ?? 0) - (points.map(\.x).min() ?? 0),
        height: (points.map(\.y).max() ?? 0) - (points.map(\.y).min() ?? 0))
    case .anchor(let point): ScreenRect(x: point.x, y: point.y, width: 0, height: 0)
    }
  }
}
