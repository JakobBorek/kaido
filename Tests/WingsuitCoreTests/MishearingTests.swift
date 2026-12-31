import Testing
import WingsuitCore

@Suite struct MishearingTests {
  @Test(arguments: [
    ("How much usage do I have left in my clan?", "How much usage do I have left in my plan?"),
    ("How much is left in my plant?", "How much is left in my plan?"),
    (
      "Wie viel von meinem Klotplan ist noch übrig?",
      "Wie viel von meinem Claude-Plan ist noch übrig?"
    ),
    ("Open cloud code", "Open Claude code"), ("Show my clod usage.", "Show my Claude usage."),
    ("What's my limit in the cloud clan?", "What's my limit in the Claude plan?"),
    ("Ask chat GBT about it", "Ask ChatGPT about it"), ("Open Chat GPT.", "Open ChatGPT."),
    ("How much codecs usage is left?", "How much Codex usage is left?"),
  ])
  func whatWasMeant(_ heard: String, _ meant: String) {
    #expect(Mishearing.corrected(heard) == meant)
  }

  @Test(arguments: [
    "How many people are in my clan?", "Water the plant in the kitchen", "Upload it to the cloud",
    "Open the cloud storage", "Which video codecs are there?", "The plane leaves at eight",
    "Der Kodex gilt für alle", "Open Claude and check my plan", "  two  spaces stay ",
  ])
  func everythingElseStays(_ text: String) { #expect(Mishearing.corrected(text) == text) }
}
