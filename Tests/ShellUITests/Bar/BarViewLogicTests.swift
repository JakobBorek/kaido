import AppKit
import SwiftUI
import Testing
import WingsuitCore

@testable import ShellUI

struct WritingDirectionTests {
  @Test(arguments: [
    ("Open Safari", LayoutDirection.leftToRight), ("פתח את ספארי", .rightToLeft),
    ("פתח Safari", .rightToLeft), ("Safari פתח", .leftToRight),
    // Digits, punctuation and spaces have no direction of their own.
    ("100% פתח", .rightToLeft), ("  «פתח»", .rightToLeft), ("3 קבצים", .rightToLeft),
    ("2 files", .leftToRight), ("\u{2067}פתח\u{2069} Safari", .leftToRight),
    ("打开 Safari", .leftToRight),
  ])
  func theFirstStrongCharacterDecides(text: String, expected: LayoutDirection) {
    #expect(LayoutDirection(firstStrongCharacterOf: text) == expected)
  }

  @Test(arguments: ["", "   ", "123 + 4", "…?!", "३४", "\u{2067}פתח"])
  func textWithoutDirectionHasNone(text: String) {
    #expect(LayoutDirection(firstStrongCharacterOf: text) == nil)
  }
}

struct TranscriptRevealTests {
  private func update(
    _ stable: String, _ volatile: String = "", utterance: Int = 1, isFinal: Bool = false
  ) -> TranscriptUpdate {
    TranscriptUpdate(
      utterance: utterance, stableText: stable, volatileText: volatile, isFinal: isFinal)
  }

  @Test func newWordsFadeInOneAfterTheOther() {
    var reveal = TranscriptReveal()
    reveal.update(to: update("", "open safari"), at: 10)
    #expect(reveal.words.map(\.text) == ["open", "safari"])
    #expect(reveal.opacity(of: 0, at: 10, quiet: 0.6) == 0)
    #expect(
      reveal.opacity(of: 0, at: 10.05, quiet: 0.6) > reveal.opacity(of: 1, at: 10.05, quiet: 0.6))
    #expect(reveal.opacity(of: 1, at: reveal.settledAt, quiet: 0.6) == 0.6)
    #expect(reveal.settledAt < 10.32)
  }

  @Test func wordsAlreadyShownDoNotFadeAgain() {
    var reveal = TranscriptReveal()
    reveal.update(to: update("", "open safari an"), at: 10)
    reveal.update(to: update("", "Open Safari, and find"), at: 11)
    #expect(reveal.words.map(\.text) == ["Open", "Safari,", "and", "find"])
    #expect(reveal.opacity(of: 0, at: 11, quiet: 0.6) == 0.6, "a capital letter isn't a new word")
    #expect(reveal.opacity(of: 1, at: 11, quiet: 0.6) == 0.6)
    #expect(reveal.opacity(of: 2, at: 11, quiet: 0.6) == 0, "“an” became another word")
    #expect(reveal.opacity(of: 3, at: 11, quiet: 0.6) == 0)
  }

  @Test func anInsertedWordLeavesTheOthersAlone() {
    var reveal = TranscriptReveal()
    reveal.update(to: update("", "open the browser"), at: 10)
    reveal.update(to: update("", "open up the browser"), at: 11)
    #expect((0..<4).map { reveal.opacity(of: $0, at: 11, quiet: 0.5) } == [0.5, 0, 0.5, 0.5])
  }

  @Test func confirmedWordsBecomePrimary() {
    var reveal = TranscriptReveal()
    reveal.update(to: update("", "open safari"), at: 10)
    reveal.update(to: update("open", "safari"), at: 11)
    #expect(reveal.opacity(of: 0, at: 11, quiet: 0.6) == 0.6)
    #expect(reveal.opacity(of: 0, at: 11.2, quiet: 0.6) == 1)
    #expect(reveal.opacity(of: 1, at: 11.2, quiet: 0.6) == 0.6)
    reveal.update(to: update("open safari", isFinal: true), at: 12)
    #expect(reveal.opacity(of: 1, at: 12.2, quiet: 0.6) == 1)
  }

  @Test func theNextUtteranceStartsAfresh() {
    var reveal = TranscriptReveal()
    reveal.update(to: update("open"), at: 10)
    reveal.update(to: update("", "open", utterance: 2), at: 11)
    #expect(reveal.opacity(of: 0, at: 11, quiet: 0.6) == 0)
    reveal.update(to: nil, at: 12)
    #expect(reveal.words.isEmpty)
  }

  @Test func manyWordsAtOnceNeverKeepTheUserWaiting() {
    var reveal = TranscriptReveal()
    reveal.update(
      to: update("", Array(repeating: "word", count: 200).joined(separator: " ")), at: 0)
    #expect(reveal.settledAt <= TranscriptReveal.longestWait + TranscriptReveal.fade + 0.001)
  }

  @Test func theClockStopsWhenTheFadeIsOver() {
    let start = Date(timeIntervalSinceReferenceDate: 100)
    #expect(FadeSchedule(end: 99).entries(from: start, mode: .normal) == [start])
    let ticks = FadeSchedule(end: 100.15).entries(from: start, mode: .normal)
    #expect(ticks.count == 10)
    #expect(ticks.last?.timeIntervalSinceReferenceDate ?? 0 >= 100.15)
  }
}

@MainActor struct OrbTests {
  private let phases = ShellPhase.allCases

  @Test func everyPhaseLooksDifferent() {
    let looks = phases.map(OrbLook.look)
    for (index, look) in looks.enumerated() { #expect(!looks[(index + 1)...].contains(look)) }
  }

  /// No leap where the movement starts again, no jerk in between, and never past the round bar.
  @Test func theSurfaceFlows() {
    let ring = DesignTokens.Size.barHeight / DesignTokens.Size.orb
    for look in phases.map(OrbLook.look) {
      for corner in 0..<DropShape.corners {
        let angle = Double(corner) / Double(DropShape.corners) * 2 * .pi
        let radii = (0...DropShape.frames).map { frame in
          DropShape.radius(at: angle, time: Double(frame) / Double(DropShape.frames), look)
        }
        #expect(abs(radii[0] - radii[DropShape.frames]) < 1e-9)
        for (a, b) in zip(radii, radii.dropFirst()) { #expect(abs(a - b) < 0.03) }
        #expect(radii.allSatisfy { $0 > 0.75 && $0 * look.scale < ring })
        guard look.followsVoice else { continue }
        for step in 0..<200 {
          let shout = DropShape.Voice(
            level: 1, pitch: Double(step % 5) / 4, time: Double(step) * 0.037)
          let radius = DropShape.radius(at: angle, time: Double(step) / 200, look, voice: shout)
          #expect(radius > 0.6 && radius * look.scale < ring, "loud, and still inside")
        }
      }
    }
  }

  @Test func oneOutlineTurnsIntoAnyOther() {
    func pieces(_ path: CGPath) -> [Int32] {
      var all: [Int32] = []
      path.applyWithBlock { all.append($0.pointee.type.rawValue) }
      return all
    }
    let outlines = phases.map {
      pieces(DropShape.path(radius: 12, center: .zero, time: 0.3, .look(for: $0)))
    }
    #expect(Set(outlines).count == 1)
  }

  @Test func itNeverStandsStill() {
    let view = DropView()
    for phase in phases {
      view.show(.look(for: phase), isStill: false, size: 24)
      #expect(view.movements.isSuperset(of: ["wobble", "drift"]), "\(phase)")
    }
    // Only while it's hidden, or with Reduce Motion.
    view.show(.look(for: .idle), isStill: true, size: 24)
    #expect(!view.movements.contains("wobble") && !view.movements.contains("drift"))
  }

  /// Waves around the drop, counted where its outline crosses the calm one.
  private func waves(_ voice: DropShape.Voice) -> (count: Int, height: Double) {
    let look = OrbLook.look(for: .listening)
    let swing = (0..<720).map { step in
      let angle = Double(step) / 360 * .pi
      return DropShape.radius(at: angle, time: 0.2, look, voice: voice)
        - DropShape.radius(at: angle, time: 0.2, look)
    }
    let crossings = zip(swing, swing.dropFirst() + swing.prefix(1)).count { $0 < 0 && $1 >= 0 }
    return (crossings, swing.map(abs).max() ?? 0)
  }

  @Test func aHighVoiceMakesMoreWavesAndALoudOneHigherWaves() {
    let low = waves(DropShape.Voice(level: 0.7, pitch: 0.05, time: 1))
    let high = waves(DropShape.Voice(level: 0.7, pitch: 0.95, time: 1))
    #expect(low.count < high.count && low.count <= 3 && high.count >= 4)
    let quiet = waves(DropShape.Voice(level: 0.2, pitch: 0.4, time: 1))
    let loud = waves(DropShape.Voice(level: 0.9, pitch: 0.4, time: 1))
    #expect(loud.height > 2.5 * quiet.height && loud.height > 0.1, "easy to see")
    #expect(waves(DropShape.Voice()).height == 0)
  }

  @Test func itRipplesWithTheVoiceAndCalmsDown() {
    let view = DropView()
    view.show(.look(for: .listening), isStill: false, size: 24)
    view.setVoice(level: 7, pitch: 1)
    #expect(view.level == 1)
    for _ in 0..<12 { view.step(1 / 60) }
    #expect(view.voice.level > 0.95 && view.voice.pitch > 0.9, "at once")
    view.setVoice(level: 0, pitch: 1)
    for _ in 0..<60 { view.step(1 / 60) }
    #expect(view.voice.level < 0.01)
    for phase in ShellPhase.allCases {
      view.show(.look(for: phase), isStill: false, size: 24)
      view.setVoice(level: 1, pitch: 0)
      #expect(view.level == 1, "it hears them, whatever it's doing")
    }
    view.show(.muted, isStill: false, size: 24)
    view.setVoice(level: 1, pitch: 0)
    #expect(view.level == 0)
    view.stopFollowingVoice()
  }
}

struct BarMetricsTests {
  @Test func theDefaultSizesAreTheDesigns() {
    let metrics = BarMetrics()
    #expect(metrics.barHeight == 44 && metrics.orb == 38 && metrics.hitTarget == 28)
    #expect(metrics.chipHeight == 28 && metrics.chipRing == 14)
    #expect(metrics.pillHeight(textHeight: metrics.lineHeight) == 44)
  }

  @Test func thePillGrowsLineByLineAndStopsAtFour() {
    let metrics = BarMetrics()
    let heights = (0...7).map { metrics.pillHeight(textHeight: metrics.lineHeight * CGFloat($0)) }
    #expect(heights[0] == 44 && heights[1] == 44)
    for line in 2...4 { #expect(heights[line] - heights[line - 1] == metrics.lineHeight) }
    #expect(heights[4] == heights[5] && heights[4] == heights[7])
  }

  @Test func textGrowsWithEverySize() {
    let sizes = DynamicTypeSize.allCases.map { BarMetrics(typeSize: $0) }
    for (smaller, larger) in zip(sizes, sizes.dropFirst()) {
      #expect(smaller.fieldFont.pointSize <= larger.fieldFont.pointSize)
      #expect(smaller.statusFont.pointSize <= larger.statusFont.pointSize)
      #expect(smaller.barHeight <= larger.barHeight)
    }
    #expect(sizes.allSatisfy { $0.statusFont.pointSize >= 10 }, "nothing below 10 points")
    #expect(BarMetrics(typeSize: .accessibility5).fieldFont.pointSize == 41)
    for metrics in sizes {
      #expect(metrics.barHeight >= metrics.lineHeight + 22, "never clipped")
      #expect(metrics.barHeight >= metrics.hitTarget && metrics.barHeight >= metrics.orb)
    }
  }
}

struct BarNewsTests {
  @Test(arguments: [
    (ShellPhase.acting, "Opening Safari · Step 3", "\(AppIdentity.name) is acting: opening Safari"),
    (.acting, "Working", "\(AppIdentity.name) is acting: working"),
    (.acting, "PDF is loading", "\(AppIdentity.name) is acting: PDF is loading"),
    (.thinking, "Thinking · Step 1", "\(AppIdentity.name) is thinking"),
    (.listening, "Listening", "\(AppIdentity.name) is listening"),
    (.paused, "Paused while you're driving", "Paused while you're driving"),
    (.idle, "Safari is open", "Safari is open"),
  ])
  func changesAreAnnouncedInPlainWords(phase: ShellPhase, status: String, expected: String) {
    #expect(BarNews(phase: phase, status: status).announcement == expected)
  }

  @Test func reviewsAndSilenceAreNotAnnouncedHere() {
    #expect(BarNews(phase: .needsReview, status: "Waiting for your approval").announcement == nil)
    #expect(BarNews(phase: .idle, status: "").announcement == nil)
  }
}

struct TaskChipTests {
  @Test func titlesHaveThreeWordsAtMost() {
    #expect(TaskChip.shortTitle("Reply to Anna") == "Reply to Anna")
    #expect(TaskChip.shortTitle("Sort all the holiday photos") == "Sort all the…")
    #expect(TaskChip.shortTitle("  Open \n Safari ") == "Open Safari")
    #expect(TaskChip.shortTitle("Sortiere alle Fotos vom Urlaub") == "Sortiere alle Fotos…")
    #expect(TaskChip.shortTitle("") == "")
  }

  @Test func everyStateHasItsRing() {
    let request = ReviewRequest(
      taskID: TaskID(), summary: "", kind: .send, targetDescription: "", source: .model)
    #expect(ChipProgress(.thinking) == .working && ChipProgress(.acting) == .working)
    #expect(ChipProgress(.queued) == .waiting && ChipProgress(.paused(.budget)) == .paused)
    #expect(ChipProgress(.needsReview(request)) == .review)
  }

  @Test func chipsWrapIntoCentredRows() {
    let sizes = [200, 200, 200, 560, 90].map { CGSize(width: $0, height: 28) }
    let rows = CenteredRows.rows(of: sizes, width: 560, spacing: 6)
    #expect(rows.map(\.items) == [[0, 1], [2], [3], [4]])
    #expect(rows.map(\.width) == [406, 200, 560, 90])
    #expect(
      CenteredRows.rows(of: [CGSize(width: 900, height: 28)], width: 560, spacing: 6).count == 1)
    #expect(CenteredRows.rows(of: [], width: 560, spacing: 6).isEmpty)
  }
}
