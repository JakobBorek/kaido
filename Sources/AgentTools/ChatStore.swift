import Darwin
import Foundation
import WingsuitCore

/// Session-only until the user opts into keeping transcripts. Disk access is serialized so a
/// deletion cannot race a partially written document. Each UUID has its own private file.
public actor ChatStore: ChatStoring {
  private let settings: any SettingsStoring
  private let safety: any SafetyChecking
  private let directory: URL?
  private var memory: [UUID: ChatTranscript] = [:]
  private var loaded = false
  private var hasWritten = false

  public init(settings: any SettingsStoring, safety: any SafetyChecking, directory: URL? = nil) {
    self.settings = settings
    self.safety = safety
    self.directory = directory
  }

  public func conversations() -> [ChatTranscript] {
    if !loaded && settings.current.keepsSessionLogs, let folder = try? location() {
      loaded = true
      let entries =
        (try? FileManager.default.contentsOfDirectory(
          at: folder,
          includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
      for entry in entries {
        guard entry.pathExtension == "json",
          let id = UUID(uuidString: entry.deletingPathExtension().lastPathComponent),
          memory[id] == nil, entry.lastPathComponent == filename(id),
          let chat = read(entry), chat.id == id
        else { continue }
        memory[id] = chat
      }
    }
    return memory.values.sorted {
      let left = $0.messages.last?.at ?? .distantPast
      let right = $1.messages.last?.at ?? .distantPast
      return left == right ? $0.id.uuidString < $1.id.uuidString : left > right
    }
  }

  public func save(_ transcript: ChatTranscript) throws {
    try Task.checkCancellation()
    let chat = try sanitized(transcript)
    memory[chat.id] = chat
    guard settings.current.keepsSessionLogs else { return }
    let folder = try location()
    let target = folder.appending(path: filename(chat.id))
    let temporary = folder.appending(path: "." + UUID().uuidString)
    let bytes = try JSONEncoder().encode(chat)
    guard bytes.count <= 32 * 1024 * 1024 else { throw StorageError.write }
    let fd = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard fd >= 0 else { throw StorageError.write }
    let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer { try? file.close(); try? FileManager.default.removeItem(at: temporary) }
    try file.write(contentsOf: bytes)
    try file.close()
    try Task.checkCancellation()
    guard settings.current.keepsSessionLogs else { return }
    guard rename(temporary.path, target.path) == 0 else { throw StorageError.write }
    hasWritten = true
  }

  public func delete(_ id: UUID) throws {
    if loaded || hasWritten || settings.current.keepsSessionLogs {
      let target = try location().appending(path: filename(id))
      if unlink(target.path) != 0 && errno != ENOENT { throw StorageError.write }
    }
    memory.removeValue(forKey: id)
  }

  private func location() throws -> URL {
    let folder = directory ?? AppPaths.chats
    try FileManager.default.createDirectory(
      at: folder, withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    var info = stat()
    guard lstat(folder.path, &info) == 0, info.st_uid == geteuid(),
      info.st_mode & S_IFMT == S_IFDIR, info.st_mode & 0o077 == 0
    else { throw StorageError.write }
    return folder
  }

  private func filename(_ id: UUID) -> String { id.uuidString + ".json" }

  private func read(_ entry: URL) -> ChatTranscript? {
    let fd = open(entry.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
    guard fd >= 0 else { return nil }
    let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer { try? file.close() }
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid(),
      info.st_nlink == 1, info.st_size <= 32 * 1024 * 1024, let data = try? file.readToEnd(),
      let chat = try? JSONDecoder().decode(ChatTranscript.self, from: data)
    else { return nil }
    return try? sanitized(chat)
  }

  private func sanitized(_ chat: ChatTranscript) throws -> ChatTranscript {
    guard Set(chat.messages.map(\.id)).count == chat.messages.count else {
      throw StorageError.invalid
    }
    var copy = chat
    if safety.containsSecret(copy.title) != nil { copy.title = "Conversation" }
    for i in copy.messages.indices where safety.containsSecret(copy.messages[i].text) != nil {
      copy.messages[i].text = "Private information removed."
    }
    return copy
  }

  private enum StorageError: Error { case write, invalid }
}
