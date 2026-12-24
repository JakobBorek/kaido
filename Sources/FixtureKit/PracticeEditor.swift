import AppKit
import SwiftUI

/// The signed accessory app can receive local events without becoming the active app.
/// Track the actual first responder, even if SwiftUI's focus environment is inactive.
struct PracticeEditor: NSViewRepresentable {
  let controller: FixtureController
  let id: String
  let title: String
  @Binding var text: String

  func makeNSView(context: Context) -> NSScrollView {
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    let editor = Editor(frame: .zero)
    editor.controller = controller
    editor.field = id
    editor.isRichText = false
    editor.allowsUndo = true
    editor.inlinePredictionType = .no
    editor.mathExpressionCompletionType = .no
    editor.isAutomaticTextReplacementEnabled = false
    editor.isAutomaticSpellingCorrectionEnabled = false
    editor.isAutomaticQuoteSubstitutionEnabled = false
    editor.isAutomaticDashSubstitutionEnabled = false
    editor.isHorizontallyResizable = false
    editor.isVerticallyResizable = true
    editor.autoresizingMask = [.width]
    editor.textContainerInset = NSSize(width: 4, height: 5)
    editor.textContainer?.widthTracksTextView = true
    editor.font = .systemFont(ofSize: NSFont.systemFontSize)
    editor.setAccessibilityIdentifier(id)
    editor.setAccessibilityLabel(title)
    scroll.documentView = editor
    return scroll
  }

  func updateNSView(_ scroll: NSScrollView, context: Context) {
    guard let editor = scroll.documentView as? Editor else { return }
    editor.onEdit = { text = $0 }
    if editor.string != text { editor.string = text }
    let size = scroll.contentSize
    editor.minSize = size
    editor.maxSize = NSSize(
      width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    if editor.frame.height < size.height || editor.frame.width != size.width {
      editor.setFrameSize(NSSize(width: size.width, height: max(size.height, editor.frame.height)))
    }
  }

  final class Editor: NSTextView {
    weak var controller: FixtureController?
    var field = ""
    var onEdit: ((String) -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
      window?.makeFirstResponder(self)
      super.mouseDown(with: event)
    }

    override func becomeFirstResponder() -> Bool {
      guard super.becomeFirstResponder() else { return false }
      controller?.state.focused = field
      return true
    }

    override func resignFirstResponder() -> Bool {
      guard super.resignFirstResponder() else { return false }
      if controller?.state.focused == field { controller?.state.focused = nil }
      return true
    }

    override func didChangeText() {
      super.didChangeText()
      onEdit?(string)
    }
  }
}
