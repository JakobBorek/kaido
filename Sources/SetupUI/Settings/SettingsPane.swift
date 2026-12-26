import WingsuitCore

/// The sections of the Settings window, in the order of the sidebar. Each thing is in one place only: which AI works, what it knows
/// from the user, how it hears, how the app behaves, what it costs, and what it may see.
public enum SettingsPane: String, Sendable, Hashable, CaseIterable, Identifiable {
  case models, teach, coding, voice, general, usage, privacy, about
  case developer

  public var id: String { rawValue }

  var title: String {
    switch self {
    case .models: "AI Models"
    case .teach: "Teach \(AppIdentity.name)"
    case .coding: "Coding & Phone"
    case .voice: "Voice"
    case .general: "General"
    case .usage: "Usage"
    case .privacy: "Privacy"
    case .about: "About"
    case .developer: "Developer"
    }
  }

  var symbol: String {
    switch self {
    case .models: "cpu"
    case .teach: "graduationcap"
    case .coding: "chevron.left.forwardslash.chevron.right"
    case .voice: "waveform"
    case .general: "gearshape"
    case .usage: "chart.bar"
    case .privacy: "hand.raised"
    case .about: "info.circle"
    case .developer: "hammer"
    }
  }

  /// What people look for that isn't in the title.
  private var keywords: [String] {
    switch self {
    case .models:
      [
        "engine", "claude", "chatgpt", "api key", "local", "offline", "on this mac", "model",
        "download", "custom server", "address", "provider", "openai", "google", "gemini",
        "openrouter", "ollama", "lm studio", "price", "speed", "fast mode", "fastest", "plan",
      ]
    case .teach:
      [
        "skills", "custom instructions", "memory", "remember", "learning", "watch me",
        "demonstrations", "recordings", "training", "writing style", "email", "tone", "persona",
        "personality", "manner", "paste", "how to", "workflow",
      ]
    case .coding:
      [
        "codex", "claude code", "project", "programming", "developer folder", "agent-bridge",
        "telegram", "iphone", "notifications", "bot", "remote", "message me",
      ]
    case .voice:
      [
        "microphone", "speech", "spoken replies", "listen", "talk", "recognition", "hey kaido",
        "words", "vocabulary", "music", "headphones", "airpods", "bluetooth",
      ]
    case .general:
      [
        "dock icon", "sounds", "position", "corner", "keyboard shortcut", "hotkey", "keys", "stop",
        "escape", "setup", "appearance", "dark mode", "light mode", "theme", "action speed",
        "cursor", "deliberate", "balanced",
      ]
    case .usage: ["budget", "cost", "money", "dollars", "week", "spending", "limit"]
    case .privacy:
      [
        "session logs", "logs", "data", "permissions", "screen recording", "accessibility",
        "delete",
      ]
    case .about:
      [
        "version", "updates", "new", "go back", "older", "release", "notes", "licences",
        "licenses", "open source", "acknowledgements", "developer mode",
      ]
    case .developer: ["source", "github", "remix", "steps", "open source"]
    }
  }

  func matches(_ search: String) -> Bool {
    let words = search.split(whereSeparator: \.isWhitespace)
    return words.allSatisfy { word in
      ([title] + keywords).contains { $0.localizedStandardContains(word) }
    }
  }
}
