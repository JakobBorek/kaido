import SwiftUI
import WingsuitCore

/// What the user taught the app to do in a certain way: to read, paste, change and delete.
struct SkillsPane: View {
  var settings: SettingsMirror
  var isSecret: (@Sendable (String) -> Bool)?
  @State private var edited: Skill?
  @State private var leaving: Skill?

  private var skills: [Skill] { settings.values.skills }

  var body: some View {
    Form {
      Section {
        if skills.isEmpty {
          Text("No skills yet").foregroundStyle(.secondary)
        }
        ForEach(skills) { skill in
          HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
              Text(verbatim: skill.name)
              Text(verbatim: skill.text.split(whereSeparator: \.isNewline).joined(separator: " "))
                .font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Edit…") { edited = skill }.accessibilityLabel("Edit “\(skill.name)”")
            Button {
              leaving = skill
            } label: {
              Label("Delete", systemImage: "minus.circle").labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless).help("Delete")
            .accessibilityLabel("Delete “\(skill.name)”")
          }
        }
        Button("New Skill…") { edited = Skill(name: "", text: "") }
          .disabled(skills.count >= WingsuitSettings.skillLimit)
      } footer: {
        Explanation(
          "A skill tells \(AppIdentity.name) how to do something your way. Name it in what you ask for, and it’s used. It’s also used when a task is clearly what it’s for."
        )
      }
      Section {
        ForEach(Self.examples, id: \.self) { Text("“\($0)”").textSelection(.enabled) }
      } header: {
        Text("Or just say it")
      } footer: {
        Explanation(
          "Skills are saved on this Mac. They go to the model you chose together with your request."
        )
      }
    }
    .sheet(item: $edited) { skill in
      SkillEditor(settings: settings, skill: skill, isSecret: isSecret)
    }
    .confirmationDialog(
      "Delete “\(leaving?.name ?? "")”?",
      isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }),
      presenting: leaving
    ) { skill in
      Button("Delete", role: .destructive) {
        settings.set(\.skills, to: skills.filter { $0.id != skill.id })
      }
      Button("Cancel", role: .cancel) {}
    } message: { _ in
      Text("This can’t be undone.")
    }
  }

  static let examples = [
    "Learn a new skill called Weekly Report: open Numbers, copy the totals and write them to Anna.",
    "Use the Weekly Report skill.",
    "Add to the Weekly Report skill: always send it before noon.",
  ]
}

/// One skill. Nothing changes until Save.
struct SkillEditor: View {
  var settings: SettingsMirror
  var isSecret: (@Sendable (String) -> Bool)?
  private let skill: Skill
  @State private var name: String
  @State private var text: String
  @FocusState private var isFocused: Bool
  @Environment(\.dismiss) private var dismiss

  init(settings: SettingsMirror, skill: Skill, isSecret: (@Sendable (String) -> Bool)? = nil) {
    (self.settings, self.skill, self.isSecret) = (settings, skill, isSecret)
    _name = State(initialValue: skill.name)
    _text = State(initialValue: skill.text)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: DesignTokens.Space.m) {
      Text(skill.text.isEmpty ? "New skill" : "Edit skill").setupFont(.title)
      TextField("Name", text: $name, prompt: Text(suggestion))
        .textFieldStyle(.roundedBorder).setupFont(.body)
      TextEditor(text: $text)
        .setupFont(.body)
        .focused($isFocused)
        .scrollContentBackground(.hidden)
        .padding(DesignTokens.Space.s)
        .background(.background, in: field)
        .overlay { field.strokeBorder(.separator) }
        .overlay(alignment: .topLeading) {
          if text.isEmpty {
            Text("Paste instructions, or write how it goes, step by step.")
              .setupFont(.body).foregroundStyle(.tertiary)
              .padding(.horizontal, DesignTokens.Space.s + 5).padding(
                .vertical, DesignTokens.Space.s
              )
              .allowsHitTesting(false).accessibilityHidden(true)
          }
        }
        .frame(minHeight: 220)
        .accessibilityLabel("Instructions")
      if let problem { ProblemView(problem: SetupProblem(message: problem)) }
      HStack {
        Text("\(text.count.formatted()) of \(WingsuitSettings.skillLength.formatted())")
          .setupFont(.callout).monospacedDigit().foregroundStyle(.secondary)
        Spacer()
        Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Save") {
          settings.set(
            \.skills, to: Self.saving(name, text, over: skill, in: settings.values.skills))
          dismiss()
        }
        .keyboardShortcut(.defaultAction)
        .disabled(Self.tidied(text).isEmpty || problem != nil)
      }
    }
    .padding(DesignTokens.Space.xl)
    .frame(width: 520)
    .setupTextSize()
    .onAppear { isFocused = true }
  }

  /// Without a name, it takes the one the text gives itself.
  static func saving(_ name: String, _ text: String, over skill: Skill, in skills: [Skill])
    -> [Skill]
  {
    var skill = skill
    var skills = skills
    skill.text = tidied(text)
    skill.name =
      tidied(name).isEmpty ? Skill.name(for: skill.text) : String(tidied(name).prefix(60))
    skill.savedAt = Date()
    if let index = skills.firstIndex(where: { $0.id == skill.id }) {
      skills[index] = skill
    } else {
      skills.append(skill)
    }
    return skills
  }

  private var suggestion: String {
    let own = Skill.name(for: text)
    return own.isEmpty ? "Weekly Report" : own
  }

  private var problem: String? {
    if text.count > WingsuitSettings.skillLength {
      return
        "This is \((text.count - WingsuitSettings.skillLength).formatted()) characters too long."
    }
    if isSecret?(text) == true {
      return
        "This looks like it has a password or a code in it. \(AppIdentity.name) doesn’t keep those."
    }
    return nil
  }

  private static func tidied(_ text: String) -> String {
    text.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var field: RoundedRectangle {
    RoundedRectangle(cornerRadius: DesignTokens.Radius.control, style: .continuous)
  }
}
