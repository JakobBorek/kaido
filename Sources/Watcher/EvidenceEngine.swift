import Foundation
import WingsuitCore

/// Collects hints of different reliability and decides when they add up. Like the watcher around it
/// expects, it's a plain function of frames, news and time.
struct EvidenceEngine: Sendable {
  // MARK: Memory of one block

  private struct Look: Sendable {
    var brightness: UInt8 = 0
    var structure: UInt8 = 0
    var signature: UInt16 = 0

    func isLike(_ other: Look) -> Bool {
      abs(Int(brightness) - Int(other.brightness)) <= 3
        && abs(Int(structure) - Int(other.structure)) <= 4
    }
  }

  /// What a block has been doing lately. Blocks that keep changing lose their say, as people stop
  /// noticing a ticking clock.
  private struct Habit: Sendable {
    /// The looks it had before the current one. Returning to one of them is no news.
    var past = (first: Look(), second: Look())
    var known = 0
    /// 0 when new, towards 1 when it keeps changing.
    var fatigue: Float = 0
    var changedAt: Float = -1e9
    /// Average time between changes.
    var rhythm: Float = 0
  }

  /// A connected area that has been changing.
  private struct Track: Sendable {
    var island: Island
    var bornAt: MonotonicTime
    var isNamed = false
    /// Mean brightness of every tile just before, to notice when it's gone again.
    var before: [UInt8]
  }

  struct Expectation: Sendable {
    var effect: ExpectedEffect
    var from: MonotonicTime
    /// Belief that the action did something, and that something else got in the way.
    var effectEvidence = 0.0
    var strangeEvidence = 0.0
    var latestAt: MonotonicTime?
    var isNear = false
    var covered = TileSet()
    var titleAt: MonotonicTime?
    var surprise: UnexpectedChange?
  }

  private static let convinced = 3.0
  private static let quietRange = 120.0...400.0
  private static let windowDelay = 95.0

  private var geometry: FrameGeometry?
  private var picture = Sense()
  private var brightness = [UInt8]()
  private var structure = [UInt8]()
  private var signatures = [UInt16](repeating: 0, count: Sense.count)
  private var spots = [UInt8](repeating: 0, count: Sense.count)
  private var habits = [Habit](repeating: Habit(), count: Sense.count)
  private var origin: MonotonicTime?
  private(set) var frameSequence: UInt64 = 0

  private(set) var lastChangeAt: MonotonicTime?
  private(set) var isSettled = true
  private var settledAt: MonotonicTime?
  /// Recent pauses inside a burst of changes. They say how long to wait for more.
  private var pauses: [Double] = [90, 90, 90]
  private var tracks: [Track] = []
  private var windows: [WindowAppearance] = []
  private(set) var frontApp: AppInfo?
  private var spinner:
    (region: ScreenRect, since: MonotonicTime, seenAt: MonotonicTime, isAnnounced: Bool)?
  private var scroll: (direction: ScrollDirection, at: MonotonicTime)?
  private(set) var expectations: [UInt64: Expectation] = [:]
  /// Where the agent acted a moment ago. What changes there was caused by it.
  private var touched: [(tiles: TileSet, at: MonotonicTime)] = []

  var isLoading: Bool { spinner?.isAnnounced ?? false }
  var settleThreshold: Duration { .milliseconds(quiet) }
  var signature: [UInt8] { brightness.isEmpty ? [] : tileMeans() }

  /// Nine out of ten recent pauses were shorter than this, with some room on top.
  private var quiet: Double {
    let sorted = pauses.sorted()
    let typical = sorted[min(sorted.count - 1, sorted.count * 9 / 10)]
    return min(Self.quietRange.upperBound, max(Self.quietRange.lowerBound, typical * 1.5))
  }

  // MARK: Frames

  mutating func frame(
    _ next: inout Sense, _ info: (sequence: UInt64, at: MonotonicTime, geometry: FrameGeometry),
    dirty: [ScreenRect]? = nil
  ) -> [ScreenEvent] {
    var events: [ScreenEvent] = []
    if geometry?.region != info.geometry.region || geometry?.displayID != info.geometry.displayID {
      if let geometry, geometry.displayID != info.geometry.displayID {
        events.append(.displayChanged(info.geometry.displayID))
      }
      let running = expectations
      reset()
      expectations = running
      geometry = info.geometry
      origin = info.at
      swap(&picture, &next)
      brightness = picture.brightness
      structure = picture.structure
      for block in signatures.indices { signatures[block] = picture.signature(of: block) }
      frameSequence = info.sequence
      return events
    }
    defer { swap(&picture, &next) }
    geometry = info.geometry
    frameSequence = info.sequence
    let before = tileMeans()
    let news = weigh(next, at: info, dirty: dirty)
    if let area = news.restless { followSpinner(area, at: info.at, &events) }
    guard news.strength >= 1, let region = news.tiles.boundingRect(in: info.geometry.region) else {
      return events
    }
    let movement =
      news.allTiles.coverage > 0.08
      ? Movement.direction(
        from: picture, to: next, tiles: news.allTiles, ongoing: scroll?.direction) : nil
    if movement != nil { rest(news.blocks) }

    if let last = lastChangeAt {
      let pause = info.at.milliseconds(since: last)
      // Also learns from having settled too early.
      if pause < 700, !isSettled || pause < quiet + 350, expectations.isEmpty || !isSettled {
        pauses.append(pause)
        if pauses.count > 12 { pauses.removeFirst() }
      }
    }
    lastChangeAt = info.at
    isSettled = false
    if let movement {
      if scroll.map({ $0.direction != movement || info.at.milliseconds(since: $0.at) > 400 })
        ?? true
      {
        events.append(.scrolling(region, movement, at: info.at))
      }
      scroll = (movement, info.at)
    }
    events.append(
      .changed(
        ScreenChange(
          region: region, tiles: news.tiles, magnitude: news.magnitude,
          frameSequence: info.sequence,
          at: info.at)))
    if movement == nil {
      let blocks = news.blocks.filter { news.tiles.contains(Self.tile(of: $0)) }
      for island in Island.find(blocks, in: info.geometry.region).prefix(3) {
        follow(island, before: before, at: info.at)
      }
      noticeDepartures(at: info.at, &events)
    }
    weighEffects(news.tiles, region, isMovement: movement != nil, at: info.at)
    return events
  }

  private struct News {
    /// Everything that differs, tired or not.
    var allTiles = TileSet()
    var tiles = TileSet()
    var blocks: [Int] = []
    var strength = 0.0
    var magnitude = 0.0
    var restless: ScreenRect?
  }

  private mutating func weigh(
    _ next: Sense, at info: (sequence: UInt64, at: MonotonicTime, geometry: FrameGeometry),
    dirty: [ScreenRect]?
  ) -> News {
    let now = Float(info.at.milliseconds(since: origin ?? info.at))
    var news = News()
    let reported = dirty.map { rects in
      rects.reduce(into: TileSet()) {
        $0.formUnion(.covering($1.insetBy(-2), in: info.geometry.region))
      }
    }
    var perTile = [Float](repeating: 0, count: TileGrid.count)
    var restless = (minX: Int.max, minY: Int.max, maxX: -1, maxY: -1, count: 0)
    var difference = 0
    next.spots(from: picture, into: &spots)
    touched.removeAll { info.at.milliseconds(since: $0.at) > 1000 }
    let caused = touched.reduce(into: TileSet()) { $0.formUnion($1.tiles) }
    for block in 0..<Sense.count {
      let light = abs(Int(next.brightness[block]) - Int(brightness[block]))
      let shape = abs(Int(next.structure[block]) - Int(structure[block]))
      let spots = Int(spots[block])
      guard light >= 4 || shape >= 5 || spots > 0 else { continue }
      let (row, column) = (block / Sense.columns, block % Sense.columns)
      let tile = Self.tile(of: block)
      news.allTiles.insert(tile)
      news.blocks.append(block)
      difference += max(light, shape)

      let look = Look(
        brightness: next.brightness[block], structure: next.structure[block],
        signature: next.signature(of: block))
      var habit = habits[block]
      let pause = now - habit.changedAt
      func isKnown(_ past: Look) -> Bool {
        look.isLike(past) && (spots == 0 || look.signature == past.signature)
      }
      let isFamiliar =
        (habit.known > 0 && isKnown(habit.past.first))
        || (habit.known > 1 && isKnown(habit.past.second))
      // Rested blocks forget their fatigue within some ten seconds.
      habit.fatigue *= exp(-max(0, pause) / 6000)
      // One clearly different sample is as good as a visible change of the average.
      // Clicking a button again and again isn't an animation. One that was there before still is.
      let isCaused = caused.contains(tile) && habit.fatigue < 0.5
      let surprise = min(1, max(Float(max(light, shape)) / 24, Float(spots) / 3))
      let doubt: Float = isFamiliar && !isCaused ? surprise < 0.9 ? 0.25 : 0.5 : 1
      var weight = surprise * (1 - habit.fatigue) * doubt
      // A caret comes and goes at an even pace.
      if isFamiliar, !isCaused, (350...1100).contains(pause), abs(pause - habit.rhythm) < 90 {
        weight *= 0.25
      }
      // Pixels that moved although the system reported nothing there are more likely noise.
      if let reported, !reported.contains(tile) { weight *= 0.3 }
      // The clearest hint in a tile counts. Many faint ones are noise.
      perTile[tile] = max(perTile[tile], weight)

      if !isCaused {
        habit.rhythm =
          pause > 1500 ? 0 : habit.rhythm == 0 ? pause : habit.rhythm * 0.7 + pause * 0.3
        habit.fatigue = min(0.97, habit.fatigue + (1 - habit.fatigue) * (isFamiliar ? 0.32 : 0.2))
      }
      habit.past = (
        first: Look(
          brightness: brightness[block], structure: structure[block], signature: signatures[block]),
        second: habit.past.first
      )
      habit.known = min(2, habit.known + 1)
      habit.changedAt = now
      habits[block] = habit
      brightness[block] = look.brightness
      structure[block] = look.structure
      signatures[block] = look.signature
      if habit.fatigue > 0.7, habit.rhythm > 0, habit.rhythm < 230 {
        restless = (
          min(restless.minX, column), min(restless.minY, row), max(restless.maxX, column),
          max(restless.maxY, row), restless.count + 1
        )
      }
    }
    for (tile, weight) in perTile.enumerated() where weight >= 0.2 {
      news.tiles.insert(tile)
      news.strength += Double(weight) / 0.2
    }
    // A picture that changes nearly everywhere isn't something moving in a corner.
    if news.allTiles.coverage > 0.35 { rest(news.blocks) }
    if !news.blocks.isEmpty {
      news.magnitude = min(1, Double(difference) / Double(news.blocks.count) / 255)
    }
    if restless.count > 0, restless.maxX - restless.minX < 7, restless.maxY - restless.minY < 6 {
      let (width, height) = (info.geometry.region.width / 80, info.geometry.region.height / 50)
      news.restless = ScreenRect(
        x: info.geometry.region.minX + Double(restless.minX) * width,
        y: info.geometry.region.minY + Double(restless.minY) * height,
        width: Double(restless.maxX - restless.minX + 1) * width,
        height: Double(restless.maxY - restless.minY + 1) * height)
    }
    return news
  }

  private static func tile(of block: Int) -> Int {
    block / Sense.columns / Sense.perTile * TileGrid.columns
      + block % Sense.columns / Sense.perTile
  }

  private mutating func rest(_ blocks: [Int]) { for block in blocks { habits[block].fatigue = 0 } }

  private func tileMeans() -> [UInt8] {
    (0..<TileGrid.count).map { tile in
      var total = 0
      let (row, column) = (tile / TileGrid.columns * 5, tile % TileGrid.columns * 5)
      for y in row..<row + 5 {
        for x in column..<column + 5 { total += Int(brightness[y * 80 + x]) }
      }
      return UInt8(total / 25)
    }
  }

  // MARK: Areas over time

  private mutating func followSpinner(
    _ area: ScreenRect, at time: MonotonicTime, _ events: inout [ScreenEvent]
  ) {
    guard var current = spinner, current.region.insetBy(-30).intersects(area) else {
      spinner = (area, time, time, false)
      return
    }
    current.region = current.region.union(area)
    current.seenAt = time
    if !current.isAnnounced, time.milliseconds(since: current.since) >= 150 {
      current.isAnnounced = true
      events.append(.loading(current.region, isActive: true, at: time))
    }
    spinner = current
  }

  private mutating func follow(_ island: Island, before: [UInt8], at time: MonotonicTime) {
    if let index = tracks.lastIndex(where: {
      $0.island.region.insetBy(-20).intersects(island.region)
        && time.milliseconds(since: $0.bornAt) < Self.windowDelay
    }) {
      tracks[index].island.grow(by: island)
      return
    }
    if tracks.count >= 8 { tracks.removeFirst() }
    let isKnown = windows.contains {
      time.milliseconds(since: $0.at) < 400 && $0.frame.intersects(island.region)
    }
    tracks.append(
      Track(
        island: island, bornAt: time, isNamed: isKnown, before: before))
  }

  private mutating func noticeDepartures(at time: MonotonicTime, _ events: inout [ScreenEvent]) {
    let now = tileMeans()
    tracks.removeAll { track in
      guard time.milliseconds(since: track.bornAt) > 30, track.island.tiles.coverage >= 0.03,
        track.island.tiles.indices.allSatisfy({ abs(Int(now[$0]) - Int(track.before[$0])) <= 3 })
      else { return false }
      if track.isNamed, !windows.contains(where: { $0.frame.intersects(track.island.region) }) {
        events.append(
          .disappeared(
            WindowAppearance(
              kind: .unknown, frame: track.island.region, evidence: .pixels, at: time)))
      }
      return true
    }
  }

  private func looksLikeWindow(_ track: Track) -> Bool {
    (0.03...0.6).contains(track.island.tiles.coverage) && track.island.rim >= 0.7
  }

  // MARK: News from accessibility

  mutating func news(_ event: AXEvent) -> [ScreenEvent] {
    guard event.app?.bundleID != AppIdentity.bundleID else { return [] }
    var events: [ScreenEvent] = []
    let kinds: [AXEvent.Kind: WindowAppearance.Kind] = [
      .windowCreated: .window, .dialogCreated: .dialog, .sheetCreated: .sheet, .menuOpened: .menu,
      .systemPromptAppeared: .systemPrompt,
    ]
    if let kind = kinds[event.kind] {
      let match = tracks.lastIndex {
        event.at.milliseconds(since: $0.bornAt) < 500
          && (event.frame?.intersects($0.island.region) ?? true)
      }
      let window = WindowAppearance(
        kind: kind, title: event.title,
        frame: event.frame ?? match.map { tracks[$0].island.region } ?? geometry?.region ?? .zero,
        app: event.app,
        evidence: match == nil ? .accessibility : .both, at: event.at)
      if let match { tracks[match].isNamed = true }
      windows.append(window)
      if windows.count > 12 { windows.removeFirst() }
      events.append(.appeared(window))
    }
    let closed: Set<WindowAppearance.Kind> =
      event.kind == .menuClosed
      ? [.menu] : event.kind == .windowClosed ? [.window, .dialog, .sheet] : []
    if let index = windows.lastIndex(where: { closed.contains($0.kind) }) {
      var gone = windows.remove(at: index)
      gone.at = event.at
      events.append(.disappeared(gone))
    }
    weighEffects(event)
    if event.kind == .appActivated { frontApp = event.app }
    return events
  }

  // MARK: Time

  mutating func advance(to now: MonotonicTime) -> [ScreenEvent] {
    var events: [ScreenEvent] = []
    if let current = spinner, now.milliseconds(since: current.seenAt) > 500 {
      spinner = nil
      if current.isAnnounced { events.append(.loading(current.region, isActive: false, at: now)) }
    }
    for index in tracks.indices
    where !tracks[index].isNamed
      && now.milliseconds(since: tracks[index].bornAt) >= Self.windowDelay
    {
      tracks[index].isNamed = true
      guard looksLikeWindow(tracks[index]) else {
        // Never report it as gone either.
        tracks[index].island.tiles = TileSet()
        continue
      }
      let track = tracks[index]
      events.append(
        .appeared(
          WindowAppearance(
            kind: .unknown, frame: track.island.region, evidence: .pixels, at: track.bornAt)
        ))
      weighWindow(track)
    }
    tracks.removeAll { $0.isNamed && $0.island.tiles.isEmpty }
    if !isSettled, let last = lastChangeAt, now.milliseconds(since: last) >= quiet {
      isSettled = true
      settledAt = now
      scroll = nil
      // Calm screens slowly make it quicker again.
      pauses.append(80)
      if pauses.count > 12 { pauses.removeFirst() }
      events.append(
        .settled(ScreenSettled(at: now, lastChangeAt: last, frameSequence: frameSequence)))
    }
    return events
  }

  var nextDeadline: MonotonicTime? {
    var times: [MonotonicTime] = []
    if let spinner { times.append(spinner.seenAt + .milliseconds(501)) }
    times += tracks.filter { !$0.isNamed }.map { $0.bornAt + .milliseconds(Self.windowDelay) }
    if !isSettled, let lastChangeAt { times.append(lastChangeAt + .milliseconds(quiet)) }
    return times.min()
  }

  mutating func reset() {
    let (kept, app) = (pauses, frontApp)
    self = EvidenceEngine()
    pauses = kept
    frontApp = app
  }

  // MARK: Judging actions

  mutating func expect(_ effect: ExpectedEffect, from time: MonotonicTime, id: UInt64) {
    expectations[id] = Expectation(effect: effect, from: time)
    if let target = effect.target, let geometry {
      touched.append((.covering(target.insetBy(-24), in: geometry.region), time))
    }
  }

  mutating func forget(_ id: UInt64) { expectations[id] = nil }

  /// How strange a change of this size is, given what was asked for. Each full screen counts this much.
  private static func sizeWeight(_ kind: ExpectedEffect.Kind) -> Double {
    switch kind {
    case .newContent, .appSwitch, .anything, .scroll: 0
    case .nearTarget, .menu: 6.6
    case .nothing, .textEntry: 9.5
    }
  }

  private mutating func weighEffects(
    _ tiles: TileSet, _ region: ScreenRect, isMovement: Bool, at time: MonotonicTime
  ) {
    guard let geometry else { return }
    let screen = geometry.region
    let isNotification = Self.isNotification(region, on: screen)
    for (id, var expectation) in expectations where time > expectation.from {
      let isNear =
        expectation.effect.target.map {
          TileSet.covering($0.insetBy(-48), in: screen).intersects(tiles)
        }
        ?? true
      if isNear || !isNotification {
        expectation.isNear = expectation.isNear || isNear
        expectation.effectEvidence += isNear ? 2 : 1
        expectation.latestAt = time
      }
      if !isMovement {
        expectation.covered.formUnion(tiles)
        let isNewPage = expectation.titleAt.map { abs($0.milliseconds(since: time)) < 700 } ?? false
        let weight = Self.sizeWeight(expectation.effect.kind)
        let size =
          expectation.covered.coverage
          * (weight + (isNewPage && expectation.effect.kind == .scroll ? 7 : 0))
        let evidence = expectation.strangeEvidence + size + (isNewPage && weight > 0 ? 1.4 : 0)
        if size > 0, evidence >= Self.convinced, expectation.surprise == nil {
          expectation.surprise = UnexpectedChange(
            reason: isNewPage ? .navigatedAway : .largeChange, region: region,
            summary: isNewPage
              ? "The window shows a different page." : "Most of the screen changed.",
            at: time)
        }
      }
      expectations[id] = expectation
    }
  }

  /// Notifications slide in at the top right and have nothing to do with the action.
  private static func isNotification(_ region: ScreenRect, on screen: ScreenRect) -> Bool {
    region.minX > screen.minX + screen.width * 0.7
      && region.maxY < screen.minY + screen.height * 0.22
  }

  private mutating func weighWindow(_ track: Track) {
    guard let geometry, !Self.isNotification(track.island.region, on: geometry.region) else {
      return
    }
    for (id, var expectation) in expectations where track.bornAt > expectation.from {
      guard [.nothing, .nearTarget, .textEntry].contains(expectation.effect.kind) else { continue }
      let isAtTarget =
        expectation.effect.target.map { track.island.region.insetBy(-24).intersects($0) } ?? false
      let coverage = track.island.tiles.coverage
      expectation.strangeEvidence += isAtTarget ? 0 : 2.5 + (coverage >= 0.05 ? 1 : 0)
      if expectation.strangeEvidence >= Self.convinced, expectation.surprise == nil {
        expectation.surprise = UnexpectedChange(
          reason: .dialog, region: track.island.region,
          summary: "Something opened over the window.",
          at: track.bornAt)
      }
      expectations[id] = expectation
    }
  }

  private mutating func weighEffects(_ event: AXEvent) {
    let title = event.title.map { " titled “\($0.prefix(80))”" } ?? ""
    for (id, var expectation) in expectations where event.at >= expectation.from {
      defer { expectations[id] = expectation }
      let kind = expectation.effect.kind
      let welcomesWindows = kind == .newContent || kind == .appSwitch
      func surprise(_ reason: UnexpectedChange.Reason, _ summary: String) {
        guard expectation.surprise == nil else { return }
        expectation.surprise = UnexpectedChange(
          reason: reason, region: event.frame, summary: summary, at: event.at)
      }
      func confirm() {
        expectation.effectEvidence += 2
        expectation.isNear = true
        expectation.latestAt = max(event.at, expectation.latestAt ?? event.at)
      }
      if event.kind == .systemPromptAppeared {
        surprise(.systemPrompt, "macOS is asking for something\(title).")
        continue
      }
      if event.kind == .titleChanged { expectation.titleAt = event.at }
      guard kind != .anything else { continue }
      switch event.kind {
      case .appActivated:
        let isSame = event.app?.bundleID != nil && event.app?.bundleID == frontApp?.bundleID
        if expectation.effect.appBundleID.map({ $0 == event.app?.bundleID }) ?? (kind == .appSwitch)
        {
          confirm()
        } else if !isSame {
          surprise(.appSwitched, "\(event.app?.name ?? "Another app") came to the front.")
        }
      case .dialogCreated, .sheetCreated:
        welcomesWindows
          ? confirm()
          : surprise(
            .dialog, "\(event.kind == .sheetCreated ? "A sheet" : "A dialog")\(title) opened.")
      case .windowCreated:
        let share = (event.frame?.area ?? .infinity) / max(1, geometry?.region.area ?? 1)
        if welcomesWindows {
          confirm()
        } else if share >= 0.04 {
          surprise(.dialog, "A window\(title) opened.")
        }
      case .menuOpened: confirm()
      case .windowClosed, .appTerminated:
        welcomesWindows ? confirm() : surprise(.windowClosed, "The window\(title) closed.")
      default: break
      }
    }
  }

  func verdict(_ id: UInt64, at now: MonotonicTime, isFinal: Bool) -> EffectVerdict? {
    guard let expectation = expectations[id] else { return .noVisibleChange }
    if let surprise = expectation.surprise { return .unexpected(surprise) }
    let kind = expectation.effect.kind
    if kind == .nothing, !isFinal {
      guard now.milliseconds(since: expectation.from) >= Self.quietRange.lowerBound else {
        return nil
      }
      return expectation.effectEvidence > 0 ? .asExpected(at: now) : .noVisibleChange
    }
    guard let latest = expectation.latestAt, expectation.effectEvidence >= 1 else {
      return isFinal ? .noVisibleChange : nil
    }
    if isFinal { return .asExpected(at: now) }
    let isLarge = [.newContent, .appSwitch, .scroll].contains(kind) || !expectation.isNear
    guard now.milliseconds(since: latest) >= (isLarge ? quiet : 65), !(isLarge && isLoading),
      // Something came up that has no name yet. It may be in the way.
      !tracks.contains(where: { !$0.isNamed && looksLikeWindow($0) })
    else { return nil }
    return .asExpected(at: now)
  }

  func verdictDeadline(_ id: UInt64) -> MonotonicTime? {
    guard let expectation = expectations[id] else { return nil }
    if expectation.effect.kind == .nothing {
      return expectation.from + .milliseconds(Self.quietRange.lowerBound)
    }
    return expectation.latestAt.map { $0 + .milliseconds(65) }
  }

  func settled(since time: MonotonicTime, at now: MonotonicTime) -> SettleOutcome? {
    if let last = lastChangeAt, last > time {
      return isSettled
        ? .settled(
          ScreenSettled(at: settledAt ?? now, lastChangeAt: last, frameSequence: frameSequence))
        : nil
    }
    return now.milliseconds(since: time) >= quiet && isSettled ? .unchanged : nil
  }
}
