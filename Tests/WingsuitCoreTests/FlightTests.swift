import Foundation
import Testing

@testable import WingsuitCore

/// "Let the rocket fly across the screen."
@Suite struct FlightTests {
  private let way = [
    ScreenPoint(x: 100, y: 700), ScreenPoint(x: 500, y: 200), ScreenPoint(x: 1200, y: 300),
  ]

  @Test func itStartsAndEndsWhereItShould() throws {
    let places = Flight(points: way, seconds: 3).places(60)
    let (first, last) = (try #require(places.first), try #require(places.last))
    #expect(places.count == 60)
    #expect(abs(first.center.x - 100) < 1 && abs(first.center.y - 700) < 1)
    #expect(abs(last.center.x - 1200) < 1 && abs(last.center.y - 300) < 1)
    #expect(places.allSatisfy { $0.degrees == 0 }, "without a front it stays upright")
    // Through the point in the middle, too.
    #expect(places.contains { hypot($0.center.x - 500, $0.center.y - 200) < 25 })
  }

  @Test func itNeverJumps() {
    for repeats in [false, true] {
      let places = Flight(points: way, seconds: 3, repeats: repeats, front: .up).places(120)
      let whole = zip(places, places.dropFirst()).map {
        hypot($1.center.x - $0.center.x, $1.center.y - $0.center.y)
      }
      let average = whole.reduce(0, +) / Double(whole.count)
      #expect(whole.max()! < average * 1.7)
      for (a, b) in zip(places, places.dropFirst()) { #expect(abs(b.degrees - a.degrees) < 25) }
    }
  }

  @Test func theNoseGoesFirst() throws {
    let right = [ScreenPoint(x: 0, y: 100), ScreenPoint(x: 900, y: 100)]
    // A rocket drawn upright turns by 90 degrees to fly to the right.
    let place = try #require(Flight(points: right, seconds: 2, front: .up).places(30).last)
    #expect(abs(place.degrees - 90) < 1)
    let flat = try #require(Flight(points: right, seconds: 2, front: .right).places(30).last)
    #expect(abs(flat.degrees) < 1)
  }

  @Test func oddWaysDoNotCrash() {
    #expect(Flight(points: [], seconds: 1).places(10).isEmpty)
    #expect(Flight(points: [way[0]], seconds: 1).places(10).count == 1)
    let same = Flight(points: [way[0], way[0]], seconds: 1, front: .up).places(10)
    #expect(same.allSatisfy { $0.center == way[0] && $0.degrees.isFinite })
  }
}
