import Foundation
import Testing

@testable import WingsuitCore

@Suite struct MemoryTests {
  @Test(arguments: [
    ("Remember that my sister's name is Anna.", "my sister's name is Anna"),
    ("remember my office is on the third floor", "my office is on the third floor"),
    ("Hey Wingsuit, please remember that I prefer metric units!", "I prefer metric units"),
    ("Hey \(AppIdentity.name), remember that I work late", "I work late"),
    ("Memorize this: the gate code sign is blue", "the gate code sign is blue"),
    ("Keep in mind that I work in Berlin", "I work in Berlin"),
    ("Don't forget that invoices go to Tom", "invoices go to Tom"),
    ("Remember to always write in British English", "to always write in British English"),
    ("Merk dir, dass ich Vegetarier bin", "ich Vegetarier bin"),
  ])
  func hearsWhatToKeep(_ said: String, _ kept: String) {
    #expect(MemoryRequest(said) == .remember(kept))
  }

  @Test(arguments: [
    "Remember to call Anna tomorrow", "Remember when we went to Rome?", "Open the calendar",
    "Do you remember me?", "Forget it", "forget that", "Write a note that says hello",
    "Send Anna a mail to remember the date", "What time is it?", "", "Notes",
    // Corrections of a task.
    "Forget that, open Mail instead", "Forget about it and go back", "Vergiss das, öffne Mail",
    "forget that and open mail", "Forget it, use the other one", "forget this. Go back",
    "Remember that, and open Mail", "Vergiss es und geh zurück", "forget that please open mail",
    // What's on the screen: a place on a map, a page in the browser.
    "Remember this spot", "remember this page", "Merk dir diesen Ort", "remember where I am",
    "Merk dir, wo ich war",
  ])
  func leavesEverythingElseAlone(_ said: String) {
    #expect(MemoryRequest(said) == nil)
  }

  @Test func forgetsAndLists() {
    #expect(
      MemoryRequest("From now on, open links in Firefox.")
        == .fromNowOn("From now on, open links in Firefox"))
    #expect(
      MemoryRequest("Ab jetzt immer im Vollbild öffnen")
        == .fromNowOn("Ab jetzt immer im Vollbild öffnen"))
    #expect(MemoryRequest("Vergiss das Auto") == .forget("das Auto"))
    #expect(MemoryRequest("Forget that my office is upstairs") == .forget("my office is upstairs"))
    #expect(MemoryRequest("Forget about the invoices.") == .forget("the invoices"))
    #expect(MemoryRequest("Vergiss nicht, dass ich Tee mag") == .remember("ich Tee mag"))
    #expect(MemoryRequest("Forget everything you know about me") == .forgetEverything)
    for all in [
      "forget everything", "Forget all of it.", "Vergiss alles, was ich dir gesagt habe",
      "delete everything you know about me", "Delete all you've learned about me",
      "Lösch alles, was du über mich weißt", "delete your memory", "Lösche deine Erinnerungen",
    ] {
      #expect(MemoryRequest(all) == .forgetEverything, "\(all)")
    }
    #expect(MemoryRequest("vergiss die Milch nicht") == nil)
    // These are about files, mails and texts.
    for other in [
      "delete everything on my desktop", "delete all the photos in my downloads",
      "Delete all emails from Amazon", "delete all my notes about the trip",
      "Lösche alle Screenshots auf dem Schreibtisch", "lösche alles in diesem Ordner",
      "delete everything I wrote", "delete everything you just wrote", "clear all filters",
    ] {
      #expect(MemoryRequest(other) == nil, "\(other)")
    }
    #expect(MemoryRequest("What do you remember about me?") == .list)
    #expect(MemoryRequest("Was hast du dir gemerkt?") == .list)
    #expect(MemoryRequest("Remember this") == .unclear)
  }

  @Test func keepsAnswersAndDeletes() {
    var settings = WingsuitSettings()
    #expect(settings.apply(.list).hasPrefix("Nothing yet"))
    #expect(settings.apply(.remember("my sister is Anna")) == "I'll remember: my sister is Anna.")
    #expect(settings.apply(.remember("My sister is Anna")) == "I already remember that.")
    #expect(settings.apply(.remember("invoices go to Tom")).hasPrefix("I'll remember"))
    #expect(settings.apply(.list) == "I remember:\n- my sister is Anna\n- invoices go to Tom")
    #expect(settings.apply(.forget("the car")) == "I don't remember anything like that.")
    #expect(settings.apply(.forgetEverything).contains("2 things") && settings.memories.count == 2)
    #expect(settings.apply(.forget("the invoices")) == "Forgotten: invoices go to Tom.")
    #expect(settings.memories.map(\.text) == ["my sister is Anna"])
    #expect(settings.apply(.remember(String(repeating: "a ", count: 200))).contains("a lot"))
    for index in 0..<200 { _ = settings.apply(.remember("thing number \(index)")) }
    #expect(settings.memories.count == WingsuitSettings.memoryLimit)
  }

  /// Nothing is thrown away on a guess.
  @Test func anUnclearForgetDeletesNothing() {
    var settings = WingsuitSettings()
    _ = settings.apply(.remember("Anna lives in Berlin"))
    _ = settings.apply(.remember("Anna works in Hamburg"))
    #expect(settings.apply(.forget("Anna")) == "I don't remember anything like that.")
    #expect(settings.memories.count == 2)
  }

  @Test func theModelReadsItAndItSurvivesARestart() throws {
    var settings = WingsuitSettings()
    #expect(settings.standingInstructions.isEmpty)
    settings.customInstructions = "Be brief."
    #expect(settings.standingInstructions == "Be brief.")
    _ = settings.apply(.remember("my sister is Anna"))
    #expect(settings.standingInstructions.hasPrefix("Be brief.\n\nWhat the user asked you"))
    #expect(settings.standingInstructions.hasSuffix("\n- my sister is Anna"))
    let copy = try JSONDecoder().decode(
      WingsuitSettings.self, from: JSONEncoder().encode(settings))
    #expect(copy == settings)
    // Settings from before there was a memory.
    #expect(try JSONDecoder().decode(WingsuitSettings.self, from: Data("{}".utf8)).memories.isEmpty)
  }
}
