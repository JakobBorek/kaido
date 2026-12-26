import Testing
import WingsuitCore

struct SmallTalkTests {
  @Test func thanksAskForNothing() {
    for text in [
      "thanks", "Thank you so much!", "ok cool", "👍", "Danke dir!", "sieht sehr gut aus", "perfect",
      "wow, that's amazing",
    ] {
      #expect(SmallTalk.isThanks(text), "\(text)")
    }
    for text in [
      "make it cooler", "the heading is great, make it blue", "ok now add a contact form", "",
      "is it done", "good, but the logo is too small", "it is you",
    ] {
      #expect(!SmallTalk.isThanks(text), "\(text)")
    }
  }

  @Test func greetings() {
    for text in [
      "hi", "Hey Kaido", "Hallo!", "good morning".replacing("good ", with: ""), "bist du da?",
    ] {
      #expect(SmallTalk.isGreeting(text), "\(text)")
    }
    for text in ["hey, make it blue", "hello world app", "build me a page"] {
      #expect(!SmallTalk.isGreeting(text), "\(text)")
    }
  }

  @Test func aYesIsAYes() {
    for text in ["Yes", "ja", "ok", "Yes please", "ja, mach das", "👍", "go ahead"] {
      #expect(SmallTalk.isYes(text) == true, "\(text)")
    }
    for text in ["no", "Nein!", "nope", "don't do it", "stop", "nein danke"] {
      #expect(SmallTalk.isYes(text) == false, "\(text)")
    }
    // More than a word is for somebody who reads it.
    for text in ["yes but only the first one", "why?", "no idea what that is", "maybe"] {
      #expect(SmallTalk.isYes(text) == nil, "\(text)")
    }
  }
}
