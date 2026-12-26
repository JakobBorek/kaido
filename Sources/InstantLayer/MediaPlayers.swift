import AppKit
import CoreAudio
import WingsuitCore

protocol MediaControlling: Sendable {
  func run(_ command: MediaCommand) async throws
  /// A player that can be told a time is in front or playing.
  var canSeek: Bool { get }
}

/// Spotify and Music by script, everything else by the keys on the keyboard.
struct SystemMedia: MediaControlling {
  enum Player: String, CaseIterable {
    case spotify = "com.spotify.client"
    case music = "com.apple.Music"

    var name: String { self == .spotify ? "Spotify" : "Music" }
    static func named(_ name: String) -> Player? {
      let name = name.lowercased()
      return allCases.first { name.contains($0.name.lowercased()) }
    }
    var running: NSRunningApplication? {
      NSRunningApplication.runningApplications(withBundleIdentifier: rawValue).first
    }
    /// Asks the sound system, not the app, so it needs no permission.
    var isPlaying: Bool { running.map { SoundUse.isPlaying($0.processIdentifier) } ?? false }
  }

  /// The one that's playing, else the one in front, else whichever is open.
  private var current: Player? {
    Player.allCases.first { $0.isPlaying } ?? Player.allCases.first { $0.running?.isActive == true }
      ?? Player.allCases.first { $0.running != nil }
  }

  var canSeek: Bool {
    Player.allCases.contains { $0.running?.isActive == true || $0.isPlaying }
  }

  func run(_ command: MediaCommand) async throws {
    // Whoever asks for music wants to hear it, and as loud as they've set it.
    defer { SoundDucker.shared.end() }
    switch command {
    case .playPause: try press(16)
    case .next: try press(17)
    case .previous: try press(18)
    case .seek(let seconds):
      try await script { _ in "set player position to \(Self.number(max(0, seconds)))" }
    case .skip(let seconds):
      try await script { _ in "set player position to (player position + (\(Self.number(seconds))))"
      }
    case .search(let text, let app): try await search(text, app)
    }
  }

  /// Only digits, a point and a minus ever get into a script.
  static func number(_ value: Double) -> String { String(format: "%.1f", locale: nil, value) }

  static func searchAddress(_ text: String, _ player: Player) -> URL? {
    guard let words = text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else {
      return nil
    }
    return URL(
      string: player == .spotify
        ? "spotify:search:\(words)" : "music://music.apple.com/search?term=\(words)")
  }

  private func search(_ text: String, _ app: String?) async throws {
    let player: Player
    if let app {
      guard let named = Player.named(app) else {
        throw ActuationError.failed(
          "That only works for Spotify and Music. Search in the app itself.")
      }
      player = named
    } else {
      player = current ?? .spotify
    }
    guard let address = Self.searchAddress(text, player),
      let place = NSWorkspace.shared.urlForApplication(withBundleIdentifier: player.rawValue)
    else { throw ActuationError.failed("\(player.name) isn't installed.") }
    let setup = NSWorkspace.OpenConfiguration()
    setup.activates = true
    _ = try await NSWorkspace.shared.open([address], withApplicationAt: place, configuration: setup)
  }

  @MainActor
  private func script(_ command: @Sendable (Player) -> String) throws {
    guard let player = current else {
      throw ActuationError.failed(
        "Neither Spotify nor Music is open. In another player, click its progress bar at the right place."
      )
    }
    var problem: NSDictionary?
    NSAppleScript(source: "tell application id \"\(player.rawValue)\" to \(command(player))")?
      .executeAndReturnError(&problem)
    guard let problem else { return }
    throw ActuationError.failed(
      problem[NSAppleScript.errorNumber] as? Int == -1743
        ? "macOS doesn't let \(AppIdentity.name) control \(player.name) yet. Switch it on in System Settings, Privacy & Security, Automation."
        : "\(player.name) didn't take the new position.")
  }

  /// The media keys reach whichever app is playing.
  private func press(_ key: Int) throws {
    guard CGPreflightPostEventAccess() else { throw ActuationError.notPermitted }
    for (state, flags) in [(0xA, 0xA00), (0xB, 0xB00)] {
      let event = NSEvent.otherEvent(
        with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: UInt(flags)),
        timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
        data1: (key << 16) | (state << 8), data2: -1)
      guard let cgEvent = event?.cgEvent else {
        throw ActuationError.failed("The media key couldn't be pressed.")
      }
      cgEvent.setIntegerValueField(.eventSourceUserData, value: SyntheticEvent.tag)
      cgEvent.post(tap: .cghidEventTap)
    }
  }
}

/// Which apps are making sound right now.
enum SoundUse {
  static func isPlaying(_ pid: pid_t) -> Bool {
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
      mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var (pid, object) = (pid, AudioObjectID(kAudioObjectUnknown))
    var size = UInt32(MemoryLayout<AudioObjectID>.size)
    guard
      AudioObjectGetPropertyData(
        AudioObjectID(kAudioObjectSystemObject), &address, UInt32(MemoryLayout<pid_t>.size), &pid,
        &size, &object) == noErr, object != kAudioObjectUnknown
    else { return false }
    address.mSelector = kAudioProcessPropertyIsRunningOutput
    var isRunning: UInt32 = 0
    size = UInt32(MemoryLayout<UInt32>.size)
    return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &isRunning) == noErr
      && isRunning != 0
  }
}
