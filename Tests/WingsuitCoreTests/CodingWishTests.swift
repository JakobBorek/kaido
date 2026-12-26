import Testing
import WingsuitCore

struct CodingWishTests {
  @Test(arguments: [
    "Build me a website for my bakery with opening hours", "Hey Kaido, can you code a snake game?",
    "please make me a landing page for my startup", "I want you to build a habit tracker",
    "Bau mir eine Webseite für meinen Laden", "programmier mir ein kleines Spiel",
    "create a Chrome extension that hides ads", "write a Python script that renames my photos",
    "Build an app that reminds me to drink water", "mach mir eine Homepage",
    "Build me a little page that shows the current time in big digits, with a button for the dark",
    "bau mir eine Seite für unsere Hochzeit", "code me a quiz about birds",
    "Kannst du mir eine Webseite für mein Café bauen?",
    "Lass Codex und Claude ein Spiel programmieren",
    "ich möchte gern eine kleine App für meine Rezepte programmieren lassen",
    "let Codex and Claude build me a website", "start up Codex and Claude and build me an app",
    "tell Codex to build a habit tracker", "I need a website for my flower shop, with weddings",
    "Ich brauche eine Webseite für mein Café", "I'd love to have a website built for my bakery",
    "can you get a landing page built for us",
    "develop a REST API for a shop", "make me a reminder app",
    "build a web app my customers can use",
    "bau eine App, die mich ans Trinken erinnert",
  ])
  func orders(_ text: String) {
    #expect(CodingWish(text, isBusy: false) == .build(text))
  }

  /// A wrong start costs an hour of somebody's allowance. What isn't certain is for the model.
  @Test(arguments: [
    "make a new folder", "write a message to Tom", "make an app folder", "create a new note",
    "open the website", "build the website in Lovable", "make a website in Figma", "make it bigger",
    "write a script for my video", "make a game in Roblox Studio", "create a playlist",
    "how do I build a website", "show me how to code", "make a dashboard in Notion",
    "tell Anna to build the website", "code", "write an App Store review",
    "I need an app for my taxes", "I want a website like that one", "let me build a website",
    "we have a website for our shop", "kannst du die Webseite bauen", "ich will ein Spiel machen",
    "kannst du mir eine Pause machen", "I need a website for train times", "get the website open",
    "ich brauche eine App zum Laufen", "tell Tom to have a website built",
    "schreib eine Mail an Tom", "mach die App zu", "Mach mal bitte die Webseite größer",
    "build a house in this game", "make a website bookmark", "make my website faster",
    "create an app password", "bau das Spiel ab", "make a new page", "build a page in Notion",
    "mach eine neue Seite auf", "build the next page", "write a page about birds",
  ])
  func otherThings(_ text: String) {
    #expect(CodingWish(text, isBusy: true) == nil)
  }

  /// Nobody orders in one tidy sentence. They tell what they have in mind.
  @Test(arguments: [
    "I have an idea for an app. People can write down what they eat, and at the end of the day they see how healthy it was, with a chart",
    "So I want a website where people can book my flat for a weekend, it should have a calendar and a nice dark design",
    "Okay imagine a little game where you catch falling stars, there should be a score, and the background needs to be a dark sky",
    "Ich hätte gern eine App, in der meine Freunde ihre Ausgaben eintragen, es soll eine Liste geben und man muss sehen wer wem was schuldet",
  ])
  func ideas(_ text: String) { #expect(CodingWish(text, isBusy: false) == .build(text)) }

  @Test(arguments: [
    "Write Anna a message that I need a new app for my taxes, and that she should send me the list of the ones she likes",
    "Open the website of the bakery on the corner, and tell me on which page they have the list of all their cakes and prices",
    "I read about an app yesterday that people use to find lost dogs in their city and I thought it was a really great thing",
    "I want to build a website in Lovable where people can see my photos, it should have a dark design and a menu",
  ])
  func notEverythingWithAnAppInIt(_ text: String) {
    #expect(CodingWish(text, isBusy: false) == nil)
  }

  @Test func whoShouldDoIt() throws {
    for (text, worker, rest) in [
      (
        "Start a new Claude Code session and build a snake game", CodingWorker.claude,
        "build a snake game"
      ),
      ("start a new cloud code session: a timer for eggs", .claude, "a timer for eggs"),
      ("Paste this into Claude: a page with my recipes", .claude, "a page with my recipes"),
      ("Kaido, tell Codex to write tests for the shop", .codex, "write tests for the shop"),
      ("Put that into Claude", .claude, ""), ("run it in a new Claude session", .claude, ""),
      ("Gib das an Codex", .codex, ""),
    ] {
      let found = CodingWish.handsOver(text)
      #expect(
        found?.worker == worker && found?.rest == rest, "\(text): \(String(describing: found))")
    }
    for text in [
      "let Codex and Claude build it", "open iCloud", "put it into the cloud", "tell Anna to call",
      "Claude Monet was a painter",
    ] {
      #expect(CodingWish.handsOver(text) == nil, "\(text)")
    }
    #expect(
      CodingWish("Tell Claude to make the headline bigger", isBusy: true)
        == .change("make the headline bigger"))
    #expect(
      CodingWish("tell Claude to write tests for the parser", isBusy: false)
        == .build("write tests for the parser"))
    #expect(CodingWish.worker(in: "Build me a website in Claude") == .claude)
    #expect(CodingWish.worker(in: "Codex and Claude should build it") == nil)
  }

  /// Kaido has just said: "Say “open it” to see it."
  @Test func openIt() {
    for text in ["open it", "Open it, please", "show me", "öffne es", "zeig mal her", "let me see"]
    {
      #expect(CodingWish(text, isBusy: true, isFresh: true) == .open, "\(text)")
      #expect(CodingWish(text, isBusy: true) == nil, "later it may be anything: \(text)")
    }
    #expect(CodingWish("open the project", isBusy: true) == .open)
    #expect(CodingWish("zeig mir das fertige Projekt", isBusy: true) == .open)
    for text in ["open the project", "open Safari", "show me the files", "open the project folder"]
    {
      #expect(CodingWish(text, isBusy: false) == nil, "\(text)")
    }
    #expect(CodingWish("open the project settings", isBusy: true, isFresh: true) == nil)
  }

  @Test func projectsThatAreThere() {
    let folders = ["flower-shop", "portfolio", "KaidoSite", "shop"]
    func wish(_ text: String) -> CodingWish? {
      CodingWish(text, isBusy: false, folders: { folders })
    }
    // Nobody looks into the user's folder because of a sentence that has nothing to do with it.
    _ = CodingWish(
      "what's the weather like in Berlin tomorrow", isBusy: false,
      folders: {
        Issue.record("looked for nothing")
        return []
      })
    for (text, folder) in [
      ("fix the login in my flower shop", "flower-shop"),
      ("The login of the flower-shop project is broken, please repair it", "flower-shop"),
      ("add a dark mode to the portfolio website", "portfolio"),
      ("in meinem Projekt Kaido Site ist ein Fehler, behebe ihn", "KaidoSite"),
      ("make the button in the shop app bigger", "shop"),
    ] {
      #expect(wish(text) == .repair(text, folder: folder), "\(text)")
    }
    for text in [
      "add the flower shop to my contacts", "open the portfolio", "change the song", "fix it",
      "make an appointment at the flower shop", "add the portfolio page to my reading list",
      "make the picture of the shop brighter", "update the shop app",
    ] {
      #expect(wish(text) == nil, "\(text)")
    }
    #expect(CodingWish.folder(called: "the Flower Shop", among: folders) == "flower-shop")
    #expect(CodingWish.folder(called: "bakery", among: folders) == nil)
  }

  @Test func changesToWhatIsNew() {
    for text in [
      "The headline on the new website should be green", "make the logo on the new page bigger",
      "die Knöpfe auf der neuen Seite sollen rund sein", "the new app needs a dark mode",
    ] {
      #expect(CodingWish(text, isBusy: true) == .change(text), "\(text)")
      #expect(CodingWish(text, isBusy: false) == nil, "\(text)")
    }
    for text in [
      "the headline should be green", "make a new page in this document",
      "what's on the new website",
      "open the new website", "should I use the new app?",
    ] {
      #expect(CodingWish(text, isBusy: true) == nil, "\(text)")
    }
  }

  @Test func questionsAboutTheWork() {
    for text in [
      "How far is the website?", "what are Codex and Claude doing", "is the app finished yet",
      "wie weit ist die Webseite", "How's the project coming along?", "sind die schon fertig",
      "How are Codex and Claude getting on?", "any news from Codex",
      "kommen Codex und Claude voran",
    ] {
      #expect(CodingWish(text, isBusy: true) == .status, "\(text)")
      #expect(CodingWish(text, isBusy: false) == nil, "\(text)")
    }
    #expect(CodingWish("stop the project", isBusy: true) == .stop)
    #expect(CodingWish("Claude soll weitermachen", isBusy: true) == .goOn)
    for text in ["what's the weather app called", "stop the music", "how is Anna", "stop"] {
      #expect(CodingWish(text, isBusy: true) == nil, "\(text)")
    }
  }
}

struct OrderTailTests {
  @Test func whatBelongsToIt() {
    let order = "Build me a website for my bakery"
    for text in [
      "and a contact form", "um, with opening hours", "it should be blue", "use dark colours",
      "Und mit einer Karte", "es soll auf dem Handy gut aussehen", "make it look old",
      "where people can book a table", "that shows the prices", "wo man bestellen kann",
    ] {
      #expect(OrderTail.goesOn(text, after: order), "\(text)")
    }
    for text in [
      "what's the weather like", "play some jazz", "Tom is here", "", "thanks", "how far are they",
      "open Mail", "where is my file", "which hotel is cheaper?", "in 10 minutes remind me to eat",
      "wo ist meine Datei",
    ] {
      #expect(!OrderTail.goesOn(text, after: order), "\(text)")
    }
    // "… with": whatever comes next is the rest of it.
    #expect(OrderTail.goesOn("opening hours", after: "Build me a website with"))
    #expect(OrderTail.withoutStart("um, and open Mail") == "open mail")
  }
}

struct CodingReportTests {
  private func project(_ items: [(String, CodingProject.Item.State, CodingWorker?)])
    -> CodingProject
  {
    var project = CodingProject(goal: "x", title: "Flower shop", folder: "/x")
    project.phase = .building
    project.items = items.enumerated().map { index, item in
      var made = CodingProject.Item(id: "\(index)", title: item.0, brief: "")
      (made.state, made.worker) = (item.1, item.2)
      return made
    }
    return project
  }

  /// "How far are they?" is asked by somebody who has never seen a list of pieces.
  @Test func howFarTheyAreInPlainWords() {
    let one = project([("Build the page", .running, .claude)])
    #expect(one.report() == "Claude is building “Flower shop”.")
    #expect(one.report(isGerman: true) == "Claude baut gerade „Flower shop“.")
    let some = project([
      ("Frame", .done, .codex), ("Opening hours", .running, .claude), ("Prices", .running, .codex),
      ("Weddings", .open, nil),
    ])
    #expect(
      some.report()
        == "“Flower shop”: 1 of 4 pieces are done. Claude is on “Opening hours” and Codex is on “Prices”."
    )
    #expect(
      some.report(isGerman: true)
        == "„Flower shop“: 1 von 4 Teilen sind fertig. Claude sitzt an „Opening hours“ und Codex sitzt an „Prices“."
    )
  }
}
