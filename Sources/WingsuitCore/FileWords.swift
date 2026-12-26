import Foundation

/// "Photos", "Installer", "all PDFs": which files somebody means by a word, and which folder. Read without a model.
public enum FileWords {
  private static let kinds: [(words: Set<String>, patterns: [String])] = [
    (
      [
        "photo", "photos", "picture", "pictures", "image", "images", "foto", "fotos", "bild",
        "bilder",
      ],
      ["*.{jpg,jpeg,png,heic,heif,gif,webp,tif,tiff,raw,dng}"]
    ),
    (
      ["screenshot", "screenshots", "bildschirmfoto", "bildschirmfotos"],
      ["Screenshot*", "Bildschirmfoto*", "Screen Shot*"]
    ),
    (["installer", "installers", "dmg", "dmgs", "installationsdateien"], ["*.{dmg,pkg}"]),
    (["pdf", "pdfs"], ["*.pdf"]),
    (
      ["video", "videos", "movie", "movies", "clip", "clips", "film", "filme"],
      ["*.{mov,mp4,m4v,avi,mkv,webm}"]
    ),
    (
      ["song", "songs", "music", "audio", "lied", "lieder", "musik", "mp3", "mp3s"],
      ["*.{mp3,m4a,wav,aif,aiff,flac,ogg}"]
    ),
    (["zip", "zips", "archive", "archives", "archiv"], ["*.{zip,rar,7z,tar,gz}"]),
    (
      ["document", "documents", "dokument", "dokumente", "texts", "texte"],
      ["*.{pdf,doc,docx,pages,txt,rtf,odt,md}"]
    ),
    (["spreadsheet", "spreadsheets", "tabelle", "tabellen"], ["*.{xls,xlsx,csv,numbers,ods}"]),
    (
      ["file", "files", "everything", "all", "alles", "datei", "dateien", "things", "sachen"], ["*"]
    ),
  ]
  private static let small: Set = [
    "all", "the", "my", "of", "these", "those", "every", "alle", "die", "der", "das", "den",
    "meine", "meiner", "meinen", "meinem", "folder", "ordner", "in", "on", "from", "auf", "im",
    "vom", "aus", "dem",
  ]
  private static let vague: Set = [
    "old", "older", "oldest", "new", "newer", "newest", "big", "large", "small", "other", "others",
    "unused", "useless", "duplicate", "duplicates", "double", "alt", "alte", "alten", "neue",
    "neuen", "neueste", "grosse", "grossen", "kleine", "kleinen", "andere", "anderen", "doppelte",
    "doppelten", "ungenutzte", "same", "similar", "except", "ausser", "last", "letzte", "letzten",
  ]

  /// Nil when it's no kind of file. `isLoose`: then it's taken for a part of the name.
  public static func patterns(_ said: String, isLoose: Bool = false) -> [String]? {
    let all = Moments.split(said)
    // "The old ones" can't be told from the others by a pattern, and must never become all of them.
    guard all.allSatisfy({ !vague.contains($0) }) else { return nil }
    let words = all.filter { !small.contains($0) }
    if words.isEmpty { return all.contains(where: ["all", "alle"].contains) ? ["*"] : nil }
    if words.count == 1, let kind = kinds.first(where: { $0.words.contains(words[0]) }) {
      return kind.patterns
    }
    guard isLoose, !words.isEmpty else { return nil }
    // "Invoices" are called "Invoice March", too.
    return words.map { word in
      let stem =
        word.count > 4 && (word.hasSuffix("s") || word.hasSuffix("n")) ? word.dropLast() : word[...]
      return "*\(stem)*"
    }
  }

  private static let folders: [(words: Set<String>, name: String)] = [
    (["downloads", "download"], "Downloads"),
    (["desktop", "schreibtisch"], "Desktop"),
    (["documents", "dokumente", "dokumenten"], "Documents"),
    (["pictures", "bilder", "bildern"], "Pictures"),
    (["movies", "filme", "filmen"], "Movies"),
  ]

  /// "My downloads folder" is "Downloads". Nil when it's none of the user's own five.
  public static func folder(_ said: String) -> String? {
    let words = Moments.split(said).filter { !small.contains($0) }
    guard words.count == 1 else { return nil }
    return folders.first { $0.words.contains(words[0]) }?.name
  }
}
