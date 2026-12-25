import Foundation
import Testing

@testable import WingsuitCore

@Suite struct SkillsTests {
  @Test(arguments: [
    (
      "Learn a new skill called Subway Surfers: swipe up when a train comes.", "Subway Surfers",
      "swipe up when a train comes."
    ),
    (
      "Hey Kaido, learn this new skill called Subway Surfers. When a train comes, swipe up. Then roll.",
      "Subway Surfers", "When a train comes, swipe up. Then roll."
    ),
    (
      "Learn this skill: Morning. Open Mail and the calendar.", "Morning",
      "Open Mail and the calendar."
    ),
    (
      "I want to teach you a new skill for weekly reports where you open Numbers", "weekly reports",
      "where you open Numbers"
    ),
    (
      "Remember this skill: Bread and Butter\nBuy bread.\nBuy butter.", "Bread and Butter",
      "Buy bread.\nBuy butter."
    ),
    (
      "new skill named Inbox Zero - archive what's older than a week", "Inbox Zero",
      "archive what's older than a week"
    ),
    (
      "Lerne einen neuen Skill namens Wochenbericht: Öffne Numbers.", "Wochenbericht",
      "Öffne Numbers."
    ),
  ])
  func aNameAndAText(_ said: String, _ name: String, _ text: String) {
    #expect(SkillRequest(said) == .learn(name: name, text: text))
  }

  @Test func whatIsMissingIsStillToCome() {
    #expect(
      SkillRequest("Learn a new skill called Subway Surfers.")
        == .learn(name: "Subway Surfers", text: ""))
    #expect(SkillRequest("Hey Kaido, learn this new skill.") == .learn(name: nil, text: ""))
    #expect(SkillRequest("Can you learn a new skill?") == .learn(name: nil, text: ""))
  }

  @Test func withoutANameTheTextIsKeptWhole() {
    let text = "When I say good morning, open Mail and read me the first three subjects."
    #expect(SkillRequest("Learn this skill: \(text)") == .learn(name: nil, text: text))
    var settings = WingsuitSettings()
    _ = settings.apply(.learn(name: nil, text: text))
    #expect(settings.skills.first?.name == "When I say good morning")
  }

  /// The way skills are written for other assistants.
  @Test func pastedSkillsNameThemselves() {
    let page =
      "---\nname: release-notes\ndescription: Writes them\n---\n\n# Release notes\nKeep it short."
    #expect(SkillRequest("Learn this skill:\n\(page)") == .learn(name: "release-notes", text: page))
    #expect(Skill.name(for: "# Release notes\nKeep it short.") == "Release notes")
  }

  @Test(arguments: [
    "Learn the word Kaido", "Learn this from me", "Learn from me how to export",
    "Open the skills page",
    "Write about my skills", "What's the weather?", "Add this to my shopping list", "Forget it",
    "Add my new skill to my CV", "Use the Subway Surfers skill", "Teach me how to use Numbers",
  ])
  func everythingElseIsSomethingElse(_ text: String) { #expect(SkillRequest(text) == nil) }

  @Test func changingAndForgetting() {
    var settings = WingsuitSettings()
    #expect(
      settings.apply(.learn(name: "Subway Surfers", text: "Swipe."))?.contains(
        "Learned “Subway Surfers”") == true)
    #expect(
      SkillRequest("Add to the subway surfer skill: roll under barriers")
        == .add("roll under barriers", to: "subway surfer"))
    #expect(settings.apply(.add("Roll.", to: "subway surfer")) == "Added to “Subway Surfers”.")
    #expect(settings.skills[0].text == "Swipe.\nRoll.")
    #expect(
      settings.apply(.learn(name: "subway surfers", text: "New."))?.contains("changed") == true)
    #expect(settings.skills.map(\.text) == ["New."])
    #expect(
      SkillRequest("What skills do you have?") == .list
        && SkillRequest("Show me my skills") == .list)
    #expect(settings.apply(.list)?.contains("- Subway Surfers") == true)
    #expect(settings.apply(.forget("Tennis")) == nil, "it's about something else then")
    #expect(SkillRequest("Forget the Subway Surfers skill.") == .forget("Subway Surfers"))
    #expect(settings.apply(.forget("Subway Surfers")) != nil && settings.skills.isEmpty)
    #expect(
      settings.apply(.learn(name: nil, text: String(repeating: "a", count: 9000)))?.contains(
        "too long") == true)
    #expect(settings.skills.isEmpty)
  }

  @Test func theNameIsEnough() {
    var settings = WingsuitSettings()
    #expect(settings.skillNote(for: "use the skill") == nil)
    _ = settings.apply(
      .learn(name: "Subway Surfers", text: "Swipe."), at: Date(timeIntervalSince1970: 1))
    _ = settings.apply(
      .learn(name: "Mail", text: "Read the first three."), at: Date(timeIntervalSince1970: 2))
    func named(_ text: String) -> [String] { settings.skills(for: text).map(\.name) }
    #expect(named("Help me play Subway Surfers") == ["Subway Surfers"])
    #expect(named("use the subway surfer skill") == ["Subway Surfers"])
    #expect(named("Use this skill for it") == ["Mail"], "the latest")
    #expect(named("Open Safari").isEmpty)
    #expect(settings.skillNote(for: "open my mail")?.contains("may mean") == true)
    #expect(
      settings.skillNote(for: "use the mail skill")?.contains("wants the skill “Mail”") == true)
  }

  /// All of them would make every request slow. The long ones come along when they're named.
  @Test func onlySoMuchComesAlongAlways() throws {
    var settings = WingsuitSettings()
    #expect(settings.standingInstructions.isEmpty)
    let long = String(repeating: "Step. ", count: 1100)
    _ = settings.apply(.learn(name: "Short", text: "Be quick."), at: Date(timeIntervalSince1970: 1))
    _ = settings.apply(.learn(name: "Long One", text: long), at: Date(timeIntervalSince1970: 2))
    _ = settings.apply(.learn(name: "Long Two", text: long), at: Date(timeIntervalSince1970: 3))
    let standing = settings.standingInstructions
    #expect(standing.contains("<skill name=\"Short\">\nBe quick.\n</skill>"))
    #expect(standing.count < 7000 && standing.contains("Long One") && standing.contains("Long Two"))
    #expect(settings.skillNote(for: "do the long one")?.contains("Step. Step.") == true)
    let copy = try JSONDecoder().decode(WingsuitSettings.self, from: JSONEncoder().encode(settings))
    #expect(copy.skills == settings.skills)
  }

  @Test(arguments: [
    "Hey Kaido, learn a new", "Teach you", "Learn a new skill called",
    "I want to teach you a new skill",
  ])
  func halfOfItWaits(_ text: String) { #expect(SkillRequest.mayBegin(text)) }

  @Test(arguments: [
    "Open Mail", "Create a new folder", "Add milk to the list", "Learn from me",
    "Use the report skill",
  ])
  func otherWordsDont(_ text: String) { #expect(!SkillRequest.mayBegin(text)) }
}
