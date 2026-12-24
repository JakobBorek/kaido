import Testing
import WingsuitCore
import WingsuitMocks
@testable import InstantLayer

@Test func previewHasNoInputOrQuitPath() async throws {
  let catalog = MockAppCatalog()
  let preview = InstantCommands(previewCatalog: catalog)
  let app = try #require(catalog.resolve("Safari"))
  for command: InstantCommand in [
    .quitApp(app), .press(chord: "Return"), .type("example"), .find("example"),
    .scroll(.down, pages: 1), .takeScreenshot, .newTab, .closeWindow,
  ] {
    await #expect(throws: ActuationError.self) { try await preview.execute(command) }
  }
  #expect(catalog.quitApps.value.isEmpty)
  try await preview.execute(.openApp(app))
  #expect(catalog.opened.value.count == 1)
}
