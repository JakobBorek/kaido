import AppKit
import Observation
import WingsuitCore

/// What the projects window shows, and what its buttons do.
@MainActor
@Observable
final class ProjectsModel {
  private(set) var projects: [CodingProject] = []
  var selected: UUID?
  var wish = ""
  private(set) var note: String?

  @ObservationIgnored private let lead: any CodingLeading
  @ObservationIgnored private var following: Task<Void, Never>?

  init(_ lead: any CodingLeading) { self.lead = lead }

  var project: CodingProject? { projects.first { $0.id == selected } ?? projects.first }

  func follow() {
    guard following == nil else { return }
    let changes = lead.changes()
    following = Task { [weak self, lead] in
      let all = await lead.projects()
      self?.projects = all
      for await new in changes {
        guard let self else { return }
        if let index = self.projects.firstIndex(where: { $0.id == new.id }) {
          self.projects[index] = new
        } else {
          self.projects.insert(new, at: 0)
        }
      }
    }
  }

  func rest() {
    following?.cancel()
    following = nil
  }

  func tell(_ project: CodingProject) async {
    let words = wish.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !words.isEmpty else { return }
    wish = ""
    do { note = try await lead.tell(project.id, words) } catch {
      note = (error as? CodingError)?.message ?? "That didn’t work. Please try again."
    }
  }

  func stop(_ project: CodingProject) async { await lead.stop(project.id) }
  func goOn(_ project: CodingProject) async { await lead.goOn(project.id) }

  /// Its folder, and for a change to an older project the copy it's made in.
  func show(_ project: CodingProject) {
    NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: project.folder)])
  }

  private(set) var isOpening = false

  /// The page, or what it answers once it runs. Starting it may take a moment.
  func open(_ project: CodingProject) async {
    guard !isOpening else { return }
    isOpening = true
    defer { isOpening = false }
    do {
      try await lead.open(project.id)
      note = nil
    } catch { note = (error as? CodingError)?.message ?? "It couldn’t be opened." }
  }
}
