import AppKit
import Safety

/// What ⌘V would insert, so a password never gets into a field by accident.
enum Clipboard {
  static func look(_ board: NSPasteboard = .general) -> SafetyRules.Pasteboard {
    let types = Set((board.types ?? []).map(\.rawValue))
    // The mark password managers have agreed on.
    guard !types.contains("org.nspasteboard.ConcealedType") else { return .secret }
    // Looking must not make macOS ask the user something.
    guard board.accessBehavior != .ask, board.accessBehavior != .alwaysDeny else { return .unknown }
    return board.string(forType: .string).map { .text(String($0.prefix(20_000))) } ?? .other
  }
}
