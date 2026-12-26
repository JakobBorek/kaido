import Accelerate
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
  private var index = Index()
  private var recent: [UUID] = []
  /// What was behind which door of which app.
  private struct Place: Codable {
    var names: [String]
    var at: Date
    /// What the door and each of the names are about.
    var about: [Data]?
  }
  private var places: [String: [String: Place]]?
  private var writing: Task<Void, Never>?
  private var placesFile: URL { file.deletingLastPathComponent().appending(path: "places.json") }
  static let (mostApps, mostDoors) = (200, 40)

  /// Everything in a form that's searched in one go. Read out of the entries each time, three thousand tasks took 80 ms, and what comes
  /// too late isn't there at all.
  private struct Index {
    /// The vectors one after the other, each of length 1, and which task each belongs to.
    var vectors: [Float] = []
    var owners: [(entry: Int, isAnswer: Bool)] = []
    /// The words of each task, and in how many tasks each word is.
    var names: [Set<String>] = []
    var counts: [String: Int] = [:]

    init(_ entries: [Entry] = []) { for entry in entries { add(entry) } }

    mutating func add(_ entry: Entry) {
      for (part, about) in entry.about.enumerated() where about.count == Meaning.dimension {
        vectors += TaskMemory.unpacked(about)
        owners.append((names.count, part > 0))
      }
      let words = TaskMemory.names(entry.task.request).union(TaskMemory.names(entry.task.answer))
      names.append(words)
      for word in words { counts[word, default: 0] += 1 }
    }

    /// For each task, how close its request or its answer is to a sentence.
    func likeness(to vector: [Float], less: Float = 0) -> [Float] {
      var products = [Float](repeating: 0, count: owners.count)
      if !owners.isEmpty {
        vDSP_mmul(
          vectors, 1, vector, 1, &products, 1, vDSP_Length(owners.count), 1,
          vDSP_Length(Meaning.dimension))
      }
      var result = [Float](repeating: 0, count: names.count)
      for (product, owner) in zip(products, owners) {
        result[owner.entry] = max(result[owner.entry], product - less - (owner.isAnswer ? 0.03 : 0))
      }
      return result
    }

    /// 0 to 1 for each task: how many of the words it shares, where a word that's in few tasks counts most. "Keller" says more than
    /// "send".
    func rarity(of wanted: Set<String>) -> [Float] {
      let known = wanted.compactMap { word in
        counts[word].map { (word, log(1 + Float(names.count) / Float($0))) }
      }
      guard !known.isEmpty else { return [Float](repeating: 0, count: names.count) }
      let most = max(log(1 + Float(names.count)), 1)
      return names.map { words in
        min(1, known.reduce(0) { $0 + (words.contains($1.0) ? $1.1 : 0) } / most)
      }
    }
  }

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
    (entries, index) = (all, Index(all))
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
    if all.count > Self.limit {
      all = all.suffix(Self.limit * 9 / 10)
      (entries, index) = (all, Index(all))
      return write()
    }
    entries = all
    index.add(entry)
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
    replace(file, with: data)
  }

  private func replace(_ file: URL, with data: Data) {
    let new = file.appendingPathExtension("new")
    try? FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    guard (try? data.write(to: new, options: .atomic)) != nil else { return }
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: new.path)
    _ = try? FileManager.default.replaceItemAt(file, withItemAt: new)
  }

  public func all() -> [PastTask] { load().reversed().map(\.task) }

  public func forget(_ tasks: Set<UUID>?) {
    guard let tasks else {
      (entries, index, places) = ([], Index(), [:])
      try? FileManager.default.removeItem(at: file)
      try? FileManager.default.removeItem(at: placesFile)
      return
    }
    let left = load().filter { !tasks.contains($0.task.id) }
    (entries, index) = (left, Index(left))
    write()
  }

  // MARK: Where things are

  private func loadPlaces() -> [String: [String: Place]] {
    if let places { return places }
    let all =
      (try? Data(contentsOf: placesFile)).flatMap {
        try? JSONDecoder().decode([String: [String: Place]].self, from: $0)
      } ?? [:]
    places = all
    return all
  }

  // Async like in the protocol. Otherwise a direct call takes the empty one that's there for whoever keeps no places.
  public func keep(_ names: [String], behind door: String, in app: String) async {
    guard isOn(), !names.isEmpty, !(names + [door]).contains(where: isSecret) else { return }
    var all = loadPlaces()
    let old = all[app]?[door]
    let isNews = old?.names != names
    all[app, default: [:]][door] = Place(names: names, at: Date(), about: isNews ? nil : old?.about)
    if let doors = all[app], doors.count > Self.mostDoors,
      let oldest = doors.min(by: { $0.value.at < $1.value.at })
    {
      all[app]?[oldest.key] = nil
    }
    if all.count > Self.mostApps {
      let last = all.mapValues { $0.values.map(\.at).max() ?? .distantPast }
      if let oldest = last.min(by: { $0.value < $1.value }) { all[oldest.key] = nil }
    }
    places = all
    guard isNews else { return }
    // Takes up to a tenth of a second. The next request is on its way right now and doesn't wait for it.
    writing?.cancel()
    writing = Task { [weak self] in
      guard (try? await Task.sleep(for: .milliseconds(600))) != nil else { return }
      await self?.finishPlaces()
    }
  }

  /// Works out what the new ones are about, and writes all of it down.
  func finishPlaces() {
    writing?.cancel()
    writing = nil
    guard isOn(), var all = places, !all.isEmpty else { return }
    if let meaning = reader() {
      for (app, doors) in all {
        for (door, place) in doors where place.about == nil {
          all[app]?[door]?.about = ([door] + place.names).map { Self.packed(meaning.vector($0)) }
        }
      }
    }
    places = all
    guard let data = try? JSONEncoder().encode(all) else { return }
    replace(placesFile, with: data)
  }

  /// "The clock makes me nervous" is closest to "Timer". The right one of twelve tabs is first in 62 of 100 cases and among the first five in 94,
  /// going by the one name that fits best.
  public func places(in app: String, about words: String) async -> [AppPlaces.Door] {
    guard isOn(), let doors = loadPlaces()[app] else { return [] }
    let sorted = doors.sorted { $0.key < $1.key }
    let all = sorted.map { AppPlaces.Door(name: $0.key, behind: $0.value.names) }
    guard !words.isEmpty, let reader = reader() else { return all }
    let wish = reader.vector(String(words.suffix(300)))
    let scores = sorted.map { _, place in
      (place.about ?? []).map { vDSP.dot(Self.unpacked($0), wish) }.max() ?? 0
    }
    return all.indices.sorted { (scores[$0], $1) > (scores[$1], $0) }.map { all[$0] }
  }

  // MARK: Remembering

  public func recall(_ words: String, before: String?, limit: Int) -> [PastTask] {
    guard isOn(), limit > 0 else { return [] }
    let all = load()
    // Those are in every request anyway.
    let isRecent = { (entry: Entry) in self.recent.contains(entry.task.id) }
    if let time = PastTime.asked(words) {
      let then = all.filter { time.contains($0.task.at) && !isRecent($0) }.map(\.task)
      if !then.isEmpty { return Array(then.suffix(max(limit, 8)).reversed()) }
    }
    let names = Self.names(words)
    // "Open Mail" and "go back" don't bring anything to mind.
    guard !all.isEmpty, !names.isEmpty else { return [] }
    var scores = index.rarity(of: names)
    if let reader = reader() {
      let now = index.likeness(to: reader.vector(words))
      // Where the conversation was heading. It counts a little less than what's being said.
      let heading = before.map {
        index.likeness(to: reader.vector("\($0.suffix(300)). \(words)"), less: 0.05)
      }
      for entry in scores.indices {
        scores[entry] = max(now[entry], heading?[entry] ?? 0) + 0.2 * scores[entry]
      }
    }
    // Without the model for meaning only the words are left.
    let found = zip(all, scores).filter { $0.1 >= Self.related && !isRecent($0.0) }
    guard let best = found.map(\.1).max() else { return [] }
    return found.filter { $0.1 >= best - 0.1 }
      .sorted { ($0.1, $0.0.task.at) > ($1.1, $1.0.task.at) }
      .prefix(limit).map(\.0.task)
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

  /// With length 1, so the likeness of two is their product.
  static func unpacked(_ packed: Data) -> [Float] {
    let bytes = packed.map { Float(Int8(bitPattern: $0)) }
    let length = vDSP.sumOfSquares(bytes).squareRoot()
    return length > 0 ? vDSP.divide(bytes, length) : bytes
  }
}
