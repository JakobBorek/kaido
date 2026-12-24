import AppKit
import Testing

@testable import WingsuitCore

@MainActor @Suite struct FrontWindowTests {
  @Test func opensInTheMiddleOfTheScreen() {
    let area = CGRect(x: 0, y: 60, width: 1512, height: 880)
    let place = NSWindow.origin(for: CGSize(width: 720, height: 520), in: area)
    #expect(place.x == 396)
    #expect(place.y > area.midY - 260 && place.y + 520 < area.maxY)
    // Bigger than the screen: the title bar stays in reach.
    let big = NSWindow.origin(for: CGSize(width: 2000, height: 1200), in: area)
    #expect(big.x == 0 && big.y + 1200 == area.maxY)
  }
}
