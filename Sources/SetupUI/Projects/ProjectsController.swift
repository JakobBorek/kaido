import AppKit
import SwiftUI
import WingsuitCore

/// The window with all coding projects: how far each one is, who's at what, and what it looks like.
@MainActor
public final class ProjectsController {
  let model: ProjectsModel
  private var window: SetupWindow?
  private var lastFrame: NSRect?

  public init(_ lead: any CodingLeading) { model = ProjectsModel(lead) }

  init(model: ProjectsModel) { self.model = model }

  /// Opens the window, or brings it to the front. `project` is the one to show.
  public func show(_ project: UUID? = nil) {
    if let project { model.selected = project }
    let isNew = window == nil
    let window = window ?? makeWindow()
    if isNew, let lastFrame { window.setFrame(lastFrame, display: false) }
    window.showInFront(centered: isNew && lastFrame == nil)
    self.window = window
    window.makeFirstResponder(nil)
  }

  func makeWindow() -> SetupWindow {
    let host = NSHostingController(rootView: ProjectsView(model: model))
    host.sceneBridgingOptions = [.title, .toolbars]
    host.sizingOptions = [.minSize]
    let size = CGSize(width: 860, height: 620)
    let window = SetupWindow(
      contentRect: NSRect(origin: .zero, size: size),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered, defer: false)
    window.title = "Coding Projects"
    window.contentViewController = host
    window.setContentSize(size)
    window.toolbarStyle = .unified
    window.isReleasedWhenClosed = false
    window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    window.onClose = { [weak self, weak window] in
      guard let self else { return }
      if let window, window === self.window { self.lastFrame = window.frame }
      self.window = nil
      self.model.rest()
    }
    return window
  }
}
