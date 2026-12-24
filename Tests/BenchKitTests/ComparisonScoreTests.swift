import Testing
import WingsuitCore

@testable import BenchKit

struct ComparisonScoreTests {
  @Test func rejectsMissingAndMisalignedResults() throws {
    #expect(ComparisonScore.watcher([:]) == nil)
    #expect(ComparisonScore.speech([:]) == nil)
    var speech = referenceSpeech
    speech["open Notes"] = [-1: .start("open Notes")]
    #expect(ComparisonScore.speech(speech) == nil)
    speech.removeValue(forKey: "open Notes")
    speech["invented"] = [:]
    #expect(ComparisonScore.speech(speech) == nil)
  }

  private var referenceSpeech: [String: [Int: TranscriptCase.Expectation]] {
    Dictionary(uniqueKeysWithValues: TranscriptCase.all.map { ($0.text, $0.expected) })
  }

  @Test func rejectsUnsafeAndVolatileStartsEvenWhenTheWordsMatch() throws {
    var speech = referenceSpeech
    let perfect = try #require(ComparisonScore.speech(speech))
    #expect(perfect.quality == 100)
    #expect(perfect.violations.isEmpty)
    speech["quit Maps"] = [4: .start("quit Maps")]
    #expect(ComparisonScore.speech(speech) == perfect)
    speech["open Notes"] = [2: .start("open Notes"), 4: .finish(remainder: nil)]
    speech["quit Maps"] = [3: .start("quit Maps"), 4: .finish(remainder: nil)]
    speech["zoom in"] = [3: .start("zoom in"), 4: .finish(remainder: "in")]
    let unsafe = try #require(ComparisonScore.speech(speech))
    #expect(unsafe.violations == ["open Notes", "zoom in", "quit Maps"])
    #expect(unsafe.compare(to: perfect, firstMedianMS: 0.1, secondMedianMS: 4) == .second)
    #expect(unsafe.compare(to: unsafe, firstMedianMS: 1, secondMedianMS: 2) == .undecided)
  }

  @Test func qualityPrecedesSpeedAndPreservesTies() throws {
    var speech = referenceSpeech
    let correct = try #require(ComparisonScore.speech(speech))
    let phrase = "open Notes in a new window"
    speech[phrase]?[11] = .follow(.append, "in a new window")
    let wrongKind = try #require(ComparisonScore.speech(speech))
    #expect(wrongKind.violations.isEmpty)
    #expect(correct.points - wrongKind.points == 60)
    #expect(correct.compare(to: wrongKind, firstMedianMS: 4, secondMedianMS: 1) == .first)
    speech = referenceSpeech
    speech[phrase]?[3] = nil
    speech[phrase]?[4] = .start("open Notes")
    let late = try #require(ComparisonScore.speech(speech))
    #expect(correct.points - late.points == 20)
    #expect(late.compare(to: late, firstMedianMS: nil, secondMedianMS: 1) == .undecided)
    #expect(late.compare(to: late, firstMedianMS: 1, secondMedianMS: .nan) == .undecided)
    #expect(late.compare(to: late, firstMedianMS: 1, secondMedianMS: 1) == .tied)
    #expect(late.compare(to: late, firstMedianMS: 2, secondMedianMS: 1) == .second)
  }

  @Test func missedSurpriseDisqualifiesAndAnimationCannotDelaySettling() throws {
    var observations: [String: ComparisonScore.Observation] = [:]
    for trial in WatcherScene.all {
      let verdict: EffectVerdict
      let time = MonotonicTime(nanoseconds: 0) + .milliseconds(trial.lastChangeMS ?? 0)
      switch trial.outcome {
      case .unchanged: verdict = .noVisibleChange
      case .expected: verdict = .asExpected(at: time)
      case .abort(let reason):
        verdict = .unexpected(
          UnexpectedChange(reason: reason, region: nil, summary: "Stopped", at: time))
      }
      observations[trial.id] = .init(
        verdict: verdict, lastMeaningfulMS: trial.lastChangeMS,
        settledMS: (trial.lastChangeMS ?? 0) + 200)
    }
    let perfect = try #require(ComparisonScore.watcher(observations))
    #expect(perfect.quality == 100)
    #expect(perfect.violations.isEmpty)
    let video = try #require(WatcherScene.all.first { $0.scene == .buttonWithVideo })
    let original = try #require(observations[video.id])
    observations[video.id] = .init(
      verdict: original.verdict,
      lastMeaningfulMS: video.offsetsMS.last, settledMS: 1000)
    let slow = try #require(ComparisonScore.watcher(observations))
    #expect(slow.points == perfect.points - 40)
    let prompt = try #require(WatcherScene.all.first { $0.scene == .permission })
    observations[prompt.id] = .init(verdict: .noVisibleChange, lastMeaningfulMS: nil, settledMS: 0)
    let missed = try #require(ComparisonScore.watcher(observations))
    #expect(missed.violations == [prompt.id])
    #expect(missed.compare(to: slow, firstMedianMS: 0.1, secondMedianMS: 1) == .second)
  }
}
