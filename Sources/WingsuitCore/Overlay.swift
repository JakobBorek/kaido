import Foundation

/// Draws marks on the user's screen (§2.18–20).
@MainActor
public protocol AnnotationPresenting: AnyObject, Sendable {
  /// Draws marks stroke by stroke. A mark whose ID is already on screen replaces the old one.
  /// Returns at once; `waitUntilDrawn()` waits.
  func add(_ annotations: [Annotation])

  /// Erases the named marks, or all of them. Unknown IDs are ignored.
  func remove(_ ids: [AnnotationID]?)

  /// Recolours marks in place ("make the notes yellow"). Nil arguments leave that part alone.
  func restyle(_ ids: [AnnotationID]?, color: AnnotationColor?, background: AnnotationColor?)

  /// Glides marks to a new place, size and angle without drawing them again. Each value replaces the
  /// mark's earlier one.
  func transform(_ changes: [AnnotationID: DrawingTransform])

  /// Lets marks fly together. `middle` is the centre of all of them.
  func fly(_ ids: [AnnotationID], around middle: ScreenPoint, _ flight: Flight)

  /// Turns, repaints or rebuilds 3D objects where they are.
  func reshape(_ models: [AnnotationID: SpatialModel])

  /// Everything on screen, in drawing order.
  var annotations: [Annotation] { get }

  /// Called when the user removes a mark with its hover X.
  var onUserDismiss: ((AnnotationID) -> Void)? { get set }

  func waitUntilDrawn() async

  /// Outlines a review's target in pulsing amber, or stops with nil.
  func highlightReviewTarget(_ rect: ScreenRect?)

  /// A caption near something on screen (§2.21). Nil removes it.
  func showCaption(_ text: String?, near rect: ScreenRect?)
}

public enum AgentCursorMode: Sendable, Hashable {
  case hidden
  case idle
  case acting
  /// Faded to 30 %, with a "You're driving" pill near the user's pointer.
  case userDriving
}

/// The agent's own visible cursor (§2.12, §2b).
@MainActor
public protocol AgentCursorPresenting: AnyObject, Sendable {
  func setMode(_ mode: AgentCursorMode)

  /// Glides to a point on a critically damped spring. Returns when it has arrived, or at once with
  /// Reduce Motion. A new glide starts from wherever the cursor is now.
  func glide(to point: ScreenPoint, over duration: Duration) async

  /// Jumps without animation.
  func place(at point: ScreenPoint)

  /// The ripple at the cursor. Doesn't wait for it to fade.
  func showClick(_ button: MouseButton, count: Int)

  /// The badge that follows the caret with the characters being typed. Nil hides it. Pass bullets,
  /// never the text itself, for anything sensitive.
  func showTyping(_ text: String?)

  func showScroll(_ direction: ScrollDirection)

  var location: ScreenPoint? { get }
}

/// The transparent click-through layer over every display.
///
/// Two teams implement this independently (`OverlayA`, `OverlayB`); the design review and bench
/// pick one. All windows belong to Wingsuit's own process, so capture leaves them out.
@MainActor
public protocol OverlayPresenting: AnnotationPresenting, AgentCursorPresenting {
  /// Creates one window per display. Call again when displays change.
  func configure(displays: [DisplayInfo])

  /// Removes all windows.
  func tearDown()
}

/// Wingsuit's sounds: short, original and synthesized (§2b).
public enum SoundCue: String, Sendable, Hashable, CaseIterable {
  /// The microphone opened.
  case listen
  /// One action happened.
  case tick
  case success
  case stop
  /// A timer is up. The only one that's heard when sounds are off: somebody waits for it.
  case ring
}

/// Implemented in `ShellUI`. Silent when sounds are off in Settings.
public protocol SoundPlaying: Sendable {
  /// Returns at once. Ticks closer together than 60 ms are dropped.
  func play(_ cue: SoundCue)
}

extension AnnotationPresenting {
  /// For a presenter that can't fly: straight to the end.
  public func fly(_ ids: [AnnotationID], around middle: ScreenPoint, _ flight: Flight) {
    guard let end = flight.points.last else { return }
    let step = DrawingTransform(around: middle, dx: end.x - middle.x, dy: end.y - middle.y)
    transform(
      Dictionary(
        uniqueKeysWithValues: annotations.filter { ids.contains($0.id) }
          .map { ($0.id, $0.transform.then(step)) }))
  }

  /// For a presenter that can't change an object in place.
  public func reshape(_ models: [AnnotationID: SpatialModel]) {
    add(
      annotations.compactMap { mark in
        guard let model = models[mark.id] else { return nil }
        var mark = mark
        mark.model = model
        return mark
      })
  }

  /// For a presenter that can't glide marks: it draws them again where they belong.
  public func transform(_ changes: [AnnotationID: DrawingTransform]) {
    add(
      annotations.compactMap { mark in
        guard let new = changes[mark.id] else { return nil }
        var mark = mark
        let step = mark.transform.inverse.then(new)
        mark.geometry =
          switch mark.geometry {
          case .rect(let rect): .rect(step.bounds(of: rect))
          case .line(let from, let to): .line(from: step.apply(to: from), to: step.apply(to: to))
          case .path(let points): .path(points.map(step.apply))
          case .anchor(let point): .anchor(step.apply(to: point))
          }
        mark.transform = .identity
        return mark
      })
  }
}
