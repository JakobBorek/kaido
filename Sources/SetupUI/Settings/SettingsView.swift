import SwiftUI
import WingsuitCore

struct SettingsView: View {
  @Bindable var model: SettingsModel
  @Environment(\.dynamicTypeSize) private var typeSize

  private var scale: Double { max(1, SetupStyle.scale(typeSize)) }

  var body: some View {
    NavigationSplitView(columnVisibility: .constant(.all)) {
      List(selection: selection) {
        ForEach(model.visiblePanes) { pane in
          SidebarLabel(pane: pane).tag(pane)
        }
      }
      .listStyle(.sidebar)
      .searchable(text: $model.search, placement: .sidebar, prompt: "Search")
      .toolbar(removing: .sidebarToggle)
      .overlay {
        if model.visiblePanes.isEmpty { ContentUnavailableView.search(text: model.search) }
      }
      // Has to come last: the modifiers above hide it from the split view.
      .navigationSplitViewColumnWidth(
        min: min(220, 180 * scale), ideal: min(220, 200 * scale), max: 280
      )
    } detail: {
      detail
        .formStyle(.grouped)
        .navigationTitle(model.pane.title)
        // A new pane starts at its top.
        .id(model.pane)
        .frame(minWidth: 440)
    }
    .setupTextSize()
    .environment(\.openSetupLink) { model.services.open($0) }
    .sheet(isPresented: $model.isEditingInstructions) {
      InstructionsEditor(settings: model.settings)
    }
  }

  /// The list may clear its selection while searching. The pane on show stays.
  private var selection: Binding<SettingsPane?> {
    Binding(get: { model.pane }, set: { if let pane = $0 { model.pane = pane } })
  }

  @ViewBuilder private var detail: some View {
    switch model.pane {
    case .general: GeneralPane(model: model)
    case .engine: EnginePane(model: model)
    case .speed: SpeedPane(settings: model.settings)
    case .voice: VoicePane(model: model)
    case .skills: SkillsPane(settings: model.settings, isSecret: model.services.isSecret)
    case .style: StylePane(model: model.style, settings: model.settings)
    case .developer:
      DeveloperPane(model: model.developer) { model.services.open(model.logs.location) }
    case .usage: UsagePane(usage: model.usage, isPaid: model.settings.values.isPaid)
    case .learning: LearningPane(learning: model.learning, settings: model.settings)
    case .privacy: PrivacyPane(model: model)
    case .shortcuts: ShortcutsPane(shortcut: model.shortcut)
    case .updates: UpdatesPane(model: model.updates, settings: model.settings)
    case .about: AboutPane(settings: model.settings)
    }
  }
}

/// A row of the sidebar. The list decides on the font unless the user wants larger text.
private struct SidebarLabel: View {
  @Environment(\.dynamicTypeSize) private var size
  var pane: SettingsPane

  var body: some View {
    if size == .large {
      Label(pane.title, systemImage: pane.symbol)
    } else {
      // The list sets the font of a label, but not of the text inside.
      Label {
        Text(pane.title).setupFont(.body)
      } icon: {
        Image(systemName: pane.symbol)
      }
    }
  }
}

/// Opens a web page. Passed down, so tests and the gallery never open a browser.
private struct OpenSetupLink: EnvironmentKey {
  static let defaultValue: @MainActor @Sendable (URL) -> Void = { _ in }
}

extension EnvironmentValues {
  var openSetupLink: @MainActor @Sendable (URL) -> Void {
    get { self[OpenSetupLink.self] }
    set { self[OpenSetupLink.self] = newValue }
  }
}
