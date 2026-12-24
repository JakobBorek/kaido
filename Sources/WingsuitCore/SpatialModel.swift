import Foundation

/// An object in space, as plain data: basic solids with a place, a size, a turn and a colour.
///
/// x counts to the right, y up and z towards the viewer, in units the model is free to choose. The
/// overlay fits the whole object into its square, however it's turned.
public struct SpatialModel: Sendable, Hashable {
  public enum Form: String, Sendable, Hashable, CaseIterable {
    case box, sphere, cylinder, cone, pyramid, capsule, ring, tube
    /// A flat outline pushed out to a solid.
    case outline
  }

  public enum Finish: String, Sendable, Hashable, CaseIterable {
    case matte, shiny, metal, glass
  }

  public struct Part: Sendable, Hashable {
    public var form: Form
    public var name: String?
    public var center: SIMD3<Double>
    /// Width, height and depth.
    public var size: SIMD3<Double>
    /// Around the x, y and z axis.
    public var degrees: SIMD3<Double>
    public var color: AnnotationColor
    public var finish: Finish
    /// Only for `outline`. Fitted into width and height.
    public var points: [SIMD2<Double>]

    public init(
      _ form: Form, name: String? = nil, at center: SIMD3<Double> = .zero,
      size: SIMD3<Double> = .one, degrees: SIMD3<Double> = .zero,
      color: AnnotationColor = .inkWhite, finish: Finish = .matte, points: [SIMD2<Double>] = []
    ) {
      self.form = form
      self.name = name
      self.center = center
      self.size = size
      self.degrees = degrees
      self.color = color
      self.finish = finish
      self.points = points
    }
  }

  public static let mostParts = 300

  public var parts: [Part]
  /// How far its front is turned to the right, in degrees.
  public var around: Double
  /// How far its top leans towards the viewer, in degrees.
  public var tilt: Double
  public var isSpinning: Bool

  public init(
    parts: [Part], around: Double = 30, tilt: Double = 20, isSpinning: Bool = false
  ) {
    self.parts = parts
    self.around = around
    self.tilt = tilt
    self.isSpinning = isSpinning
  }

  /// Names of parts, each once, in order.
  public var partNames: [String] {
    var names: [String] = []
    for part in parts { if let name = part.name, !names.contains(name) { names.append(name) } }
    return names
  }

  /// Repaints the parts with these names, or all of them.
  public mutating func paint(_ names: Set<String>?, _ color: AnnotationColor) {
    for index in parts.indices {
      if let names, !(parts[index].name.map(names.contains) ?? false) { continue }
      parts[index].color = color
    }
  }
}

/// Shows a 3D object, or rebuilds the one with this name where it is.
public struct SpatialRequest: Sendable, Hashable {
  public var name: String
  public var parts: [SpatialModel.Part]
  /// Pixels of the last picture. The middle of the screen without it.
  public var center: ImagePoint?
  /// Side of the square it fits into, in pixels of the last picture.
  public var size: Double?
  public var around: Double?
  public var tilt: Double?
  public var isSpinning: Bool

  public init(
    name: String, parts: [SpatialModel.Part], center: ImagePoint? = nil, size: Double? = nil,
    around: Double? = nil, tilt: Double? = nil, isSpinning: Bool = false
  ) {
    self.name = name
    self.parts = parts
    self.center = center
    self.size = size
    self.around = around
    self.tilt = tilt
    self.isSpinning = isSpinning
  }
}
