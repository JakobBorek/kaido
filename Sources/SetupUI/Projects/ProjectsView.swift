import SwiftUI
import WingsuitCore

struct ProjectsView: View {
  @Bindable var model: ProjectsModel

  var body: some View {
    NavigationSplitView(columnVisibility: .constant(.all)) {
      List(
        selection: Binding(
          get: { model.project?.id }, set: { model.selected = $0 ?? model.selected })
      ) {
        ForEach(model.projects) { ProjectRow(project: $0).tag($0.id) }
      }
      .listStyle(.sidebar)
      .toolbar(removing: .sidebarToggle)
      .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 300)
    } detail: {
      if let project = model.project {
        ProjectDetail(model: model, project: project).id(project.id)
          .navigationTitle(project.title)
      } else {
        ContentUnavailableView {
          Label("No projects yet", systemImage: "chevron.left.forwardslash.chevron.right")
        } description: {
          Text(
            "Say “\(AppIdentity.name), build me a website for my bakery”, or anything else you’d like to have. Codex and Claude do the rest."
          )
        }
        .navigationTitle("Coding Projects")
      }
    }
    .setupTextSize()
    .task { model.follow() }
  }
}

private struct ProjectRow: View {
  var project: CodingProject

  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(project.title).lineLimit(1)
      HStack(spacing: DesignTokens.Space.xs) {
        if project.phase.isOver {
          Image(systemName: project.phase.symbol).foregroundStyle(project.phase.tint)
            .imageScale(.small)
          Text(project.phase.words)
        } else {
          ProgressView(value: project.progress).frame(width: 54)
          Text(project.phase.words)
        }
      }
      .setupFont(.caption).foregroundStyle(.secondary)
    }
    .padding(.vertical, 3)
    .accessibilityElement(children: .combine)
  }
}

private struct ProjectDetail: View {
  @Bindable var model: ProjectsModel
  var project: CodingProject

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: DesignTokens.Space.l) {
        header
        if let picture = project.picture, let image = NSImage(contentsOfFile: picture) {
          Button {
            Task { await model.open(project) }
          } label: {
            // The top of it, as wide as the window: that's where a page says what it is.
            Color.clear.frame(height: 270)
              .overlay(alignment: .top) { Image(nsImage: image).resizable().scaledToFill() }
              .clipShape(.rect(cornerRadius: 10))
              .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.separator) }
              .contentShape(.rect)
          }
          .buttonStyle(.plain).help("Open it")
          .accessibilityLabel("Picture of \(project.title)")
        }
        if let summary = project.summary, project.phase == .done {
          Text(summary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        if !project.openPoints.isEmpty, project.phase.isOver {
          Lines(title: "Still open", lines: project.openPoints)
        }
        pieces
        if !project.decisions.isEmpty {
          DisclosureGroup("Decided without asking you (\(project.decisions.count))") {
            Lines(title: nil, lines: project.decisions).padding(.top, DesignTokens.Space.xs)
          }
        }
      }
      .padding(DesignTokens.Space.xl)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .safeAreaInset(edge: .bottom, spacing: 0) { footer }
  }

  private var header: some View {
    VStack(alignment: .leading, spacing: DesignTokens.Space.s) {
      HStack(alignment: .firstTextBaseline) {
        Text(project.phase.words).setupFont(.headline).foregroundStyle(project.phase.tint)
        Spacer()
        if let start = project.howToStart, project.phase == .done {
          Text(start).font(.system(.callout, design: .monospaced)).foregroundStyle(.secondary)
            .textSelection(.enabled).lineLimit(1)
        }
      }
      if !project.phase.isOver {
        ProgressView(value: project.progress)
        Text(project.status).setupFont(.callout).foregroundStyle(.secondary).lineLimit(2)
      } else if project.phase == .failed {
        Text(project.status).foregroundStyle(.secondary).textSelection(.enabled)
      }
      Text(project.goal).setupFont(.callout).foregroundStyle(.secondary).lineLimit(3)
        .textSelection(.enabled)
    }
  }

  private var pieces: some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(project.items) { item in
        HStack(spacing: DesignTokens.Space.s) {
          ItemMark(state: item.state).frame(width: 18)
          VStack(alignment: .leading, spacing: 1) {
            Text(item.title).lineLimit(1)
              .foregroundStyle(item.state == .open ? .secondary : .primary)
            if let step = item.step, item.state == .running {
              Text(step).setupFont(.caption).foregroundStyle(.secondary).lineLimit(1)
                .truncationMode(.middle)
            }
          }
          if item.isFix {
            Text("sent back").setupFont(.caption).foregroundStyle(.secondary)
          }
          Spacer()
          if let worker = item.worker, item.state != .open {
            Text(worker.name).setupFont(.caption).foregroundStyle(.secondary)
          }
        }
        .padding(.vertical, 7)
        .accessibilityElement(children: .combine)
        if item.id != project.items.last?.id { Divider().padding(.leading, 26) }
      }
    }
  }

  private var footer: some View {
    VStack(alignment: .leading, spacing: DesignTokens.Space.s) {
      if let note = model.note {
        Text(note).setupFont(.callout).foregroundStyle(.secondary)
      }
      HStack(spacing: DesignTokens.Space.s) {
        TextField("What should be different?", text: $model.wish)
          .textFieldStyle(.roundedBorder)
          .onSubmit { Task { await model.tell(project) } }
        Button("Send") { Task { await model.tell(project) } }.disabled(model.wish.isEmpty)
        Divider().frame(height: 18)
        if project.phase == .done, project.showing != nil {
          Button(model.isOpening ? "Opening…" : "Open") { Task { await model.open(project) } }
            .disabled(model.isOpening)
        }
        Button("Show in Finder") { model.show(project) }
        if !project.phase.isOver {
          Button("Stop") { Task { await model.stop(project) } }
        } else if project.phase != .done {
          Button("Continue") { Task { await model.goOn(project) } }
        }
      }
    }
    .padding(DesignTokens.Space.m)
    .background(.bar)
    .overlay(alignment: .top) { Divider() }
  }
}

/// Each state has its own shape, so colour is never the only sign.
private struct ItemMark: View {
  var state: CodingProject.Item.State

  var body: some View {
    switch state {
    case .running: ProgressView().controlSize(.small)
    case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
    case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
    case .open: Image(systemName: "circle").foregroundStyle(.tertiary)
    }
  }
}

private struct Lines: View {
  var title: String?
  var lines: [String]

  var body: some View {
    VStack(alignment: .leading, spacing: DesignTokens.Space.xs) {
      if let title { Text(title).setupFont(.headline) }
      ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Space.s) {
          Text("•").foregroundStyle(.tertiary)
          Text(line).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
      }
    }
    .setupFont(.callout).foregroundStyle(.secondary)
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

extension CodingProject.Phase {
  var words: String {
    switch self {
    case .planning: "Planning"
    case .building: "Building"
    case .checking: "Testing"
    case .reviewing: "Reviewing"
    case .finishing: "Finishing"
    case .waiting: "Waiting for allowance"
    case .done: "Finished"
    case .stopped: "Stopped"
    case .failed: "Stuck"
    }
  }

  var symbol: String {
    switch self {
    case .done: "checkmark.circle.fill"
    case .failed: "exclamationmark.triangle.fill"
    default: "pause.circle.fill"
    }
  }

  var tint: Color {
    switch self {
    case .done: .green
    case .failed: .yellow
    default: .secondary
    }
  }
}
