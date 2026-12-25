import SwiftUI
import WingsuitCore

/// The version, the newest one, and all others.
struct UpdateSections: View {
  let model: UpdatesModel
  let settings: SettingsMirror
  @State private var goingBack: Release?
  @State private var showsAll = false

  var body: some View {
    Group {
      Section {
        SettingRow(title, detail: detail) {
          if case .installing(_, let progress) = model.phase {
            ProgressView(value: progress).frame(width: 140)
          } else if let update = model.update {
            Button("Update") { Task { await model.install(update) } }.buttonStyle(
              .borderedProminent)
          } else {
            if model.phase == .checking { ProgressView().controlSize(.small) }
            Button("Check Now") { Task { await model.check() } }.disabled(model.phase != .idle)
          }
        }
        if let problem = model.problem { ProblemView(problem: SetupProblem(message: problem)) }
        Toggle(isOn: settings.binding(\.checksForUpdates)) {
          Text("Look for updates every day")
          Text("Nothing is installed without you")
        }
      } footer: {
        Explanation(
          "After a change of version, macOS asks for your password once, so \(AppIdentity.name) can read your key again. Choose Always Allow."
        )
      }
      if !model.releases.isEmpty {
        Section {
          DisclosureGroup("All versions", isExpanded: $showsAll) {
            ForEach(model.releases) { release in row(release) }
          }
        }
      }
    }
    .task { if model.releases.isEmpty { await model.check() } }
    .confirmationDialog(
      "Go back to version \(goingBack?.version ?? "")?",
      isPresented: Binding(get: { goingBack != nil }, set: { if !$0 { goingBack = nil } }),
      presenting: goingBack
    ) { release in
      Button("Go Back and Restart") { Task { await model.install(release) } }
    } message: { _ in
      Text("Your settings stay. You can come forward again here at any time.")
    }
  }

  private var title: String {
    if case .installing(let build, _) = model.phase {
      let version = model.releases.first { $0.build == build }?.version ?? ""
      return "Loading version \(version)"
    }
    if let update = model.update { return "Version \(update.version) is here" }
    return AboutPane.version()
  }

  private var detail: String? {
    if case .installing = model.phase { return "\(AppIdentity.name) restarts by itself" }
    if model.update != nil {
      return "You have version \(model.currentVersion ?? "without a number")"
    }
    return model.checkedAt == nil ? nil : "This is the newest version"
  }

  private func row(_ release: Release) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Space.m) {
      VStack(alignment: .leading, spacing: 3) {
        Text("\(release.version)  ").fontWeight(.medium)
          + Text(Self.day(release.date)).foregroundStyle(.secondary)
        ForEach(release.notes, id: \.self) { note in
          Text(note).setupFont(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      Spacer(minLength: DesignTokens.Space.m)
      if release.build == model.current {
        StatusLabel("Installed", .good)
      } else if release.build > model.current {
        Button("Update") { Task { await model.install(release) } }.disabled(model.phase != .idle)
      } else {
        Button("Go Back…") { goingBack = release }.disabled(model.phase != .idle)
      }
    }
  }

  static func day(_ date: String) -> String {
    guard let day = try? Date(date, strategy: .iso8601.year().month().day()) else { return date }
    var style = Date.FormatStyle.dateTime.day().month(.wide).year()
    style.timeZone = .gmt
    return day.formatted(style)
  }
}
