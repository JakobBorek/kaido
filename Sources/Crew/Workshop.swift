import Foundation
import WingsuitCore

/// Builds and tests a project, behind a fence: it may write into its own folder and into caches, and it can't read the user's keys. What runs here was
/// written by a program, so it's trusted about as much as something from the internet.
struct Workshop: Sendable {
  let toolbox: Toolbox

  func run(
    _ command: String, in folder: URL, limit: Duration = .seconds(900)
  ) async throws -> Shell.Result {
    try await Shell.run(
      "/usr/bin/sandbox-exec", ["-p", fence(around: folder), "/bin/zsh", "-c", command],
      in: folder, environment: toolbox.environment, limit: limit)
  }

  /// A server that runs until it's ended.
  func start(_ command: String, in folder: URL) throws -> Shell.Running {
    try Shell.start(
      "/usr/bin/sandbox-exec", ["-p", fence(around: folder), "/bin/zsh", "-c", command],
      in: folder, environment: toolbox.environment)
  }

  private static func real(_ path: String) -> String {
    guard let resolved = realpath(path, nil) else { return path }
    defer { free(resolved) }
    return String(cString: resolved)
  }

  /// The last rule that fits counts.
  func fence(around folder: URL) -> String {
    // macOS judges by the real path: "/var" is "/private/var".
    let home = Self.real(toolbox.home.path)
    func rules(_ paths: [String]) -> String {
      paths.map { path in
        let safe = path.replacing("\\", with: "\\\\").replacing("\"", with: "\\\"")
        return "(subpath \"\(safe)\")"
      }.joined(separator: " ")
    }
    let project = Self.real(folder.path)
    let writable =
      [project, "/dev", "/private/tmp"]
      + ["/private/var/folders"]
      + [
        "Library/Caches", ".npm", ".cache", ".bun", ".yarn", ".pnpm-store", "Library/pnpm",
        ".cargo", ".rustup", "go", ".gradle", ".m2", ".swiftpm", "Library/org.swift.swiftpm",
        "Library/Developer/Xcode/DerivedData", ".local/share/pnpm", ".local/share/uv",
      ].map { "\(home)/\($0)" }
    let secret =
      [
        ".ssh", ".aws", ".gnupg", ".kube", ".docker", ".config/gh", ".netrc", ".codex/auth.json",
        ".claude/.credentials.json", "Library/Keychains", "Library/Messages", "Library/Mail",
        "Library/Safari", "Library/Cookies", "Library/Application Support/Google/Chrome",
        "Library/Application Support/\(AppIdentity.dataFolder)",
      ].map { "\(home)/\($0)" }
    // A package from the internet may run something when it's installed. What's in here is none of its business.
    let personal =
      [
        "Documents", "Desktop", "Downloads", "Pictures", "Movies", "Music",
        "Library/Mobile Documents", "Library/CloudStorage", "Library/Calendars",
        "Library/Application Support/AddressBook",
      ].map { "\(home)/\($0)" }
    // A shell looks through the folders above to know where it is. Their names, not what's in them.
    var folders: [String] = []
    var parent = URL(filePath: project).deletingLastPathComponent()
    while parent.path.hasPrefix(home + "/") {
      folders.append("(literal \"\(parent.path.replacing("\"", with: "\\\""))\")")
      parent = parent.deletingLastPathComponent()
    }
    let above =
      folders.isEmpty ? "" : "(allow file-read-data \(folders.joined(separator: " ")))"
    return """
      (version 1)
      (allow default)
      (deny file-write*)
      (allow file-write* \(rules(writable)))
      (deny file-read* file-write* \(rules(secret)))
      (deny file-read-data \(rules(personal)))
      (allow file-read-data file-read* file-write* \(rules([project])))
      \(above)
      """
  }
}
