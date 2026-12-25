import SwiftUI
import WingsuitCore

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
