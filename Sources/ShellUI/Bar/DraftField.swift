import AppKit
import SwiftUI
import WingsuitCore

/// The text field: grows to four lines, then scrolls.
///
/// It's an AppKit text view for two reasons. Return, Esc and Tab must wait until an input method has
/// finished composing, and it sets right-to-left and mixed text correctly by itself.
struct DraftField: NSViewRepresentable {
  let model: BarModel
  /// Passed in so SwiftUI updates the view when it changes.
  var text: String
  var metrics: BarMetrics

  func makeNSView(context: Context) -> DraftScrollView {
    let view = DraftScrollView(model: model)
    view.textView.apply(metrics)
    view.textView.replaceText(with: text)
    return view
  }

  func updateNSView(_ view: DraftScrollView, context: Context) {
    view.textView.apply(metrics)
    view.textView.replaceText(with: text)
  }

  func sizeThatFits(
    _ proposal: ProposedViewSize, nsView: DraftScrollView, context: Context
  ) -> CGSize? {
    let width = proposal.width ?? DesignTokens.Size.barWidth / 2
    guard width.isFinite, width > 1 else {
      return CGSize(width: width, height: metrics.lineHeight)
    }
    let height = nsView.textView.textHeight(width: width, limit: metrics.maximumTextHeight)
    return CGSize(width: width, height: min(height, metrics.maximumTextHeight))
  }
}

/// Holds the text view and lets the mouse through while nobody is typing, so the bar can be dragged
/// by its text and a click anywhere starts typing.
final class DraftScrollView: NSScrollView {
  let textView: DraftTextView

  init(model: BarModel) {
    textView = DraftTextView(model: model)
    super.init(frame: .zero)
    drawsBackground = false
    borderType = .noBorder
    hasVerticalScroller = true
    autohidesScrollers = true
    scrollerStyle = .overlay
    verticalScrollElasticity = .none
    documentView = textView
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("Not used: the bar is built in code") }

  override func hitTest(_ point: NSPoint) -> NSView? {
    guard textView.isEditing || NSApp.currentEvent?.type == .scrollWheel else { return nil }
    return super.hitTest(point)
  }
}

final class DraftTextView: NSTextView {
  private weak var model: BarModel?
  private var metrics: BarMetrics?
  /// A text view made from its own container doesn't keep the storage alive.
  private let storage = NSTextStorage()
  /// Measures the same text at any width, without disturbing what's on screen.
  private let ruler = NSLayoutManager()
  private let sample = NSTextStorage()
  private let rulerContainer = NSTextContainer()
  private let lines = EvenLines()
  private let history = UndoManager()
  private var keyEvent: NSEvent?

  init(model: BarModel) {
    self.model = model
    let layout = NSLayoutManager()
    layout.allowsNonContiguousLayout = true
    storage.addLayoutManager(layout)
    let container = NSTextContainer(
      size: CGSize(width: 100, height: CGFloat.greatestFiniteMagnitude))
    container.widthTracksTextView = true
    container.lineFragmentPadding = 0
    layout.addTextContainer(container)
    super.init(frame: CGRect(x: 0, y: 0, width: 100, height: 20), textContainer: container)

    rulerContainer.lineFragmentPadding = 0
    ruler.allowsNonContiguousLayout = true
    ruler.addTextContainer(rulerContainer)
    sample.addLayoutManager(ruler)
    layout.delegate = lines
    ruler.delegate = lines
    storage.delegate = lines

    drawsBackground = false
    isRichText = false
    importsGraphics = false
    allowsUndo = true
    isVerticallyResizable = true
    isHorizontallyResizable = false
    autoresizingMask = .width
    maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
    textContainerInset = .zero
    insertionPointColor = DesignTokens.Palette.skySignal.nsColor
    // A request is passed on exactly as typed: no curly quotes, no corrected app names.
    isAutomaticQuoteSubstitutionEnabled = false
    isAutomaticDashSubstitutionEnabled = false
    isAutomaticSpellingCorrectionEnabled = false
    isAutomaticTextCompletionEnabled = false
    isContinuousSpellCheckingEnabled = false
    isGrammarCheckingEnabled = false
    inlinePredictionType = .no
    writingToolsBehavior = .none
    setAccessibilityLabel("Request")
    setAccessibilityPlaceholderValue(BarWords.placeholder)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("Not used: the bar is built in code") }

  var isEditing: Bool { window?.firstResponder === self }

  override var needsPanelToBecomeKey: Bool { true }
  override var undoManager: UndoManager? { history }

  // MARK: Text

  func apply(_ new: BarMetrics) {
    guard metrics != new else { return }
    metrics = new
    lines.metrics = new
    minSize = CGSize(width: 0, height: new.lineHeight)
    restyle()
  }

  /// Gives all of the text the current font, and each paragraph its direction.
  private func restyle() {
    let attributes: [NSAttributedString.Key: Any] = [
      .font: lines.metrics.fieldFont, .foregroundColor: NSColor.textColor,
      .paragraphStyle: lines.style(for: nil),
    ]
    typingAttributes = attributes
    let all = NSRange(location: 0, length: storage.length)
    storage.setAttributes(attributes, range: all)
    lines.setDirections(in: all, of: storage)
  }

  /// For changes from outside, e.g. a sent draft. Leaves the text view alone while they agree, so
  /// neither the caret nor a half-composed character is disturbed.
  func replaceText(with text: String) {
    guard string != text else { return }
    if hasMarkedText() { unmarkText() }
    storage.beginEditing()
    storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: text)
    storage.setAttributes(typingAttributes, range: NSRange(location: 0, length: storage.length))
    storage.endEditing()
    setSelectedRange(NSRange(location: storage.length, length: 0))
    if isEditing { scrollRangeToVisible(selectedRange()) }
    history.removeAllActions()
  }

  /// Height of the text at `width`. Stops counting past `limit`, because the rest scrolls and a
  /// pasted book shouldn't be laid out for nothing.
  func textHeight(width: CGFloat, limit: CGFloat) -> CGFloat {
    let line = metrics?.lineHeight ?? 0
    guard storage.length > 0 else { return line }
    if rulerContainer.size.width != width {
      rulerContainer.size = CGSize(width: width, height: .greatestFiniteMagnitude)
    }
    // TextKit can typeset a whole paragraph even for a four-line bounding box.
    // Grow the sample only if it still fits (e.g. many zero-width characters).
    var length = min(2048, storage.length)
    while true {
      let range = (storage.string as NSString).rangeOfComposedCharacterSequences(
        for: NSRange(location: 0, length: length))
      sample.setAttributedString(storage.attributedSubstring(from: range))
      ruler.ensureLayout(
        forBoundingRect: CGRect(x: 0, y: 0, width: width, height: limit + line), in: rulerContainer)
      var height = ruler.usedRect(for: rulerContainer).maxY
      if ruler.extraLineFragmentTextContainer != nil {
        // usedRect already includes AppKit's natural caret height, which can
        // exceed our fixed line spacing. Count that last line exactly once.
        height = ruler.extraLineFragmentRect.minY + line
      }
      if height > limit || range.length == storage.length { return max(line, height.rounded(.up)) }
      length = min(storage.length, range.length * 2)
    }
  }

  override func didChangeText() {
    super.didChangeText()
    // An empty field starts over, or the caret would stay on the side of the last language.
    if storage.length == 0 { restyle() }
    model?.draftChanged(to: string)
    // The pill may still be growing, so AppKit's own scrolling can come too early.
    scrollRangeToVisible(selectedRange())
  }

  /// `point` is in the window.
  func placeCaret(at point: CGPoint) {
    let index = characterIndexForInsertion(at: convert(point, from: nil))
    setSelectedRange(NSRange(location: index, length: 0))
  }

  // MARK: Keys

  override func keyDown(with event: NSEvent) {
    if selectedRange().length > 0, !hasMarkedText() {
      // Replacing a selection is a separate undo step, even within the same event loop.
      breakUndoCoalescing()
      if history.groupingLevel == 1 {
        history.endUndoGrouping()
        history.beginUndoGrouping()
      }
    }
    keyEvent = event
    super.keyDown(with: event)
    keyEvent = nil
  }

  override func doCommand(by selector: Selector) {
    guard let model else { return super.doCommand(by: selector) }
    switch selector {
    case #selector(insertNewline(_:)):
      if keyEvent?.modifierFlags.contains(.shift) == true {
        insertNewlineIgnoringFieldEditor(nil)
      } else if keyEvent?.isARepeat != true {
        model.submit()
      }
    case #selector(insertTab(_:)): model.moveFocus(backwards: false)
    case #selector(insertBacktab(_:)): model.moveFocus(backwards: true)
    case #selector(cancelOperation(_:)): model.endTyping()
    default: super.doCommand(by: selector)
    }
  }

  // The window would look these up in its own undo manager.
  @objc func undo(_ sender: Any?) { if history.canUndo { history.undo() } }
  @objc func redo(_ sender: Any?) { if history.canRedo { history.redo() } }
}

/// Sets every line at the same height, whatever fallback font it needs, and every paragraph in the
/// direction of its first strong character.
///
/// TextKit's own `.natural` orders right-to-left text correctly but leaves it at the left edge.
private final class EvenLines: NSObject, NSLayoutManagerDelegate, NSTextStorageDelegate {
  var metrics = BarMetrics()

  func style(for direction: LayoutDirection?) -> NSParagraphStyle {
    let style = NSMutableParagraphStyle()
    switch direction {
    case .rightToLeft:
      style.baseWritingDirection = .rightToLeft
      style.alignment = .right
    case .leftToRight:
      style.baseWritingDirection = .leftToRight
      style.alignment = .left
    default:
      style.baseWritingDirection = .natural
      style.alignment = .natural
    }
    // For the empty line after a line break, which the layout delegate isn't asked about.
    style.minimumLineHeight = metrics.lineHeight
    style.maximumLineHeight = metrics.lineHeight
    return style
  }

  func setDirections(in range: NSRange, of storage: NSTextStorage) {
    let text = storage.string as NSString
    text.enumerateSubstrings(in: text.paragraphRange(for: range), options: .byParagraphs) {
      paragraph, _, whole, _ in
      let direction = LayoutDirection(firstStrongCharacterOf: paragraph ?? "")
      storage.addAttribute(.paragraphStyle, value: self.style(for: direction), range: whole)
    }
  }

  func textStorage(
    _ storage: NSTextStorage, didProcessEditing edits: NSTextStorageEditActions, range: NSRange,
    changeInLength: Int
  ) {
    if edits.contains(.editedCharacters) { setDirections(in: range, of: storage) }
  }

  func layoutManager(
    _ layoutManager: NSLayoutManager,
    shouldSetLineFragmentRect line: UnsafeMutablePointer<NSRect>,
    lineFragmentUsedRect used: UnsafeMutablePointer<NSRect>,
    baselineOffset: UnsafeMutablePointer<CGFloat>, in textContainer: NSTextContainer,
    forGlyphRange glyphs: NSRange
  ) -> Bool {
    line.pointee.size.height = metrics.lineHeight
    used.pointee.size.height = metrics.lineHeight
    baselineOffset.pointee = metrics.baseline
    return true
  }
}
