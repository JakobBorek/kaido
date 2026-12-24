import Foundation
import WingsuitCore

/// The installed apps by their spoken names.
struct AppNames: Sendable {
  private let exact: [String: AppCandidate]
  /// Beginnings of longer names: "visual studio" isn't finished while there's a "visual studio code".
  private let beginnings: Set<String>

  init(_ apps: [AppCandidate]) {
    var exact: [String: AppCandidate] = [:]
    var beginnings: Set<String> = []
    for app in apps {
      let words = Speech.tokens(app.name, isSettled: true).map(\.key)
      guard !words.isEmpty else { continue }
      for start in 0..<(words.count > 1 && Self.makers.contains(words[0]) ? 2 : 1) {
        // "Chrome" is enough for "Google Chrome".
        let name = words[start...]
        let key = name.joined(separator: " ")
        if exact[key] == nil || start == 0 { exact[key] = app }
        for count in name.indices.dropFirst() {
          beginnings.insert(name[name.startIndex..<count].joined(separator: " "))
        }
      }
    }
    self.exact = exact
    self.beginnings = beginnings
  }

  private static let makers: Set<String> = ["google", "microsoft", "adobe", "apple", "jetbrains"]

  enum Match {
    case none
    /// A longer name begins like this.
    case open(AppCandidate?)
    case certain(AppCandidate)
  }

  func match(_ words: ArraySlice<Token>) -> Match {
    let key = words.map(\.key).joined(separator: " ")
    guard !key.isEmpty else { return .none }
    if beginnings.contains(key) { return .open(exact[key]) }
    return exact[key].map(Match.certain) ?? .none
  }
}
