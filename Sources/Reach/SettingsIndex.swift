import Foundation

/// Every setting of macOS, by name. System Settings has lists of all its pages, options and the words people use for them, in every language,
/// for its own search field. With those, any of them is one step away.
struct SettingsIndex: Sendable {
  struct Entry: Hashable, Sendable {
    var title: String
    /// "displays, screens, sleep, wake": what else people call it.
    var words: Set<String>
    var page: String
    /// The part of the page.
    var anchor: String?

    var address: URL? {
      URL(string: "x-apple.systempreferences:\(page)" + (anchor.map { "?\($0)" } ?? ""))
    }
  }

  let entries: [Entry]

  init(_ entries: [Entry]) { self.entries = entries }

  static let folder = URL(filePath: "/System/Library/ExtensionKit/Extensions")

  /// Reads the lists, in the languages of the user and in English. A tenth of a second, once.
  init(reading folder: URL = Self.folder, languages: [String] = Locale.preferredLanguages) {
    let files = FileManager.default
    var entries: [Entry] = []
    var wanted = languages.prefix(3).flatMap { language -> [String] in
      let short = String(language.prefix { $0 != "-" && $0 != "_" })
      return [language.replacing("-", with: "_"), short]
    }
    if !wanted.contains("en") { wanted.append("en") }
    let pages = (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    for page in pages where page.pathExtension == "appex" {
      let contents = page.appending(path: "Contents")
      guard let info = Self.plist(contents.appending(path: "Info.plist")),
        let id = info["CFBundleIdentifier"] as? String,
        let kind = info["EXAppExtensionAttributes"] as? [String: Any],
        kind["EXExtensionPointIdentifier"] as? String == "com.apple.Settings.extension.ui"
      else { continue }
      let details = kind["SettingsExtensionAttributes"] as? [String: Any] ?? [:]
      guard details["allowsXAppleSystemPreferencesURLScheme"] as? Bool == true else { continue }
      let resources = contents.appending(path: "Resources")
      var names = Set(Self.commonNames[id] ?? [])
      let table = Self.plist(resources.appending(path: "InfoPlist.loctable")) ?? [:]
      for language in wanted {
        if let words = table[language] as? [String: Any],
          let name = words["CFBundleDisplayName"] as? String ?? words["CFBundleName"] as? String
        {
          names.insert(name)
        }
      }
      if let name = info["CFBundleDisplayName"] as? String, !name.contains("Extension") {
        names.insert(name)
      }
      entries += names.map { Entry(title: $0, words: [], page: id) }
      guard let file = details["searchTermsFileName"] as? String else { continue }
      for language in Set(wanted) {
        let list = resources.appending(path: "\(language).lproj/\(file).searchTerms")
        for (anchor, value) in Self.plist(list) ?? [:] {
          let strings = (value as? [String: Any])?["localizableStrings"] as? [[String: Any]] ?? []
          for string in strings {
            guard let title = string["title"] as? String, !title.isEmpty else { continue }
            let words = (string["index"] as? String ?? "").split(separator: ",")
              .map { Names.plain(String($0)) }.filter { !$0.isEmpty }
            entries.append(Entry(title: title, words: Set(words), page: id, anchor: anchor))
          }
        }
      }
    }
    self.entries = entries
  }

  private static func plist(_ file: URL) -> [String: Any]? {
    guard let data = try? Data(contentsOf: file) else { return nil }
    return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
  }

  /// "Display settings", "Einstellungen für den Sperrbildschirm": what's left is the name of the page.
  static func subject(_ said: String) -> String {
    let filler: Set<String> = [
      "settings", "setting", "preferences", "preference", "options", "option", "system", "page",
      "pane", "einstellung", "einstellungen", "systemeinstellungen", "optionen", "seite", "macos",
      "bereich",
    ]
    let words = Names.plain(said).split(separator: " ").map(String.init)
    let rest = words.filter { !filler.contains($0) }.map { word in
      // "Bildschirmeinstellungen"
      for end in ["einstellungen", "settings"]
      where word.hasSuffix(end) && word.count > end.count + 2 {
        return String(word.dropLast(end.count))
      }
      return word
    }
    return rest.joined(separator: " ")
  }

  func find(_ said: String, atLeast limit: Double = 0.6) -> Entry? {
    let wanted = Self.subject(said)
    guard !wanted.isEmpty else { return nil }
    var best: (entry: Entry, score: Double)?
    for entry in entries {
      let score = score(wanted, entry)
      guard score >= limit, score > best?.score ?? 0 else { continue }
      best = (entry, score)
    }
    return best?.entry
  }

  func near(_ said: String) -> [String] {
    let wanted = Self.subject(said)
    let scored = entries.map { ($0.title, score(wanted, $0)) }.filter { $0.1 > 0.3 }
      .sorted { $0.1 > $1.1 }
    var seen: Set<String> = []
    return scored.map(\.0).filter { seen.insert($0).inserted }.prefix(8).map { $0 }
  }

  private func score(_ wanted: String, _ entry: Entry) -> Double {
    var score = Names.fit(wanted, entry.title)
    // A whole page before one line on some page, when both are called the same.
    if entry.anchor == nil { score += 0.02 }
    // Accessibility has half of all options, and many are called like the ordinary one.
    if entry.page.contains("Accessibility") { score -= 0.03 }
    guard !entry.words.isEmpty, score < 0.9 else { return score }
    if entry.words.contains(wanted) { return max(score, 0.72) }
    let asked = Names.words(wanted).filter { $0.count > 2 }
    guard !asked.isEmpty else { return score }
    let known = asked.count { word in
      entry.words.contains { list in
        list.split(separator: " ").contains { Names.alike(word, String($0)) }
      }
    }
    return max(score, Double(known) / Double(asked.count) * 0.62 + score * 0.1)
  }

  /// What people say for a page, and options that aren't in macOS's own lists.
  private static let commonNames: [String: [String]] = [
    "com.apple.Displays-Settings.extension": ["Display", "Screen", "Resolution", "Bildschirm"],
    "com.apple.Desktop-Settings.extension": [
      "Dock", "Desktop", "Hot Corners", "Aktive Ecken", "Default Browser", "Default Web Browser",
      "Standardbrowser", "Widgets", "Schreibtisch", "Window Tiling",
    ],
    "com.apple.Keyboard-Settings.extension": [
      "Keyboard Shortcuts", "Shortcuts", "Tastaturkurzbefehle", "Key Repeat", "Dictation", "Diktat",
    ],
    "com.apple.Battery-Settings.extension": [
      "Battery", "Low Power Mode", "Stromsparmodus", "Energiesparmodus", "Charge Limit",
    ],
    "com.apple.wifi-settings-extension": ["Wi-Fi", "WLAN", "Internet"],
    "com.apple.Software-Update-Settings.extension": ["Update", "Updates", "Software Update"],
    "com.apple.settings.PrivacySecurity.extension": [
      "Privacy", "Security", "Permissions", "App Permissions", "Datenschutz", "Sicherheit",
    ],
    "com.apple.Trackpad-Settings.extension": [
      "Trackpad", "Gestures", "Trackpad Gestures", "Tap to Click", "Natural Scrolling",
      "Tracking Speed",
      "Scroll Direction", "Gesten",
    ],
    "com.apple.Mouse-Settings.extension": ["Mouse", "Mouse Speed", "Maus"],
    "com.apple.Wallpaper-Settings.extension": ["Wallpaper", "Background", "Hintergrundbild"],
    "com.apple.settings.Storage": ["Storage", "Disk Space", "Speicherplatz"],
    "com.apple.Focus-Settings.extension": ["Focus", "Do Not Disturb", "Fokus", "Nicht stören"],
    "com.apple.Localization-Settings.extension": ["Language", "Region", "Sprache"],
    "com.apple.Users-Groups-Settings.extension": ["Users", "Accounts", "Benutzer"],
    "com.apple.LoginItems-Settings.extension": ["Login Items", "Startup Apps", "Anmeldeobjekte"],
    "com.apple.Time-Machine-Settings.extension": ["Time Machine", "Backup"],
    "com.apple.Touch-ID-Settings.extension": ["Touch ID", "Fingerprint", "Fingerabdruck"],
    "com.apple.Notifications-Settings.extension": ["Notifications", "Mitteilungen"],
    "com.apple.NetworkExtensionSettingsUI.NESettingsUIExtension": ["VPN"],
    "com.apple.ControlCenter-Settings.extension": ["Control Center", "Kontrollzentrum"],
    "com.apple.systempreferences.GeneralSettings": ["General", "Allgemein"],
    "com.apple.Internet-Accounts-Settings.extension": ["Internet Accounts", "Mail Accounts"],
    "com.apple.Game-Center-Settings.extension": ["Game Center"],
    "com.apple.Game-Controller-Settings.extension": ["Game Controllers"],
    "com.apple.Startup-Disk-Settings.extension": ["Startup Disk", "Startvolume"],
  ]
}
