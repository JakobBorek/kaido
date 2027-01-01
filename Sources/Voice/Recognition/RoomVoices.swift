import Foundation
import Synchronization

/// Who can be heard here lately, once the user has taught the app their voice: how much they sound like themselves in this room and over this music, and
/// what the others sound like. As numbers only, never stored, and gone when the app ends.
///
/// Measured with 28 voices against 43 others (`VoiceLab`): with fixed limits 24 of 100 pieces of others passed in a quiet room and 21 over music.
/// Compared with how the user sounds here and with the others who have been told apart already, 6 and 10 do. Over very loud music 6 instead of 14 of
/// 100 pieces of the user's get lost.
final class RoomVoices: Sendable {
  private struct State {
    /// How alike the user's last pieces were to what they've taught it, in quiet and over music.
    var usual: [Bool: [Float]] = [:]
    var others: [(print: [Float], at: ContinuousClock.Instant)] = []
  }
  private let state = Mutex(State())

  /// What's 1.5 seconds long and this much less like them than usual is somebody else. With 0.2 fewer others pass, and somebody who suddenly spoke softly
  /// lost a whole sentence.
  private static let distance: Float = 0.25

  /// How much further up or down the limits belong here than the ones that suit everybody. 0 until there's something to go by.
  func shift(inMusic: Bool) -> Float {
    let usual = state.withLock { $0.usual[inMusic] ?? [] }
    guard usual.count >= 2 else { return 0 }
    let mean = usual.reduce(0, +) / Float(usual.count)
    return min(0.58, max(0.33, mean - Self.distance))
      - VoiceJudge.limit(for: 1.5, inMusic: inMusic)
  }

  /// A piece that's certainly the user's.
  func hearUser(_ likeness: Float, inMusic: Bool) {
    state.withLock { state in
      state.usual[inMusic, default: []].append(likeness)
      if state.usual[inMusic]!.count > 8 { state.usual[inMusic]!.removeFirst() }
    }
  }

  /// A piece that's certainly somebody else's.
  func hearOther(_ print: [Float], at now: ContinuousClock.Instant = .now) {
    state.withLock { state in
      state.others.removeAll { now - $0.at > .seconds(900) }
      state.others.append((print, now))
      if state.others.count > 16 { state.others.removeFirst() }
    }
  }

  /// Whether it sounds more like one of the others than like the user, who comes to `likeness` with it.
  func isOther(_ print: [Float], likeness: Float) -> Bool {
    state.withLock { state in
      state.others.contains { other in
        other.print.count == print.count
          && OwnVoice.likeness(other.print, print) >= max(0.45, likeness + 0.1)
      }
    }
  }

  func forget() { state.withLock { $0 = State() } }
}
