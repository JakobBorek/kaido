import CoreVideo
import Foundation
import Vision
import WingsuitCore

/// What an action is about to hit.
struct ActionTarget: Sendable {
  var element: AXElement?
  var point: ScreenPoint?
  var nearbyText: [String] = []
  var app: AppInfo?
  var windowTitle: String?
  var url: String?
  /// A file is dropped at `point`.
  var isDrop = false
  /// The pixels around a target without a readable label, to notice when it changes.
  var look: RegionLook?

  var label: String? {
    guard let element else { return nil }
    if !element.label.isEmpty { return element.label }
    return element.placeholder.flatMap { $0.isEmpty ? nil : $0 }
  }

  var rect: ScreenRect? {
    let spot = point.map { ScreenRect(x: $0.x - 22, y: $0.y - 14, width: 44, height: 28) }
    return isSomewhereOnAPage ? spot : element?.frame ?? spot
  }

  /// An outline around a whole page wouldn't tell the user where on it their file goes.
  var isSomewhereOnAPage: Bool {
    guard isDrop, let element else { return false }
    return !element.isEditable && element.frame.area > Self.largestDropArea
  }

  /// About 500 by 500 points: more than the places web pages set aside for files.
  private static let largestDropArea = 250_000.0
}

/// Finds the control under an action: from the accessibility tree first, and from the pixels where
/// the tree has nothing to say.
struct TargetFinder: Sendable {
  let accessibility: any AccessibilityReading
  let frames: any FrameSource
  let textReader: any NearbyTextReading
  let clock: LoopClock
  let tuning: LoopTuning

  init(_ environment: LoopEnvironment) {
    accessibility = environment.dependencies.accessibility
    frames = environment.dependencies.frames
    textReader = environment.textReader
    clock = environment.clock
    tuning = environment.tuning
  }

  /// What the tree in memory says, for the status line. No waiting.
  func quickLabel(for action: AgentAction, input: InputAction?, scene: AXSnapshot?) -> String? {
    let tree = accessibility.cachedSnapshot ?? scene
    let element: AXElement? =
      switch action {
      case .axPress(let id), .axSetValue(let id, _): tree?[id] ?? scene?[id]
      case .computer(.type):
        tree.flatMap { tree in
          tree.focusedID.flatMap { tree[$0] } ?? tree.elements.first(where: \.isFocused)
        }
      default: input?.location.flatMap { tree?.element(at: $0) }
      }
    return ActionTarget(element: element).label
  }

  /// `place` is where a file would be dropped. Without one it's pasted, so it goes to the focus.
  func find(
    for action: AgentAction, input: InputAction?, at place: ScreenPoint? = nil, scene: AXSnapshot?
  ) async -> ActionTarget {
    let tree = accessibility.cachedSnapshot ?? scene
    var target = ActionTarget(app: tree?.app, windowTitle: tree?.windowTitle, url: tree?.url)
    switch action {
    case .axPress(let id), .axSetValue(let id, _):
      target.element = await element(id, tree: tree, scene: scene)
      target.point = target.element?.frame.center
      return target
    case .attachFile:
      guard let place else {
        target.element = await focusedElement(in: tree)
        return target
      }
      target.isDrop = true
      return await aim(target, at: place, in: tree, readsPixels: true)
    case .openApp, .openURL, .revealInFinder: return target
    default: break
    }
    guard let input else { return target }
    guard let point = input.location else {
      target.element = await focusedElement(in: tree)
      return target
    }
    return await aim(target, at: point, in: tree, readsPixels: Self.needsReading(input))
  }

  private func aim(
    _ target: ActionTarget, at point: ScreenPoint, in tree: AXSnapshot?, readsPixels: Bool
  ) async -> ActionTarget {
    var target = target
    target.point = point
    let known = tree?.element(at: point)
    // The app itself knows best what's under the pointer, and the cursor needs its time to get
    // there anyway.
    let asked = await clock.within(tuning.targetLookup) { [accessibility] in
      await accessibility.element(at: point)
    }
    target.element = Self.better(asked ?? nil, known)
    target.nearbyText = Self.labels(near: point, in: tree)
    guard readsPixels, let frame = frames.latestFrame else { return target }
    if target.label == nil {
      target.nearbyText +=
        await clock.within(tuning.textRecognition) { [textReader] in
          await textReader.text(around: point, in: frame)
        } ?? []
    }
    // A page keeps its name when it scrolls, but not what's at this point.
    if target.label == nil || target.isSomewhereOnAPage {
      target.look = target.rect.flatMap { RegionLook(of: $0, in: frame) }
    }
    return target
  }

  /// Whether the control the user approved is still what the action would hit.
  func isUnchanged(
    _ approved: ActionTarget, for action: AgentAction, input: InputAction?,
    at place: ScreenPoint? = nil
  ) async -> Bool {
    // The tree in memory is long out of date after a review. Without a new one everything would look
    // changed, and the user would be asked again and again.
    var scene = accessibility.cachedSnapshot
    if scene == nil {
      scene =
        await clock.within(tuning.snapshot) { [accessibility] in
          try? await accessibility.snapshot(AXSnapshotOptions(allowsCached: false))
        } ?? nil
    }
    let current = await find(for: action, input: input, at: place, scene: scene)
    guard current.app?.bundleID == approved.app?.bundleID, current.app?.name == approved.app?.name,
      current.windowTitle == approved.windowTitle, current.url == approved.url
    else { return false }
    switch (approved.element, current.element) {
    case (let before?, let now?):
      guard before.role == now.role, before.label == now.label else { return false }
      if approved.point != nil, let look = approved.look, let nowLook = current.look {
        return look.resembles(nowLook)
      }
      return abs(before.frame.center.x - now.frame.center.x) <= max(before.frame.width / 2, 8)
        && abs(before.frame.center.y - now.frame.center.y) <= max(before.frame.height / 2, 8)
    case (nil, nil):
      guard let before = approved.look else { return approved.point == nil || current.look == nil }
      return current.look.map(before.resembles) ?? false
    default: return false
    }
  }

  private func element(_ id: AXElementID, tree: AXSnapshot?, scene: AXSnapshot?) async -> AXElement?
  {
    if let element = tree?[id] ?? scene?[id] { return element }
    let fresh = await clock.within(tuning.snapshot) { [accessibility] in
      try? await accessibility.snapshot(AXSnapshotOptions(allowsCached: false))
    }
    return fresh??[id]
  }

  private func focusedElement(in tree: AXSnapshot?) async -> AXElement? {
    if let asked = await clock.within(
      tuning.targetLookup, { [accessibility] in await accessibility.focusedElement() }),
      let element = asked
    {
      return element
    }
    return tree.flatMap { tree in
      tree.focusedID.flatMap { tree[$0] } ?? tree.elements.first(where: \.isFocused)
    }
  }

  /// The deeper answer, unless it's an unnamed container around something the tree can name.
  private static func better(_ asked: AXElement?, _ known: AXElement?) -> AXElement? {
    guard let asked else { return known }
    guard let known, asked.label.isEmpty, !known.label.isEmpty else { return asked }
    return known
  }

  private static func labels(near point: ScreenPoint, in tree: AXSnapshot?) -> [String] {
    guard let tree else { return [] }
    return Array(
      tree.elements.lazy.filter { element in
        !element.label.isEmpty && element.frame.insetBy(-24).contains(point)
          && element.frame.area < 60_000
      }.map(\.label).prefix(8))
  }

  private static func needsReading(_ input: InputAction) -> Bool {
    switch input {
    case .click, .drag: true
    default: false
    }
  }
}

/// Reads text from the picture around a point.
protocol NearbyTextReading: Sendable {
  func text(around point: ScreenPoint, in frame: Frame) async -> [String]
}

/// Recognizes text on this Mac, so the safety rules can judge buttons in apps that don't describe
/// themselves.
struct VisionTextReader: NearbyTextReading {
  /// The area that's read, in points. Wide, because buttons are.
  static let area = (width: 260.0, height: 72.0)
  /// Vision blocks its thread, the first time for seconds while the system prepares the model. On a
  /// queue of its own it can't hold up any task.
  private static let queue = DispatchQueue(label: "dev.wingsuit.text", qos: .userInitiated)

  func text(around point: ScreenPoint, in frame: Frame) async -> [String] {
    await withCheckedContinuation { continuation in
      Self.queue.async { continuation.resume(returning: Self.read(around: point, in: frame)) }
    }
  }

  private static func read(around point: ScreenPoint, in frame: Frame) -> [String] {
    let region = frame.geometry.region
    let wanted = ScreenRect(
      x: point.x - area.width / 2, y: point.y - area.height / 2, width: area.width,
      height: area.height)
    guard let visible = wanted.intersection(region), region.width > 0, region.height > 0 else {
      return []
    }
    let request = VNRecognizeTextRequest()
    // Use the latency-oriented recognizer for small on-screen controls.
    // Avoid compiling the full document model on the first click.
    request.recognitionLevel = .fast
    request.usesLanguageCorrection = false
    if let supported = try? request.supportedRecognitionLanguages() {
      let languages = ["en-US", "de-DE", "fr-FR", "es-ES", "it-IT", "pt-BR", "ar-SA"]
        .filter(supported.contains)
      if !languages.isEmpty { request.recognitionLanguages = languages }
    }
    // Vision counts from the bottom left, in fractions of the picture.
    request.regionOfInterest = CGRect(
      x: (visible.minX - region.minX) / region.width,
      y: 1 - (visible.maxY - region.minY) / region.height,
      width: visible.width / region.width, height: visible.height / region.height)
    let handler = VNImageRequestHandler(cvPixelBuffer: frame.pixels.buffer)
    guard (try? handler.perform([request])) != nil else { return [] }
    return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
  }
}

/// A coarse thumbnail of a small area, to tell whether it still looks the same.
struct RegionLook: Sendable, Hashable {
  private static let columns = 16
  private static let rows = 8
  private var cells: [UInt8]

  init?(of rect: ScreenRect, in frame: Frame) {
    guard let visible = rect.intersection(frame.geometry.region) else { return nil }
    let buffer = frame.pixels.buffer
    let geometry = frame.geometry
    guard CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
    let (width, height) = (CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer))
    let stride = CVPixelBufferGetBytesPerRow(buffer)
    cells = []
    cells.reserveCapacity(Self.columns * Self.rows)
    for row in 0..<Self.rows {
      for column in 0..<Self.columns {
        let point = geometry.imagePoint(
          for: ScreenPoint(
            x: visible.minX + (Double(column) + 0.5) * visible.width / Double(Self.columns),
            y: visible.minY + (Double(row) + 0.5) * visible.height / Double(Self.rows)))
        let x = min(max(Int(point.x), 0), width - 1)
        let y = min(max(Int(point.y), 0), height - 1)
        let pixel = base.advanced(by: y * stride + x * 4)
        let blue = Int(pixel.load(as: UInt8.self))
        let green = Int(pixel.load(fromByteOffset: 1, as: UInt8.self))
        let red = Int(pixel.load(fromByteOffset: 2, as: UInt8.self))
        cells.append(UInt8((red * 54 + green * 183 + blue * 19) >> 8))
      }
    }
  }

  /// Allows for a hover highlight, but not for other text.
  func resembles(_ other: RegionLook) -> Bool {
    let difference = zip(cells, other.cells).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
    return difference <= 14 * cells.count
  }
}
