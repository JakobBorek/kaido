import CoreServices
import Foundation
import UniformTypeIdentifiers

/// Folders and files by the name people call them.
enum Folders {
  static func known(_ said: String, home: URL = FileManager.default.homeDirectoryForCurrentUser)
    -> URL?
  {
    let name = Names.plain(said)
    if said.hasPrefix("/") || said.hasPrefix("~") {
      let url = URL(filePath: (said as NSString).expandingTildeInPath)
      return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
    let small: Set = [
      "the", "my", "folder", "ordner", "den", "die", "das", "mein", "meine", "meinen", "in",
      "finder",
    ]
    let rest = name.split(separator: " ").map(String.init).filter { !small.contains($0) }
      .joined(separator: " ")
    let folders: [([String], String)] = [
      (["downloads", "download"], "Downloads"), (["documents", "dokumente"], "Documents"),
      (["desktop files", "schreibtisch"], "Desktop"),
      (["pictures", "bilder"], "Pictures"), (["movies", "filme"], "Movies"),
      (["home", "home directory", "benutzerordner"], ""),
      (["icloud drive", "icloud"], "Library/Mobile Documents/com~apple~CloudDocs"),
      (["library"], "Library"),
    ]
    if let path = folders.first(where: { $0.0.contains(rest) })?.1 {
      return home.appending(path: path)
    }
    // The desktop is a place of its own. Its folder is only meant when somebody says so.
    if rest == "desktop", name.contains("folder") || name.contains("ordner") {
      return home.appending(path: "Desktop")
    }
    if ["applications", "programme"].contains(rest) { return URL(filePath: "/Applications") }
    return nil
  }

  /// "youtube.com", but not "letter.pdf".
  static func website(_ name: String) -> URL? {
    guard name.wholeMatch(of: /(https?:\/\/)?([A-Za-z0-9-]+\.)+[A-Za-z]{2,}(\/\S*)?/) != nil,
      let url = URL(string: name.hasPrefix("http") ? name : "https://" + name),
      let host = url.host()
    else { return nil }
    let ends: Set = [
      "com", "org", "net", "de", "io", "ai", "app", "dev", "co", "uk", "fr", "es", "it", "nl", "ch",
      "at",
      "eu", "tv", "me", "info", "gov", "edu", "br", "pt", "pl", "se", "us", "ca", "jp", "shop",
      "xyz", "news",
    ]
    return ends.contains(host.split(separator: ".").last.map { $0.lowercased() } ?? "") ? url : nil
  }

  /// Files with these words in their name, the last used first. Spotlight answers from its index.
  static func files(_ said: String, most: Int = 20) -> [URL] {
    let words = Names.words(said).filter {
      $0.count > 1
        && !["the", "my", "file", "document", "datei", "dokument", "mein", "meine"].contains($0)
    }
    guard !words.isEmpty else { return [] }
    let parts = words.map { word in
      "kMDItemDisplayName == \"*\(word.filter { $0.isLetter || $0.isNumber })*\"cd"
    }
    let text =
      parts.joined(separator: " && ") + " && kMDItemContentTypeTree != \"com.apple.application\""
    guard let query = MDQueryCreate(kCFAllocatorDefault, text as CFString, nil, nil) else {
      return []
    }
    MDQuerySetSearchScope(query, [kMDQueryScopeHome] as CFArray, 0)
    MDQuerySetMaxCount(query, 200)
    guard MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [] }
    var found: [(url: URL, used: Date, fit: Double)] = []
    for index in 0..<MDQueryGetResultCount(query) {
      guard let raw = MDQueryGetResultAtIndex(query, index) else { continue }
      let item = Unmanaged<MDItem>.fromOpaque(raw).takeUnretainedValue()
      guard let path = MDItemCopyAttribute(item, kMDItemPath) as? String,
        !path.contains("/Library/"), !path.contains("/node_modules/"), !path.contains("/.")
      else { continue }
      let url = URL(filePath: path)
      let used = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date ?? .distantPast
      found.append((url, used, Names.fit(said, url.deletingPathExtension().lastPathComponent)))
    }
    return found.sorted { $0.fit == $1.fit ? $0.used > $1.used : $0.fit > $1.fit }.prefix(most)
      .map(\.url)
  }

  /// Opening a document shows it. Opening these would start a program or change the Mac, so they're only shown in Finder.
  static func isHarmless(_ url: URL) -> Bool {
    let programs: Set = [
      "app", "command", "tool", "sh", "zsh", "bash", "terminal", "workflow", "action", "scpt",
      "scptd", "applescript", "pkg", "mpkg", "dmg", "iso", "shortcut", "mobileconfig", "prefpane",
      "saver", "kext", "plugin", "bundle", "jar", "py", "rb", "pl", "js", "exe", "msi", "inetloc",
      "fileloc", "url", "webloc", "configprofile", "provisionprofile",
    ]
    if programs.contains(url.pathExtension.lowercased()) { return false }
    let values = try? url.resourceValues(forKeys: [
      .isDirectoryKey, .isExecutableKey, .contentTypeKey,
    ])
    if values?.isDirectory == true { return true }
    if values?.isExecutable == true { return false }
    let type = values?.contentType
    return type.map {
      !$0.conforms(to: .executable) && !$0.conforms(to: .script) && !$0.conforms(to: .application)
    } ?? true
  }
}
