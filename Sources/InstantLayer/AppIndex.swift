import Foundation
import WingsuitCore

/// The installed apps under every name people use for them. Built once, then answers from memory.
struct AppIndex: Sendable {
  struct App: Sendable {
    var candidate: AppCandidate
    /// Every name the app calls itself.
    var names: [String]
  }

  let apps: [AppCandidate]
  private var exact: [String: Int] = [:]
  private var squeezed: [String: Int] = [:]

  init(_ apps: [App]) {
    self.apps = apps.map(\.candidate)
    // Earlier entries win, so an app's own name always beats another app's nickname.
    for (index, app) in apps.enumerated() {
      for name in app.names { add(name, index) }
      if let bundleID = app.candidate.bundleID { add(bundleID, index) }
    }
    for (index, app) in apps.enumerated() {
      for name in app.names { for short in Self.shortForms(of: name) { add(short, index) } }
      for nickname in Self.nicknames[app.candidate.bundleID ?? ""] ?? [] { add(nickname, index) }
    }
  }

  private mutating func add(_ name: String, _ index: Int) {
    let key = Self.key(name)
    guard !key.isEmpty else { return }
    exact[key] = exact[key] ?? index
    let tight = key.replacing(" ", with: "")
    squeezed[tight] = squeezed[tight] ?? index
  }

  func resolve(_ name: String) -> AppCandidate? {
    let key = Self.key(name)
    guard !key.isEmpty else { return nil }
    if let index = exact[key] { return found(index, 1) }
    // "face time", "garage band"
    if let index = squeezed[key.replacing(" ", with: "")] { return found(index, 0.97) }
    return closest(to: key)
  }

  private func found(_ index: Int, _ confidence: Double) -> AppCandidate {
    var candidate = apps[index]
    candidate.confidence = confidence
    return candidate
  }

  /// Slips of the tongue or the keyboard: a letter off in a longer word. Short names must be exact,
  /// because at four letters almost anything is one letter away from something.
  private func closest(to key: String) -> AppCandidate? {
    let letters = Array(key)
    guard letters.count >= 4 else { return nil }
    let allowed = letters.count >= 9 ? 2 : letters.count >= 6 ? 1 : 0
    var best: (index: Int, distance: Int)?
    var isTie = false
    if allowed > 0 {
      for (name, index) in exact where name.first == key.first {
        let other = Array(name)
        guard abs(other.count - letters.count) <= allowed else { continue }
        let distance = Self.distance(letters, other)
        guard distance <= allowed else { continue }
        if let current = best, current.distance <= distance {
          if current.distance == distance, current.index != index { isTie = true }
        } else {
          best = (index, distance)
          isTie = false
        }
      }
    }
    if let best, !isTie { return found(best.index, best.distance == 1 ? 0.9 : 0.86) }
    // "calc" for Calculator. Good enough for a tool call, not for acting on speech at once.
    let starting = Set(exact.filter { $0.key.hasPrefix(key) }.values)
    if starting.count == 1, let index = starting.first { return found(index, 0.8) }
    return nil
  }

  static func key(_ name: String) -> String {
    var words = Words.normalize(name).split { !($0.isLetter || $0.isNumber || $0 == ".") }
      .map(String.init)
    if words.count > 1, let first = words.first, articles.contains(first) {
      words.removeFirst()
    }
    if words.count > 1, let last = words.last, ["app", "application", "program"].contains(last) {
      words.removeLast()
    }
    return words.joined(separator: " ")
  }

  /// "Google Chrome" is Chrome, "Adobe Photoshop 2026" is Photoshop and Adobe Photoshop.
  private static func shortForms(of name: String) -> [String] {
    let words = key(name).split(separator: " ").map(String.init)
    let isYear = { (word: String) in word.allSatisfy { $0.isNumber || $0 == "." } }
    let withoutYear =
      words.count > 1 && words.last.map(isYear) == true ? words.dropLast() : words[...]
    let hasVendor = withoutYear.count > 1 && withoutYear.first.map(vendors.contains) == true
    let withoutVendor = hasVendor ? withoutYear.dropFirst() : withoutYear
    return Set([withoutYear, withoutVendor]).subtracting([words[...]])
      .map { $0.joined(separator: " ") }
  }

  /// Edits between two words, with swapped neighbours counting as one.
  static func distance(_ a: [Character], _ b: [Character]) -> Int {
    if a.isEmpty || b.isEmpty { return max(a.count, b.count) }
    var beforeLast = [Int](repeating: 0, count: b.count + 1)
    var last = Array(0...b.count)
    for i in 1...a.count {
      var row = [i] + [Int](repeating: 0, count: b.count)
      for j in 1...b.count {
        row[j] = min(last[j] + 1, row[j - 1] + 1, last[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
        if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] {
          row[j] = min(row[j], beforeLast[j - 2] + 1)
        }
      }
      (beforeLast, last) = (last, row)
    }
    return last[b.count]
  }

  /// English, German and Portuguese, as in "abra a calculadora".
  private static let articles: Set<String> = ["the", "my", "a", "an", "o", "den", "die", "das"]
  private static let vendors: Set<String> = ["google", "microsoft", "adobe", "apple", "mozilla"]

  /// What people say instead of the name, in the languages of this Mac's users.
  private static let nicknames: [String: [String]] = [
    "com.apple.systempreferences": [
      "settings", "system preferences", "preferences", "mac settings", "systemeinstellungen",
      "einstellungen", "ajustes", "definicoes", "definicoes do sistema",
    ],
    "com.apple.calculator": [
      "calc", "rechner", "taschenrechner", "calculadora",
    ],
    "com.apple.Notes": ["notizen", "notas"],
    "com.apple.mail": ["apple mail", "correio"],
    "com.apple.MobileSMS": ["imessage", "i message", "nachrichten", "mensagens"],
    "com.apple.iCal": ["ical", "kalender", "calendario"],
    "com.apple.Photos": ["fotos", "fotografias"],
    "com.apple.Music": ["itunes", "apple music", "musik", "musica"],
    "com.apple.Maps": ["apple maps", "karten", "mapas"],
    "com.apple.reminders": ["erinnerungen", "lembretes"],
    "com.apple.AppStore": ["appstore"],
    "com.apple.TextEdit": ["text editor"],
    "com.apple.QuickTimePlayerX": ["quicktime"],
    "com.apple.ActivityMonitor": ["task manager"],
    "com.apple.dt.Xcode": ["x code"],
    "com.microsoft.VSCode": ["vs code", "vscode", "code", "visual studio"],
    "com.microsoft.teams2": ["teams"],
    "com.googlecode.iterm2": ["iterm"],
    "net.whatsapp.WhatsApp": ["whats app"],
    "ru.keepcoder.Telegram": ["telegram"],
    "us.zoom.xos": ["zoom"],
  ]
}
