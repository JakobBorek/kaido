import Foundation
import Testing
import WingsuitCore

@Suite struct WritingStyleTests {
  @Test func theModelHearsAboutItOnlyWhenThereIsSomething() {
    var settings = WingsuitSettings()
    #expect(settings.standingInstructions.isEmpty)
    settings.writingStyle.summary = "Starts with hey."
    #expect(settings.standingInstructions.contains("Starts with hey."))
    settings.writingStyle.isOn = false
    #expect(settings.standingInstructions.isEmpty)
    settings.manner = "Like a friend."
    #expect(settings.standingInstructions.hasSuffix("Like a friend."))
  }

  @Test func onlyTheNewestTextsGoAlongAndOnlyTheirStart() throws {
    let long = String(repeating: "x", count: 5000)
    let style = WritingStyle(samples: ["first", "second", "third", long])
    let text = try #require(style.instructions)
    #expect(!text.contains("first") && text.contains("second"))
    #expect(text.count < 2500)
  }

  @Test func olderSettingsStillLoad() throws {
    let old = try JSONDecoder().decode(
      WingsuitSettings.self,
      from: Data(#"{"writingStyle": {"summary": "Short."}, "appearance": "x"}"#.utf8))
    #expect(old.writingStyle.summary == "Short." && old.writingStyle.isOn)
    #expect(old.appearance == .system && !old.isDeveloperMode)
  }
}
