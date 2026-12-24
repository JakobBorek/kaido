import SwiftUI
import WingsuitCore

/// A short state with a symbol, so colour is never the only sign.
struct StatusLabel: View {
  enum Kind { case good, waiting, attention, neutral }

  var text: String
  var kind: Kind

  init(_ text: String, _ kind: Kind) {
    self.text = text
    self.kind = kind
  }

  var body: some View {
    HStack(spacing: DesignTokens.Space.xs) {
      if let symbol {
        Image(systemName: symbol).foregroundStyle(color).imageScale(.medium)
          .contentTransition(.symbolEffect(.replace))
      }
      Text(text).foregroundStyle(.secondary)
    }
    .accessibilityElement(children: .combine)
  }

  private var symbol: String? {
    switch kind {
    case .good: "checkmark.circle.fill"
    case .waiting: "circle.dotted"
    case .attention: "exclamationmark.triangle.fill"
    case .neutral: nil
    }
  }

  private var color: Color {
    switch kind {
    case .good: .green
    case .attention: .yellow
    case .waiting, .neutral: .secondary
    }
  }
}

/// A problem with the button that helps. Announced to VoiceOver when it appears.
struct ProblemView: View {
  var problem: SetupProblem
  var open: (URL) -> Void = { _ in }

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Space.s) {
      Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: DesignTokens.Space.xs) {
        Text(problem.message).fixedSize(horizontal: false, vertical: true)
        if let link = problem.link {
          Button(link.title) { open(link.url) }.buttonStyle(.link)
        }
      }
    }
    .setupFont(.callout)
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .contain)
    .onAppear { AccessibilityNotification.Announcement(problem.message).post() }
    .onChange(of: problem) { _, new in
      AccessibilityNotification.Announcement(new.message).post()
    }
  }
}

/// Explanations under a group of settings.
struct Explanation: View {
  var text: LocalizedStringKey
  init(_ text: LocalizedStringKey) { self.text = text }

  var body: some View {
    Text(text).setupFont(.callout).foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// A row with a title, an optional line under it and a control at the end.
struct SettingRow<Control: View>: View {
  var title: String
  var detail: String?
  @ViewBuilder var control: Control

  init(_ title: String, detail: String? = nil, @ViewBuilder control: () -> Control) {
    self.title = title
    self.detail = detail
    self.control = control()
  }

  var body: some View {
    LabeledContent {
      control
    } label: {
      Text(title)
      if let detail { Text(detail) }
    }
  }
}
