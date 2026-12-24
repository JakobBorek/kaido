import Testing

@testable import WingsuitCore

/// "Please do this task, switch to a higher model."
@Suite struct ModelWishTests {
  @Test(arguments: [
    ("switch to a better model", ModelWish.Kind.better, ""),
    ("Switch to a higher model, please.", .better, ""),
    ("can you use a stronger model for this", .better, ""),
    ("use the best model", .best, ""), ("switch to the most powerful model", .best, ""),
    ("use a faster model", .faster, ""), ("go back to the normal model", .usual, ""),
    ("switch back to the default model", .usual, ""),
    ("switch to Opus", .named("opus", version: nil), ""),
    ("change to Opus 5.5", .named("opus", version: "5.5"), ""),
    ("use Fable please", .named("fable", version: nil), ""),
    ("switch the model to Sonnet", .named("sonnet", version: nil), ""),
    ("wechsle zu einem besseren Modell", .better, ""),
    (
      "Please compare these three hotels, switch to a higher model.", .better,
      "Please compare these three hotels"
    ),
    (
      "switch to a better model and write an essay about bees", .better, "write an essay about bees"
    ),
    ("plan my week with the best model", .best, "plan my week"),
    (
      "use Opus and fix the spelling in this text", .named("opus", version: nil),
      "fix the spelling in this text"
    ),
  ]) func itIsUnderstood(_ text: String, _ kind: ModelWish.Kind, _ rest: String) throws {
    let request = try #require(ModelWish(text), "\(text)")
    #expect(request.kind == kind, "\(text)")
    #expect(request.rest == rest, "\(text)")
  }

  @Test(arguments: [
    "switch to dark mode", "switch to Safari", "write a sonnet about snow", "open the model",
    "change the sonnet to English", "use the old model of the rocket",
    "build a 3D model of a house",
    "make a better plan", "what's the best car model", "use the best photo", "go to the next model",
    "read the fable to me", "draw a bigger heart", "tell me about the opus by Bach",
  ]) func otherSentencesAreLeftAlone(_ text: String) {
    #expect(ModelWish(text) == nil, "\(text)")
  }

  @Test func onlyRealStartsWait() {
    #expect(ModelWish.mayBegin("switch to a") && ModelWish.mayBegin("please change to"))
    #expect(!ModelWish.mayBegin("open Safari") && !ModelWish.mayBegin("use the"))
  }

  @Test func theModelGoesUpAndDownAndBack() {
    var settings = WingsuitSettings()
    #expect(settings.applyModel(.better).contains("Opus 5.6"))
    #expect(settings.claudeModel == "claude-opus-5-6")
    #expect(settings.applyModel(.better).contains("Fable 5.2"))
    #expect(settings.applyModel(.better).contains("already the strongest"))
    #expect(settings.claudeModel == "claude-fable-5-2")
    _ = settings.applyModel(.faster)
    #expect(settings.claudeModel == "claude-opus-5-6")
    _ = settings.applyModel(.named("opus", version: "5.5"))
    #expect(settings.claudeModel == "claude-opus-5-5")
    _ = settings.applyModel(.named("sonnet", version: "9"))
    #expect(settings.claudeModel == "claude-sonnet-5-6", "a version that isn't there: the newest")
    #expect(settings.applyModel(.usual).contains("normal"))
    #expect(settings.claudeModel == nil)
    _ = settings.applyModel(.faster)
    #expect(settings.claudeModel == "claude-sonnet-5-6")
  }

  @Test func anotherProviderKeepsItsModel() {
    var settings = WingsuitSettings()
    settings.engine = .custom
    #expect(settings.applyModel(.better).contains("Settings"))
    #expect(settings.claudeModel == nil)
  }
}
