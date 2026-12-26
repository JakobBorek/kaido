import AppKit
import ApplicationServices
import WingsuitCore

/// All the words of what's in front, also the ones nobody has scrolled to. The app is asked for its text, and no picture is needed.
struct PageReader {
  struct Page {
    var title: String?
    var address: String?
    /// The document that's open, when the app says which.
    var file: URL?
    var text: String?
  }

  private let end = ContinuousClock.now + .seconds(4)
  private var visited = 0
  private static let most = 12_000

  static func front(_ pid: pid_t) -> Page {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 2)
    guard
      let window = element(app, kAXFocusedWindowAttribute) ?? element(app, kAXMainWindowAttribute)
    else { return Page() }
    var page = Page(title: string(window, kAXTitleAttribute))
    page.file = string(window, kAXDocumentAttribute).flatMap(URL.init(string:))
      .flatMap { $0.isFileURL ? $0 : nil }
    var reader = PageReader()
    if let web = reader.webArea(in: window) {
      page.address = url(web)
      page.text = marked(web) ?? reader.words(in: web)
      return page
    }
    // What's being written is newer than the file it's saved in.
    if let area = reader.biggest("AXTextArea", in: window),
      let text = string(area, kAXValueAttribute), text.count > 40
    {
      page.text = text
      return page
    }
    if page.file == nil { page.text = reader.words(in: window) }
    return page
  }

  /// The file or folder a window belongs to.
  static func document(of pid: pid_t) -> URL? {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 1)
    guard
      let window = element(app, kAXFocusedWindowAttribute) ?? element(app, kAXMainWindowAttribute),
      let url = string(window, kAXDocumentAttribute).flatMap(URL.init(string:)), url.isFileURL
    else { return nil }
    return url
  }

  // MARK: Web pages

  /// The page itself. A mail and a chat are often one, too. Of several the biggest counts.
  private mutating func webArea(in window: AXUIElement) -> AXUIElement? {
    biggest("AXWebArea", in: window)
  }

  private mutating func biggest(_ role: String, in root: AXUIElement) -> AXUIElement? {
    var (best, area) = (AXUIElement?.none, 0.0)
    var row = [root]
    var seen = 0
    while !row.isEmpty, seen < 4000, ContinuousClock.now < end {
      var next: [AXUIElement] = []
      for one in row {
        seen += 1
        let look = Look(one)
        if look.role == role {
          let size = Self.size(one)
          let space = Double(size.width * size.height)
          if best == nil || space > area { (best, area) = (one, space) }
          // Nothing of its own is bigger than itself.
          continue
        }
        next += look.children
      }
      row = next
    }
    return best
  }

  /// From the first letter to the last, in one question. Safari and all browsers that are built like Chrome know it.
  private static func marked(_ web: AXUIElement) -> String? {
    guard let start = value(web, "AXStartTextMarker"), let end = value(web, "AXEndTextMarker"),
      let range = value(
        web, "AXTextMarkerRangeForUnorderedTextMarkers", [start, end] as CFArray),
      let text = value(web, "AXStringForTextMarkerRange", range) as? String
    else { return nil }
    let plain = text.replacing("\u{FFFC}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    return plain.count < 40 ? nil : plain
  }

  // MARK: Everything else

  /// Goes through all parts of it and writes down what they say, a row of a table on one line.
  private mutating func words(in root: AXUIElement) -> String? {
    var lines: [String] = []
    collect(root, into: &lines, depth: 0)
    let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty ? nil : text
  }

  private mutating func collect(_ one: AXUIElement, into lines: inout [String], depth: Int) {
    guard visited < Self.most, depth < 60, ContinuousClock.now < end else { return }
    visited += 1
    let look = Look(one)
    switch look.role {
    case "AXMenuBar", "AXToolbar", "AXScrollBar", "AXMenu": return
    case "AXStaticText", "AXTextArea", "AXTextField", "AXHeading":
      if look.subrole == "AXSecureTextField" { return }
      if let text = look.text {
        lines.append(text)
        return
      }
    case "AXRow":
      var cells: [String] = []
      for child in look.children { collect(child, into: &cells, depth: depth + 1) }
      if !cells.isEmpty { lines.append(cells.joined(separator: "\t")) }
      return
    case "AXTable", "AXOutline", "AXList":
      // All of its rows, not only the ones on the screen.
      if let rows = Self.elements(one, kAXRowsAttribute), !rows.isEmpty {
        for row in rows { collect(row, into: &lines, depth: depth + 1) }
        return
      }
    default: break
    }
    for child in look.children { collect(child, into: &lines, depth: depth + 1) }
  }

  /// What's needed of one part, asked for in one go. One question at a time takes four times as long.
  private struct Look {
    var role = ""
    var subrole: String?
    var text: String?
    var children: [AXUIElement] = []

    init(_ one: AXUIElement) {
      let names =
        [
          kAXRoleAttribute, kAXSubroleAttribute, kAXValueAttribute, kAXTitleAttribute,
          kAXChildrenAttribute,
        ] as CFArray
      var found: CFArray?
      guard
        AXUIElementCopyMultipleAttributeValues(one, names, AXCopyMultipleAttributeOptions(), &found)
          == .success, let all = found as? [AnyObject], all.count == 5
      else { return }
      role = all[0] as? String ?? ""
      subrole = all[1] as? String
      text = [all[2], all[3]].lazy.compactMap { $0 as? String }.first {
        !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      }
      children = all[4] as? [AXUIElement] ?? []
    }
  }

  // MARK: Asking

  private static func value(_ one: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(one, name as CFString, &value) == .success ? value : nil
  }

  private static func value(_ one: AXUIElement, _ name: String, _ about: CFTypeRef) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyParameterizedAttributeValue(one, name as CFString, about, &value)
      == .success ? value : nil
  }

  private static func string(_ one: AXUIElement, _ name: String) -> String? {
    value(one, name) as? String
  }

  private static func url(_ one: AXUIElement) -> String? {
    guard let value = value(one, kAXURLAttribute) else { return nil }
    return (value as? URL)?.absoluteString ?? value as? String
  }

  private static func element(_ one: AXUIElement, _ name: String) -> AXUIElement? {
    guard let value = value(one, name), CFGetTypeID(value) == AXUIElementGetTypeID() else {
      return nil
    }
    return unsafeDowncast(value, to: AXUIElement.self)
  }

  private static func elements(_ one: AXUIElement, _ name: String) -> [AXUIElement]? {
    value(one, name) as? [AXUIElement]
  }

  private static func size(_ one: AXUIElement) -> CGSize {
    guard let value = value(one, kAXSizeAttribute), CFGetTypeID(value) == AXValueGetTypeID() else {
      return .zero
    }
    var size = CGSize.zero
    AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cgSize, &size)
    return size
  }
}
