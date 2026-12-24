import AppKit
import Testing
import WingsuitCore
@testable import FixtureKit

private let live = ProcessInfo.processInfo.environment["WINGSUIT_LIVE_TESTS"] == "1"

@Suite(.serialized, .enabled(if: live, "set WINGSUIT_LIVE_TESTS=1"))
@MainActor struct PracticeWindowTests {
  @Test func clickAndTypeOnlyInPractice() async throws {
    _ = NSApplication.shared
    let fixture = FixtureController()
    fixture.show()
    defer { fixture.close() }
    let input = FixtureActuator(fixture)
    try await Task.sleep(for: .milliseconds(200))
    let point = try #require(fixture.frame(of: "count")?.center)
    _ = try await input.perform(.click(.left, count: 1, at: point, modifiers: []), speed: .fast)
    try await Task.sleep(for: .milliseconds(100))
    #expect(fixture.state.counts["count"] == 1)
    let field = try #require(fixture.frame(of: "text")?.center)
    _ = try await input.perform(.click(.left, count: 1, at: field, modifiers: []), speed: .fast)
    try await Task.sleep(for: .milliseconds(100))
    #expect(fixture.state.focused == "text")
    _ = try await input.perform(.type("Hello"), speed: .fast)
    try await Task.sleep(for: .milliseconds(100))
    #expect(fixture.state.text == "Hello")
    #expect(input.cursorLocation == field)
    await #expect(throws: ActuationError.self) {
      _ = try await input.perform(.move(to: .init(x: -9999, y: -9999)), speed: .fast)
    }
  }
}
