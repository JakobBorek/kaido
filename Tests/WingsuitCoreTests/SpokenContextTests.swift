import Testing
import WingsuitCore

@Suite struct SpokenContextTests {
  // The first ones were measured with the real recognizer and twelve computer voices, or reported by the user.
  @Test(arguments: [
    "Approve.", "Approved.", "Proof.", "Prove.", "Proved.", "A prove.", "It prove.", "a prove",
    "It proves", "Improve.", "Uh, prove it", "The proof.", "Okay, approve it", "Yes, prove.",
    "I approve",
  ])
  func whatSoundsLikeApproveApprovesAnOpenCard(_ heard: String) {
    let read = SpokenContext(isDeciding: true).read(heard)
    #expect(read == (heard.last == "." ? "Approve." : "Approve"))
    // Without a card nobody is asking, so the words stay as they are.
    #expect(SpokenContext().read(heard) == heard)
  }

  @Test(arguments: [
    "I don't approve", "Don't approve it", "Not approved", "Disapprove", "Private", "Profit.",
    "Prefer it",
    "April.", "Up over the hill", "They will improve the plan tomorrow", "Can you prove that to me",
    "approval", "Provide", "Print", "",
  ])
  func nothingElseDoes(_ heard: String) {
    #expect(SpokenContext(isDeciding: true).read(heard) == heard)
  }

  @Test(arguments: ["Council.", "can sell", "Cancel it", "counsel"])
  func whatSoundsLikeCancelCancels(_ heard: String) {
    #expect(SpokenContext(isDeciding: true).read(heard).hasPrefix("Cancel"))
  }

  @Test func buttonsAreWrittenTheWayTheyreOnTheScreen() {
    let context = SpokenContext(buttons: ["Send", "Send later", "Back", "Attachments", "Mail"])
    #expect(context.read("Click sent.") == "Click Send.")
    #expect(context.read("Please press the sent button") == "Please press the Send button")
    #expect(
      context.read("Click on attachment's, then close it") == "Click on attachment's, then close it"
    )
    // It's there exactly like that, or nothing sounds like it.
    #expect(context.read("click send later") == "click send later")
    #expect(context.read("click save") == "click save")
    #expect(context.read("I sent the mail") == "I sent the mail")
    // Two that sound the same: the model decides, it sees the screen.
    #expect(SpokenContext(buttons: ["Sand", "Send"]).read("click sent") == "click sent")
  }

  @Test func namesOnTheScreenAreSpelledRight() {
    let context = SpokenContext(names: ["Marko", "Gudrun", "Kowalski"])
    #expect(context.read("Write to Marco that I'm late") == "Write to Marko that I'm late")
    #expect(context.read("call Kovalsky") == "call Kowalski")
    // A real word is never taken for a name.
    #expect(context.read("the marker is red") { $0 == "marker" } == "the marker is red")
    #expect(context.read("ask Marco") { $0 == "marco" } == "ask Marco")
  }
}
