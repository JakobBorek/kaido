import Foundation
import WingsuitCore

/// Keeps every project in a file of its own, so that a restart loses nothing.
struct ProjectStore: Sendable {
  /// One folder per project: its file, its picture, the workers' copies.
  let home: URL

  func folder(of id: UUID) -> URL { home.appending(path: id.uuidString.lowercased()) }
  func picture(of id: UUID) -> URL { folder(of: id).appending(path: "picture.png") }
  /// The same page on a phone, if there is one.
  func phonePicture(of id: UUID) -> String? {
    let file = folder(of: id).appending(path: "phone.png")
    return FileManager.default.fileExists(atPath: file.path) ? file.path : nil
  }

  func save(_ project: CodingProject) {
    let folder = folder(of: project.id)
    try? FileManager.default.createDirectory(
      at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    guard let data = try? encoder.encode(project) else { return }
    try? data.write(to: folder.appending(path: "project.json"), options: .atomic)
  }

  func all() -> [CodingProject] {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let folders =
      (try? FileManager.default.contentsOfDirectory(
        at: home, includingPropertiesForKeys: nil)) ?? []
    return folders.compactMap { folder in
      guard let data = try? Data(contentsOf: folder.appending(path: "project.json")) else {
        return nil
      }
      return try? decoder.decode(CodingProject.self, from: data)
    }
  }
}
