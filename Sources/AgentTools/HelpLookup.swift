import Foundation
import WingsuitCore

/// Read-only. The agent must use its usual reviewed actions to open any resulting menu item.
public struct HelpLookup: Sendable {
  private let actions: any AccessibilityActing

  public init(_ actions: any AccessibilityActing) { self.actions = actions }

  public func guidance(for task: String, pid: Int32?) async throws -> String {
    try Task.checkCancellation()
    let paths = try await actions.menuItems(pid: pid)
    try Task.checkCancellation()
    let words = Set(Self.tokens(task).filter { $0.count > 1 })
    var matches: [(Int, [String])] = []
    var help: [[String]] = []
    var seen = Set<[String]>()
    for path in paths {
      guard let first = path.first, let last = path.last, !last.isEmpty else { continue }
      let titles = path.prefix(6).map { String($0.prefix(80)) }
      guard seen.insert(titles).inserted else { continue }
      let isHelp = Self.tokens(first).contains { Self.helpTitles.contains($0) }
      let score =
        words.intersection(Self.tokens(path.joined(separator: " "))).count
        + words.intersection(Self.tokens(last)).count
      if score > 0 { matches.append((score, titles)) }
      if isHelp { help.append(titles) }
    }
    let ranked = matches.sorted { $0.0 > $1.0 }.prefix(6).map(\.1)
    let hints = ranked + help.filter { !ranked.contains($0) }.prefix(3)
    let advice = "Check the app’s Help menu or its published documentation before guessing."
    guard !hints.isEmpty else { return advice }
    return try advice + "\n" + QuotedData.encode(hints, label: "menu path")
  }

  private static let helpTitles: Set<String> = [
    "help", "hilfe", "ajuda", "aide", "ayuda", "aiuto", "hulp", "помощь",
    "справка",
    "ヘルプ", "帮助", "說明", "도움말",
  ]

  private static func tokens(_ text: String) -> [String] {
    text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
      .components(separatedBy: .alphanumerics.inverted).filter { !$0.isEmpty }
  }
}
