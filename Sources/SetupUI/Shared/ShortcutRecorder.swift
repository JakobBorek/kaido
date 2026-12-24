import AppKit
import SwiftUI
import WingsuitCore

/// Shows the shortcut. Click it, or press Space on it, and it takes the next combination.
struct ShortcutRecorder: View {
  var model: ShortcutModel
  @State private var keys = KeyListener()

  var body: some View {
    Button {
      model.isRecording ? model.cancelRecording() : model.startRecording()
    } label: {
      Text(label)
        .foregroundStyle(model.isRecording ? .secondary : .primary)
        .monospacedDigit()
        .frame(minWidth: 116)
        // ⌃⌥ reads from left to right in every language.
        .environment(\.layoutDirection, .leftToRight)
    }
    .overlay {
      if model.isRecording {
        RoundedRectangle(cornerRadius: DesignTokens.Radius.control, style: .continuous)
          .strokeBorder(Color.accentColor, lineWidth: 2).padding(-2)
      }
    }
    .accessibilityLabel(
      model.isRecording ? "Recording a shortcut" : "Shortcut, \(SpokenKeys.name(model.name))"
    )
    .accessibilityHint(
      model.isRecording ? "Press the new keys, or Escape to cancel" : "Records a new shortcut"
    )
    .onChange(of: model.isRecording) { _, isRecording in
      isRecording ? keys.start(model) : keys.stop()
    }
    .onDisappear {
      keys.stop()
      model.cancelRecording()
    }
  }

  private var label: String {
    guard model.isRecording else { return model.name }
    return model.held.isEmpty ? "Type a shortcut" : model.held.symbols + "…"
  }
}

/// Passes keys pressed in Wingsuit's own windows to the recorder. Sees nothing typed elsewhere.
@MainActor
final class KeyListener {
  private var monitor: Any?
  private var resigned: (any NSObjectProtocol)?

  func start(_ model: ShortcutModel) {
    stop()
    monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
      Self.handle(event, model) ? nil : event
    }
    // Keys pressed in another app wouldn't arrive, so there's nothing left to wait for.
    resigned = NotificationCenter.default.addObserver(
      forName: NSWindow.didResignKeyNotification, object: nil, queue: .main
    ) { _ in
      MainActor.assumeIsolated { model.cancelRecording() }
    }
  }

  func stop() {
    if let monitor { NSEvent.removeMonitor(monitor) }
    if let resigned { NotificationCenter.default.removeObserver(resigned) }
    monitor = nil
    resigned = nil
  }

  /// Whether the event belonged to the recorder.
  static func handle(_ event: NSEvent, _ model: ShortcutModel) -> Bool {
    guard model.isRecording else { return false }
    let held = KeyModifiers(event.modifierFlags)
    switch event.type {
    case .flagsChanged: model.hold(held.subtracting(.function))
    case .keyDown where !event.isARepeat: model.press(keyCode: event.keyCode, modifiers: held)
    default: break
    }
    return true
  }
}

/// How VoiceOver reads a shortcut.
enum SpokenKeys {
  static func name(_ keys: String) -> String {
    let words: [Character: String] = [
      "⌃": "Control", "⌥": "Option", "⇧": "Shift", "⌘": "Command", "↩": "Return", "⇥": "Tab",
      "⌫": "Delete", "⌦": "Forward Delete", "←": "Left Arrow", "→": "Right Arrow",
      "↑": "Up Arrow", "↓": "Down Arrow",
    ]
    var parts: [String] = []
    var rest = ""
    for character in keys {
      if let word = words[character] { parts.append(word) } else { rest.append(character) }
    }
    if !rest.isEmpty { parts.append(rest) }
    return parts.joined(separator: " ")
  }
}

/// What's wrong with a shortcut, and a free one to take instead.
struct ShortcutProblem: View {
  var model: ShortcutModel

  var body: some View {
    if let message {
      HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Space.s) {
        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
          .accessibilityHidden(true)
        Text(message).fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
        if let suggestion = model.suggestion {
          Button("Use \(model.name(of: suggestion))") {
            model.cancelRecording()
            model.use(suggestion)
          }
        }
      }
      .setupFont(.callout)
    }
  }

  private var message: String? {
    if let problem = model.problem { return problem.message }
    return model.systemConflict.map { "macOS uses \(model.name) for “\($0)”." }
  }
}
