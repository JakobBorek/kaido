import Testing

@testable import LocalProvider

@Test func moduleBuilds() {
  // Its worker replaces this file.
  #expect(Bool(true))
}
