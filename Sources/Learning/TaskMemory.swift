import Foundation
import WingsuitCore

/// The user's earlier tasks in a file only they can read, found again by what they were about.
public actor TaskMemory: TaskRemembering {
  /// One line of the file.
  private struct Entry: Codable {
    var task: PastTask
    /// What the request and the answer are about, a byte for each number.
    var about: [Data]
  }

  /// Years of tasks. The oldest go first.
  static let limit = 5000
  /// Tasks of this run are in every request already.
  static let running = 8
  /// From here on two sentences are about related things. Unrelated ones come to 0.62 on the mean of the examples in the tests.
  static let related: Float = 0.6

  private let file: URL
  private let meaningFile: URL?
  private let isOn: @Sendable () -> Bool
  private let isSecret: @Sendable (String) -> Bool
  private var meaning: Meaning?
  private var entries: [Entry]?
  private var recent: [UUID] = []

  public init(
    file: URL, meaning: URL?, isOn: @escaping @Sendable () -> Bool = { true },
    isSecret: @escaping @Sendable (String) -> Bool = { _ in false }
  ) {
    self.file = file
    self.isSecret = isSecret
    meaningFile = meaning
    self.isOn = isOn
  }

  public func warmUp() {
    guard isOn() else { return }
    _ = load()
    _ = reader()?.vector("Hello")
  }

  private func reader() -> Meaning? {
    if meaning == nil { meaning = meaningFile.flatMap(Meaning.init(contentsOf:)) }
    return meaning
  }

  private func load() -> [Entry] {
    if let entries { return entries }
    let decoder = JSONDecoder()
    let lines = (try? Data(contentsOf: file))?.split(separator: UInt8(ascii: "\n")) ?? []
    // A line that was cut off by a crash is left out, the others stay.
    let all = lines.compactMap { try? decoder.decode(Entry.self, from: $0) }
    entries = all
    return all
  }

  // MARK: Keeping

  public func keep(_ task: PastTask) {
    guard isOn(), !task.request.isEmpty, !isSecret(task.request), !isSecret(task.answer) else {
      return
    }
    var all = load()
    recent = (recent + [task.id]).suffix(Self.running)
    let entry = Entry(task: task, about: about(task))
    all.append(entry)
    entries = all
    if all.count > Self.limit {
      entries = all.suffix(Self.limit * 9 / 10)
      return write()
    }
    guard let line = try? JSONEncoder().encode(entry), let handle = try? open() else { return }
    defer { try? handle.close() }
    _ = try? handle.seekToEnd()
    try? handle.write(contentsOf: line + Data("\n".utf8))
  }

  private func about(_ task: PastTask) -> [Data] {
    guard let meaning = reader() else { return [] }
    return [task.request, task.answer].filter { !$0.isEmpty }.map {
      Self.packed(meaning.vector($0))
    }
  }

  private func open() throws -> FileHandle {
    let folder = file.deletingLastPathComponent()
    try FileManager.default.createDirectory(
      at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let descriptor = Darwin.open(file.path, O_WRONLY | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard descriptor >= 0 else { throw CocoaError(.fileWriteUnknown) }
    return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
  }

  private func write() {
    let encoder = JSONEncoder()
    var data = Data()
    for entry in entries ?? [] {
      guard let line = try? encoder.encode(entry) else { continue }
      data += line + Data("\n".utf8)
    }
    let new = file.appendingPathExtension("new")
    guard (try? data.write(to: new, options: .atomic)) != nil else { return }
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: new.path)
    _ = try? FileManager.default.replaceItemAt(file, withItemAt: new)
  }

  public func all() -> [PastTask] { load().reversed().map(\.task) }

  public func forget(_ tasks: Set<UUID>?) {
    guard let tasks else {
      entries = []
      try? FileManager.default.removeItem(at: file)
      return
    }
    entries = load().filter { !tasks.contains($0.task.id) }
    write()
  }

  // MARK: Remembering

  public func recall(_ words: String, before: String?, limit: Int) -> [PastTask] {
    guard isOn(), limit > 0 else { return [] }
    let all = load().filter { !recent.contains($0.task.id) }
    guard !all.isEmpty else { return [] }
    if let time = PastTime.asked(words) {
      let then = all.filter { time.contains($0.task.at) }.map(\.task)
      if !then.isEmpty { return Array(then.suffix(max(limit, 8)).reversed()) }
    }
    let names = Self.names(words)
    // "Open Mail" and "go back" don't bring anything to mind.
    guard !names.isEmpty else { return [] }
    let shared = Self.rarity(of: names, in: all)
    let now = reader()?.vector(words)
    // Where the conversation was heading. It counts a little less than what's being said.
    let heading = before.flatMap { reader()?.vector("\($0.suffix(300)). \(words)") }
    var found: [(task: PastTask, score: Float)] = []
    for (entry, words) in zip(all, shared) {
      let about =
        entry.about.enumerated().map { index, vector in
          max(
            now.map { Self.likeness($0, vector) } ?? 0,
            (heading.map { Self.likeness($0, vector) } ?? 0) - 0.05) - (index == 0 ? 0 : 0.03)
        }.max() ?? 0
      // Without the model for meaning only the words are left.
      let score = about + words * (now == nil ? 1 : 0.2)
      if score >= Self.related { found.append((entry.task, score)) }
    }
    guard let best = found.map(\.score).max() else { return [] }
    return found.filter { $0.score >= best - 0.1 }
      .sorted { ($0.score, $0.task.at) > ($1.score, $1.task.at) }
      .prefix(limit).map(\.task)
  }

  /// 0 to 1 for each task: how many of the words it shares, where a word that's in few tasks counts most. "Keller" says more than
  /// "send".
  private static func rarity(of names: Set<String>, in all: [Entry]) -> [Float] {
    let texts = all.map { Self.names($0.task.request).union(Self.names($0.task.answer)) }
    var weights: [String: Float] = [:]
    for name in names {
      let count = texts.count { $0.contains(name) }
      weights[name] = count == 0 ? 0 : log(1 + Float(all.count) / Float(count))
    }
    let most = log(1 + Float(all.count))
    return texts.map { text in
      min(1, names.reduce(0) { $0 + (text.contains($1) ? weights[$1] ?? 0 : 0) } / max(most, 1))
    }
  }

  static func names(_ text: String) -> Set<String> {
    let words = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
      .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    return Set(words.filter { $0.count > 2 || $0.allSatisfy(\.isNumber) }).subtracting(common)
  }

  /// Words that are in every other request.
  private static let common = Set(
    """
    the and for that this with from into have has had was were what when where who why how did does done can could would should will \
    you your our are not but now then again please just open close write send make find show tell give get put take look its it's \
    window app page click press scroll down back next all one two about there here some any over out off \
    der die das den dem des ein eine einen einem einer und oder aber mit von vom fur auf aus bei nach uber ist war sind hat habe \
    hast wie was wann wer warum bitte mal noch schon nicht kein ich mich mir mein meine dein deine dich dir wir uns sie ihr ihm \
    ihn offne mach schreib sende zeig finde nimm gib fenster seite zuruck weiter spat
    """.split(separator: " ").map(String.init))

  // MARK: Numbers

  /// Only the direction counts, so each vector uses the whole range of a byte.
  static func packed(_ vector: [Float]) -> Data {
    let most = max(vector.map(abs).max() ?? 0, .leastNormalMagnitude)
    return Data(vector.map { UInt8(bitPattern: Int8(($0 / most * 127).rounded())) })
  }

  static func likeness(_ vector: [Float], _ packed: Data) -> Float {
    guard packed.count == vector.count else { return 0 }
    return packed.withUnsafeBytes { bytes in
      var (product, length) = (Float(0), Float(0))
      for (number, byte) in zip(vector, bytes) {
        let other = Float(Int8(bitPattern: byte))
        product += number * other
        length += other * other
      }
      return length > 0 ? product / length.squareRoot() : 0
    }
  }
}
