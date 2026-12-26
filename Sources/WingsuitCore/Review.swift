import Foundation
import Synchronization

public enum ReviewActionKind: String, Sendable, Hashable, Codable, CaseIterable {
  case send, post, delete, purchase
  case submitPersonal = "submit_personal"
  case settings, share, permission
}

/// What the model said about the consequential action it wants to take.
public struct ReviewDeclaration: Sendable, Hashable, Codable {
  public var summary: String
  public var kind: ReviewActionKind
  public var targetDescription: String

  public init(summary: String, kind: ReviewActionKind, targetDescription: String) {
    self.summary = summary
    self.kind = kind
    self.targetDescription = targetDescription
  }
}

/// A consequential action waiting for the user's decision.
public struct ReviewRequest: Sendable, Hashable, Identifiable {
  public enum Source: Sendable, Hashable {
    /// The model called `request_review`.
    case model
    /// Local rules caught an action the model didn't declare. Carries the rule that matched.
    case rule(String)
  }

  public var id: UUID
  public var taskID: TaskID
  /// One sentence saying what will happen.
  public var summary: String
  public var kind: ReviewActionKind
  public var targetDescription: String
  /// The control that will be used. The overlay outlines it in amber.
  public var targetRect: ScreenRect?
  public var app: AppInfo?
  /// Close-up of the target, for the card.
  public var thumbnail: EncodedImage?
  public var source: Source

  public init(
    id: UUID = UUID(), taskID: TaskID, summary: String, kind: ReviewActionKind,
    targetDescription: String, targetRect: ScreenRect? = nil, app: AppInfo? = nil,
    thumbnail: EncodedImage? = nil, source: Source
  ) {
    self.id = id
    self.taskID = taskID
    self.summary = summary
    self.kind = kind
    self.targetDescription = targetDescription
    self.targetRect = targetRect
    self.app = app
    self.thumbnail = thumbnail
    self.source = source
  }
}

/// How the user said yes. There's deliberately no case for anything automatic.
public enum ApprovalGesture: String, Sendable, Hashable {
  case approveButton, returnKey
  /// The user said "approve" while the card was open (D-046).
  case spoken
  /// The user has pressed Yes on their own phone, in the one chat that has shown the code.
  case phone
}

public enum ReviewCancellation: String, Sendable, Hashable {
  case cancelButton, escapeKey, taskStopped, targetChanged
}

public enum ReviewError: Error, Sendable, Equatable {
  /// The three seconds aren't over. Approve stays disabled until then.
  case tooEarly(remaining: Duration)
  case alreadyResolved
  /// The approval was used before, or belongs to another review.
  case receiptInvalid
}

/// Proof that the user approved one specific action.
///
/// Only `ReviewSession.approve(via:)` can create one, so code that requires a receipt can't be
/// reached without a person approving. It's good for one action.
public final class ApprovalReceipt: Sendable {
  public let requestID: UUID
  public let approvedAt: MonotonicTime
  public let gesture: ApprovalGesture
  private let isUsed = Mutex(false)

  fileprivate init(requestID: UUID, approvedAt: MonotonicTime, gesture: ApprovalGesture) {
    self.requestID = requestID
    self.approvedAt = approvedAt
    self.gesture = gesture
  }

  /// Uses up the approval. Call it immediately before performing the approved action.
  public func redeem(for request: ReviewRequest) throws(ReviewError) {
    guard request.id == requestID else { throw .receiptInvalid }
    let wasUsed = isUsed.withLock { used in
      let before = used
      used = true
      return before
    }
    if wasUsed { throw .receiptInvalid }
  }
}

public enum ReviewOutcome: Sendable {
  case approved(ApprovalReceipt)
  case cancelled(ReviewCancellation)

  public var isApproved: Bool {
    if case .approved = self { return true }
    return false
  }
}

/// One review from the moment the card opens until the user decides.
///
/// This type is the review gate's core rule: nothing consequential happens without a deliberate
/// approval at least three seconds after the card appeared. There's no setting, timeout or API that
/// approves by itself. Leaving the card open waits forever.
///
/// The interface must also ignore synthetic events (`SyntheticEvent.isSynthetic`) for approval, so
/// a second task pressing Return can't approve anything.
public final class ReviewSession: Sendable, Identifiable {
  public static let minimumWait = Duration.seconds(1)

  public let request: ReviewRequest
  public let openedAt: MonotonicTime
  public var id: UUID { request.id }

  private struct State {
    var outcome: ReviewOutcome?
    var waiters: [UUID: CheckedContinuation<ReviewOutcome, Never>] = [:]
  }

  private let state = Mutex(State())
  private let now: @Sendable () -> MonotonicTime

  public convenience init(request: ReviewRequest) {
    self.init(request: request, now: { .now() })
  }

  /// For tests that can't wait three seconds.
  @_spi(Testing)
  public init(request: ReviewRequest, now: @escaping @Sendable () -> MonotonicTime) {
    self.request = request
    self.now = now
    openedAt = now()
  }

  /// Time left before Approve becomes active. Zero once it is.
  public var remainingWait: Duration {
    max(.zero, Self.minimumWait - (now() - openedAt))
  }

  public var canApprove: Bool { remainingWait == .zero && outcomeIfResolved == nil }

  public var outcomeIfResolved: ReviewOutcome? { state.withLock { $0.outcome } }

  /// Call only from the handler of a real click on Approve or a real press of Return.
  public func approve(via gesture: ApprovalGesture) throws(ReviewError) {
    let remaining = remainingWait
    guard remaining == .zero else { throw .tooEarly(remaining: remaining) }
    let receipt = ApprovalReceipt(requestID: request.id, approvedAt: now(), gesture: gesture)
    guard resolve(.approved(receipt)) else { throw .alreadyResolved }
  }

  /// Safe to call at any time and more than once. The first decision counts.
  public func cancel(_ reason: ReviewCancellation) {
    _ = resolve(.cancelled(reason))
  }

  /// Waits for the decision. Cancelling the waiting task cancels the review.
  public func outcome() async -> ReviewOutcome {
    let waiterID = UUID()
    return await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        let resolved = state.withLock { state -> ReviewOutcome? in
          if let outcome = state.outcome { return outcome }
          state.waiters[waiterID] = continuation
          return nil
        }
        if let resolved { continuation.resume(returning: resolved) }
        if Task.isCancelled { cancel(.taskStopped) }
      }
    } onCancel: {
      cancel(.taskStopped)
    }
  }

  private func resolve(_ outcome: ReviewOutcome) -> Bool {
    let waiters: [CheckedContinuation<ReviewOutcome, Never>]? = state.withLock { state in
      guard state.outcome == nil else { return nil }
      state.outcome = outcome
      let waiters = Array(state.waiters.values)
      state.waiters.removeAll()
      return waiters
    }
    guard let waiters else { return false }
    for waiter in waiters { waiter.resume(returning: outcome) }
    return true
  }
}

/// Shows reviews to the user. Implemented in `ShellUI`.
public protocol ReviewPresenting: Sendable {
  /// Shows the card and returns once the user decided, or the session was cancelled. One card at a
  /// time: further reviews queue.
  func present(_ session: ReviewSession) async -> ReviewOutcome
}
