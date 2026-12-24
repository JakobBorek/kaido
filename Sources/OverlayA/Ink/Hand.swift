import CoreGraphics
import Foundation
import WingsuitCore

/// The unsteadiness of a hand. Seeded by a mark's ID, so the same mark always comes out the same.
struct Hand {
  private var state: UInt64

  init(_ id: AnnotationID, part: UInt64 = 0) {
    // FNV-1a: Swift's own hash changes with every launch.
    var hash: UInt64 = 0xCBF2_9CE4_8422_2325
    for byte in id.rawValue.utf8 { hash = (hash ^ UInt64(byte)) &* 0x0100_0000_01B3 }
    state = hash ^ (part &* 0x9E37_79B9_7F4A_7C15)
  }

  /// SplitMix64.
  private mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var z = state
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return z ^ (z >> 31)
  }

  mutating func value(in range: ClosedRange<Double>) -> Double {
    let unit = Double(next() >> 11) / Double(1 << 53)
    return range.lowerBound + unit * (range.upperBound - range.lowerBound)
  }

  /// Up to `amount` in either direction.
  mutating func wobble(_ amount: Double) -> Double { value(in: -amount...amount) }

  mutating func coin() -> Double { next() & 1 == 0 ? -1 : 1 }

  /// A slow, smooth drift between about -1 and 1, for pressure and tremor.
  mutating func drift(wavelength: Double) -> (Double) -> Double {
    let phases = (value(in: 0...(2 * .pi)), value(in: 0...(2 * .pi)))
    let stretch = value(in: 0.85...1.2)
    return { distance in
      let turn = 2 * Double.pi * distance / (wavelength * stretch)
      return 0.65 * sin(turn + phases.0) + 0.35 * sin(turn * 2.3 + phases.1)
    }
  }
}

extension CGPoint {
  static func + (a: CGPoint, b: CGVector) -> CGPoint { CGPoint(x: a.x + b.dx, y: a.y + b.dy) }
  static func - (a: CGPoint, b: CGPoint) -> CGVector { CGVector(dx: a.x - b.x, dy: a.y - b.y) }
  func distance(to other: CGPoint) -> CGFloat { hypot(x - other.x, y - other.y) }
  func toward(_ other: CGPoint, _ amount: CGFloat) -> CGPoint {
    CGPoint(x: x + (other.x - x) * amount, y: y + (other.y - y) * amount)
  }
}

extension CGVector {
  static func * (v: CGVector, scale: CGFloat) -> CGVector {
    CGVector(dx: v.dx * scale, dy: v.dy * scale)
  }
  var length: CGFloat { hypot(dx, dy) }
  var unit: CGVector { length > 0 ? self * (1 / length) : CGVector(dx: 1, dy: 0) }
  /// A quarter turn.
  var normal: CGVector { CGVector(dx: -dy, dy: dx) }
}
