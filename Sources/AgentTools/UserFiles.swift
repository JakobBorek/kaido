import Darwin
import Foundation
import WingsuitCore

enum FileFailure: String, Error {
  case forbidden = "Choose a visible file you own in your home folder, outside app and system data."
  case unavailable = "Spotlight could not start. Check the folder or ask the user to select a file."
  case query = "Use fewer search terms and a positive number of days."
  case destination =
    "The destination changed or is unavailable. Check the app and request a new review."
  case clipboard = "The clipboard could not be preserved. Ask the user to attach the file."
  case paste = "Paste was interrupted. Check the destination before trying again."
  case drop = "The drop was not confirmed. Inspect the destination before trying again."
}

/// Inspect each component without following a link. A URL sent to another app must keep the same
/// meaning as the name the user reviewed. In particular an alias or hard link is not an attachment.
struct UserFiles: Sendable {
  let home: URL
  private let excluded: [String]

  init(home: URL = FileManager.default.homeDirectoryForCurrentUser, privateFolder: URL? = nil) {
    self.home = home.standardizedFileURL
    let custom = ProcessInfo.processInfo.environment["WINGSUIT_HOME"].map { URL(filePath: $0) }
    excluded = [
      privateFolder, custom, home.appending(path: "Library/Application Support/Wingsuit"),
      Bundle.main.bundleURL,
    ].compactMap { $0?.standardizedFileURL.path.lowercased() }
  }

  func folder(_ name: String?) throws -> URL {
    guard var name, !name.isEmpty, name != "~", name != "~/" else { return home }
    if name.hasPrefix("~/") { name.removeFirst(2) }
    let full = name.hasPrefix("/") ? name : home.path + "/" + name
    if full == home.path { return home }
    return try checked(full, kind: .directory)
  }

  enum Kind { case directory, file, either }

  func checked(_ name: String, kind: Kind = .file) throws -> URL {
    guard name.hasPrefix(home.path + "/"), !name.utf8.contains(0),
      !name.unicodeScalars.contains(where: { $0.properties.isBidiControl }),
      !excluded.contains(where: { name.lowercased() == $0 || name.lowercased().hasPrefix($0 + "/") }
      )
    else { throw FileFailure.forbidden }
    let components = name.dropFirst(home.path.count + 1).split(
      separator: "/", omittingEmptySubsequences: false)
    var current = home
    var info = stat()
    for (index, part) in components.enumerated() {
      let folded = part.lowercased()
      guard !part.isEmpty, !part.hasPrefix("."),
        !["caches", "cache", "system", "applications"].contains(folded),
        !(index == 0 && folded == "library"), !folded.hasSuffix(".app"),
        !folded.hasSuffix(".keychain-db")
      else { throw FileFailure.forbidden }
      current.appendPathComponent(String(part), isDirectory: index + 1 < components.count)
      guard lstat(current.path, &info) == 0, info.st_flags & UInt32(UF_HIDDEN) == 0,
        info.st_mode & S_IFMT == S_IFDIR
          || (index + 1 == components.count && info.st_mode & S_IFMT == S_IFREG)
      else { throw FileFailure.forbidden }
    }
    let directory = info.st_mode & S_IFMT == S_IFDIR
    guard info.st_uid == geteuid(),
      directory ? kind != .file : kind != .directory && info.st_nlink == 1,
      let values = try? current.resourceValues(forKeys: [
        .isAliasFileKey, .isHiddenKey, .isReadableKey,
      ]),
      values.isAliasFile != true, values.isHidden != true, values.isReadable == true
    else { throw FileFailure.forbidden }
    return current
  }

  func reveal(_ name: String, using show: @MainActor @Sendable (URL) throws -> Void) async throws {
    let url = try checked(name, kind: .either)
    try Task.checkCancellation()
    try await show(url)
  }
}

struct SearchResults: Encodable {
  let path: String
  let kind: String
  let bytes: Int64?
  let added: String?
  let modified: String?
  let origin: String?

  init(_ file: FoundFile) {
    path = file.url.path
    kind = file.kind
    bytes = file.bytes
    added = file.addedAt?.ISO8601Format()
    modified = file.modifiedAt?.ISO8601Format()
    origin = Self.origin(file.origin)
  }

  /// Referrers often contain signed query strings or fragments. They must stay on the Mac.
  static func origin(_ value: String?) -> String? {
    guard let value else { return nil }
    if var parts = URLComponents(string: value), let scheme = parts.scheme {
      guard ["http", "https"].contains(scheme.lowercased()), parts.host != nil else { return nil }
      parts.user = nil
      parts.password = nil
      parts.query = nil
      parts.fragment = nil
      return parts.string.map { String($0.prefix(180)) }
    }
    return String(value.prefix(120))
  }
}
