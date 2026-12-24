import Testing
import WingsuitCore

@testable import SetupUI

@MainActor @Suite struct MemoriesTests {
  @Test func aPasswordTypedInSettingsIsNotKept() {
    var values = WingsuitSettings()
    let isSecret = { (text: String) in text.contains("hunter2") }
    let secret = MemoriesSection.adding("my login is hunter2", to: values, isSecret: isSecret)
    #expect(secret.memories.isEmpty && secret.problem?.contains("password") == true)
    let note = MemoriesSection.adding("my sister is Anna", to: values, isSecret: isSecret)
    #expect(note.memories.map(\.text) == ["my sister is Anna"] && note.problem == nil)
    values.memories = note.memories
    let again = MemoriesSection.adding("My sister is Anna", to: values, isSecret: isSecret)
    #expect(again.memories.count == 1 && again.problem == "I already remember that.")
  }
}
