import Foundation
import WingsuitCore

public struct SpotlightSearch: FileSearching {
  private let files: UserFiles
  private let timeout: Duration

  public init() {
    self.init(files: UserFiles())
  }

  init(files: UserFiles, timeout: Duration = .milliseconds(1400)) {
    self.files = files
    self.timeout = timeout
  }

  public func search(_ query: FileQuery, limit: Int) async throws -> [FoundFile] {
    try Task.checkCancellation()
    guard limit > 0 else { return [] }
    let deadline = ContinuousClock.now.advanced(by: timeout)
    let plan = try SearchPlan(query)
    var results = SearchMatches(plan: plan, limit: limit)
    let source = MetadataSource(files: files, plan: plan, deadline: deadline)
    for try await candidate in source.matches() {
      try Task.checkCancellation()
      results.insert(candidate.file, opened: candidate.opened)
      if ContinuousClock.now >= deadline { break }
    }
    try Task.checkCancellation()
    return results.files
  }
}

/// One serial operation queue owns the query and all of its Objective-C objects. Only value
/// snapshots leave that queue. The independent stream deadline also bounds slow volume lookups.
private final class MetadataSource: @unchecked Sendable {
  struct Candidate: Sendable {
    let file: FoundFile
    let opened: Date?
  }
  typealias Stream = AsyncThrowingStream<Candidate, any Error>
  let files: UserFiles
  let plan: SearchPlan
  let deadline: ContinuousClock.Instant
  let queue = OperationQueue()
  private var query: NSMetadataQuery?
  private var observers: [any NSObjectProtocol] = []
  private var visited = Set<String>()
  private var scope: URL?

  init(files: UserFiles, plan: SearchPlan, deadline: ContinuousClock.Instant) {
    self.files = files
    self.plan = plan
    self.deadline = deadline
    queue.maxConcurrentOperationCount = 1
    queue.qualityOfService = .userInitiated
  }

  func matches() -> Stream {
    Stream { continuation in
      let timer = Task { [deadline] in
        do {
          try await Task.sleep(until: deadline, clock: .continuous)
          continuation.finish()
        } catch { return }
      }
      continuation.onTermination = { [self] _ in
        timer.cancel()
        queue.addOperation { [self] in stop() }
      }
      queue.addOperation { [self] in start(continuation) }
    }
  }

  private func start(_ output: Stream.Continuation) {
    guard ContinuousClock.now < deadline else { output.finish(); return }
    do {
      let directory = try files.folder(plan.folder)
      scope = directory
      let search = NSMetadataQuery()
      search.operationQueue = queue
      search.searchScopes = [directory]
      search.predicate = plan.predicate()
      search.sortDescriptors = [NSSortDescriptor(key: "kMDItemDateAdded", ascending: false)]
      search.notificationBatchingInterval = 0.1
      query = search
      for name in [
        Notification.Name.NSMetadataQueryGatheringProgress, .NSMetadataQueryDidFinishGathering,
      ] {
        let finished = name == .NSMetadataQueryDidFinishGathering
        let token = NotificationCenter.default.addObserver(
          forName: name, object: search, queue: nil
        ) { [weak self] _ in
          self?.queue.addOperation { [weak self] in self?.collect(output, finished: finished) }
        }
        observers.append(token)
      }
      if !search.start() { throw FileFailure.unavailable }
    } catch { output.finish(throwing: error) }
  }

  private func stop() {
    for observer in observers { NotificationCenter.default.removeObserver(observer) }
    observers.removeAll()
    query?.stop()
    query = nil
  }

  private func collect(_ output: Stream.Continuation, finished: Bool) {
    guard let query, let scope else { return }
    query.disableUpdates()
    defer { query.enableUpdates() }
    for i in 0..<query.resultCount {
      guard ContinuousClock.now < deadline else { break }
      guard let item = query.result(at: i) as? NSMetadataItem,
        let path = item.value(forAttribute: "kMDItemPath") as? String,
        path.hasPrefix(scope.path + "/"), visited.insert(path).inserted,
        let url = try? files.checked(
          path, kind: plan.kind == .folder ? .directory : plan.kind == .any ? .either : .file)
      else { continue }
      if case .terminated = output.yield(candidate(item, url: url)) { return }
    }
    if finished { output.finish() }
  }

  private func candidate(_ item: NSMetadataItem, url: URL) -> Candidate {
    func date(_ key: String) -> Date? {
      let value = item.value(forAttribute: key)
      return value as? Date ?? (value as? [Date])?.max()
    }
    let origins = item.value(forAttribute: "kMDItemWhereFroms") as? [String] ?? []
    let file = FoundFile(
      url: url,
      kind: item.value(forAttribute: "kMDItemKind") as? String ?? url.pathExtension,
      bytes: (item.value(forAttribute: "kMDItemFSSize") as? NSNumber)?.int64Value,
      modifiedAt: date("kMDItemContentModificationDate"),
      addedAt: date("kMDItemDownloadedDate") ?? date("kMDItemDateAdded"),
      origin: origins.compactMap(SearchResults.origin).first)
    return Candidate(file: file, opened: date("kMDItemLastUsedDate"))
  }
}
