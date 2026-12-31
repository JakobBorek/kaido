import Foundation
import Testing
import WingsuitCore

@testable import InstantLayer

private let apps = AppIndex(
  [
    "Safari", "Mail", "Notes", "Messages", "Spotify", "Music", "Calendar", "Finder", "Photos",
    "System Settings", "Chess", "Maps", "Slack", "Terminal", "Preview", "Keynote", "Google Chrome",
    "Books",
  ].map {
    AppIndex.App(
      candidate: AppCandidate(name: $0, bundleID: "test.\($0)", url: URL(filePath: "/\($0).app")),
      names: [$0])
  })

private func describe(_ move: DirectMove?) -> String {
  switch move {
  case nil: "nothing"
  case .change(let change, let value, let app):
    [change.rawValue, value, app].compactMap(\.self).joined(separator: " ")
  case .search(let words, let place): "search \(words) @ \(place ?? "-")"
  case .play(let words, let app): "play \(words) @ \(app ?? "-")"
  case .go(let name, let kind): "go \(name) (\(kind?.rawValue ?? "-"))"
  case .menu(let name, _): "menu \(name)"
  case .look(let request): "look \(request.name ?? "")"
  case .plan(let request): "plan \(request.deed.rawValue) \(request.title ?? "-")"
  case .read: "read"
  case .files(let job): "files \(job.deed.rawValue)"
  }
}

@Suite struct MoveGrammarTests {
  private let grammar = InstantGrammar { apps.resolve($0) }

  private func said(_ text: String) -> String {
    guard let parse = grammar.parse(text) else { return "nothing" }
    guard case .direct(let move) = parse.command else { return "other: \(parse.command)" }
    return describe(move) + (parse.remainder.map { " + \($0)" } ?? "")
  }

  /// "I could not play Brazilian funk because the search bar was not accessible."
  @Test(arguments: [
    ("play Brazilian funk", "play Brazilian funk @ -"),
    ("Play some Brazilian funk.", "play Brazilian funk @ -"),
    ("can you play Brazilian funk on Spotify", "play Brazilian funk @ Spotify"),
    ("play Thriller by Michael Jackson", "play Thriller by Michael Jackson @ -"),
    ("play me some jazz", "play jazz @ -"), ("play my playlist Summer", "play Summer @ -"),
    ("play the album Blonde", "play Blonde @ -"), ("play the Beatles", "play the Beatles @ -"),
    ("play lo-fi beats on YouTube", "play lo-fi beats @ YouTube"),
    ("play the second song on Spotify", "play the second song @ Spotify"),
    ("spiel Bausa auf Spotify", "play Bausa @ Spotify"), ("spiel mal etwas Jazz", "play Jazz @ -"),
    ("I want to hear Drake on Spotify", "play Drake @ Spotify"),
    ("put on some rain sounds on Spotify", "play rain sounds @ Spotify"),
    ("play Rosalía in Apple Music", "play Rosalía @ Music"),
    ("spiel mal was von Peter Fox", "play Peter Fox @ -"),
    ("play something by Adele", "play Adele @ -"),
    ("play some songs by Queen", "play Queen @ -"),
    ("ich will etwas von Cro hören", "play Cro @ -"),
    ("put on something by Queen", "play Queen @ -"), ("play something", "nothing"),
    ("listen to Radiohead", "play Radiohead @ -"), ("ich will Apache 207 hören", "nothing"),
  ])
  func musicStartsByItsName(sentence: String, expected: String) {
    #expect(said(sentence) == expected)
  }

  @Test(arguments: [
    ("search for chill music on Spotify", "search chill music @ Spotify"),
    ("search YouTube for lo-fi", "search lo-fi @ YouTube"),
    ("google cheap flights to Rome", "search cheap flights to Rome @ Google"),
    ("look up Albrecht Dürer on Wikipedia", "search Albrecht Dürer @ Wikipedia"),
    ("find running shoes on Amazon", "search running shoes @ Amazon"),
    ("search my mail for the invoice from March", "search the invoice from March @ my mail"),
    ("search Mail for the invoice from March", "search the invoice from March @ Mail"),
    ("suche nach Laufschuhen auf Amazon", "search Laufschuhen @ Amazon"),
    ("google mal nach Pizza in Berlin", "search Pizza in Berlin @ Google"),
    (
      "search for budget in Notes and open the first one",
      "search budget @ Notes + open the first one"
    ),
  ])
  func anythingIsSearchedInOneStep(sentence: String, expected: String) {
    #expect(said(sentence) == expected)
  }

  @Test(arguments: [
    ("go to desktop 3", "go desktop 3 (desktop)"),
    ("switch to the second desktop", "go desktop 2 (desktop)"),
    ("next desktop", "go next desktop (desktop)"),
    ("go back to desktop one", "go desktop 1 (desktop)"),
    ("one desktop to the left", "go previous desktop (desktop)"),
    ("geh auf Schreibtisch 2", "go desktop 2 (desktop)"),
    ("wechsel zum nächsten Schreibtisch", "go next desktop (desktop)"),
    ("take me to the other desktop", "go next desktop (desktop)"),
  ])
  func desktopsAreReachedByNumber(sentence: String, expected: String) {
    #expect(said(sentence) == expected)
  }

  @Test(arguments: [
    ("turn on dark mode", "dark_mode on"), ("dark mode", "dark_mode on"),
    ("switch to light mode", "dark_mode off"),
    ("turn dark mode off", "dark_mode off"), ("mach den Dunkelmodus an", "dark_mode on"),
    ("turn off the wifi", "wi_fi off"),
    ("turn Wi-Fi back on", "wi_fi on"), ("schalte WLAN aus", "wi_fi off"),
    ("Bluetooth off", "bluetooth off"),
    ("schalt Bluetooth ein", "bluetooth on"), ("enable night shift", "night_shift on"),
    ("toggle stage manager", "stage_manager toggle"),
    ("turn on the keyboard light", "keyboard_light 100"),
    ("set the brightness to 40 percent", "brightness 40"),
    ("brightness up", "brightness up"), ("make the screen brighter", "brightness up"),
    ("dim the screen", "brightness down"),
    ("full brightness", "brightness 100"), ("Helligkeit auf 70 Prozent", "brightness 70"),
    ("mach den Bildschirm dunkler", "brightness down"),
    ("lock the screen", "lock_screen"), ("lock my Mac", "lock_screen"),
    ("turn off the display", "display_off"),
    ("put the Mac to sleep", "sleep"), ("start the screen saver", "screen_saver"),
    ("keep my Mac awake for 2 hours", "stay_awake 120"),
    ("keep the Mac awake", "stay_awake on"), ("let the Mac sleep again", "stay_awake off"),
    ("hide the Dock", "hide_dock on"),
    ("show the desktop", "show_desktop"), ("mission control", "mission_control"),
    ("hide everything else", "hide_others"),
    ("take a screenshot of this window", "screenshot window"), ("eject the USB stick", "eject"),
    ("Take a picture of just this window", "screenshot window"),
    ("take me to the Safari window", "go Safari (window)"),
    ("empty the trash", "empty_trash"),
    ("switch the sound to my AirPods", "sound_output AirPods"),
    ("use the speakers", "sound_output speakers"),
    ("stell den Ton auf die AirPods", "sound_output AirPods"),
    ("make a new folder called Taxes 2026", "new_folder Taxes 2026"),
    ("erstelle einen Ordner namens Urlaub auf dem Schreibtisch", "new_folder Urlaub"),
    ("run my Morning shortcut", "shortcut Morning"),
  ])
  func theMacItselfNeedsNoClick(sentence: String, expected: String) {
    #expect(said(sentence) == expected)
  }

  @Test(arguments: [
    ("put Safari on the left", "window left Safari"),
    ("move this window to the right half of the screen", "window right"),
    ("maximize the window", "window full"), ("center this window", "window center"),
    ("minimize Slack", "window minimize Slack"),
    ("make this window full", "window full"), ("mach das Fenster ganz groß", "window full"),
    ("put this window in the top left corner", "window top_left"),
    ("move Notes to the other screen", "window next_display Notes"),
    (
      "put Safari on the left and Notes on the right", "window left Safari + put Notes on the right"
    ),
    ("mach das Fenster nach links", "window left"),
    ("schieb Safari nach rechts", "window right Safari"),
  ])
  func windowsGoWhereTheyreTold(sentence: String, expected: String) {
    #expect(said(sentence) == expected)
  }

  @Test(arguments: [
    ("open the display settings", "go display settings (setting)"),
    ("show me the keyboard settings", "go keyboard settings (setting)"),
    ("open my downloads folder", "go downloads (folder)"),
    ("go to the Budget 2026 window", "go Budget 2026 (window)"),
    ("öffne die Bildschirmeinstellungen", "go Bildschirmeinstellungen (setting)"),
  ])
  func placesAreGoneToDirectly(sentence: String, expected: String) {
    #expect(said(sentence) == expected)
  }

  /// The second half is a wish of its own, and the model goes on with it. It once searched for the whole sentence.
  @Test(arguments: [
    (
      "google mal Winterreifen und öffne den ersten Treffer",
      "search Winterreifen @ Google + öffne den ersten Treffer"
    ),
    (
      "Search my messages for the book club, then open the best match",
      "search the book club @ my messages + open the best match"
    ),
    ("find vegan lasagna on YouTube and play it", "search vegan lasagna @ YouTube + play it"),
    ("find Slow River and play it", "search Slow River @ - + play it"),
    ("play Slow River on Spotify and turn it up", "play Slow River @ Spotify + turn it up"),
    ("search YouTube for Search and Destroy", "search Search and Destroy @ YouTube"),
    ("play Stop and Go on Spotify", "play Stop and Go @ Spotify"),
    ("switch Optimized Charging on and turn off Bluetooth", "nothing"),
    ("switch to light mode in System Settings", "dark_mode off"),
    ("Switch Wi\u{2011}Fi on in System Settings", "wi_fi on"),
  ])
  func aSecondWishIsNotPartOfTheFirst(sentence: String, expected: String) {
    #expect(said(sentence) == expected)
  }

  @Test(arguments: [
    ("Spiel Little Engine auf YouTube", "play Little Engine @ YouTube"),
    ("play A Little Respect on Spotify", "play A Little Respect @ Spotify"),
    ("play a little bit of jazz", "play jazz @ -"),
    ("play Northbound on YouTube in Safari", "play Northbound @ YouTube"),
    ("play Northbound in Safari", "nothing"), ("play the music in Spotify", "nothing"),
    ("spiel weiter in Spotify", "nothing"), ("play them in any order", "nothing"),
    ("spiel ab", "other: playPause"), ("spiel weiter", "other: playPause"),
    ("look for Austen in my books", "nothing"),
    ("find hier Linsenrezept", "other: find(\"Linsenrezept\")"),
  ])
  func noWordIsLostAndNoneIsTooMany(sentence: String, expected: String) {
    #expect(said(sentence) == expected)
  }

  /// "Set the brightness to 10" is about the photo when there's a slider for it.
  @Test func whatsInFrontComesFirst() {
    func grammar(_ app: String, url: String? = nil, _ things: [(String, String)]) -> InstantGrammar
    {
      let tree = AXSnapshot(
        app: AppInfo(bundleID: app, name: "App"), url: url,
        elements: things.enumerated().map { index, thing in
          AXElement(
            id: AXElementID(rawValue: "e\(index)"), role: thing.0, label: thing.1,
            frame: ScreenRect(x: 0, y: 0, width: 10, height: 10), isPressable: true)
        })
      return InstantGrammar(resolve: { apps.resolve($0) }, screen: { tree })
    }
    let photos = grammar("com.apple.Photos", [("Slider", "Brightness"), ("Button", "Crop")])
    #expect(photos.parse("set brightness to 10") == nil)
    #expect(photos.parse("turn on dark mode") != nil, "that's not there, so the Mac is meant")
    let settings = grammar("com.apple.systempreferences", [("Switch", "Bluetooth")])
    #expect(settings.parse("turn off Bluetooth") != nil, "the same switch, only quicker")
    let chat = grammar("com.tinyspeck.slackmacgap", [("RadioButton", "Dark"), ("Row", "Movies")])
    #expect(chat.parse("switch to dark mode") == nil && chat.parse("go to Movies") == nil)
    #expect(chat.parse("go to Downloads") != nil)
    let film = grammar(
      "com.apple.Safari", url: "https://www.youtube.com/watch?v=1", [("Button", "Full screen (f)")])
    #expect(film.parse("play Slow River") == nil && film.parse("make it full screen") == nil)
    #expect(film.parse("play Slow River on Spotify") != nil)
    #expect(
      photos.guess("set brightness to 10") != nil, "better than an excuse, when all else fails")
  }

  /// A wrong move at once is worse than the right one a second later.
  @Test(arguments: [
    "take a picture of the dog", "take a picture", "take the last window seat",
    "play it", "play this video", "play the second one", "play the queen of hearts", "play e4",
    "play knight to f3", "play chess", "play a round of poker",
    "play that again", "play the voicemail from mom", "turn on the subtitles",
    "turn on notifications for Slack", "make it brighter",
    "make the photo darker", "turn off the lights", "search for the invoice from March",
    "find the button", "find me a cheap flight",
    "look for the setting", "put the picture on the left", "move this paragraph to the top",
    "put it on the left", "center the title",
    "center this text", "move the slide to the end", "open the settings of this app",
    "open the Spotify settings", "open the budget",
    "go to the settings page of this site", "lock the document", "lock this layer",
    "hide the sidebar", "hide this column",
    "create a folder for the invoices", "make a new folder for each client",
    "switch to the other tab", "switch the colors",
    "sleep timer 30 minutes", "keep the original", "show all windows of the hotel", "the left one",
    "maximize the profit in this sheet",
    "run the tests", "start the timer", "empty the cart", "eject the player from the game", "dark",
    "bluetooth",
    "restore the deleted note", "put on the glasses filter", "let me hear the voice memo",
    "use the red one", "copy screen names",
    "zeig mir die Bilder von gestern", "mach das Licht an",
    "mach die Überschrift größer",
    "spiel das Video ab", "such den Knopf", "turn the volume knob in the picture",
    "minimize the risk",
  ])
  func everythingElseIsForTheModel(sentence: String) {
    let said = said(sentence)
    #expect(said == "nothing" || said.hasPrefix("other"), "\(said)")
  }

  /// When a small model has given up, the closest is better than an excuse.
  @Test(arguments: [
    ("uh play that Brazilian funk thing", "play Brazilian funk thing @ -"),
    ("I'd love it if you could play Drake", "play Drake @ -"),
    ("search for the invoice from March", "search the invoice from March @ -"),
    ("open the budget", "go budget (-)"),
    ("switch to the Pitch window", "go Pitch (window)"), ("what's two and two", "nothing"),
  ])
  func aGuessIsBetterThanAnExcuse(sentence: String, expected: String) {
    #expect(describe(grammar.guess(sentence)) == expected)
  }
}
