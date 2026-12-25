import WingsuitCore

/// The sections of the Settings window, in the order of the sidebar.
public enum SettingsPane: String, Sendable, Hashable, CaseIterable, Identifiable {
  case general, engine, speed, voice, skills, style, usage, learning, privacy, shortcuts, updates,
    about
  case developer

  public var id: String { rawValue }

  var title: String {
    switch self {
    case .general: "General"
    case .engine: "Engine"
    case .speed: "Speed"
    case .voice: "Voice"
    case .skills: "Skills"
    case .style: "Writing Style"
    case .usage: "Usage"
    case .learning: "Learning"
    case .privacy: "Privacy"
    case .shortcuts: "Shortcuts"
    case .updates: "Updates"
    case .about: "About"
    case .developer: "Developer"
    }
  }

  var symbol: String {
    switch self {
    case .general: "gearshape"
    case .engine: "cpu"
    case .speed: "gauge.with.dots.needle.67percent"
    case .voice: "waveform"
    case .skills: "graduationcap"
    case .style: "signature"
    case .usage: "chart.bar"
    case .learning: "brain"
    case .privacy: "hand.raised"
    case .shortcuts: "keyboard"
    case .updates: "arrow.down.circle"
    case .about: "info.circle"
    case .developer: "hammer"
    }
  }

  /// What people look for that isn't in the title.
  private var keywords: [String] {
    switch self {
    case .general:
      [
        "dock icon", "sounds", "position", "corner", "session logs", "custom instructions",
        "keyboard shortcut", "setup", "appearance", "dark mode", "light mode", "theme",
      ]
    case .engine:
      [
        "claude", "api key", "local", "model", "download", "custom server", "address", "advanced",
        "provider", "openai", "google", "gemini", "openrouter", "price",
      ]
    case .speed: ["model speed", "action speed", "fastest", "deliberate", "balanced", "cursor"]
    case .voice: ["microphone", "speech", "spoken replies", "listen", "talk", "recognition"]
    case .skills: ["teach", "learn", "instructions", "paste", "how to", "workflow"]
    case .style: ["email", "write", "tone", "persona", "personality", "ghostwrite", "manner"]
    case .developer: ["source", "github", "remix", "steps", "log", "open source"]
    case .usage: ["budget", "cost", "money", "dollars", "week", "spending", "limit"]
    case .learning: ["training", "recordings", "demonstrations", "roll back"]
    case .privacy:
      ["logs", "data", "permissions", "screen recording", "accessibility", "microphone", "delete"]
    case .shortcuts: ["keyboard", "hotkey", "stop", "escape", "keys"]
    case .updates: ["version", "new", "go back", "older", "release", "notes"]
    case .about: ["version", "licences", "licenses", "open source", "acknowledgements"]
    }
  }

  func matches(_ search: String) -> Bool {
    let words = search.split(whereSeparator: \.isWhitespace)
    return words.allSatisfy { word in
      ([title] + keywords).contains { $0.localizedStandardContains(word) }
    }
  }
}
