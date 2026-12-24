import AppKit
import Observation
import SwiftUI
import WingsuitCore

/// Shows every screen of the app, one after the other, in front of everything on the first screen. The
/// user says "good" or what's wrong. Each answer is saved at once, so they can stop at any time.
@MainActor
enum DesignReview {
  /// What people see in daily use, in the order they meet it. All 150 scenes would take an hour.
  private static let everyday = [
    "onboarding-welcome", "onboarding-engine", "onboarding-key", "onboarding-download",
    "onboarding-screen-recording", "onboarding-microphone", "onboarding-shortcut", "onboarding-try",
    "onboarding-done", "bar-idle", "bar-listening", "bar-transcript", "bar-thinking", "bar-acting",
    "bar-question", "bar-typing", "bar-muted", "bar-answer", "bar-problem",
    "card-review", "card-budget-half", "a-cursor-typing", "a-cursor-user-driving",
    "a-review-target",
    "a-lesson", "a-marks-all", "a-3d", "settings-general", "settings-engine-local",
    "settings-speed",
    "settings-voice", "settings-usage", "settings-privacy", "settings-shortcuts",
  ]

  static func essentials(of scenes: [GalleryScene]) -> [GalleryScene] {
    let known = Dictionary(scenes.map { ($0.id, $0) }) { first, _ in first }
    let found = everyday.compactMap { known[$0] }
    return found.isEmpty ? scenes : found
  }

  static func run(_ scenes: [GalleryScene], answers file: URL) -> Never {
    let app = NSApplication.shared
    // Only then may its windows appear above another app in full screen.
    app.setActivationPolicy(.accessory)
    app.finishLaunching()
    let reviewer = Reviewer(scenes, answers: file)
    Task { await reviewer.start() }
    app.run()
    exit(0)
  }
}

@MainActor
@Observable
final class Reviewer {
  struct Answer: Equatable {
    var isGood: Bool
    var comment = ""
  }

  let scenes: [GalleryScene]
  private(set) var index = 0
  private(set) var answers: [String: Answer] = [:]
  private(set) var isDark: Bool
  private(set) var isOver = false
  var isCommenting = false
  var comment = ""

  @ObservationIgnored private let file: URL
  @ObservationIgnored private var stage: Stage?
  @ObservationIgnored private var shade: NSWindow?
  @ObservationIgnored private var panel: NSPanel?
  @ObservationIgnored private var showing: Task<Void, Never>?

  init(_ scenes: [GalleryScene], answers file: URL, isDark: Bool? = nil) {
    self.scenes = scenes
    self.file = file
    self.isDark =
      isDark ?? (UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark")
  }

  var scene: GalleryScene { scenes[min(index, scenes.count - 1)] }

  /// `card-review-ready` becomes "Card review ready".
  static func title(of id: String) -> String {
    let words = id.replacingOccurrences(of: "-", with: " ")
    return words.prefix(1).uppercased() + words.dropFirst()
  }

  func start() async {
    guard let screen = NSScreen.screens.first, !scenes.isEmpty else { exit(1) }
    // Whatever is open on the desktop disappears behind this.
    let shade = NSWindow(
      contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
    shade.isReleasedWhenClosed = false
    shade.isOpaque = false
    shade.backgroundColor = NSColor.black.withAlphaComponent(0.82)
    shade.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 1)
    shade.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    shade.orderFrontRegardless()
    self.shade = shade

    let panel = KeyPanel(
      contentRect: NSRect(
        x: screen.frame.midX - 360, y: screen.frame.minY + 36, width: 720, height: 118),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.level = .screenSaver
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.contentView = NSHostingView(rootView: ReviewControls(reviewer: self))
    self.panel = panel
    show()
    NSApp.activate()
    panel.makeKeyAndOrderFront(nil)
    panel.makeFirstResponder(nil)
    panel.orderFrontRegardless()
  }

  private func show() {
    showing?.cancel()
    stage?.close()
    stage = nil
    guard !isOver else { return }
    let (scene, isDark) = (scene, isDark)
    NSApp.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
    showing = Task { [weak self] in
      guard
        let stage = try? Stage(
          size: scene.size, isDark: isDark, screen: .screens.first, isEverywhere: true)
      else {
        return
      }
      self?.stage = stage
      await scene.present(stage)
      guard !Task.isCancelled else { return stage.close() }
      self?.panel?.makeKeyAndOrderFront(nil)
    }
  }

  // MARK: What the buttons do

  func good() { answer(Answer(isGood: true)) }

  func bad() {
    comment = answers[scene.id]?.comment ?? ""
    isCommenting = true
  }

  func saveComment() {
    isCommenting = false
    answer(
      Answer(isGood: false, comment: comment.trimmingCharacters(in: .whitespacesAndNewlines)))
  }

  func back() {
    isCommenting = false
    if isOver { isOver = false } else if index > 0 { index -= 1 }
    show()
  }

  func toggleAppearance() {
    isDark.toggle()
    show()
  }

  func close() { exit(0) }

  private func answer(_ answer: Answer) {
    record(answer)
    show()
  }

  func record(_ answer: Answer) {
    answers[scene.id] = answer
    save()
    if index + 1 < scenes.count { index += 1 } else { isOver = true }
  }

  var report: String {
    let bad = scenes.filter { answers[$0.id]?.isGood == false }
    var lines = [
      "# Design check by the user", "",
      "\(answers.count) of \(scenes.count) screens seen, \(bad.count) not good.", "",
    ]
    for scene in scenes {
      guard let answer = answers[scene.id] else { continue }
      lines.append(
        "- \(answer.isGood ? "good" : "NOT GOOD") `\(scene.id)`"
          + (answer.comment.isEmpty ? "" : ": \(answer.comment)"))
    }
    return lines.joined(separator: "\n") + "\n"
  }

  private func save() {
    try? FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? Data(report.utf8).write(to: file, options: .atomic)
  }
}

/// A borderless panel that still takes the keyboard.
private final class KeyPanel: NSPanel {
  override var canBecomeKey: Bool { true }
}

private struct ReviewControls: View {
  @Bindable var reviewer: Reviewer
  @FocusState private var isWriting: Bool

  var body: some View {
    VStack(spacing: DesignTokens.Space.m) {
      if reviewer.isOver {
        Text("That was all. Thank you!").font(.title2.weight(.semibold))
        HStack {
          Button("Back") { reviewer.back() }
          Button("Close") { reviewer.close() }.keyboardShortcut(.defaultAction)
        }
      } else if reviewer.isCommenting {
        TextField("What’s wrong? A few words are enough.", text: $reviewer.comment)
          .textFieldStyle(.roundedBorder).font(.title3).focused($isWriting)
          .onSubmit { reviewer.saveComment() }
          .onAppear { isWriting = true }
        HStack {
          Button("Cancel") { reviewer.isCommenting = false }.keyboardShortcut(.cancelAction)
          Spacer()
          Button("Save and go on") { reviewer.saveComment() }.keyboardShortcut(.defaultAction)
        }
      } else {
        HStack {
          Text(Reviewer.title(of: reviewer.scene.id)).font(.title2.weight(.semibold))
          Spacer()
          Text("\(reviewer.index + 1) of \(reviewer.scenes.count)").monospacedDigit()
            .foregroundStyle(.secondary)
        }
        HStack(spacing: DesignTokens.Space.m) {
          // Without the focus, so the space bar can't close it by accident.
          Group {
            Button("Close") { reviewer.close() }.keyboardShortcut(.cancelAction)
            Button("Back") { reviewer.back() }.disabled(reviewer.index == 0)
              .keyboardShortcut(.leftArrow, modifiers: [])
            Button(reviewer.isDark ? "Show light" : "Show dark") { reviewer.toggleAppearance() }
          }
          .focusable(false)
          Spacer()
          Button("Not good…") { reviewer.bad() }.keyboardShortcut("n", modifiers: [])
          Button("Good  ⏎") { reviewer.good() }.keyboardShortcut(.defaultAction)
            .buttonStyle(.borderedProminent)
        }
      }
    }
    .controlSize(.large)
    .padding(DesignTokens.Space.l)
    .frame(width: 720, height: 118)
    .background(
      Color(nsColor: .windowBackgroundColor),
      in: .rect(cornerRadius: DesignTokens.Radius.card, style: .continuous))
  }
}
