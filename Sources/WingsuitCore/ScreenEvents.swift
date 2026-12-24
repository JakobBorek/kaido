import Foundation

/// The coarse grid the change watcher reports in: 16 columns by 10 rows over the captured display.
public enum TileGrid {
  public static let columns = 16
  public static let rows = 10
  public static let count = columns * rows
}

/// A set of grid tiles, stored as 160 bits.
public struct TileSet: Sendable, Hashable {
  private var low: UInt64 = 0
  private var middle: UInt64 = 0
  private var high: UInt64 = 0

  public init() {}

  public init(_ indices: some Sequence<Int>) {
    for index in indices { insert(index) }
  }

  /// `index` is `row * TileGrid.columns + column`.
  public mutating func insert(_ index: Int) {
    precondition(index >= 0 && index < TileGrid.count)
    let bit = UInt64(1) << UInt64(index % 64)
    switch index / 64 {
    case 0: low |= bit
    case 1: middle |= bit
    default: high |= bit
    }
  }

  public func contains(_ index: Int) -> Bool {
    guard index >= 0, index < TileGrid.count else { return false }
    let bit = UInt64(1) << UInt64(index % 64)
    switch index / 64 {
    case 0: return low & bit != 0
    case 1: return middle & bit != 0
    default: return high & bit != 0
    }
  }

  public var count: Int { low.nonzeroBitCount + middle.nonzeroBitCount + high.nonzeroBitCount }
  public var isEmpty: Bool { low == 0 && middle == 0 && high == 0 }
  /// Share of the screen covered, 0 to 1.
  public var coverage: Double { Double(count) / Double(TileGrid.count) }

  public mutating func formUnion(_ other: TileSet) {
    low |= other.low
    middle |= other.middle
    high |= other.high
  }

  public func union(_ other: TileSet) -> TileSet {
    var result = self
    result.formUnion(other)
    return result
  }

  public func intersects(_ other: TileSet) -> Bool {
    low & other.low != 0 || middle & other.middle != 0 || high & other.high != 0
  }

  public var indices: [Int] { (0..<TileGrid.count).filter(contains) }

  /// The smallest rectangle around these tiles, on a display covering `region`.
  public func boundingRect(in region: ScreenRect) -> ScreenRect? {
    let indices = indices
    guard let first = indices.first else { return nil }
    var (minColumn, maxColumn) = (first % TileGrid.columns, first % TileGrid.columns)
    var (minRow, maxRow) = (first / TileGrid.columns, first / TileGrid.columns)
    for index in indices {
      minColumn = min(minColumn, index % TileGrid.columns)
      maxColumn = max(maxColumn, index % TileGrid.columns)
      minRow = min(minRow, index / TileGrid.columns)
      maxRow = max(maxRow, index / TileGrid.columns)
    }
    let width = region.width / Double(TileGrid.columns)
    let height = region.height / Double(TileGrid.rows)
    return ScreenRect(
      x: region.minX + Double(minColumn) * width, y: region.minY + Double(minRow) * height,
      width: Double(maxColumn - minColumn + 1) * width,
      height: Double(maxRow - minRow + 1) * height)
  }

  /// The tiles a rectangle touches, on a display covering `region`.
  public static func covering(_ rect: ScreenRect, in region: ScreenRect) -> TileSet {
    var result = TileSet()
    guard !region.isEmpty, let visible = rect.intersection(region) else { return result }
    let width = region.width / Double(TileGrid.columns)
    let height = region.height / Double(TileGrid.rows)
    let firstColumn = Int((visible.minX - region.minX) / width)
    let lastColumn = Int(((visible.maxX - region.minX) / width).rounded(.up)) - 1
    let firstRow = Int((visible.minY - region.minY) / height)
    let lastRow = Int(((visible.maxY - region.minY) / height).rounded(.up)) - 1
    for row in max(0, firstRow)...max(firstRow, min(TileGrid.rows - 1, lastRow)) {
      for column in max(0, firstColumn)...max(firstColumn, min(TileGrid.columns - 1, lastColumn)) {
        result.insert(row * TileGrid.columns + column)
      }
    }
    return result
  }
}

public struct ScreenChange: Sendable, Hashable {
  public var region: ScreenRect
  public var tiles: TileSet
  /// Mean difference over the changed tiles, 0 (barely) to 1 (black to white).
  public var magnitude: Double
  public var frameSequence: UInt64
  public var at: MonotonicTime

  public init(
    region: ScreenRect, tiles: TileSet, magnitude: Double, frameSequence: UInt64, at: MonotonicTime
  ) {
    self.region = region
    self.tiles = tiles
    self.magnitude = magnitude
    self.frameSequence = frameSequence
    self.at = at
  }
}

public struct ScreenSettled: Sendable, Hashable {
  /// When the watcher decided the screen is still.
  public var at: MonotonicTime
  /// The last change that mattered. Blinking carets, clocks and spinners don't count.
  public var lastChangeAt: MonotonicTime?
  public var frameSequence: UInt64

  public init(at: MonotonicTime, lastChangeAt: MonotonicTime?, frameSequence: UInt64) {
    self.at = at
    self.lastChangeAt = lastChangeAt
    self.frameSequence = frameSequence
  }
}

/// A window-like thing that came up or went away.
public struct WindowAppearance: Sendable, Hashable {
  public enum Kind: String, Sendable, Hashable, Codable {
    case window, dialog, sheet, menu, popover, notification
    /// The system asking for a permission, password or confirmation.
    case systemPrompt
    /// Seen in the pixels only, so its nature isn't known.
    case unknown
  }

  public enum Evidence: Sendable, Hashable {
    case pixels, accessibility, both
  }

  public var kind: Kind
  public var title: String?
  public var frame: ScreenRect
  public var app: AppInfo?
  public var evidence: Evidence
  public var at: MonotonicTime

  public init(
    kind: Kind, title: String? = nil, frame: ScreenRect, app: AppInfo? = nil, evidence: Evidence,
    at: MonotonicTime
  ) {
    self.kind = kind
    self.title = title
    self.frame = frame
    self.app = app
    self.evidence = evidence
    self.at = at
  }
}

/// What the change watcher noticed (§5a.2).
public enum ScreenEvent: Sendable, Hashable {
  case changed(ScreenChange)
  case settled(ScreenSettled)
  case appeared(WindowAppearance)
  case disappeared(WindowAppearance)
  /// Spinner-like periodic change started or stopped in this area.
  case loading(ScreenRect, isActive: Bool, at: MonotonicTime)
  case scrolling(ScreenRect, ScrollDirection, at: MonotonicTime)
  /// Capture moved to another display. All earlier state is void.
  case displayChanged(DisplayID)
}

/// What an action should visibly do, so the watcher can tell a surprise from a result.
public struct ExpectedEffect: Sendable, Hashable {
  public enum Kind: String, Sendable, Hashable {
    /// Nothing visible (e.g. `wait`, copying).
    case nothing
    /// Something close to the target: a press, a toggle, a selection.
    case nearTarget
    case menu
    case textEntry
    case scroll
    /// A new window, sheet, page or tab: a large change is fine.
    case newContent
    /// Another app comes to the front.
    case appSwitch
    /// Anything goes. The watcher only reports system prompts.
    case anything
  }

  public var kind: Kind
  /// Where the action lands. Nil for keyboard actions without a known focus.
  public var target: ScreenRect?
  /// The app that should be in front afterwards. Nil means the current one.
  public var appBundleID: String?

  public init(kind: Kind, target: ScreenRect? = nil, appBundleID: String? = nil) {
    self.kind = kind
    self.target = target
    self.appBundleID = appBundleID
  }
}

/// A change nobody asked for. It aborts the rest of the batch.
public struct UnexpectedChange: Sendable, Hashable {
  public enum Reason: String, Sendable, Hashable, Codable {
    case dialog, systemPrompt, navigatedAway, appSwitched, windowClosed, largeChange
  }

  public var reason: Reason
  public var region: ScreenRect?
  /// One short sentence for the model and the log, e.g. `A sheet titled "Save changes?" opened`.
  /// Quotes text from the screen, so treat it as data.
  public var summary: String
  public var at: MonotonicTime

  public init(reason: Reason, region: ScreenRect?, summary: String, at: MonotonicTime) {
    self.reason = reason
    self.region = region
    self.summary = summary
    self.at = at
  }
}

public enum EffectVerdict: Sendable, Hashable {
  /// It worked and the screen is quiet again, or quiet enough for the next action in the batch.
  case asExpected(at: MonotonicTime)
  /// Nothing moved. Normal for some actions, a missed click for others: the caller decides.
  case noVisibleChange
  case unexpected(UnexpectedChange)
}

public enum SettleOutcome: Sendable, Hashable {
  case settled(ScreenSettled)
  /// Nothing changed since the given time, so there was nothing to wait for.
  case unchanged
  /// Still moving when time ran out, e.g. a video is playing.
  case timedOut
}

public struct WatcherStatus: Sendable, Hashable {
  public var isSettled: Bool
  public var isLoading: Bool
  public var lastChangeAt: MonotonicTime?
  /// The quiet time currently required before `settled`, 120 to 400 ms.
  public var settleThreshold: Duration
  /// Recent cost per frame. Must stay below 2 ms.
  public var averageFrameCost: Duration

  public init(
    isSettled: Bool = true, isLoading: Bool = false, lastChangeAt: MonotonicTime? = nil,
    settleThreshold: Duration = .milliseconds(200), averageFrameCost: Duration = .zero
  ) {
    self.isSettled = isSettled
    self.isLoading = isLoading
    self.lastChangeAt = lastChangeAt
    self.settleThreshold = settleThreshold
    self.averageFrameCost = averageFrameCost
  }
}

/// A frame picked because it shows a step in a change.
public struct Keyframe: Sendable {
  public var frame: Frame
  public var changedRegion: ScreenRect?

  public init(frame: Frame, changedRegion: ScreenRect?) {
    self.frame = frame
    self.changedRegion = changedRegion
  }
}

/// Identifies one running expectation.
public struct ExpectationToken: Sendable, Hashable {
  public var id: UInt64
  public init(id: UInt64) { self.id = id }
}

/// Watches the video feed and judges each action's effect, with no model calls (§5a.2–5).
///
/// Per action, the agent loop does:
///
///     let effect = watcher.predictEffect(of: action, target: element)
///     let token = watcher.expect(effect, from: .now())
///     … perform the action …
///     switch await watcher.verdict(for: token, timeout: .milliseconds(400)) { … }
public protocol ChangeWatching: Sendable {
  /// Called on the capture queue for every frame. Must return within 2 ms and never block.
  func ingest(_ frame: Frame)

  /// Accessibility news, used to name what the pixels show and to catch dialogs sooner.
  func ingest(_ event: AXEvent)

  /// Forgets all state, e.g. when capture restarts or moves to another display.
  func reset()

  func events() -> AsyncStream<ScreenEvent>

  var status: WatcherStatus { get }

  /// What `action` should do. `target` is the element under it, when known.
  func predictEffect(of action: InputAction, target: AXElement?) -> ExpectedEffect

  /// Starts judging changes from `time` on against `effect`.
  func expect(_ effect: ExpectedEffect, from time: MonotonicTime) -> ExpectationToken

  /// Returns as soon as the outcome is clear, at the latest after `timeout`. A surprise returns
  /// immediately, without waiting for the screen to settle. Ends the expectation. Returns
  /// `.noVisibleChange` for an unknown token and when the task is cancelled.
  func verdict(for token: ExpectationToken, timeout: Duration) async -> EffectVerdict

  /// Returns the moment the screen is still after `time`, or `.unchanged` right away when nothing
  /// has happened since then and the settle threshold has passed.
  func waitUntilSettled(since time: MonotonicTime, timeout: Duration) async -> SettleOutcome

  /// Up to `limit` frames that best show what changed since `time`, oldest first. The newest frame
  /// isn't included, because it's sent in full anyway.
  func keyframes(since time: MonotonicTime, limit: Int) -> [Keyframe]
}
