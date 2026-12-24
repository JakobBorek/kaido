import WingsuitCore

/// Keeps the element list read and compacted ahead of time, so the next request doesn't have to wait
/// for it (§5a.6).
actor ElementList {
  struct Prepared: Sendable {
    var snapshot: AXSnapshot
    var geometry: FrameGeometry
    var text: String
    /// Text in it that reads like orders for the agent.
    var findings: [InjectionFinding]
  }

  private let accessibility: any AccessibilityReading
  private let compactor: any AXCompacting
  private let safety: any SafetyChecking
  private let clock: LoopClock
  private let tuning: LoopTuning
  private let task: String
  private var prepared: Prepared?
  private var refreshing: Task<Prepared?, Never>?

  init(_ environment: LoopEnvironment, task: String) {
    accessibility = environment.dependencies.accessibility
    compactor = environment.dependencies.compactor
    safety = environment.dependencies.safety
    clock = environment.clock
    tuning = environment.tuning
    self.task = task
  }

  /// The list as of now. Answers from memory when nothing has changed since it was prepared.
  func current(for geometry: FrameGeometry) async -> Prepared? {
    if let prepared, prepared.geometry == geometry,
      accessibility.cachedSnapshot == prepared.snapshot
    {
      return prepared
    }
    return await refresh(for: geometry)
  }

  /// Reads the list again. Calls that come meanwhile share the result.
  @discardableResult
  func refresh(for geometry: FrameGeometry) async -> Prepared? {
    if let refreshing { return await refreshing.value }
    let work = Task { await read(geometry) }
    refreshing = work
    let result = await work.value
    refreshing = nil
    prepared = result
    return result
  }

  private func read(_ geometry: FrameGeometry) async -> Prepared? {
    let snapshot = await clock.within(tuning.snapshot) { [accessibility] in
      try? await accessibility.snapshot(AXSnapshotOptions(visibleRegion: geometry.region))
    }
    guard let snapshot = snapshot ?? nil else { return nil }
    if let prepared, prepared.snapshot == snapshot, prepared.geometry == geometry {
      return prepared
    }
    let text = compactor.compact(
      snapshot, geometry: geometry, options: AXCompactOptions(maxTokens: tuning.elementTokens))
    var texts = snapshot.elements.flatMap { [$0.label, $0.value ?? "", $0.placeholder ?? ""] }
    texts.append(snapshot.windowTitle ?? "")
    let findings = safety.scanForInjection(texts.filter { !$0.isEmpty }, task: task)
    return Prepared(snapshot: snapshot, geometry: geometry, text: text, findings: findings)
  }
}
