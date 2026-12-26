import Foundation
import Synchronization
import Testing
import WingsuitCore
import WingsuitMocks

@testable import InstantLayer

private let apps: [(String, String)] = [
  ("Safari", "com.apple.Safari"), ("Calculator", "com.apple.calculator"),
  ("Calendar", "com.apple.iCal"), ("Notes", "com.apple.Notes"), ("Mail", "com.apple.mail"),
  ("Messages", "com.apple.MobileSMS"), ("Photos", "com.apple.Photos"),
  ("Music", "com.apple.Music"), ("Maps", "com.apple.Maps"), ("Finder", "com.apple.finder"),
  ("Terminal", "com.apple.Terminal"), ("Xcode", "com.apple.dt.Xcode"),
  ("Visual Studio Code", "com.microsoft.VSCode"), ("Google Chrome", "com.google.Chrome"),
  ("Microsoft Word", "com.microsoft.Word"), ("Microsoft Excel", "com.microsoft.Excel"),
  ("Adobe Photoshop 2026", "com.adobe.Photoshop"),
  ("System Settings", "com.apple.systempreferences"), ("FaceTime", "com.apple.FaceTime"),
  ("GarageBand", "com.apple.garageband10"), ("QuickTime Player", "com.apple.QuickTimePlayerX"),
  ("App Store", "com.apple.AppStore"), ("Activity Monitor", "com.apple.ActivityMonitor"),
  ("WhatsApp", "net.whatsapp.WhatsApp"), ("Spotify", "com.spotify.client"),
  ("TextEdit", "com.apple.TextEdit"), ("Pages", "com.apple.iWork.Pages"),
  ("Numbers", "com.apple.iWork.Numbers"), ("Keynote", "com.apple.iWork.Keynote"),
  ("Reminders", "com.apple.reminders"), ("Preview", "com.apple.Preview"),
  ("Home", "com.apple.Home"), ("News", "com.apple.news"), ("Clock", "com.apple.clock"),
]

private let index = AppIndex(
  apps.map { name, id in
    AppIndex.App(
      candidate: AppCandidate(
        name: name, bundleID: id, url: URL(filePath: "/Applications/\(name).app")),
      names: [name])
  })

private func describe(_ parse: InstantParse?) -> String {
  guard let parse else { return "nothing" }
  let command =
    switch parse.command {
    case .openApp(let app): "open \(app.name)"
    case .quitApp(let app): "quit \(app.name)"
    case .setVolume(let percent): "setVolume \(percent)"
    case .changeVolume(let points): "changeVolume \(points)"
    case .scroll(let direction, let pages): "scroll \(direction.rawValue) \(pages)"
    case .find(let text): "find \(text)"
    case .type(let text): "type \(text)"
    case .press(let chord): "press \(chord)"
    default: "\(parse.command)"
    }
  return command + (parse.remainder.map { " + \($0)" } ?? "")
}

struct GrammarTests {
  private let grammar = InstantGrammar { index.resolve($0) }
  /// With a music player that can be told a time.
  private let player = InstantGrammar(resolve: { index.resolve($0) }, canSeek: { true })

  @Test func whatPeopleSayWorks() throws {
    let lines = Phrases.instant.split(separator: "\n")
    #expect(lines.count >= 150)
    for line in lines {
      let parts = line.split(separator: " = ", maxSplits: 1).map(String.init)
      let expected = try #require(parts.last)
      #expect(describe(grammar.parse(parts[0])) == expected, "\(parts[0])")
    }
  }

  @Test func everythingElseIsLeftToTheModel() {
    let lines = Phrases.forTheModel.split(separator: "\n").map(String.init)
    #expect(lines.count >= 150)
    for line in lines { #expect(describe(grammar.parse(line)) == "nothing", "\(line)") }
  }

  @Test func parsingIsFastAndSurvivesNonsense() {
    let samples =
      (Phrases.instant + "\n" + Phrases.forTheModel).split(separator: "\n").map(String.init) + [
        "", " ", "\"", "type \"", "type ''", "open", "and and and",
        String(repeating: "open ", count: 90),
        String(repeating: "a", count: 5000), "👩‍👩‍👧 open 🧮", "open\u{200B}Safari",
      ]
    var times: [Double] = []
    for sample in samples {
      let start = MonotonicTime.now()
      _ = grammar.parse(sample)
      times.append(MonotonicTime.now().milliseconds(since: start))
    }
    #expect(times.sorted()[times.count / 2] < 5)
  }

  /// "When I tell it to close every app, it only closes the ones it can see."
  @Test func everyAppMeansEveryApp() {
    for sentence in [
      "close every app", "Close all apps.", "quit all apps", "close everything", "quit everything",
      "close all my apps", "please close all the apps", "close every single app",
    ] {
      #expect(grammar.parse(sentence)?.command == .quitAll(except: []), "\(sentence)")
    }
    for sentence in ["close everything except Safari", "quit all apps but Safari"] {
      guard case .quitAll(let kept)? = grammar.parse(sentence)?.command else {
        Issue.record("\(sentence)")
        continue
      }
      #expect(kept.map(\.name) == ["Safari"], "\(sentence)")
    }
    // An app it doesn't know must not lead to closing it, too.
    #expect(grammar.parse("close everything except Frobnicator") == nil)
  }

  /// "I told it to skip to one minute 20."
  @Test(arguments: [
    ("skip to one minute 20", MediaCommand.seek(80)), ("skip to 1:20", .seek(80)),
    ("Skip to one minute and twenty seconds.", .seek(80)), ("go to 2 minutes", .seek(120)),
    ("jump to 45 seconds", .seek(45)), ("skip the song to 1:05", .seek(65)),
    ("skip ahead 30 seconds", .skip(30)), ("go back ten seconds", .skip(-10)),
    ("rewind 15 seconds", .skip(-15)), ("next song", .next), ("previous song", .previous),
    ("search for chill music on Spotify", .search("chill music", app: "spotify")),
  ]) func songsAreMovedBySentence(_ sentence: String, _ command: MediaCommand) {
    #expect(player.parse(sentence)?.command == .media(command))
  }

  /// "When I say make Last Christmas 100 percent loud…"
  @Test(arguments: [
    ("make Last Christmas louder", "volumeUp"),
    ("Make Last Christmas a bit quieter.", "changeVolume -5"),
    ("make Last Christmas 100% loud", "setVolume 100"),
    ("mach Last Christmas leiser", "volumeDown"),
    ("make Seven Nation Army 20 percent louder", "changeVolume 20"),
    ("make your voice louder", "nothing"), ("make the drums louder", "nothing"),
    ("make the text bigger", "nothing"), ("turn the heating up to 25 percent", "nothing"),
  ]) func aSongIsMadeLouderByItsName(_ sentence: String, _ command: String) {
    #expect(describe(player.parse(sentence)) == command)
  }

  @Test func withoutAPlayerOnlyTheKeysWork() {
    #expect(grammar.parse("next song")?.command == .media(.next))
    #expect(grammar.parse("next") == nil && grammar.parse("skip to 1:20") == nil)
  }

  @Test func timesInOtherSentencesAreLeftAlone() {
    for sentence in [
      "set a timer to 5 minutes", "move the meeting to 3", "go to the second page",
      "set the alarm to 7", "wait ten seconds", "skip the intro of my essay",
    ] {
      #expect(describe(player.parse(sentence)).contains("media") == false, "\(sentence)")
    }
  }
}

struct AppIndexTests {
  @Test func confidenceReflectsHowSureTheMatchIs() {
    #expect(index.resolve("Safari")?.confidence == 1)
    #expect(index.resolve("com.apple.Safari")?.name == "Safari")
    #expect(index.resolve("spotfy")?.confidence == 0.9)
    #expect((index.resolve("calcul")?.confidence ?? 0) < 0.85)
    #expect(index.resolve("") == nil && index.resolve("zzz") == nil)
  }

  @Test func distanceCountsSwapsOnce() {
    #expect(AppIndex.distance(Array("safrai"), Array("safari")) == 1)
    #expect(AppIndex.distance(Array(""), Array("abc")) == 3)
    #expect(AppIndex.distance(Array("abc"), Array("abc")) == 0)
  }
}

private final class FakeWorkspace: AppWorkspace {
  let log = Mutex<[String]>([])
  func launch(_ url: URL) async throws -> AppInfo {
    log.withLock { $0.append("launch \(url.lastPathComponent)") }
    return AppInfo(bundleID: nil, name: "", pid: 42)
  }
  func frontmostPID() async -> Int32? { 42 }
  func quit(bundleID: String?, url: URL) async -> Bool {
    log.withLock { $0.append("quit \(bundleID ?? "")") }
    return bundleID != nil
  }
  func open(_ url: URL) async -> Bool {
    log.withLock { $0.append("open \(url)") }
    return true
  }
  func quitAll(except kept: [AppCandidate]) async -> (closed: [String], open: [String]) {
    log.withLock { $0.append("quit all but \(kept.map(\.name))") }
    return (["Painter"], [])
  }
}

private final class FakeSound: SoundOutput, MediaControlling {
  let log = Mutex<[String]>([])
  func changeVolume(by step: Float) { log.withLock { $0.append(step > 0 ? "up" : "down") } }
  func setVolume(to level: Float) {
    log.withLock { $0.append("to \(Int((level * 100).rounded()))") }
  }
  func setMuted(_ isMuted: Bool) { log.withLock { $0.append(isMuted ? "mute" : "unmute") } }
  func run(_ command: MediaCommand) async throws { log.withLock { $0.append("\(command)") } }
  var canSeek: Bool { true }
}

struct ExecutionTests {
  private let workspace = FakeWorkspace()

  /// A folder of made-up apps, so the scan never depends on this Mac.
  private func catalog() async throws -> AppCatalog {
    let folder = FileManager.default.temporaryDirectory.appending(path: "apps-\(UUID().uuidString)")
    for (path, id) in [("Sketchy.app", "test.sketchy"), ("Suite 2026/Painter.app", "test.painter")]
    {
      let contents = folder.appending(path: "\(path)/Contents")
      try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
      let info = ["CFBundleIdentifier": id, "CFBundleName": "Internal \(id)"]
      try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        .write(to: contents.appending(path: "Info.plist"))
    }
    let catalog = AppCatalog(workspace: workspace, folders: [folder])
    await catalog.refresh()
    try FileManager.default.removeItem(at: folder)
    return catalog
  }

  @Test func theScanFindsAppsAndTheirFolders() async throws {
    let catalog = try await catalog()
    #expect(
      Set(catalog.installedApps().compactMap(\.bundleID)) == ["test.sketchy", "test.painter"])
    let painter = try #require(catalog.resolve("painter"))
    let info = try await catalog.open(painter)
    #expect(info.name == "Painter" && info.pid == 42)
    try await catalog.quit(painter)
    #expect(workspace.log.withLock { $0 } == ["launch Painter.app", "quit test.painter"])
  }

  @Test func onlyWebAndMailAddressesOpen() async throws {
    let catalog = try await catalog()
    for good in ["https://apple.com", "http://a.b", "mailto:anna@example.com"] {
      try await catalog.openURL(#require(URL(string: good)))
    }
    for bad in ["file:///etc/passwd", "ssh://host", "x-apple.systempreferences:", "javascript:1"] {
      await #expect(throws: AppLaunchError.self) {
        try await catalog.openURL(#require(URL(string: bad)))
      }
    }
  }

  @Test func commandsBecomeKeysAndCalls() async throws {
    let actuator = MockActuator()
    let sound = FakeSound()
    let cleared = Mutex(0)
    let commands = InstantCommands(
      catalog: MockAppCatalog(), actuator: actuator, sound: sound, media: sound,
      clearDrawings: { cleared.withLock { $0 += 1 } })
    for command: InstantCommand in [
      .closeTab, .goBack, .scroll(.down, pages: 1), .press(chord: "super+s"), .type("hi"),
      .takeScreenshot,
    ] {
      try await commands.execute(command)
    }
    #expect(
      actuator.performed.value == [
        .key(chord: "super+w", count: 1), .key(chord: "super+bracketleft", count: 1),
        .scroll(.down, amount: 10, at: nil, modifiers: []), .key(chord: "super+s", count: 1),
        .type("hi"), .key(chord: "shift+super+3", count: 1),
      ])
    for command: InstantCommand in [
      .volumeUp, .volumeDown, .setVolume(percent: 40), .changeVolume(points: -5), .mute, .unmute,
      .playPause,
    ] {
      try await commands.execute(command)
    }
    #expect(
      sound.log.withLock { $0 } == ["up", "down", "to 40", "down", "mute", "unmute", "playPause"])
    try await commands.execute(.media(.seek(80)))
    #expect(sound.log.withLock { $0.last } == "seek(80.0)")
    try await commands.execute(.quitAll(except: []))
    try await commands.execute(.clearDrawings)
    #expect(cleared.withLock { $0 } == 1)
  }

  /// The Mac's real volume: one point up and back again, which nobody hears.
  @Test func theMacsOwnVolumeChanges() throws {
    let sound = SystemSoundOutput()
    guard let before = try? sound.volume(), before < 0.9, before > 0.02 else { return }
    defer { try? sound.setVolume(to: before) }
    try sound.setVolume(to: before + 0.02)
    #expect(abs(try sound.volume() - before - 0.02) < 0.012)
    try sound.changeVolume(by: -0.02)
    #expect(abs(try sound.volume() - before) < 0.012)
  }
}
