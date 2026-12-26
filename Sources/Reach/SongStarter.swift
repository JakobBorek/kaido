import AppKit
import WingsuitCore

/// "Play Brazilian funk": the best match starts at once, without anybody looking for a search bar, a result or a play button.
struct SongStarter: Sendable {
  let actuator: any Actuating
  let reader: any AccessibilityReading

  enum Player: String, CaseIterable, Sendable {
    case spotify = "com.spotify.client"
    case music = "com.apple.Music"

    var name: String { self == .spotify ? "Spotify" : "Music" }
    /// What the player tells everybody when something else begins.
    var notice: Notification.Name {
      Notification.Name(
        self == .spotify ? "com.spotify.client.PlaybackStateChanged" : "com.apple.Music.playerInfo")
    }
    var isInstalled: Bool {
      NSWorkspace.shared.urlForApplication(withBundleIdentifier: rawValue) != nil
    }
    var running: NSRunningApplication? {
      NSRunningApplication.runningApplications(withBundleIdentifier: rawValue).first
    }
    static func named(_ name: String?) -> Player? {
      guard let name = name.map(Names.plain) else { return nil }
      return allCases.first { name.contains(Names.plain($0.name)) }
    }
    /// The one that's open, else the one that's there.
    static var usual: Player? {
      allCases.first { $0.running?.isActive == true } ?? allCases.first { $0.running != nil }
        ?? allCases.first(where: \.isInstalled)
    }
  }

  struct Song: Sendable, Equatable {
    var name: String
    var artist: String
    var said: String {
      artist.isEmpty
        ? say("Playing \(name).", "Es läuft \(name).")
        : say("Playing \(name) by \(artist).", "Es läuft \(name) von \(artist).")
    }
  }

  /// Every "now it plays …" the player sends out.
  static func songs(_ player: Player) -> AsyncStream<Song> {
    AsyncStream { continuation in
      let center = DistributedNotificationCenter.default()
      nonisolated(unsafe) let token = center.addObserver(
        forName: player.notice, object: nil, queue: nil
      ) { notice in
        guard notice.userInfo?["Player State"] as? String == "Playing" else { return }
        continuation.yield(
          Song(
            name: notice.userInfo?["Name"] as? String ?? "it",
            artist: notice.userInfo?["Artist"] as? String ?? ""))
      }
      continuation.onTermination = { _ in center.removeObserver(token) }
    }
  }

  func play(_ words: String, in player: Player) async throws -> DirectMoveResult {
    switch player {
    case .spotify: try await playInSpotify(words)
    case .music: try await playInMusic(words)
    }
  }

  // MARK: Spotify

  /// A line of the quick search: "Brazilian Funk Club Mix by Spotify (Track)".
  struct Row: Equatable, Sendable {
    var name: String
    var artist: String
    var kind: String

    init?(_ label: String) {
      guard let match = label.wholeMatch(of: /(.+) \(([^()]+)\)/) else { return nil }
      let whole = String(match.1)
      kind = String(match.2).lowercased()
      if let link = whole.range(of: " by ", options: .backwards)
        ?? whole.range(of: " von ", options: .backwards)
      {
        (name, artist) = (String(whole[..<link.lowerBound]), String(whole[link.upperBound...]))
      } else {
        (name, artist) = (whole, "")
      }
    }

    /// ⇧↩ does nothing for a person, a profile or a whole kind of music.
    var isPlayable: Bool {
      !["artist", "künstler", "profil", "genre", "podcast"].contains(where: kind.contains)
    }
  }

  /// A mix that was made for just that, else the song or list whose name and artist fit best, else what Spotify puts first.
  static func best(_ rows: [Row], for words: String) -> Int? {
    let asked = Names.words(words).filter {
      !["by", "von", "the", "a", "der", "die", "das", "some", "music", "musik"].contains($0)
    }
    let playable = rows.indices.filter { rows[$0].isPlayable }
    let mix = playable.first { index in
      guard rows[index].artist == "Spotify", !asked.isEmpty else { return false }
      let has = Names.words(rows[index].name)
      return asked.allSatisfy { word in has.contains { Names.alike(word, $0) } }
    }
    if let mix { return mix }
    // "Wildberry Lillet by Nina Chuba": the word between them is in no name, except in "Rave Remix by …".
    let words = Names.plain(words).split(separator: " ").filter {
      !["by", "von", "from"].contains($0)
    }
    .joined(separator: " ")
    let fits = playable.prefix(12).map { index -> (Int, Double) in
      // Its name alone, or with whoever sings it.
      let row = rows[index]
      return (
        index, max(Names.fit(words, row.name), Names.fit(words, "\(row.name) \(row.artist)"))
      )
    }
    // The first of the best: Spotify knows which of two with the same name people mean.
    if let best = fits.map(\.1).max(), best >= 0.6 { return fits.first { $0.1 == best }?.0 }
    return playable.first
  }

  private struct Search: Equatable {
    var words: String
    var rows: [Row]
    var selected: Int?
  }

  /// What the quick search shows right now. Nil when it isn't open, or when Spotify says nothing about itself.
  private func search() async -> Search? {
    guard let pid = Player.spotify.running?.processIdentifier,
      let tree = try? await reader.snapshot(
        AXSnapshotOptions(
          target: .process(pid), maxElements: 500, timeLimit: .milliseconds(900),
          allowsCached: false)),
      let field = tree.elements.first(where: { $0.role == "ComboBox" })
    else { return nil }
    let lines = tree.elements.filter { $0.role == "StaticText" }
      .compactMap { element in Row(element.label).map { ($0, element) } }
    return Search(
      words: field.value ?? "", rows: lines.map(\.0),
      selected: lines.firstIndex { $0.1.isSelected || $0.1.isFocused })
  }

  private func search(
    within time: Duration, _ isRight: (Search) -> Bool
  ) async throws -> Search? {
    let end = ContinuousClock.now + time
    while ContinuousClock.now < end {
      if let now = await search(), isRight(now) { return now }
      try await Task.sleep(for: .milliseconds(30))
    }
    return nil
  }

  /// Its quick search (⌘K) finds anything, and ⇧↩ plays the line that's selected. Before the results are there the same key only goes on with the last
  /// song, so it's pressed when the right line is on the screen and selected, and not earlier.
  private func playInSpotify(_ words: String) async throws -> DirectMoveResult {
    let isNew = Player.spotify.running == nil
    try await bringToFront(.spotify)
    let heard = Heard(Self.songs(.spotify))
    defer { heard.stop() }
    if isNew { try await Task.sleep(for: .milliseconds(2500)) }
    try await key("super+k")
    if try await search(within: .milliseconds(isNew ? 4000 : 1500), { _ in true }) == nil {
      // Once more: a window that has just come up doesn't hear the first key.
      try await key("super+k")
      _ = try await search(within: .milliseconds(1500)) { _ in true }
    }
    try front()
    _ = try await actuator.perform(.type(words), speed: .fast)
    let wanted = Names.plain(words)
    if let found = try await search(
      within: .milliseconds(4000), { Names.plain($0.words) == wanted && !$0.rows.isEmpty }),
      let choice = Self.best(found.rows, for: words)
    {
      let line = found.rows[choice]
      for _ in 0..<max(0, choice - (found.selected ?? 0)) { try await key("Down") }
      let isSelected = try await search(within: .milliseconds(900)) { now in
        now.selected.map { now.rows.indices.contains($0) && now.rows[$0] == line } ?? false
      }
      if isSelected != nil {
        heard.forget()
        try await key("shift+Return")
        if let song = await heard.first(within: .milliseconds(2500)) {
          try? await key("escape")
          return DirectMoveResult(Self.said(line, song))
        }
      }
    }
    try? await key("escape")
    // It didn't say that anything plays. The results are the next best thing.
    try await open("spotify:search:", words, .spotify)
    return DirectMoveResult(
      say(
        "The results for “\(words)” are on the screen, but nothing plays yet.",
        "Hier sind die Treffer für „\(words)“, aber es läuft noch nichts."), isOnlyAStep: true)
  }

  /// "Playing Brazilian Funk Club Mix. It begins with …": a mix has a name of its own.
  static func said(_ line: Row, _ song: Song) -> String {
    guard Names.fit(line.name, song.name) < 0.5, !Names.plain(line.name).isEmpty else {
      return song.said
    }
    let first =
      song.artist.isEmpty
      ? song.name : say("\(song.name) by \(song.artist)", "\(song.name) von \(song.artist)")
    return say(
      "Playing “\(line.name)”, first \(first).", "Es läuft „\(line.name)“, zuerst \(first).")
  }

  // MARK: Music

  private func playInMusic(_ words: String) async throws -> DirectMoveResult {
    let isNew = Player.music.running == nil
    try await bringToFront(.music)
    if isNew { try await Task.sleep(for: .seconds(2)) }
    let heard = Heard(Self.songs(.music))
    defer { heard.stop() }
    let text = Scripts.quoted(words)
    let script = """
      tell application id "\(Player.music.rawValue)"
        set lists to (every user playlist whose name contains \(text))
        if (count of lists) > 0 then
          play item 1 of lists
          return "yes"
        end if
        set found to (search library playlist 1 for \(text))
        if (count of found) > 0 then
          play item 1 of found
          return "yes"
        end if
        return "no"
      end tell
      """
    if try await MainActor.run(body: { try Scripts.run(script, app: "Music").stringValue }) == "yes"
    {
      let song = await heard.first(within: .seconds(3))
      return DirectMoveResult(song?.said ?? say("Playing “\(words)”.", "Es läuft „\(words)“."))
    }
    try await open("music://music.apple.com/search?term=", words, .music)
    return DirectMoveResult(
      "“\(words)” isn't in the library. The results of the search are on the screen.",
      isOnlyAStep: true)
  }

  // MARK: Hands

  private func open(_ link: String, _ words: String, _ player: Player) async throws {
    guard let text = words.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
      let url = URL(string: link + text),
      let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: player.rawValue)
    else { throw DirectMoveError.failed("\(player.name) isn't installed.") }
    let setup = NSWorkspace.OpenConfiguration()
    setup.activates = true
    _ = try await NSWorkspace.shared.open([url], withApplicationAt: app, configuration: setup)
  }

  private func bringToFront(_ player: Player) async throws {
    guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: player.rawValue)
    else {
      throw DirectMoveError.failed("\(player.name) isn't installed.")
    }
    let setup = NSWorkspace.OpenConfiguration()
    setup.activates = true
    _ = try await NSWorkspace.shared.openApplication(at: app, configuration: setup)
    let end = ContinuousClock.now + .seconds(8)
    while player.running?.isActive != true, ContinuousClock.now < end {
      try await Task.sleep(for: .milliseconds(20))
    }
    guard player.running?.isActive == true else {
      throw DirectMoveError.failed("\(player.name) didn't come to the front.")
    }
  }

  /// What's typed is only for the player.
  private func front() throws {
    guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Player.spotify.rawValue
    else {
      throw DirectMoveError.failed("Something else came to the front, so nothing was typed.")
    }
  }

  private func key(_ chord: String) async throws {
    try front()
    _ = try await actuator.perform(.key(chord: chord, count: 1), speed: .fast)
  }
}

/// Keeps what's announced until somebody asks for it.
private final class Heard: Sendable {
  private let songs = Shared<[SongStarter.Song]>([])
  private let work: Task<Void, Never>

  init(_ stream: AsyncStream<SongStarter.Song>) {
    work = Task { [songs] in for await song in stream { songs.update { $0.append(song) } } }
  }

  func stop() { work.cancel() }
  /// Only what's announced from now on counts.
  func forget() { songs.value = [] }

  func first(within time: Duration) async -> SongStarter.Song? {
    let end = ContinuousClock.now + time
    while ContinuousClock.now < end {
      if let song = songs.value.first { return song }
      try? await Task.sleep(for: .milliseconds(15))
    }
    return songs.value.first
  }
}
