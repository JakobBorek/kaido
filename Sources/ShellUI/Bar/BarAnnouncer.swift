import SwiftUI
import WingsuitCore

/// What VoiceOver says when the bar's state changes.
struct BarNews: Equatable, Sendable {
  var phase: ShellPhase
  var status: String

  /// Nil when there's nothing to say. Reviews are announced by their card.
  var announcement: String? {
    // The step number would interrupt with every turn.
    let text = status.components(separatedBy: " · Step ").first ?? status
    switch phase {
    case .needsReview: return nil
    case .acting: return "\(AppIdentity.name) is acting: \(Self.lowercasedStart(text))"
    case .thinking:
      return text.isEmpty || text == "Thinking"
        ? "\(AppIdentity.name) is thinking"
        : "\(AppIdentity.name) is thinking: \(Self.lowercasedStart(text))"
    case .listening: return "\(AppIdentity.name) is listening"
    case .paused, .idle: return text.isEmpty ? nil : text
    }
  }

  /// "Opening Safari" becomes "opening Safari", but names and acronyms stay as they are.
  static func lowercasedStart(_ text: String) -> String {
    guard let first = text.split(separator: " ").first, first.count > 1,
      first.dropFirst().allSatisfy(\.isLowercase)
    else { return text }
    return text.prefix(1).lowercased() + text.dropFirst()
  }
}

@MainActor
enum BarAnnouncer {
  static func post(_ text: String) {
    guard NSWorkspace.shared.isVoiceOverEnabled else { return }
    AccessibilityNotification.Announcement(text).post()
  }
}
