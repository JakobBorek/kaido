import Foundation
import Observation
import WingsuitCore

/// The user's own texts, and what was learned from them.
@MainActor
@Observable
final class StyleModel {
  var draft = "" { didSet { if draft != oldValue { problem = nil } } }
  private(set) var isLearning = false
  private(set) var problem: String?

  @ObservationIgnored private let settings: SettingsMirror
  @ObservationIgnored private let learner: (any StyleLearning)?
  @ObservationIgnored private let isSecret: @Sendable (String) -> Bool

  init(
    settings: SettingsMirror, learner: (any StyleLearning)?,
    isSecret: @escaping @Sendable (String) -> Bool
  ) {
    self.settings = settings
    self.learner = learner
    self.isSecret = isSecret
  }

  var style: WritingStyle { settings.values.writingStyle }
  var canLearn: Bool { learner != nil && !isLearning && !style.samples.isEmpty }
  var canAdd: Bool { !clean.isEmpty && !isLearning }
  private var clean: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

  private func change(_ edit: (inout WritingStyle) -> Void) {
    var style = settings.store.current.writingStyle
    edit(&style)
    settings.set(\.writingStyle, to: style)
  }

  func setOn(_ isOn: Bool) { change { $0.isOn = isOn } }
  func setSummary(_ text: String) {
    change { $0.summary = String(text.prefix(WritingStyle.longestSummary)) }
  }

  @discardableResult
  func add() -> Bool {
    let text = clean
    guard !text.isEmpty else { return false }
    if isSecret(text) {
      problem = "There’s a password, key or card number in this text. Take it out first."
    } else if text.count > WritingStyle.longestSample {
      problem = "That’s very long. A few paragraphs are enough."
    } else if style.samples.count >= WritingStyle.mostSamples {
      problem = "\(WritingStyle.mostSamples) texts are enough. Remove one first."
    } else if style.samples.contains(text) {
      problem = "This text is already here."
    } else {
      change { $0.samples.append(text) }
      draft = ""
      return true
    }
    return false
  }

  func remove(_ sample: String) { change { $0.samples.removeAll { $0 == sample } } }

  /// Has the model describe the texts. What the user wrote about their style before is replaced.
  func learn() async {
    guard let learner, canLearn else { return }
    isLearning = true
    problem = nil
    defer { isLearning = false }
    do {
      let summary = try await learner.describe(style.samples)
      change { $0.summary = summary }
    } catch StyleError.limit {
      problem = "Your spending limit is reached. You can change it under Usage."
    } catch {
      problem = "That didn’t work. Check your key under Engine and try again."
    }
  }
}
