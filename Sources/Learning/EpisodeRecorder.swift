import Foundation
import Synchronization
import WingsuitCore

/// Learns by watching: records what the user shows, as readable steps, and hands the closest demonstration to the
/// model when something similar is asked. Everything stays in one folder that only the user can read.
public final class EpisodeRecorder: EpisodeRecording, ExampleRetrieving {
  struct Record: Codable, Sendable {
    var summary: EpisodeSummary
    var appName: String?
    var steps: [String]
  }
  private struct Session {
    var id = EpisodeID()
    var task: String
    var startedAt = Date()
    var steps: Demonstration
    var app: AppInfo?
    /// What was said, until everything done before it has been seen. Looking at the screen takes longer than listening.
    var words: [(text: String, at: MonotonicTime)] = []

    mutating func addWords(saidBefore time: MonotonicTime? = nil) {
      while let next = words.first, time.map({ next.at < $0 }) ?? true {
        steps.add(words: next.text)
        words.removeFirst()
      }
    }
  }

  static let most = 200
  private let takeover: any TakeoverMonitoring
  private let accessibility: any AccessibilityReading
  private let isSecret: @Sendable (String) -> Bool
  private let folder: URL
  private let session = Mutex<Session?>(nil)
  private let watching = Mutex<Task<Void, Never>?>(nil)
  private let feed = Broadcaster<Bool>()
  private let store = NSLock()

  public init(
    takeover: any TakeoverMonitoring, accessibility: any AccessibilityReading,
    folder: URL = AppPaths.learning, isSecret: @escaping @Sendable (String) -> Bool
  ) {
    self.takeover = takeover
    self.accessibility = accessibility
    self.folder = folder
    self.isSecret = isSecret
  }

  public var isRecording: Bool { session.withLock { $0 != nil } }
  public func recordingChanges() -> AsyncStream<Bool> { feed.subscribe() }

  // The app's own tasks aren't recorded: only what the user shows is worth more than what the model knows.
  public func begin(task: String, app: AppInfo?, source: EpisodeSource) async -> EpisodeID? { nil }
  public func record(_ step: EpisodeStep, in episode: EpisodeID) async {}
  public func finish(_ episode: EpisodeID, outcome: EpisodeOutcome) async {}

  // MARK: Watching

  public func startDemonstration(of task: String) async throws {
    try await takeover.start()
    let inputs = takeover.inputs()
    session.withLock { $0 = Session(task: task, steps: Demonstration(isSecret: isSecret)) }
    feed.send(true)
    let work = Task { [weak self] in
      for await input in inputs {
        guard let self, !Task.isCancelled else { return }
        await self.see(input)
      }
    }
    watching.withLock { old in
      old?.cancel()
      old = work
    }
  }

  private func see(_ input: UserInput) async {
    switch input.kind {
    case .mouseDown, .keyDown, .scrolled: break
    default: return
    }
    var scene = Demonstration.Scene()
    scene.app = await accessibility.frontmostApp()
    let tree = accessibility.cachedSnapshot
    (scene.window, scene.windowFrame) = (tree?.windowTitle, tree?.windowFrame)
    if tree == nil, case .mouseDown = input.kind,
      let read = try? await accessibility.snapshot(AXSnapshotOptions(maxElements: 1))
    {
      (scene.window, scene.windowFrame) = (read.windowTitle, read.windowFrame)
    }
    switch input.kind {
    case .mouseDown: scene.element = await accessibility.element(at: input.location)
    case .keyDown:
      scene.element = await accessibility.focusedElement()
      scene.isSecure = await accessibility.isSecureInputActive()
    default: break
    }
    session.withLock { [scene] session in
      session?.addWords(saidBefore: input.at)
      session?.steps.add(input, scene)
      if session?.app == nil, !Demonstration.isPrivate(scene) { session?.app = scene.app }
    }
  }

  public func note(_ words: String) async {
    let now = MonotonicTime.now()
    session.withLock { $0?.words.append((words, now)) }
  }

  public func stopDemonstration() async -> EpisodeSummary? {
    watching.withLock { task in
      task?.cancel()
      task = nil
    }
    guard
      var done = session.withLock({ session in
        defer { session = nil }
        session?.addWords()
        return session
      })
    else { return nil }
    feed.send(false)
    let steps = done.steps.finish()
    // "In WhatsApp" alone is nothing to learn from.
    guard steps.contains(where: { !$0.hasPrefix("in ") && !$0.hasPrefix("[") }) else { return nil }
    let title =
      done.task.isEmpty ? "What the user showed in \(done.app?.name ?? "an app")" : done.task
    let summary = EpisodeSummary(
      id: done.id, task: title, appBundleID: done.app?.bundleID, source: .demonstration,
      outcome: .success, stepCount: steps.count, startedAt: done.startedAt)
    do {
      try save(Record(summary: summary, appName: done.app?.name, steps: steps))
    } catch {
      Log.learning.error(
        "a demonstration couldn't be saved: \(error.localizedDescription, privacy: .public)")
      return nil
    }
    return summary
  }

  // MARK: Files

  private func file(_ id: EpisodeID) -> URL { folder.appending(path: "\(id.uuid.uuidString).json") }

  private func save(_ record: Record) throws {
    try store.withLock {
      let files = FileManager.default
      try files.createDirectory(
        at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      let url = file(record.summary.id)
      let data = try JSONEncoder().encode(record)
      // Private from its first moment, and complete or not there at all.
      let draft = folder.appending(path: ".\(record.summary.id.uuid.uuidString).part")
      guard
        files.createFile(atPath: draft.path, contents: data, attributes: [.posixPermissions: 0o600])
      else { throw CocoaError(.fileWriteUnknown) }
      try files.moveItem(at: draft, to: url)
    }
    let old = records().sorted { $0.summary.startedAt > $1.summary.startedAt }.dropFirst(Self.most)
    for record in old { try? FileManager.default.removeItem(at: file(record.summary.id)) }
  }

  private func records() -> [Record] {
    store.withLock {
      let files =
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))
        ?? []
      return files.filter { $0.pathExtension == "json" }.compactMap { url in
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Record.self, from: $0) }
      }
    }
  }

  public func episodes() async -> [EpisodeSummary] { records().map(\.summary) }

  public func delete(_ episodes: [EpisodeID]) async throws {
    try store.withLock {
      for id in episodes {
        let url = file(id)
        if FileManager.default.fileExists(atPath: url.path) {
          try FileManager.default.removeItem(at: url)
        }
      }
    }
  }

  // MARK: Finding

  public func examples(for task: String, app: AppInfo?, limit: Int) async -> [FewShotExample] {
    let records = records()
    guard !records.isEmpty, limit > 0 else { return [] }
    let wanted = Self.words(task)
    // "Do it like I showed you" means the last one.
    let pointing = [
      "showed you", "shown you", "taught you", "learned from me", "gezeigt", "like i did",
      "beigebracht",
    ].contains(where: task.lowercased().contains)
    let newest = records.map(\.summary.startedAt).max()
    let scored = records.map { record -> FewShotExample in
      let known = Self.words(record.summary.task + " " + (record.appName ?? ""))
      let shared = Double(wanted.intersection(known).count)
      var score =
        wanted.isEmpty || known.isEmpty ? 0 : shared / Double(min(wanted.count, known.count))
      // One shared word out of many can be chance.
      if shared == 1, min(wanted.count, known.count) > 2 { score = min(score, 0.4) }
      if shared > 0, let app, record.summary.appBundleID == app.bundleID { score += 0.15 }
      if pointing, record.summary.startedAt == newest { score = max(score, 1) }
      return FewShotExample(
        task: record.summary.task + " (shown by the user: do it the same way)",
        appName: record.appName,
        steps: record.steps, similarity: min(score, 1))
    }
    return Array(
      scored.filter { $0.similarity >= 0.5 }.sorted { $0.similarity > $1.similarity }.prefix(limit))
  }

  static func words(_ text: String) -> Set<String> {
    let all = text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    return Set(
      all.filter { $0.count > 1 && !small.contains($0) }.map {
        $0.count > 4 && $0.hasSuffix("s") ? String($0.dropLast()) : $0
      })
  }

  private static let small: Set<String> = [
    "the", "an", "to", "in", "on", "and", "of", "for", "my", "me", "it", "how", "do", "this",
    "that", "with", "you",
    "please", "can", "is", "at", "from", "what", "user", "showed", "app", "der", "die", "das",
    "und", "ein", "eine",
    "mir", "wie", "man", "zu", "in", "im",
  ]
}
