import SwiftUI
import WingsuitCore

struct LearningPane: View {
  var learning: LearningModel
  var settings: SettingsMirror
  @State private var asksForConsent = false
  @State private var asksToRollBack = false
  @State private var doomed: [EpisodeID]?

  var body: some View {
    Form {
      if learning.canTrain || !learning.isAvailable {
        Section {
          Toggle(isOn: consent) {
            Text("Learn from my tasks")
            Text(
              learning.isOn
                ? "Recordings stay on this Mac."
                : "Off until you turn it on. Recordings stay on this Mac.")
          }
          .disabled(!learning.isAvailable && !learning.isOn)
          if !learning.isAvailable {
            StatusLabel("Learning isn’t part of this version yet.", .neutral)
          }
        } footer: {
          Explanation(
            "Training on a Mac with 16 GB improves the small local model in the apps you use. It doesn’t turn it into a large model like Claude. Claude itself can’t be trained: it gets your one or two most similar past tasks as text examples instead."
          )
        }
      }
      if learning.isAvailable {
        if learning.canTrain { training }
        recordings
      }
      if let problem = learning.problem {
        Section { ProblemView(problem: SetupProblem(message: problem)) }
      }
    }
    .task { await learning.follow() }
    .sheet(isPresented: $asksForConsent) {
      LearningConsent { learning.setOn(true) }
    }
    .confirmationDialog("Go back to the previous version?", isPresented: $asksToRollBack) {
      Button("Go Back") { Task { await learning.rollBack() } }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("Your recordings are kept, so the model can be trained again.")
    }
    .confirmationDialog(deleteTitle, isPresented: isDeleting) {
      Button("Delete", role: .destructive) {
        let ids = doomed ?? []
        Task { await learning.delete(ids) }
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("This can’t be undone.")
    }
  }

  private var training: some View {
    Section("Local model") {
      LabeledContent("Status") {
        VStack(alignment: .trailing, spacing: DesignTokens.Space.xs) {
          Text(learning.activityText).foregroundStyle(.secondary)
          if case .training(let progress) = learning.status.activity {
            ProgressView(value: progress).frame(width: 180).accessibilityHidden(true)
          }
        }
      }
      if case .failed(let reason) = learning.status.activity {
        ProblemView(problem: SetupProblem(message: reason))
      }
      if let result = learning.resultText {
        LabeledContent("Result") { Text(result).foregroundStyle(.secondary) }
      }
      HStack {
        if learning.isTraining {
          Button("Pause") { Task { await learning.pause() } }
        } else {
          Button("Train Now") { Task { await learning.trainNow() } }
            .disabled(!learning.isOn || learning.status.episodeCount == 0)
        }
        Spacer()
        if learning.status.active != nil {
          Button("Go Back…") { asksToRollBack = true }.disabled(learning.isTraining)
        }
      }
    }
  }

  private var recordings: some View {
    Section {
      if learning.episodes.isEmpty {
        Text("Nothing yet").foregroundStyle(.secondary)
      }
      ForEach(learning.episodes) { episode in
        LabeledContent {
          Button("Delete", systemImage: "trash") { doomed = [episode.id] }
            .labelStyle(.iconOnly).buttonStyle(.borderless)
            .accessibilityLabel("Delete \(episode.task)")
        } label: {
          Text(episode.task).lineLimit(2)
          Text(facts(of: episode))
        }
      }
    } header: {
      HStack {
        Text("What you showed")
        Spacer()
        if learning.episodes.count > 1 {
          Button("Delete All…") { doomed = learning.episodes.map(\.id) }.buttonStyle(.link)
        }
      }
    } footer: {
      Explanation(
        "Say “Watch me” or “Learn from me how to …”, do it once, and say “done”. \(AppIdentity.name) notes your clicks, keys and explanations as text and follows them when you ask for the same thing. No pictures, no passwords, and nothing in password managers, banking apps or private windows. With Claude, the closest one or two are sent along with your request."
      )
    }
  }

  private func facts(of episode: EpisodeSummary) -> String {
    let source =
      switch episode.source {
      case .agent: "Done by \(AppIdentity.name)"
      case .demonstration: "Shown by you"
      case .selfPlay: "Practice"
      }
    let steps = episode.stepCount == 1 ? "1 step" : "\(episode.stepCount) steps"
    let date = episode.startedAt.formatted(date: .abbreviated, time: .shortened)
    return "\(source) · \(steps) · \(date)"
  }

  /// Turning it on explains first. Turning it off happens at once.
  private var consent: Binding<Bool> {
    Binding(
      get: { learning.isOn },
      set: { isOn in if isOn { asksForConsent = true } else { learning.setOn(false) } })
  }

  private var isDeleting: Binding<Bool> {
    Binding(get: { doomed != nil }, set: { if !$0 { doomed = nil } })
  }

  private var deleteTitle: String {
    let count = doomed?.count ?? 0
    return count == 1 ? "Delete this recording?" : "Delete all \(count) recordings?"
  }
}

/// Says exactly what gets recorded before anything is.
struct LearningConsent: View {
  var agree: () -> Void
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    VStack(alignment: .leading, spacing: DesignTokens.Space.l) {
      Text("Let \(AppIdentity.name) learn from your tasks?").setupFont(.title)
      VStack(alignment: .leading, spacing: DesignTokens.Space.m) {
        point(
          "record.circle", "What’s recorded",
          "While \(AppIdentity.name) works or you show it something: pictures of the screen, the names of buttons and fields, and what was clicked and typed."
        )
        point(
          "eye.slash", "What isn’t",
          "Password fields, password managers and private browser windows.")
        point(
          "internaldrive", "Where it goes",
          "Recordings stay on this Mac. When you use Claude, text from one or two similar past tasks can be sent along as an example, never the pictures."
        )
        point(
          "trash", "You decide",
          "A red dot shows when \(AppIdentity.name) is recording. You can delete recordings here at any time."
        )
      }
      HStack {
        Spacer()
        Button("Not Now", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Turn On") {
          agree()
          dismiss()
        }
        .keyboardShortcut(.defaultAction)
      }
    }
    .padding(DesignTokens.Space.xl)
    .frame(width: 460)
    .setupTextSize()
  }

  private func point(_ symbol: String, _ title: String, _ text: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Space.m) {
      Image(systemName: symbol).setupFont(.title).foregroundStyle(Color.accentColor)
        .frame(width: 26).accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text(title).setupFont(.headline)
        Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
    }
    .accessibilityElement(children: .combine)
  }
}
