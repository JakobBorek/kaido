import WingsuitCore

/// "Set the brightness to 10" is about the photo when there's a slider for it, and "play Slow River" about the video on the page. Then a quick
/// command would be quick and wrong, and somebody has to look.
extension InstantGrammar {
  func isAboutTheScreen(_ command: InstantCommand) -> Bool {
    switch command {
    case .direct(.change(let change, _, _)):
      guard let names = Self.controls[change], let screen = screen(),
        // There it's the same switch, only slower.
        screen.app.bundleID != "com.apple.systempreferences"
      else { return false }
      let kinds: Set = [
        "Slider", "CheckBox", "Switch", "RadioButton", "PopUpButton", "Incrementor",
      ]
      return screen.elements.contains { element in
        kinds.contains(element.role) && names.contains { Self.words(element.label).contains($0) }
      }
    case .direct(.go(let name, .folder?)):
      guard let screen = screen(), screen.app.bundleID != "com.apple.finder" else { return false }
      return screen.elements.contains {
        $0.isPressable && Self.words($0.label) == Self.words(name)
      }
    case .direct(.play(let words, nil)):
      guard let screen = screen(), !Self.players.contains(screen.app.bundleID ?? "") else {
        return false
      }
      if let url = screen.url?.lowercased(), Self.videoSites.contains(where: url.contains) {
        return true
      }
      let wanted = Self.words(words)
      return screen.elements.contains { $0.isPressable && Self.words($0.label).contains(wanted) }
    case .toggleFullScreen:
      // The button of a video, not the window around it.
      return screen()?.elements.contains { element in
        element.isPressable
          && ["full screen", "fullscreen", "vollbild"].contains {
            Self.words(element.label).contains($0)
          }
      } ?? false
    default: return false
    }
  }

  private static func words(_ text: String) -> String {
    Words(text).all.map(\.text).joined(separator: " ")
  }

  private static let controls: [MacChange: [String]] = [
    .brightness: ["brightness", "helligkeit"],
    .darkMode: [
      "dark mode", "dark theme", "dark appearance", "dunkelmodus", "dunkles design", "dark",
    ],
    .wifi: ["wi - fi", "wifi", "wlan"], .bluetooth: ["bluetooth"], .nightShift: ["night shift"],
    .trueTone: ["true tone"],
  ]
  private static let players: Set = ["com.spotify.client", "com.apple.Music"]
  private static let videoSites = [
    "youtube.", "netflix.", "twitch.", "vimeo.", "primevideo.", "disneyplus.", "soundcloud.",
    "tv.apple.",
  ]
}
