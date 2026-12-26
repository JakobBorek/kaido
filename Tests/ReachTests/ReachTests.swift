import CoreGraphics
import Foundation
import Testing
import WingsuitCore

@testable import Reach

@Suite struct SettingsIndexTests {
  static let index = SettingsIndex(languages: ["en", "de"])
  static var isHere: Bool { FileManager.default.fileExists(atPath: SettingsIndex.folder.path) }

  @Test(
    .enabled(if: isHere),
    arguments: [
      ("night shift", "com.apple.Displays-Settings.extension"),
      ("display settings", "com.apple.Displays-Settings.extension"),
      ("lock screen settings", "com.apple.Lock-Screen-Settings.extension"),
      ("turn off display when inactive", "com.apple.Lock-Screen-Settings.extension"),
      ("keyboard shortcuts", "com.apple.Keyboard-Settings.extension"),
      ("wallpaper", "com.apple.Wallpaper-Settings.extension"),
      ("bluetooth settings", "com.apple.BluetoothSettings"),
      ("wifi settings", "com.apple.wifi-settings-extension"),
      ("trackpad", "com.apple.Trackpad-Settings.extension"),
      ("software update", "com.apple.Software-Update-Settings.extension"),
      ("login items", "com.apple.LoginItems-Settings.extension"),
      ("voiceover", "com.apple.Accessibility-Settings.extension"),
      ("Bildschirmeinstellungen", "com.apple.Displays-Settings.extension"),
      ("Einstellungen für den Sperrbildschirm", "com.apple.Lock-Screen-Settings.extension"),
      ("Mitteilungen", "com.apple.Notifications-Settings.extension"),
      ("Schreibtisch und Dock", "com.apple.Desktop-Settings.extension"),
      ("sound settings", "com.apple.Sound-Settings.extension"),
      ("privacy", "com.apple.settings.PrivacySecurity.extension"),
      ("do not disturb", "com.apple.Focus-Settings.extension"),
      ("storage", "com.apple.settings.Storage"),
      ("time machine", "com.apple.Time-Machine-Settings.extension"),
      ("sticky keys", "com.apple.Accessibility-Settings.extension"),
      ("file sharing", "com.apple.Sharing-Settings.extension"),
      ("FileVault", "com.apple.settings.PrivacySecurity.extension"),
      ("Firewall", "com.apple.Network-Settings.extension"),
      ("hot corners", "com.apple.Desktop-Settings.extension"),
      ("tap to click", "com.apple.Trackpad-Settings.extension"),
      ("Energiesparmodus", "com.apple.Battery-Settings.extension"),
      ("true tone", "com.apple.Displays-Settings.extension"),
    ])
  func everySettingIsOneStepAway(said: String, page: String) {
    #expect(Self.index.find(said, atLeast: 0.5)?.page == page)
  }

  @Test(
    .enabled(if: isHere),
    arguments: ["my holiday pictures", "brazilian funk", "the letter to Anna"])
  func whatIsntASettingIsNone(said: String) { #expect(Self.index.find(said) == nil) }

  @Test(.enabled(if: isHere)) func theListIsComplete() { #expect(Self.index.entries.count > 700) }
}

@Suite struct DesktopTests {
  private let screens = Desktops.screens(from: [
    [
      "Display Identifier": "A", "Current Space": ["id64": 4],
      "Spaces": [["id64": 4, "type": 0], ["id64": 25, "type": 4], ["id64": 19, "type": 0]],
    ],
    [
      "Display Identifier": "B", "Current Space": ["id64": 30],
      "Spaces": [["id64": 30, "type": 0]],
    ],
  ])

  @Test func desktopsAreCountedAsInMissionControl() {
    #expect(screens.flatMap(\.spaces).map(\.number) == [1, nil, 2, 3])
    #expect(screens[0].place == 0)
  }

  @Test(arguments: [
    ("desktop 3", DesktopWish.number(3)), ("the third desktop", .number(3)),
    ("next desktop", .right),
    ("the desktop on the left", .left), ("Schreibtisch 2", .number(2)),
    ("nächster Schreibtisch", .right),
    ("the other desktop", .right), ("desktop two", .number(2)),
  ])
  func itKnowsWhichDesktopIsMeant(said: String, wish: DesktopWish) {
    #expect(DesktopWish(said) == wish)
  }

  @Test(arguments: ["the desktop", "budget 2026", "a new folder on the desktop please now"])
  func otherWordsAreNoDesktop(said: String) { #expect(DesktopWish(said) == nil) }

  @Test func theKeysAreReadFromTheSystem() {
    #expect(Desktops.chord(code: 124, modifiers: .maskControl) == "ctrl+Right")
    #expect(Desktops.chord(code: 20, modifiers: [.maskShift, .maskCommand]) == "shift+super+3")
  }

  @Test func oneLineSaysWhatIsElsewhere() {
    let elsewhere = Elsewhere(
      desktops: 3, current: 1,
      windows: [
        .init(app: "Mail", title: "Inbox", desktop: 2),
        .init(app: "Mail", title: "Draft", desktop: 2),
        .init(app: "Notes", title: "Ideas", isMinimized: true),
        .init(app: "Keynote", title: "Pitch"),
      ])
    #expect(
      elsewhere.line
        == "3 desktops, this is 1; open elsewhere: Mail (desktop 2), Notes (minimized), Keynote (full screen)"
    )
    #expect(Elsewhere().line == nil)
  }
}

@Suite struct WindowPlaceTests {
  private let room = CGRect(x: 0, y: 25, width: 1500, height: 900)
  private let now = CGRect(x: 100, y: 100, width: 600, height: 400)

  @Test func aWindowGetsItsPart() {
    #expect(
      WindowHands.frame(.left, in: room, now: now) == CGRect(x: 0, y: 25, width: 750, height: 900))
    #expect(
      WindowHands.frame(.bottomRight, in: room, now: now)
        == CGRect(x: 750, y: 475, width: 750, height: 450))
    #expect(
      WindowHands.frame(.center, in: room, now: now)
        == CGRect(x: 450, y: 275, width: 600, height: 400))
    #expect(WindowHands.frame(.minimize, in: room, now: now) == nil)
  }

  @Test func onTheOtherDisplayItKeepsItsPlace() {
    let other = CGRect(x: 1500, y: 0, width: 3000, height: 1800)
    let left = CGRect(x: 0, y: 25, width: 750, height: 900)
    #expect(
      WindowHands.moved(left, from: room, to: other)
        == CGRect(x: 1500, y: 0, width: 1500, height: 1800))
  }
}

@Suite struct SearchRouteTests {
  @Test func sitesAreSearchedByLink() {
    #expect(
      SearchRoute.site("YouTube", for: "lofi & rain")?.absoluteString
        == "https://www.youtube.com/results?search_query=lofi%20%26%20rain")
    #expect(
      SearchRoute.site("Amazon", for: "usb c", region: "DE")?.absoluteString
        == "https://www.amazon.de/s?k=usb%20c")
    #expect(
      SearchRoute.site("wikipedia", for: "Dürer", language: "de")?.host() == "de.wikipedia.org")
    #expect(SearchRoute.site("my bank", for: "x") == nil)
  }

  @Test func theSiteInFrontIsSearchedItself() {
    #expect(
      SearchRoute.site(at: "https://www.youtube.com/watch?v=1", for: "cats")?.host()
        == "www.youtube.com")
    #expect(
      SearchRoute.site(at: "https://www.amazon.de/dp/B0", for: "shoes", region: "DE")?.path()
        == "/s")
    #expect(SearchRoute.site(at: "https://www.example.org/x", for: "cats") == nil)
  }

  @Test func appsHaveTheirOwnWay() {
    #expect(
      SearchRoute.app("com.spotify.client", for: "brazilian funk")
        == .link(URL(string: "spotify:search:brazilian%20funk")!, app: "com.spotify.client"))
    #expect(SearchRoute.app("com.apple.mail", for: "x") == .keys("alt+super+f", enters: true))
    #expect(SearchRoute.app("com.unknown", for: "x") == .ask)
  }

  @Test func onlyTheWordsThatCountAreLookedFor() {
    #expect(SearchRoute.keywords("the invoice from March") == "invoice March")
    #expect(SearchRoute.keywords("die Rechnung vom März") == "Rechnung März")
    #expect(SearchRoute.keywords("The The") == "The The" && SearchRoute.keywords("Anna") == "Anna")
  }

  @Test func theMenuKnowsHowAnAppSearches() {
    let paths = [
      ["File", "New"], ["Edit", "Find", "Find Next"], ["Edit", "Find", "Find…"],
      ["Window", "Zoom"],
    ]
    #expect(SearchRoute.command(in: paths) == ["Edit", "Find", "Find…"])
    #expect(
      SearchRoute.command(in: [["Bearbeiten", "Suchen", "Suchen …"]]) == [
        "Bearbeiten", "Suchen", "Suchen …",
      ])
    #expect(
      SearchRoute.command(in: [["Edit", "Find Next"], ["Edit", "Find and Replace…"]]) == nil)
  }
}

@Suite struct MenuCommandTests {
  private let paths = [
    ["File", "New Playlist"], ["File", "New Playlist Folder"], ["File", "Export as PDF…"],
    ["Edit", "Copy"], ["View", "Appearance", "Dark"], ["Window", "Merge All Windows"],
    ["Playback", "Shuffle"],
  ]

  @Test(arguments: [
    ("New Playlist", ["File", "New Playlist"]), ("export as pdf", ["File", "Export as PDF…"]),
    ("File > New Playlist Folder", ["File", "New Playlist Folder"]),
    ("merge windows", ["Window", "Merge All Windows"]),
    ("View > Appearance > Dark", ["View", "Appearance", "Dark"]),
    ("shuffle", ["Playback", "Shuffle"]),
  ])
  func aCommandIsFoundByItsName(said: String, path: [String]) {
    #expect(MenuCommand.find(said, in: paths) == path)
  }

  /// "Restart" may be a command of a game. The one of the Mac is never found by its name, and nobody hears what was opened lately.
  @Test func theAppleMenuIsNobodysBusiness() {
    let all = [
      ["Apple", "Shut Down"], ["Apple", "Recent Items", "Secret.pdf"],
      ["Notes", "Services", "Send"],
      ["File", "New Note"],
    ]
    #expect(MenuCommand.ofTheApp(all) == [["File", "New Note"]])
  }

  @Test func namesHaveNoHiddenSigns() {
    #expect(Desktops.visible("\u{200E}WhatsApp") == "WhatsApp")
  }

  @Test func whatIsntThereIsntGuessed() {
    #expect(MenuCommand.find("Delete Account", in: paths) == nil)
    #expect(MenuCommand.near("playlist", in: paths).first == "File > New Playlist")
  }
}

@Suite struct FolderTests {
  private let home = URL(filePath: "/Users/somebody")

  @Test(arguments: [
    ("Downloads", "/Users/somebody/Downloads"),
    ("my documents folder", "/Users/somebody/Documents"),
    ("den Bilder Ordner", "/Users/somebody/Pictures"), ("applications", "/Applications"),
    ("the desktop folder", "/Users/somebody/Desktop"),
  ])
  func foldersAreKnown(said: String, path: String) {
    #expect(Folders.known(said, home: home)?.path == path)
  }

  @Test func aWebsiteIsNoFile() {
    #expect(Folders.website("youtube.com")?.absoluteString == "https://youtube.com")
    #expect(Folders.website("https://www.bbc.co.uk/news")?.host() == "www.bbc.co.uk")
    for name in ["letter.pdf", "budget", "notes.txt", "Q3 report.docx"] {
      #expect(Folders.website(name) == nil)
    }
  }

  @Test func theDesktopItselfIsNoFolder() { #expect(Folders.known("desktop", home: home) == nil) }

  @Test(arguments: [
    "install.pkg", "run.command", "Tool.app", "setup.sh", "Thing.workflow", "x.mobileconfig",
  ])
  func programsAreNeverStarted(name: String) {
    #expect(!Folders.isHarmless(URL(filePath: "/tmp/\(name)")))
  }

  @Test(arguments: ["letter.pdf", "budget.xlsx", "photo.heic"])
  func documentsAreOpened(name: String) {
    #expect(Folders.isHarmless(URL(filePath: "/tmp/\(name)")))
  }
}

@Suite struct SoundDeviceTests {
  private let devices = [
    SoundDevices.Device(id: 1, name: "MacBook Pro Speakers", isBuiltIn: true),
    SoundDevices.Device(id: 2, name: "Somebody’s AirPods Pro", isBuiltIn: false),
    SoundDevices.Device(id: 3, name: "LG HDR 4K", isBuiltIn: false),
  ]

  @Test(arguments: [
    ("AirPods", 2), ("the speakers", 1), ("headphones", 2), ("LG", 3), ("Lautsprecher", 1),
    ("my mac", 1),
  ])
  func aDeviceIsFoundByWhatPeopleSay(said: String, id: UInt32) {
    #expect(SoundDevices.match(said, among: devices)?.id == id)
  }

  @Test func anUnknownOneIsNone() { #expect(SoundDevices.match("HomePod", among: devices) == nil) }
}

/// Reads what this Mac says about itself and changes nothing.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["WINGSUIT_LOOK"] == "1"))
struct ThisMacTests {
  @Test func whatItKnows() {
    print("desktops", Desktops.screens().map { ($0.place ?? -1, $0.spaces.map { $0.number ?? 0 }) })
    for change in MacChange.allCases {
      if let isOn = Switches.isOn(change) { print(change.rawValue, isOn ? "on" : "off") }
      if let level = Switches.level(of: change) { print(change.rawValue, level) }
    }
    print("dock", Switches.dockPosition ?? "?")
    print(
      "outputs", SoundDevices.all(isInput: false).count, "inputs",
      SoundDevices.all(isInput: true).count)
    for shortcut: Int32 in [79, 81, 118, 119, 28, 29, 30] {
      print("shortcut", shortcut, Desktops.isEnabled(shortcut), Desktops.chord(shortcut) ?? "-")
    }
    let start = ContinuousClock.now
    let index = SettingsIndex()
    print("settings", index.entries.count, "read in", ContinuousClock.now - start)
    let again = ContinuousClock.now
    _ = index.find("turn off the display when inactive")
    print("found in", ContinuousClock.now - again)
  }
}

@Suite(.enabled(if: ProcessInfo.processInfo.environment["WINGSUIT_LOOK"] == "2")) struct LookupTests
{
  @Test func whereItLeads() {
    for said in [
      "keyboard shortcuts", "shortcuts", "hot corners", "menu bar", "true tone", "default browser",
      "airdrop", "fonts", "three finger drag", "Energiesparmodus", "Mauszeiger größer",
      "refresh rate", "resolution",
    ] {
      let entry = SettingsIndexTests.index.find(said, atLeast: 0.5)
      print(
        said, "->", entry?.title ?? "-", entry?.page ?? "", entry?.anchor ?? "", "| near",
        SettingsIndexTests.index.near(said).prefix(4))
    }
  }
}

/// The lines Spotify's quick search really showed for "brazilian funk" on 26 December 2026.
@Suite struct SongChoiceTests {
  private static let funk = [
    "BRAZILIAN PHONK 🇧🇷 by tribaltrap (Track)", "Brazilian Funk Club Mix by Spotify (Track)",
    "Brazilian hits 🌟 by Felipito (Track)", "chill brazilian funk by SoCal-Zxro (Track)",
    "BRAZILIAN FUNK by 0to8, Antonio Vercetii, Mc Morena (Track)", "Brazilian FunkClub (Artist)",
  ]
  private func choice(_ words: String, _ lines: [String]) -> String? {
    let rows = lines.compactMap(SongStarter.Row.init)
    return SongStarter.best(rows, for: words).map { rows[$0].name }
  }

  @Test func theMixThatWasMadeForItComesFirst() {
    #expect(choice("Brazilian funk", Self.funk) == "Brazilian Funk Club Mix")
    #expect(
      choice("brazilian funk", Self.funk.filter { !$0.contains("Spotify") }) == "BRAZILIAN FUNK")
  }

  @Test func aSongByItsNameAndArtist() {
    let lines = [
      "Nina Chuba (Artist)", "Wildberry Lillet - Sped Up by Nina Chuba (Track)",
      "Wildberry Lillet - Rave Remix by twocolors by Nina Chuba, twocolors (Track)",
      "Wildberry Lillet by Nina Chuba (Track)", "Wildberry Lillet Mix by DJ Tom (Track)",
    ]
    #expect(choice("Wildberry Lillet by Nina Chuba", lines) == "Wildberry Lillet")
    // A person can't be played, one of their songs can.
    #expect(choice("Nina Chuba", lines)?.hasPrefix("Wildberry Lillet") == true)
    #expect(
      choice("Nina Chuba", lines + ["This Is Nina Chuba by Spotify (Playlist)"])
        == "This Is Nina Chuba")
    #expect(choice("Nina Chuba", ["Nina Chuba (Künstler*in)"]) == nil)
  }

  @Test func whenNothingFitsSpotifyDecides() {
    #expect(choice("that song from the advert", Self.funk) == "BRAZILIAN PHONK 🇧🇷")
    #expect(SongStarter.Row("Navigate") == nil)
    let row = SongStarter.Row("Stand by Me by Ben E. King (Titel)")
    #expect(row?.name == "Stand by Me" && row?.artist == "Ben E. King")
  }

  @Test func whatPlaysIsSaidByItsName() throws {
    let mix = try #require(SongStarter.Row("Brazilian Funk Club Mix by Spotify (Track)"))
    let song = SongStarter.Song(name: "Baile de Favela", artist: "MC João")
    #expect(
      SongStarter.said(mix, song)
        == "Playing “Brazilian Funk Club Mix”, first Baile de Favela by MC João.")
    let same = try #require(SongStarter.Row("Baile de Favela by MC João (Track)"))
    #expect(SongStarter.said(same, song) == "Playing Baile de Favela by MC João.")
  }
}
