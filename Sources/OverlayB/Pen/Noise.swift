import CoreGraphics
import WingsuitCore
import simd

typealias Vector = SIMD2<Double>

/// Repeatable chance. Every mark gets its own, from its ID, so it never changes between redraws.
struct Dice: RandomNumberGenerator {
  private var state: (UInt64, UInt64)

  init(_ id: AnnotationID, salt: String = "") {
    var a: UInt64 = 0x6A09_E667_F3BC_C908
    var b: UInt64 = 0xBB67_AE85_84CA_A73B
    for byte in (id.rawValue + "\u{1F}" + salt).utf8 {
      a = (a ^ UInt64(byte)) &* 0xFF51_AFD7_ED55_8CCD
      b = (b &+ a) &* 0xC4CE_B9FE_1A85_EC53
      a ^= b >> 29
    }
    state = (a | 1, b)
  }

  /// xoroshiro128+
  mutating func next() -> UInt64 {
    let (s0, s1) = (state.0, state.1 ^ state.0)
    let result = state.0 &+ state.1
    state = ((s0 << 24 | s0 >> 40) ^ s1 ^ (s1 << 16), s1 << 37 | s1 >> 27)
    return result
  }

  mutating func roll(_ range: ClosedRange<Double>) -> Double { .random(in: range, using: &self) }
  mutating func give(_ amount: Double) -> Double { roll(-amount...amount) }
  mutating func side() -> Double { Bool.random(using: &self) ? 1 : -1 }
}

/// Smooth value noise: a muscle's tremor, not static.
struct Tremor {
  private let values: [Double]

  init(_ dice: inout Dice) { values = (0..<64).map { _ in dice.give(1) } }

  /// Between -1 and 1. One unit of `x` is about one wave.
  func callAsFunction(_ x: Double) -> Double {
    let floor = x.rounded(.down)
    let t = x - floor
    let index = Int(floor) & 63
    let ease = t * t * t * (t * (t * 6 - 15) + 10)
    return values[index] + (values[(index + 1) & 63] - values[index]) * ease
  }
}

extension Vector {
  init(_ point: CGPoint) { self.init(point.x, point.y) }
  var point: CGPoint { CGPoint(x: x, y: y) }
  var length: Double { simd_length(self) }
  var direction: Vector { length > 1e-9 ? self / length : Vector(1, 0) }
  /// A quarter turn to the right on a screen where y grows downwards.
  var across: Vector { Vector(-y, x) }
  func turned(by angle: Double) -> Vector {
    let (s, c) = (sin(angle), cos(angle))
    return Vector(x * c - y * s, x * s + y * c)
  }
}
