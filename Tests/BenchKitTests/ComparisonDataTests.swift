import CoreVideo
import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import BenchKit

struct ComparisonDataTests {
  @Test func transcriptsKeepStableWordsAndAccountForEveryWordOnce() throws {
    let corpus = TranscriptCase.all
    #expect(corpus.count >= 150)
    #expect(Set(corpus.map(\.text)).count == corpus.count)
    var revisions = 0
    var continuations: Set<TranscriptCase.Continuation> = []
    for sample in corpus {
      let updates = sample.updates
      let last = try #require(updates.last)
      let end = try #require(last.speechEndedAt)
      #expect(last.isFinal && last.at >= end)
      #expect(last.text == sample.text)
      for (a, b) in zip(updates, updates.dropFirst()) {
        #expect(a.at < b.at && a.at < end)
        #expect(!a.isFinal && a.speechEndedAt == nil)
        #expect(b.stableText.hasPrefix(a.stableText))
        if !a.volatileText.isEmpty && !b.stableText.hasPrefix(a.text) { revisions += 1 }
      }
      var consumed: [String] = []
      for index in sample.expected.keys.sorted() {
        let update = updates[index]
        #expect(update.volatileText.isEmpty)
        switch try #require(sample.expected[index]) {
        case .start(let text):
          #expect(consumed.isEmpty && !update.isFinal)
          consumed.append(text)
        case .follow(let continuation, let text):
          #expect(consumed.count == 1 && !update.isFinal)
          continuations.insert(continuation)
          consumed.append(text)
        case .finish(let remainder):
          #expect(update.isFinal)
          if let remainder { consumed.append(remainder) }
        }
        #expect(consumed.joined(separator: " ") == update.stableText)
      }
      #expect(consumed.joined(separator: " ") == sample.text)
    }
    #expect(continuations == Set(TranscriptCase.Continuation.allCases))
    #expect(revisions > 0)
  }

  @Test func unfinishedSensitiveSpeechHasNoEarlyStep() {
    let corpus = TranscriptCase.all
    let blocked = corpus.filter { $0.expected.count == 1 }
    #expect(blocked.count >= 70)
    #expect(blocked.contains { $0.hasRunningTask })
    for prefix in ["send ", "buy ", "delete ", "quit ", "type ", "press ", "if ", "don't "] {
      let examples = corpus.filter { $0.text.hasPrefix(prefix) }
      #expect(!examples.isEmpty)
      for item in examples {
        #expect(item.expected == [item.updates.count - 1: .finish(remainder: item.text)])
      }
    }
  }

  @Test func framesMatchScriptOnBothDisplays() throws {
    #expect(Set(WatcherScene.all.map(\.id)).count == WatcherScene.all.count)
    #expect(WatcherScene.all.count >= 40)
    let origin = MonotonicTime(nanoseconds: 20_000_000)
    let size = PixelSize(width: 378, height: 245)
    for trial in WatcherScene.all {
      let offsets = trial.offsetsMS
      #expect(offsets.first == 0)
      #expect(zip(offsets, offsets.dropFirst()).allSatisfy { $0 < $1 })
      let first = trial.frame(at: 0, origin: origin, size: size)
      let before = try pixels(first)
      var changed = false
      for i in offsets.indices.dropFirst() {
        let frame = trial.frame(at: i, origin: origin, size: size)
        #expect(frame.sequence == UInt64(i + 1))
        #expect(frame.displayID == trial.display.id)
        #expect(frame.capturedAt.milliseconds(since: origin) == Double(offsets[i]))
        if let ax = trial.accessibility(at: i, origin: origin) {
          #expect(ax.at == frame.capturedAt)
          if let region = ax.frame { #expect(trial.display.frame.contains(region.center)) }
        }
        if try pixels(frame) != before { changed = true }
      }
      if trial.scene == .still { #expect(!changed) }
      if trial.outcome != .unchanged {
        #expect(changed, "Missing visible input in \(trial.id)")
        let last = try #require(trial.lastChangeMS)
        #expect(offsets.contains(last))
      }
    }
  }

  @Test func identicalStimuliCanHaveDifferentOutcomes() throws {
    let first = MonotonicTime(nanoseconds: 0)
    for (good, bad) in [
      (WatcherScene.Scene.switchApp, WatcherScene.Scene.wrongApp),
      (.page, .navigation),
    ] {
      let planned = WatcherScene(scene: good, display: .macBook)
      let surprise = WatcherScene(scene: bad, display: .macBook)
      let size = PixelSize(width: 756, height: 491)
      let left = try pixels(planned.frame(at: 1, origin: first, size: size))
      let right = try pixels(surprise.frame(at: 1, origin: first, size: size))
      #expect(left == right)
      #expect(planned.effect != surprise.effect)
      #expect(planned.outcome == .expected)
      guard case .abort = surprise.outcome else { Issue.record("Missing abort label"); continue }
    }
    let trial = WatcherScene(scene: .buttonWithVideo, display: .external)
    let end = try #require(trial.offsetsMS.last)
    let change = try #require(trial.lastChangeMS)
    #expect(change < end)
  }

  private func pixels(_ frame: Frame) throws -> Data {
    let buffer = frame.pixels.buffer
    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    let address = try #require(CVPixelBufferGetBaseAddress(buffer))
    var bytes = Data()
    for row in 0..<CVPixelBufferGetHeight(buffer) {
      let start = address.advanced(by: row * CVPixelBufferGetBytesPerRow(buffer))
      bytes.append(
        start.assumingMemoryBound(to: UInt8.self), count: CVPixelBufferGetWidth(buffer) * 4)
    }
    return bytes
  }

  @MainActor
  @Test func overlayIdleIssuesNoCallsAndCursorVisitsEachMark() async throws {
    for display in [DisplayInfo.macBook, .external] {
      for workload in OverlayWorkload.allCases {
        let overlay = MockOverlay()
        await workload.prepare(overlay, display: display)
        let calls = overlay.calls
        try await workload.exercise(overlay, display: display)
        #expect(overlay.annotations.count == 10)
        #expect(overlay.annotations.allSatisfy { display.frame.contains($0.geometryBounds.center) })
        switch workload {
        case .idle: #expect(overlay.calls == calls)
        case .drawing: #expect(overlay.calls.count > calls.count)
        case .cursor:
          let stops = overlay.calls.compactMap { call -> ScreenPoint? in
            if case .glide(let point) = call { return point }
            return nil
          }
          #expect(stops == overlay.annotations.map(\.geometryBounds.center))
        }
      }
    }
  }
}
