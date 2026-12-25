import SwiftUI
import WingsuitCore

/// Everything the app knows from the user, in one place: how things are done always, how a certain thing is done, facts, and how the
/// user writes.
struct TeachPane: View {
  @Bindable var model: SettingsModel
  @State private var edited: Skill?
  @State private var isEditingStyle = false
  @State private var leaving: Known?

  /// Both say how something is done. The user needn't know that one was written down and the other watched.
  private enum Known: Identifiable {
    case skill(Skill)
    case shown(EpisodeSummary)
    var id: String {
      switch self {
      case .skill(let skill): skill.id.uuidString
      case .shown(let episode): episode.id.uuid.uuidString
      }
    }
    var name: String {
      switch self {
      case .skill(let skill): skill.name
      case .shown(let episode): episode.task
      }
    }
  }

  var body: some View {
    let settings = model.settings
    Form {
      Section {
        SettingRow("Instructions", detail: instructions) {
          Button("Edit…") { model.isEditingInstructions = true }
            .accessibilityLabel("Edit instructions")
        }
        SettingRow("Your writing style", detail: style) {
          Button("Edit…") { isEditingStyle = true }.accessibilityLabel("Edit your writing style")
        }
        TextField(
          "How it talks to you", text: settings.binding(\.manner),
          prompt: Text("Relaxed, like a friend. Short answers."), axis: .vertical
        )
        .lineLimit(1...4)
      } header: {
        Text("Always")
      } footer: {
        Explanation("Counts for everything \(AppIdentity.name) does.")
      }
      skills
      MemoriesSection(settings: settings, isSecret: model.services.isSecret)
      if let past = model.services.past { PastTasksSection(settings: settings, past: past) }
      if model.learning.canTrain { TrainingSection(learning: model.learning) }
      if let problem = model.learning.problem {
        Section { ProblemView(problem: SetupProblem(message: problem)) }
      }
    }
    .task { await model.learning.follow() }
    .sheet(item: $edited) { skill in
      SkillEditor(settings: settings, skill: skill, isSecret: model.services.isSecret)
    }
    .sheet(isPresented: $isEditingStyle) { StyleEditor(model: model.style) }
    .confirmationDialog(
      "Delete “\(leaving?.name ?? "")”?",
      isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }),
      presenting: leaving
    ) { known in
      Button("Delete", role: .destructive) { delete(known) }
      Button("Cancel", role: .cancel) {}
    } message: { _ in
      Text("This can’t be undone.")
    }
  }

  private var skills: some View {
    Section {
      if known.isEmpty { Text("No skills yet").foregroundStyle(.secondary) }
      ForEach(known) { known in
        HStack(alignment: .firstTextBaseline) {
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: known.name).lineLimit(2)
            Text(verbatim: detail(of: known)).setupFont(.callout).foregroundStyle(.secondary)
              .lineLimit(2)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          if case .skill(let skill) = known {
            Button("Edit…") { edited = skill }.accessibilityLabel("Edit “\(skill.name)”")
          }
          Button {
            leaving = known
          } label: {
            Label("Delete", systemImage: "minus.circle").labelStyle(.iconOnly)
          }
          .buttonStyle(.borderless).help("Delete").accessibilityLabel("Delete “\(known.name)”")
        }
      }
      Button {
        edited = Skill(name: "", text: "")
      } label: {
        Label("New Skill…", systemImage: "plus")
      }
      .buttonStyle(.link)
      .disabled(model.settings.values.skills.count >= WingsuitSettings.skillLimit)
    } header: {
      Text("Skills")
    } footer: {
      Explanation(
        "How to do one certain thing your way. Name a skill in what you ask for and it’s used. Three ways to teach one: write or paste it here, say “Learn a new skill called …”, or say “Watch me”, do it once, and say “done”."
      )
    }
  }

  private var known: [Known] {
    model.settings.values.skills.map(Known.skill) + model.learning.episodes.map(Known.shown)
  }

  private func detail(of known: Known) -> String {
    switch known {
    case .skill(let skill):
      return skill.text.split(whereSeparator: \.isNewline).joined(separator: " ")
    case .shown(let episode):
      let steps = episode.stepCount == 1 ? "1 step" : "\(episode.stepCount) steps"
      let who =
        switch episode.source {
        case .demonstration: "You showed it"
        case .agent: "Done by \(AppIdentity.name)"
        case .selfPlay: "Practice"
        }
      return
        "\(who) · \(steps) · \(episode.startedAt.formatted(date: .abbreviated, time: .omitted))"
    }
  }

  private func delete(_ known: Known) {
    switch known {
    case .skill(let skill):
      model.settings.change { $0.skills.removeAll { $0.id == skill.id } }
    case .shown(let episode): Task { await model.learning.delete([episode.id]) }
    }
  }

  private var instructions: String {
    let text = model.settings.values.customInstructions
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard let first = text.split(whereSeparator: \.isNewline).first else {
      return "What it should know and how you like things done"
    }
    return first.count > 80 ? first.prefix(80) + "…" : String(first)
  }

  private var style: String {
    let style = model.style.style
    guard style.isOn else { return "Emails and messages sound like you. Off" }
    return style.summary.isEmpty
      ? "On. Show it a few texts of yours" : "On. Emails and messages sound like you"
  }
}

/// Improving the small model on this Mac with what was recorded.
struct TrainingSection: View {
  var learning: LearningModel
  @State private var asksToRollBack = false
  @State private var asksForConsent = false

  var body: some View {
    Section {
      Toggle(isOn: consent) {
        Text("Learn from my tasks")
        Text("Recordings stay on this Mac")
      }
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
    } header: {
      Text("Training")
    } footer: {
      Explanation("Makes the small model on this Mac better in the apps you use.")
    }
    .sheet(isPresented: $asksForConsent) { LearningConsent { learning.setOn(true) } }
    .confirmationDialog("Go back to the previous version?", isPresented: $asksToRollBack) {
      Button("Go Back") { Task { await learning.rollBack() } }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("Your recordings are kept, so the model can be trained again.")
    }
  }

  /// Turning it on explains first. Turning it off happens at once.
  private var consent: Binding<Bool> {
    Binding(
      get: { learning.isOn },
      set: { isOn in if isOn { asksForConsent = true } else { learning.setOn(false) } })
  }
}
