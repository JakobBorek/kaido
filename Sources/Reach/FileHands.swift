import Foundation
import ImageIO
import UniformTypeIdentifiers
import WingsuitCore

/// Renames, moves and sorts files without Finder, hundreds as quickly as one. Nothing is overwritten, what's thrown away is in the Trash, and
/// what was done last can be undone.
struct FileHands: Sendable {
  let home: URL
  /// What was done, so that it can be undone after a restart, too.
  let journal: URL
  /// Puts one into the Trash and says where it is now.
  var discard: @Sendable (URL) throws -> URL = { file in
    var place: NSURL?
    try FileManager.default.trashItem(at: file, resultingItemURL: &place)
    return place as URL? ?? file
  }

  init(
    home: URL = FileManager.default.homeDirectoryForCurrentUser,
    journal: URL = AppPaths.home.appending(path: "file-moves.json")
  ) {
    (self.home, self.journal) = (home, journal)
  }

  struct Row: Codable, Hashable {
    var name: String
    var kind: String
    var size: String?
    var date: String?
  }

  struct Report {
    var said: String
    /// Names of files. Anybody may have chosen them, so they're data.
    var names: [String] = []
    var rows: [Row] = []
  }

  private struct Batch: Codable {
    struct Step: Codable {
      var from: String
      var to: String
    }
    var at = Date()
    var steps: [Step] = []
    /// What wasn't there before: copies, archives, folders.
    var made: [String] = []
    /// Folders that came out of an archive, with everything in them.
    var unpacked: [String] = []
  }

  private static let most = 5000

  // MARK: Doing it

  func run(_ job: FileJob, open: URL? = nil) throws -> Report {
    if job.deed == .undo { return try undo() }
    let folder = try place(job.folder, open: open, mayBeNew: job.deed == .newFolder)
    switch job.deed {
    case .list: return try list(folder, job)
    case .rename: return try rename(in: folder, job)
    case .move, .copy: return try move(in: folder, job)
    case .newFolder: return try newFolder(in: folder, job)
    case .zip: return try zip(in: folder, job)
    case .unzip: return try unzip(in: folder, job)
    case .trash: return try trash(in: folder, job)
    case .undo: return try undo()
    }
  }

  /// "Put 14 files into the Trash: a.jpg, b.jpg and 12 more."
  func whatGoes(_ job: FileJob, open: URL? = nil) -> String? {
    guard let folder = try? place(job.folder, open: open, mayBeNew: false),
      let files = try? pick(job.files, in: folder, order: .name, withFolders: true)
    else { return nil }
    let names = files.prefix(3).map { "“\($0.lastPathComponent)”" }.joined(separator: ", ")
    let more = files.count - 3
    return files.count == 1
      ? say("Put \(names) into the Trash.", "\(names) in den Papierkorb legen.")
      : say(
        "Put \(files.count) files into the Trash: \(names)"
          + (more > 0 ? " and \(more) more." : "."),
        "\(files.count) Dateien in den Papierkorb legen: \(names)"
          + (more > 0 ? " und \(more) weitere." : "."))
  }

  private static func sentence(_ words: String, without failed: [String]) -> String {
    let names = failed.prefix(5).joined(separator: ", ")
    return words
      + (failed.isEmpty
        ? "."
        : say(", but not \(failed.count): \(names).", ", aber \(failed.count) nicht: \(names)."))
  }

  // MARK: Where

  /// Where it really is: links are followed, also for something that isn't there yet.
  static func real(_ url: URL) -> String {
    var (here, rest) = (url.standardizedFileURL, [String]())
    while here.path != "/" {
      if let path = realpath(here.path, nil) {
        defer { Darwin.free(path) }
        return ([String(cString: path)] + rest.reversed()).joined(separator: "/")
      }
      rest.append(here.lastPathComponent)
      here = here.deletingLastPathComponent()
    }
    return url.standardizedFileURL.path
  }

  /// "Trip/map.pdf", seen from the folder.
  private static func inside(_ url: URL, of folder: URL) -> String {
    let (path, root) = (real(url), real(folder) + "/")
    return path.hasPrefix(root) ? String(path.dropFirst(root.count)) : path
  }

  /// Only what belongs to the user: their home and their disks, and there nothing that's hidden or belongs to apps.
  func isTheirs(_ url: URL) -> Bool {
    let (path, root) = (Self.real(url), Self.real(home))
    let isHidden = { (path: Substring) in
      path.split(separator: "/").contains { $0.hasPrefix(".") }
    }
    if path == root { return true }
    if path.hasPrefix(root + "/") {
      let below = path.dropFirst(root.count + 1)
      guard !isHidden(below) else { return false }
      let isCloud = below.hasPrefix("Library/Mobile Documents/")
      return isCloud || below != "Library" && !below.hasPrefix("Library/")
    }
    return path.hasPrefix("/Volumes/") && path.split(separator: "/").count > 1
      && !isHidden(path[...])
  }

  private func place(_ name: String?, open: URL?, mayBeNew: Bool) throws -> URL {
    guard let name, !name.isEmpty else {
      guard let open else {
        throw DirectMoveError.failed("Say which folder, such as Downloads or a whole path.")
      }
      guard isTheirs(open) else { throw Self.notTheirs(open) }
      return open
    }
    let known: URL?
    if name.hasPrefix("/") || name.hasPrefix("~") {
      known = URL(
        filePath: name.hasPrefix("~") ? home.path + name.dropFirst() : name)
    } else if let folder = Folders.known(name, home: home)
      ?? (Names.plain(name) == "desktop" ? home.appending(path: "Desktop") : nil)
    {
      known = folder
    } else {
      // "Documents/Bills", or only "Bills".
      let below = home.appending(path: name)
      known =
        Self.isFolder(below)
        ? below : Folders.files(name).first { Self.isFolder($0) && isTheirs($0) }
    }
    guard let folder = known, mayBeNew || Self.isFolder(folder) else {
      throw DirectMoveError.notFound(name, near: [])
    }
    guard isTheirs(folder) else { throw Self.notTheirs(folder) }
    return folder
  }

  private static func notTheirs(_ url: URL) -> DirectMoveError {
    .failed(
      "\(url.lastPathComponent) belongs to macOS or to an app, so nothing is changed there.")
  }

  static func isFolder(_ url: URL) -> Bool {
    var isFolder: ObjCBool = false
    return FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder)
      && isFolder.boolValue
  }

  /// An app is a folder, but nobody calls it one.
  private static func isPlainFolder(_ url: URL) -> Bool {
    let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
    return values?.isDirectory == true && values?.isPackage != true
  }

  // MARK: Which

  private func contents(of folder: URL) throws -> [URL] {
    do {
      return try FileManager.default.contentsOfDirectory(
        at: folder, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
        options: .skipsHiddenFiles)
    } catch CocoaError.fileReadNoPermission {
      throw DirectMoveError.needsPermission(
        task:
          "macOS doesn't let \(AppIdentity.name) into \(folder.lastPathComponent) yet. Switch it on in System Settings, Privacy & Security, Files & Folders."
      )
    } catch { throw DirectMoveError.failed("\(folder.lastPathComponent) couldn't be opened.") }
  }

  /// "*.{jpg,png}" → "*.jpg", "*.png"
  static func spread(_ pattern: String) -> [String] {
    guard let match = pattern.firstMatch(of: /\{([^{}]*,[^{}]*)\}/) else { return [pattern] }
    return match.1.split(separator: ",").flatMap { part in
      spread(
        pattern.replacingCharacters(
          in: match.range, with: part.trimmingCharacters(in: .whitespaces)))
    }
  }

  /// Everything that's meant, in the order it's counted in. Folders only when they're named, or when everything is meant.
  private func pick(
    _ patterns: [String], in folder: URL, order: FileJob.Order, withFolders: Bool
  ) throws -> [URL] {
    var (found, seen, missing) = ([URL](), Set<String>(), [String]())
    lazy var here = Result { try contents(of: folder) }
    for written in patterns.flatMap(Self.spread) {
      let isPattern = written.contains(where: "*?[".contains)
      if !isPattern {
        let url =
          written.hasPrefix("/") || written.hasPrefix("~")
          ? URL(filePath: written.hasPrefix("~") ? home.path + written.dropFirst() : written)
          : folder.appending(path: written)
        guard FileManager.default.fileExists(atPath: url.path) else {
          missing.append(written)
          continue
        }
        guard isTheirs(url), url.path != home.path else { throw Self.notTheirs(url) }
        if seen.insert(url.path).inserted { found.append(url) }
        continue
      }
      let isDeep = written.hasPrefix("**/")
      let pattern = isDeep ? String(written.dropFirst(3)) : written
      let all = isDeep ? Self.below(folder) : try here.get()
      for url in all
      where fnmatch(pattern, url.lastPathComponent, FNM_CASEFOLD) == 0
        && (!Self.isPlainFolder(url) || withFolders && pattern == "*")
        // "Everything in Downloads" doesn't mean what's still coming.
        && !(pattern == "*" && Self.isUnfinished(url))
      {
        if seen.insert(url.path).inserted { found.append(url) }
      }
    }
    guard !found.isEmpty else {
      throw DirectMoveError.notFound(
        (missing.isEmpty ? patterns : missing).joined(separator: ", "),
        near: missing.isEmpty
          ? []
          : Names.near(
            missing[0], among: ((try? here.get()) ?? []).map(\.lastPathComponent)))
    }
    guard found.count <= Self.most else {
      throw DirectMoveError.failed("Those are \(found.count) files. Take fewer at once.")
    }
    return Self.sorted(found, by: order)
  }

  /// What browsers call a file they aren't done with. Moved away, the download breaks off.
  private static func isUnfinished(_ file: URL) -> Bool {
    ["download", "crdownload", "part", "partial", "opdownload", "aria2", "tmp"]
      .contains(file.pathExtension.lowercased())
  }

  private static func below(_ folder: URL) -> [URL] {
    let all = FileManager.default.enumerator(
      at: folder, includingPropertiesForKeys: [.isDirectoryKey],
      options: [.skipsHiddenFiles, .skipsPackageDescendants])
    var found: [URL] = []
    while found.count < 20_000, let url = all?.nextObject() as? URL { found.append(url) }
    return found
  }

  private static func sorted(_ files: [URL], by order: FileJob.Order) -> [URL] {
    func byName(_ a: URL, _ b: URL) -> Bool {
      a.lastPathComponent.localizedStandardCompare(b.lastPathComponent) == .orderedAscending
    }
    switch order {
    case .name: return files.sorted(by: byName)
    case .date:
      let dates = Dictionary(files.map { ($0, day(of: $0)) }, uniquingKeysWith: { a, _ in a })
      return files.sorted {
        dates[$0] == dates[$1] ? byName($0, $1) : (dates[$0] ?? .now) < (dates[$1] ?? .now)
      }
    case .size:
      let sizes = Dictionary(files.map { ($0, size(of: $0)) }, uniquingKeysWith: { a, _ in a })
      return files.sorted {
        sizes[$0] == sizes[$1] ? byName($0, $1) : (sizes[$0] ?? 0) > (sizes[$1] ?? 0)
      }
    }
  }

  private static func size(of file: URL) -> Int {
    (try? file.resourceValues(forKeys: [.totalFileSizeKey]).totalFileSize) ?? 0
  }

  /// When a photo was taken, else when the file was made.
  static func day(of file: URL) -> Date {
    let values = try? file.resourceValues(forKeys: [
      .contentTypeKey, .creationDateKey, .contentModificationDateKey,
    ])
    if values?.contentType?.conforms(to: .image) == true,
      let source = CGImageSourceCreateWithURL(file as CFURL, nil),
      let all = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let exif = all[kCGImagePropertyExifDictionary] as? [CFString: Any],
      let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String
    {
      let numbers = text.split { !$0.isNumber }.compactMap { Int($0) }
      if numbers.count >= 6,
        let date = Calendar.current.date(
          from: DateComponents(
            year: numbers[0], month: numbers[1], day: numbers[2], hour: numbers[3],
            minute: numbers[4], second: numbers[5]))
      {
        return date
      }
    }
    return [values?.creationDate, values?.contentModificationDate].compactMap(\.self).min() ?? .now
  }

  private static let german = [
    "Folders": "Ordner", "Images": "Bilder", "Videos": "Videos", "Music": "Musik", "PDFs": "PDFs",
    "Apps": "Apps", "Installers": "Installer", "Archives": "Archive", "Spreadsheets": "Tabellen",
    "Presentations": "Präsentationen", "Code": "Code", "Documents": "Dokumente",
    "Other": "Sonstiges",
  ]

  /// The folder for this kind of file: in the user's language, unless there's one in the other already.
  private static func kindFolder(for file: URL) -> String {
    let english = kind(of: file)
    guard let other = german[english], other != english else { return english }
    let place = file.deletingLastPathComponent()
    let names = Tongue.speaksGerman ? [other, english] : [english, other]
    return names.first { isFolder(place.appending(path: $0)) } ?? names[0]
  }

  static func kind(of file: URL) -> String {
    if isPlainFolder(file) { return "Folders" }
    let type =
      (try? file.resourceValues(forKeys: [.contentTypeKey]))?.contentType
      ?? UTType(filenameExtension: file.pathExtension)
    let kinds: [(UTType, String)] = [
      (.image, "Images"), (.movie, "Videos"), (.audio, "Music"), (.pdf, "PDFs"),
      (.application, "Apps"), (.diskImage, "Installers"), (.archive, "Archives"),
      (.spreadsheet, "Spreadsheets"), (.presentation, "Presentations"), (.sourceCode, "Code"),
      (.compositeContent, "Documents"), (.text, "Documents"),
    ]
    if file.pathExtension.lowercased() == "pkg" { return "Installers" }
    if ["pages", "docx", "doc", "odt", "rtf", "epub"].contains(file.pathExtension.lowercased()) {
      return "Documents"
    }
    return kinds.first { type?.conforms(to: $0.0) == true }?.1 ?? "Other"
  }

  // MARK: Names

  /// Fills in what's in braces for one file.
  static func fill(_ pattern: String, for file: URL, number: Int, of count: Int) -> String {
    guard pattern.contains("{") else { return pattern }
    var text = pattern
    let digits = max(2, String(count).count)
    if text.contains("{n") {
      text = text.replacing(/\{n(?::0?(\d))?\}/) { match in
        String(format: "%0\(match.1.flatMap { Int($0) } ?? (count < 10 ? 1 : digits))d", number)
      }
    }
    if text.contains("{year}") || text.contains("{month}") || text.contains("{day}")
      || text.contains("{date}")
    {
      let parts = Calendar.current.dateComponents([.year, .month, .day], from: day(of: file))
      let (year, month, day) = (
        String(parts.year ?? 0), String(format: "%02d", parts.month ?? 0),
        String(format: "%02d", parts.day ?? 0)
      )
      text = text.replacing("{date}", with: "\(year)-\(month)-\(day)")
        .replacing("{year}", with: year).replacing("{month}", with: month)
        .replacing("{day}", with: day)
    }
    if text.contains("{kind}") { text = text.replacing("{kind}", with: kindFolder(for: file)) }
    return text.replacing("{name}", with: file.deletingPathExtension().lastPathComponent)
      .replacing("{file}", with: file.lastPathComponent)
      .replacing("{ext}", with: file.pathExtension)
  }

  /// A new name keeps the ending, unless it brings a real one of its own: "Report v1.2" is still a PDF.
  static func named(_ name: String, like file: URL, isWhole: Bool = false) -> String {
    var name = name.replacing("/", with: "-").replacing(":", with: "-")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    // With a dot in front nobody would see it any more.
    while let first = name.first, ".- ".contains(first), name.count > 1 { name.removeFirst() }
    let (old, new) = (file.pathExtension, (name as NSString).pathExtension)
    guard !old.isEmpty, !isWhole, !isPlainFolder(file) else { return name }
    if new.lowercased() == old.lowercased() { return name }
    if let type = UTType(filenameExtension: new), !type.isDynamic, !new.isEmpty { return name }
    return "\(name).\(old)"
  }

  /// "Photo.jpg", or "Photo 2.jpg" when there's one already.
  private static func free(_ url: URL, besides taken: Set<String>) -> URL {
    let (folder, ending) = (url.deletingLastPathComponent(), url.pathExtension)
    let base = url.deletingPathExtension().lastPathComponent
    var (one, number) = (url, 2)
    while taken.contains(one.path.lowercased()) || FileManager.default.fileExists(atPath: one.path)
    {
      one = folder.appending(path: "\(base) \(number)" + (ending.isEmpty ? "" : ".\(ending)"))
      number += 1
    }
    return one
  }

  // MARK: The deeds

  private func list(_ folder: URL, _ job: FileJob) throws -> Report {
    let all =
      job.files.isEmpty
      ? Self.sorted(try contents(of: folder), by: job.order)
      : try pick(job.files, in: folder, order: job.order, withFolders: true)
    guard !all.isEmpty else { return Report(said: "“\(folder.lastPathComponent)” is empty.") }
    let kinds = Dictionary(grouping: all, by: Self.kind).mapValues(\.count)
      .sorted { $0.value > $1.value }.map { "\($0.value) \($0.key.lowercased())" }
    let rows = all.prefix(150).map { url in
      let date = PlanTime(Self.day(of: url), hasTime: false).written
      return Row(
        name: Self.inside(url, of: folder),
        kind: Self.kind(of: url),
        size: Self.isPlainFolder(url)
          ? nil : Int64(Self.size(of: url)).formatted(.byteCount(style: .file)), date: date)
    }
    return Report(
      said: "“\(folder.lastPathComponent)” (\(folder.path)) has \(all.count): "
        + kinds.joined(separator: ", ") + "."
        + (all.count > rows.count ? " These are the first \(rows.count)." : ""), rows: rows)
  }

  private func rename(in folder: URL, _ job: FileJob) throws -> Report {
    var plan: [(from: URL, name: String)] = []
    if !job.pairs.isEmpty {
      for pair in job.pairs {
        let file = try pick([pair.from], in: folder, order: .name, withFolders: true)[0]
        plan.append((file, Self.named(pair.to, like: file)))
      }
    } else {
      guard var to = job.to else {
        throw DirectMoveError.failed("`to` is missing: what they should be called.")
      }
      let files = try pick(job.files, in: folder, order: job.order, withFolders: false)
      // A single one needs no number.
      if files.count == 1 { to = to.replacing(" {n}", with: "") }
      for (index, file) in files.enumerated() {
        if let find = job.find, !find.isEmpty {
          let base = file.deletingPathExtension().lastPathComponent
          let new = base.replacingOccurrences(of: find, with: to, options: .caseInsensitive)
          guard new != base else { continue }
          plan.append((file, Self.named(new, like: file)))
        } else {
          guard files.count == 1 || to.contains("{") else {
            throw DirectMoveError.failed(
              "\(files.count) files can't have the same name. Put {n} or {name} into `to`.")
          }
          plan.append(
            (
              file,
              Self.named(
                Self.fill(to, for: file, number: index + 1, of: files.count), like: file,
                isWhole: to.contains("{ext}") || to.contains("{file}"))
            ))
        }
      }
      guard !plan.isEmpty else {
        throw DirectMoveError.failed("None of them has “\(job.find ?? "")” in its name.")
      }
    }
    let targets = plan.map {
      ($0.from, $0.from.deletingLastPathComponent().appending(path: $0.name))
    }
    return try carry(targets, "Renamed", copies: false)
  }

  private func move(in folder: URL, _ job: FileJob) throws -> Report {
    let isCopy = job.deed == .copy
    var targets: [(URL, URL)] = []
    if !job.pairs.isEmpty {
      for pair in job.pairs {
        let file = try pick([pair.from], in: folder, order: .name, withFolders: true)[0]
        targets.append(
          (file, try target(pair.to, from: folder).appending(path: file.lastPathComponent)))
      }
    } else {
      guard let to = job.to, !to.isEmpty else {
        throw DirectMoveError.failed("`to` is missing: the folder they should go to.")
      }
      let isSorting = to.contains("{")
      let files = try pick(job.files, in: folder, order: job.order, withFolders: !isSorting)
      for (index, file) in files.enumerated() {
        let filled = Self.fill(to, for: file, number: index + 1, of: files.count)
        // What's sorted by kind goes into a folder "Documents" right here, not into the big one.
        let isHere = isSorting && !filled.hasPrefix("/") && !filled.hasPrefix("~")
        let place = try target(isHere ? "./" + filled : filled, from: folder)
        // Everything goes into a folder that's here as well: that one stays.
        guard place.path != file.path, !place.path.hasPrefix(file.path + "/") else { continue }
        guard isCopy || place.path != file.deletingLastPathComponent().path else { continue }
        targets.append((file, place.appending(path: file.lastPathComponent)))
      }
    }
    guard !targets.isEmpty else {
      return Report(said: say("They're there already.", "Sie sind schon dort."))
    }
    let folders = Array(Set(targets.map { $0.1.deletingLastPathComponent().lastPathComponent }))
      .sorted()
    let names = folders.prefix(4).map { say("“\($0)”", "„\($0)“") }.joined(separator: ", ")
    var report = try carry(targets, isCopy ? "Copied" : "Moved", copies: isCopy)
    report.said =
      String(report.said.dropLast()) + say(" to \(names)", " nach \(names)")
      + (folders.count > 4
        ? say(
          " and \(folders.count - 4) more folders.", " und \(folders.count - 4) weitere Ordner.")
        : ".")
    return report
  }

  /// A folder by its path, by a name the user knows, or inside of the one it's about.
  private func target(_ name: String, from folder: URL) throws -> URL {
    let url: URL
    if name.hasPrefix("/") || name.hasPrefix("~") {
      url = URL(filePath: name.hasPrefix("~") ? home.path + name.dropFirst() : name)
    } else if !name.contains("/"), !Self.isFolder(folder.appending(path: name)),
      let known = Folders.known(name, home: home)
        ?? (Names.plain(name) == "desktop" ? home.appending(path: "Desktop") : nil)
    {
      url = known
    } else {
      url = folder.appending(path: name)
    }
    let place = url.standardizedFileURL
    guard isTheirs(place) else { throw Self.notTheirs(place) }
    return place
  }

  /// Brings each of them where it belongs. What fails is written down, and doesn't stop the others.
  private func carry(
    _ plan: [(from: URL, to: URL)], copies: Bool = false
  ) -> (batch: Batch, failed: [String]) {
    let files = FileManager.default
    var (batch, failed, taken) = (Batch(), [String](), Set<String>())
    // "A" becomes "B" and "B" becomes "A": those go through a name nobody has.
    let sources = Set(plan.map { Self.real($0.from) })
    var waiting: [(from: URL, through: URL, to: URL)] = []
    func bring(_ from: URL, _ old: URL, to: URL) {
      do {
        let folder = to.deletingLastPathComponent()
        if !Self.isFolder(folder) {
          try files.createDirectory(at: folder, withIntermediateDirectories: true)
          batch.made.append(folder.path)
        }
        // Only the size of the letters changes: that's the same file, and nothing's in the way.
        let isItself = to.path.lowercased() == old.path.lowercased()
        let place = isItself && !copies ? to : Self.free(to, besides: taken)
        taken.insert(place.path.lowercased())
        if copies {
          try files.copyItem(at: from, to: place)
          batch.made.append(place.path)
        } else {
          try files.moveItem(at: from, to: place)
          batch.steps.append(.init(from: old.path, to: place.path))
        }
      } catch {
        failed.append(old.lastPathComponent)
        // Not left behind under a name nobody knows.
        if from != old { try? files.moveItem(at: from, to: Self.free(old, besides: [])) }
      }
    }
    for (from, to) in plan where from.path != to.path {
      if !copies, sources.contains(Self.real(to)),
        to.path.lowercased() != from.path.lowercased()
      {
        let through = from.deletingLastPathComponent()
          .appending(path: ".kaido-\(UUID().uuidString)")
        if (try? files.moveItem(at: from, to: through)) != nil {
          waiting.append((from, through, to))
        } else {
          failed.append(from.lastPathComponent)
        }
      } else {
        bring(from, from, to: to)
      }
    }
    for one in waiting { bring(one.through, one.from, to: one.to) }
    return (batch, failed)
  }

  private func carry(
    _ plan: [(from: URL, to: URL)], _ verb: String, copies: Bool
  ) throws -> Report {
    if let other = plan.first(where: { !isTheirs($0.from) || !isTheirs($0.to) }) {
      throw Self.notTheirs(isTheirs(other.from) ? other.to : other.from)
    }
    let (batch, failed) = carry(plan, copies: copies)
    remember(batch)
    let count = copies ? plan.count - failed.count : batch.steps.count
    guard count > 0 || failed.isEmpty else {
      throw DirectMoveError.failed(
        "macOS didn't allow that for \(failed.prefix(5).joined(separator: ", ")).")
    }
    guard count > 0 else {
      return Report(said: say("They're called that already.", "Sie heißen schon so."))
    }
    let steps =
      copies ? plan.map { ($0.from.path, $0.to.path) } : batch.steps.map { ($0.from, $0.to) }
    let german = ["Renamed": "umbenannt", "Moved": "verschoben", "Copied": "kopiert"][verb] ?? ""
    return Report(
      said: Self.sentence(
        say(
          "\(verb) \(count) \(count == 1 ? "file" : "files")",
          "\(count) \(count == 1 ? "Datei" : "Dateien") \(german)"), without: failed),
      names: steps.prefix(12).map {
        "\(URL(filePath: $0.0).lastPathComponent) → \(URL(filePath: $0.1).lastPathComponent)"
      })
  }

  private func newFolder(in folder: URL, _ job: FileJob) throws -> Report {
    let names = job.to.map { [$0] } ?? job.files
    guard !names.isEmpty else { throw DirectMoveError.failed("What's the folder called?") }
    var batch = Batch()
    for name in names.flatMap(Self.spread) {
      let place = try target(
        name.hasPrefix("/") || name.hasPrefix("~") ? name : "./" + name, from: folder)
      guard !FileManager.default.fileExists(atPath: place.path) else {
        throw DirectMoveError.failed("There's already something called \(place.lastPathComponent).")
      }
      try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
      batch.made.append(place.path)
    }
    remember(batch)
    return Report(
      said: batch.made.count == 1
        ? say(
          "Made the folder “\(URL(filePath: batch.made[0]).lastPathComponent)”.",
          "Ordner „\(URL(filePath: batch.made[0]).lastPathComponent)“ angelegt.")
        : say("Made \(batch.made.count) folders.", "\(batch.made.count) Ordner angelegt."))
  }

  private func trash(in folder: URL, _ job: FileJob) throws -> Report {
    let files = try pick(job.files, in: folder, order: .name, withFolders: true)
    var (batch, failed) = (Batch(), [String]())
    for file in files {
      do { batch.steps.append(.init(from: file.path, to: try discard(file).path)) } catch {
        failed.append(file.lastPathComponent)
      }
    }
    remember(batch)
    guard !batch.steps.isEmpty else {
      throw DirectMoveError.failed("macOS didn't allow that.")
    }
    return Report(
      said: Self.sentence(
        batch.steps.count == 1
          ? say(
            "Put “\(files[0].lastPathComponent)” into the Trash",
            "„\(files[0].lastPathComponent)“ liegt im Papierkorb")
          : say(
            "Put \(batch.steps.count) files into the Trash",
            "\(batch.steps.count) Dateien liegen im Papierkorb"), without: failed),
      names: batch.steps.prefix(12).map { URL(filePath: $0.from).lastPathComponent })
  }

  // MARK: Archives

  private func zip(in folder: URL, _ job: FileJob) throws -> Report {
    let files = try pick(job.files, in: folder, order: .name, withFolders: true)
    let base = files.count == 1 ? files[0].deletingPathExtension().lastPathComponent : "Archive"
    var name = job.to ?? base
    if (name as NSString).pathExtension.lowercased() != "zip" { name += ".zip" }
    let wanted = name.contains("/") ? try target(name, from: folder) : folder.appending(path: name)
    let place = Self.free(wanted, besides: [])
    guard isTheirs(place) else { throw Self.notTheirs(place) }
    // Names relative to the folder, so that nobody's path is in the archive. "--" ends the options: a file may be called "-x".
    let inside = files.map { Self.inside($0, of: folder) }
    try Self.run("/usr/bin/zip", ["-r", "-q", "-y", place.path, "--"] + inside, in: folder)
    var batch = Batch()
    batch.made = [place.path]
    remember(batch)
    let size = Int64(Self.size(of: place)).formatted(.byteCount(style: .file))
    return Report(
      said: say(
        "Packed \(files.count) \(files.count == 1 ? "file" : "files") into “\(place.lastPathComponent)” (\(size)).",
        "\(files.count) \(files.count == 1 ? "Datei" : "Dateien") in „\(place.lastPathComponent)“ gepackt (\(size))."
      )
    )
  }

  private func unzip(in folder: URL, _ job: FileJob) throws -> Report {
    let archives = try pick(
      job.files.isEmpty ? ["*.zip"] : job.files, in: folder, order: .name, withFolders: false)
    var batch = Batch()
    for archive in archives {
      guard archive.pathExtension.lowercased() == "zip" else {
        throw DirectMoveError.failed("Only zip archives can be opened like this.")
      }
      let place = Self.free(
        try job.to.map { try target($0, from: folder) }
          ?? archive.deletingPathExtension(), besides: [])
      try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
      batch.unpacked.append(place.path)
      try Self.run("/usr/bin/unzip", ["-n", "-q", archive.path, "-d", place.path], in: folder)
      Self.passOnWarning(from: archive, to: place)
    }
    remember(batch)
    return Report(
      said: archives.count == 1
        ? say(
          "Unpacked “\(archives[0].lastPathComponent)”.",
          "„\(archives[0].lastPathComponent)“ ist entpackt.")
        : say("Unpacked \(archives.count) archives.", "\(archives.count) Archive entpackt."))
  }

  /// What came from the internet keeps the mark that says so. macOS checks a program from there before it runs.
  private static func passOnWarning(from archive: URL, to folder: URL) {
    let name = "com.apple.quarantine"
    let size = getxattr(archive.path, name, nil, 0, 0, 0)
    guard size > 0 else { return }
    var mark = [UInt8](repeating: 0, count: size)
    guard getxattr(archive.path, name, &mark, size, 0, 0) == size else { return }
    let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
    while let url = all?.nextObject() as? URL {
      _ = setxattr(url.path, name, mark, size, 0, XATTR_NOFOLLOW)
    }
  }

  private static func run(_ program: String, _ arguments: [String], in folder: URL) throws {
    let process = Process()
    process.executableURL = URL(filePath: program)
    (process.arguments, process.currentDirectoryURL) = (arguments, folder)
    (process.standardOutput, process.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
    do { try process.run() } catch { throw DirectMoveError.failed("macOS didn't start it.") }
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
      throw DirectMoveError.failed("That archive couldn't be made or opened.")
    }
  }

  // MARK: Undo

  private func batches() -> [Batch] {
    (try? JSONDecoder().decode([Batch].self, from: Data(contentsOf: journal))) ?? []
  }

  private func remember(_ batch: Batch) {
    guard !batch.steps.isEmpty || !batch.made.isEmpty || !batch.unpacked.isEmpty else { return }
    save(batches().suffix(29) + [batch])
  }

  private func save(_ batches: [Batch]) {
    try? FileManager.default.createDirectory(
      at: journal.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? JSONEncoder().encode(batches).write(to: journal, options: .atomic)
    // It has names of files in it.
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: journal.path)
  }

  private func undo() throws -> Report {
    var all = batches()
    guard let batch = all.popLast() else {
      throw DirectMoveError.failed("There's nothing to undo.")
    }
    let files = FileManager.default
    let there = batch.steps.filter { files.fileExists(atPath: $0.to) }
    let undone = carry(
      there.reversed().map { (URL(filePath: $0.to), URL(filePath: $0.from)) })
    var back = undone.batch.steps.count
    let gone = batch.steps.count - back
    for path in batch.unpacked where (try? discard(URL(filePath: path))) != nil { back += 1 }
    for path in batch.made.reversed() {
      let url = URL(filePath: path)
      // A folder only goes when nothing has come into it meanwhile, except for what Finder leaves everywhere.
      let isUsed =
        Self.isPlainFolder(url)
        && ((try? files.contentsOfDirectory(atPath: path)) ?? []).contains { $0 != ".DS_Store" }
      if !isUsed, (try? discard(url)) != nil, batch.steps.isEmpty { back += 1 }
    }
    save(all)
    guard back > 0 || gone == 0 else {
      throw DirectMoveError.failed("They aren't where they were put, so nothing was undone.")
    }
    return Report(
      said: say("Undone", "Rückgängig gemacht")
        + (batch.steps.isEmpty
          ? "."
          : say(
            ": \(back) \(back == 1 ? "file is" : "files are") back where they were.",
            ": \(back) \(back == 1 ? "Datei ist" : "Dateien sind") wieder, wo sie waren."))
        + (gone > 0
          ? say(" \(gone) couldn't be found any more.", " \(gone) habe ich nicht mehr gefunden.")
          : "")
    )
  }
}
